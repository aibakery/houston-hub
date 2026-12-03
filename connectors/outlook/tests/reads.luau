return {
	scenario = {publisher = {client_id = "fixture-client", client_secret = "fixture-private-secret"}, config = {}, auth_method = "oauth", auth_config = {}},
	access = {messages = "read", drafts = "none", sending = "none"},
	configure = function()
		requests, responses = {}, {}
		fs = fixture.files()
		http = {request = function(req)
			assert(req.headers == nil or req.headers.Authorization == nil, "the proxy injects Authorization")
			table.insert(requests, req)
			assert(#responses > 0, "unexpected request: " .. req.url)
			local response = table.remove(responses, 1)
			return fixture.operation({statusCode = response.status or 200, headers = response.headers or {}, body = fixture.reader(response.body or "")})
		end}
	end,
	run = function(c)
		local API = "https://graph.microsoft.com/v1.0/me"
		local LIST = "$select=id%2Csubject%2Cfrom%2CtoRecipients%2CccRecipients%2CreceivedDateTime%2CsentDateTime%2CisRead%2CisDraft%2ChasAttachments%2Cimportance%2Cflag%2Ccategories%2CconversationId%2CparentFolderId%2CbodyPreview%2CwebLink"
		local function last() return requests[#requests] end
		local function fails(expected: {string}, fn: (...any) -> any, ...: any)
			local ok, err = pcall(fn, ...)
			assert(not ok, "call succeeded")
			for _, text in expected do assert(string.find(tostring(err), text, 1, true), "missing " .. text .. " in " .. tostring(err)) end
		end

		responses = {{body = '{"id":"u1","mail":null,"userPrincipalName":"ana@outlook.com"}'}, {body = '{"id":"AAMkInbox","unreadItemCount":3}'}}
		assert(c.getProfile().userPrincipalName == "ana@outlook.com")
		assert(last().url == API .. "?$select=id%2CdisplayName%2Cmail%2CuserPrincipalName", last().url)
		assert(c.folders.get({id = "inbox"}).unreadItemCount == 3 and last().url == API .. "/mailFolders/inbox", last().url)

		-- The profile is a fixed set of fields. Any other property of the user is refused before
		-- Graph is asked: the token is shared with Houston's other Microsoft connectors and may open
		-- more than this connection was given, such as the mailbox settings. Graph receives the
		-- names that were checked, not the caller's text.
		responses = {{body = '{"displayName":"Ana","jobTitle":"CFO"}'}}
		assert(c.getProfile({select = "displayname  JOBTITLE,mail"}).jobTitle == "CFO" and last().url == API .. "?$select=displayName,jobTitle,mail", last().url)
		local profiled = #requests
		for _, select in {"mailboxSettings", "id,MailboxSettings", "mail mailboxSettings", "mailboxSettings/automaticRepliesSetting", "*", "manager", {"mail", "mailboxSettings"}} :: {any} do
			fails({"getProfile returns only profile fields"}, c.getProfile, {select = select})
		end
		for _, select in {5, true, {"mail", 5}, "", ",", {}} :: {any} do
			assert(not pcall(c.getProfile, {select = select}), "a select that names no field was accepted")
		end
		assert(#requests == profiled, "a field outside the profile reached Graph")

		-- Lists default to text bodies and summary fields, and always carry a value array.
		local nextLink = "https://graph.microsoft.com/v1.0/me/mailFolders('inbox')/messages?%24select=id&%24top=2&%24skip=2"
		responses = {
			{body = '{"value":[{"id":"m1","subject":"Hi"}],"@odata.nextLink":"' .. nextLink .. '"}'},
			{body = '{"value":[]}'}, {body = '{}'},
		}
		local page = c.messages.list({folderId = "inbox", filter = "isRead eq false", top = 2})
		assert(page.value[1].id == "m1" and page["@odata.nextLink"] == nextLink)
		assert(last().url == API .. "/mailFolders/inbox/messages?" .. LIST .. "&$filter=isRead%20eq%20false&$top=2", last().url)
		assert(last().headers.Prefer[1] == 'outlook.body-content-type="text"')
		-- Graph names the folder by OData key in nextLink; the route takes its path form.
		assert(#c.messages.list({nextLink = nextLink}).value == 0)
		assert(last().url == API .. "/mailFolders/inbox/messages?%24select=id&%24top=2&%24skip=2", last().url)
		local empty = c.messages.list({search = 'from:ana "Q3 plan" dir\\', bodyFormat = "html"})
		assert(json.encode(empty.value) == "[]" and last().headers.Prefer[1] == 'outlook.body-content-type="html"')
		assert(last().url == API .. "/messages?" .. LIST .. "&$search=%22from%3Aana%20%5C%22Q3%20plan%5C%22%20dir%5C%5C%22", last().url)

		-- Bodies are capped on a UTF-8 boundary.
		local body = "h" .. "é" .. string.rep("x", 10)
		responses = {{body = json.encode({id = "AAMk-_=", body = {contentType = "text", content = body}})}, {body = json.encode({value = {{id = "m2", body = {contentType = "text", content = "short"}}}})}}
		local message = c.messages.get({id = "AAMk-_=", maxBodyBytes = 2})
		assert(message.body.content == "h" and message.bodyTruncated == true, message.body.content)
		assert(last().url == API .. "/messages/AAMk-_%3D" and last().headers.Prefer[1] == 'outlook.body-content-type="text"', last().url)
		responses = {{body = json.encode({id = "m3", body = {content = "ab" .. utf8.char(0x1F600) .. "c"}})}}
		assert(c.messages.get({id = "m3", maxBodyBytes = 4}).body.content == "ab", "a 4-byte character was split")
		responses = {{body = json.encode({id = "m4", body = {content = "ok"}, uniqueBody = {content = string.rep("u", 10)}})}}
		local unique = c.messages.get({id = "m4", select = "body,uniqueBody", maxBodyBytes = 4})
		assert(unique.uniqueBody.content == "uuuu" and unique.body.content == "ok" and unique.bodyTruncated == true, "uniqueBody was not capped")
		responses = {{body = json.encode({value = {{id = "m2", body = {contentType = "text", content = "short"}}}})}}
		page = c.messages.list({select = {"id", "body"}, maxBodyBytes = 0})
		assert(page.value[1].body.content == "short" and page.value[1].bodyTruncated == false)
		assert(last().url == API .. "/messages?$select=id,body", last().url)

		-- A conversation comes whole and oldest first, whatever order and pages Graph answers with.
		-- Messages received at the same time keep Graph's order.
		local more = API .. "/messages?%24filter=conversationId%20eq%20%27C1%27&%24top=20&%24skip=20"
		responses = {
			{body = json.encode({value = {{id = "c4", receivedDateTime = "2026-10-03T08:00:00Z", body = {content = string.rep("x", 10)}}, {id = "c1", receivedDateTime = "2026-10-01T08:00:00Z"}}, ["@odata.nextLink"] = more})},
			{body = json.encode({value = {{id = "c1", receivedDateTime = "2026-10-01T08:00:00Z"}, {id = "c2", receivedDateTime = "2026-10-02T08:00:00Z"}, {id = "c3", receivedDateTime = "2026-10-02T08:00:00Z"}}})},
		}
		local conversation = c.messages.getConversation({conversationId = "C1'=", maxBodyBytes = 4})
		local order = {}
		for i, message in conversation.value do order[i] = message.id end
		assert(table.concat(order, ",") == "c1,c2,c3,c4" and conversation["@odata.nextLink"] == nil, table.concat(order, ","))
		assert(conversation.value[4].body.content == "xxxx" and conversation.value[4].bodyTruncated == true, "a conversation's bodies were not capped")
		assert(requests[#requests - 1].url == API .. "/messages?" .. LIST .. "%2Cbody&$filter=conversationId%20eq%20%27C1%27%27%3D%27&$top=20", requests[#requests - 1].url)
		assert(last().url == more and last().headers.Prefer[1] == 'outlook.body-content-type="text"', last().url)
		-- The order needs receivedDateTime, whatever select asks for; a select that names it, in any
		-- case or spacing, goes out as written.
		responses = {{body = '{"value":[]}'}, {body = '{"value":[]}'}}
		assert(json.encode(c.messages.getConversation({conversationId = "C1", select = "subject", bodyFormat = "html"}).value) == "[]")
		assert(last().url == API .. "/messages?$select=subject,receivedDateTime&$filter=conversationId%20eq%20%27C1%27&$top=20", last().url)
		c.messages.getConversation({conversationId = "C1", select = "id, ReceivedDateTime"})
		assert(last().url == API .. "/messages?$select=id%2C%20ReceivedDateTime&$filter=conversationId%20eq%20%27C1%27&$top=20", last().url)
		-- Pages of `size` messages, every one but the last (when `ends`) pointing at a next page.
		local function pages(count: number, size: number, ends: boolean)
			responses = {}
			for page = 1, count do
				local value = {}
				for i = 1, size do value[i] = {id = "p" .. tostring(page) .. "-" .. tostring(i), receivedDateTime = "2026-10-01T08:00:00Z"} end
				table.insert(responses, {body = json.encode({value = value, ["@odata.nextLink"] = if ends and page == count then nil else more})})
			end
		end
		-- The limit counts messages: short pages are followed, and a link after a full last page too.
		pages(7, 2, true)
		assert(#c.messages.getConversation({conversationId = "C1"}).value == 14 and #responses == 0)
		pages(5, 20, false)
		table.insert(responses, {body = '{"value":[]}'})
		assert(#c.messages.getConversation({conversationId = "C1"}).value == 100 and #responses == 0)
		-- Past 100 messages the whole conversation was not read, so no order can be promised.
		pages(6, 20, false)
		fails({"at most 100 messages"}, c.messages.getConversation, {conversationId = "C1"})
		assert(#responses == 0)
		pages(10, 1, false)
		fails({"at most 100 messages"}, c.messages.getConversation, {conversationId = "C1"})
		assert(#responses == 0)

		responses = {{body = '{"value":[{"id":"A1","name":"invoice.pdf","size":12,"contentBytes":"JVBERg=="}]}'}, {body = "%PDF-1.7 bytes"}}
		local attachments = c.attachments.list({messageId = "m1", select = "id,name,contentBytes"})
		assert(attachments.value[1].name == "invoice.pdf" and attachments.value[1].contentBytes == nil, "attachment bytes came back inline")
		responses = {{body = '{"value":[]}'}, {body = "%PDF-1.7 bytes"}}
		assert(json.encode(c.attachments.list({messageId = "m1"}).value) == "[]")
		assert(last().url == API .. "/messages/m1/attachments?$select=id%2Cname%2CcontentType%2Csize%2CisInline%2ClastModifiedDateTime", last().url)
		local saved = c.attachments.get({messageId = "m1", attachmentId = "A1=", path = "mail/invoice.pdf"})
		assert(last().url == API .. "/messages/m1/attachments/A1%3D/$value", last().url)
		-- Graph calls and the attachment download identify Houston in Microsoft's ISV format.
		assert(requests[#requests - 1].headers["User-Agent"][1] == "ISV|AIBakery|Houston/1.0" and last().headers["User-Agent"][1] == "ISV|AIBakery|Houston/1.0")
		assert(saved.path == "mail/invoice.pdf" and saved.size == 14 and saved.url == "https://houston.test/mail/invoice.pdf")
		local fd = fs.open("mail/invoice.pdf", "r")
		assert(await(fd:readAll()) == "%PDF-1.7 bytes")
		await(fd:close())

		-- Every folder, nested names joined with '/', sorted by ID; pages and children follow Graph's links.
		responses = {
			{body = '{"value":[{"id":"F2","displayName":"Inbox","childFolderCount":1},{"id":"F9","displayName":"Archive","childFolderCount":0}],"@odata.nextLink":"https://graph.microsoft.com/v1.0/me/mailFolders?%24top=100&%24skip=2"}'},
			{body = '{"value":[{"id":"F5","displayName":"Sent Items"}]}'},
			{body = '{"value":[{"id":"F3","displayName":"Projects","childFolderCount":0}],"@odata.nextLink":"https://graph.microsoft.com/v1.0/me/mailFolders('.."'F2'"..')/childFolders?%24top=100&%24skip=1"}'},
			{body = '{"value":[{"id":"F4","displayName":"Clients"}]}'},
		}
		local folders = c.listMailFolders()
		assert(json.encode(folders) == '[{"id":"F2","name":"Inbox"},{"id":"F3","name":"Inbox/Projects"},{"id":"F4","name":"Inbox/Clients"},{"id":"F5","name":"Sent Items"},{"id":"F9","name":"Archive"}]', json.encode(folders))
		local tail = #requests
		assert(requests[tail - 3].url == API .. "/mailFolders?$top=100&$select=id,displayName,childFolderCount", requests[tail - 3].url)
		assert(requests[tail - 2].url == API .. "/mailFolders?%24top=100&%24skip=2", requests[tail - 2].url)
		assert(requests[tail - 1].url == API .. "/mailFolders/F2/childFolders?$top=100&$select=id,displayName,childFolderCount", requests[tail - 1].url)
		-- Graph names the parent by OData key in the child page link; the route takes its path form.
		assert(requests[tail].url == API .. "/mailFolders/F2/childFolders?%24top=100&%24skip=1", requests[tail].url)
		responses = {{body = '{"value":[]}'}}
		assert(json.encode(c.listMailFolders()) == "[]")
		-- $skip paging can repeat a folder when the mailbox changes between pages.
		responses = {{body = '{"value":[{"id":"F1","displayName":"a"}],"@odata.nextLink":"https://graph.microsoft.com/v1.0/me/mailFolders?%24skip=1"}'}, {body = '{"value":[{"id":"F1","displayName":"a"},{"id":"F2","displayName":"b"}]}'}}
		assert(json.encode(c.listMailFolders()) == '[{"id":"F1","name":"a"},{"id":"F2","name":"b"}]')
		for _, invalid in {'{"value":[{"id":"","displayName":"x"}]}', '{"value":[{"id":"F1"}]}'} do
			responses = {{body = invalid}}
			fails({"invalid folder metadata"}, c.listMailFolders)
		end

		-- Invalid input never reaches Graph.
		local sent = #requests
		for _, call in {
			function() return c.listMailFolders({}) end,
			function() return c.messages.list({bodyFormat = "rtf"}) end,
			function() return c.messages.list({maxBodyBytes = -1}) end,
			function() return c.messages.list({folderId = "a/b"}) end,
			function() return c.messages.list({folder = "inbox"}) end,
			function() return c.messages.list({nextLink = nextLink, top = 5}) end,
			function() return c.messages.list({nextLink = "https://graph.microsoft.com.evil.example/v1.0/me/messages"}) end,
			function() return c.messages.list({top = {}}) end,
			function() return c.messages.list({nextLink = API .. "/messages?%24skip=10&%24expand=attachments"}) end,
			-- A nextLink must page the same list: another route could return signed links or bytes.
			function() return c.messages.list({nextLink = API .. "/mailFolders?%24skip=10"}) end,
			function() return c.messages.list({nextLink = API .. "/messages/m1/attachments?%24skip=1"}) end,
			function() return c.messages.list({nextLink = API .. "/messages?$skip=10#x"}) end,
			function() return c.messages.get({}) end,
			function() return c.messages.get({id = ".."}) end,
			function() return c.messages.getConversation({}) end,
			function() return c.messages.getConversation({conversationId = "C1", top = 5}) end,
			function() return c.folders.get({id = "inbox", top = 1}) end,
			function() return c.attachments.get({messageId = "m1", attachmentId = "A1"}) end,
			function() return c.attachments.list({messageId = "m%2F1"}) end,
		} do assert(not pcall(call)) end
		assert(#requests == sent, "invalid input reached Graph")

		-- Graph errors keep the status, code and message; throttling is retryable.
		responses = {{status = 404, body = '{"error":{"code":"ErrorItemNotFound","message":"The specified object was not found in the store.","innerError":{"request-id":"r1"}}}'}}
		fails({"Microsoft Graph HTTP 404 (ErrorItemNotFound): The specified object was not found in the store.", '"retryable":false'}, c.messages.get, {id = "gone"})
		responses = {{status = 429, headers = {["retry-after"] = {"3"}}, body = '{"error":{"code":"ApplicationThrottled","message":"Too many requests"}}'}}
		fails({"HTTP 429 (ApplicationThrottled)", "Retry-After: 3", '"retryable":true'}, c.messages.list)
		responses = {{status = 404, body = '{"error":{"code":"ErrorItemNotFound","message":"gone"}}'}}
		fails({"HTTP 404", '"retryable":false'}, c.attachments.get, {messageId = "m1", attachmentId = "A1", path = "x.pdf"})
		responses = {{status = 504}}
		fails({"Microsoft Graph HTTP 504", '"retryable":true'}, c.getProfile)
		assert(#responses == 0)
	end,
}
