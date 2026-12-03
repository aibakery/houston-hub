-- Drafts at Manage without Messages access: every read and change reaches drafts only.
return {
	scenario = {publisher = {client_id = "fixture-client", client_secret = "fixture-private-secret"}, config = {}, auth_method = "oauth", auth_config = {}},
	access = {messages = "none", drafts = "manage", sending = "none"},
	configure = function()
		requests, responses = {}, {}
		fs = fixture.files()
		http = {request = function(req)
			table.insert(requests, req)
			assert(#responses > 0, "unexpected request: " .. req.url)
			local response = table.remove(responses, 1)
			return fixture.operation({statusCode = response.status or 200, headers = {}, body = fixture.reader(response.body or "")})
		end}
	end,
	run = function(c)
		local API = "https://graph.microsoft.com/v1.0/me"
		local DRAFTS = API .. "/mailFolders/drafts/messages"
		local function last() return requests[#requests] end

		-- The list is the Drafts folder's, also on the next page, however Graph's link names the
		-- folder. Other mail kept in that folder is left out.
		responses = {
			{body = '{"value":[{"id":"D1","isDraft":true},{"id":"M9","isDraft":false,"subject":"Filed here by hand"}],"@odata.nextLink":"https://graph.microsoft.com/v1.0/me/mailFolders(\'AAMkDraftsId\')/messages?%24top=2&%24skip=2"}'},
			{body = '{"value":[]}'}, {body = '{"value":[{"id":"M8","subject":"No draft mark"}]}'},
		}
		local page = c.messages.list({top = 2, select = "id,subject"})
		assert(#page.value == 1 and page.value[1].id == "D1", "mail that is not a draft was listed")
		assert(last().url == DRAFTS .. "?$select=id%2Csubject,isDraft&$top=2", last().url)
		assert(#c.messages.list({nextLink = page["@odata.nextLink"]}).value == 0 and last().url == DRAFTS .. "?%24top=2&%24skip=2", last().url)
		assert(#c.messages.list({nextLink = API .. "/messages?%24skip=5"}).value == 0, "a message without the draft mark was listed")
		assert(last().url == DRAFTS .. "?%24skip=5", "a page link for another list left the Drafts folder: " .. last().url)

		-- A listed draft is read without another check; any other message is checked first, once.
		responses = {
			{body = '{"id":"D1","subject":"Q3","isDraft":true}'},
			{body = '{"value":[{"id":"A1","name":"notes.txt"}],"@odata.nextLink":"https://graph.microsoft.com/v1.0/me/messages/D1/attachments?%24skip=1"}'},
			{body = '{"value":[]}'}, {body = "hello"},
			{body = '{"isDraft":true}'}, {body = '{"id":"D2","subject":"Plan","isDraft":true}'}, {body = '{"id":"D2","subject":"Plan v2"}'},
		}
		assert(c.messages.get({id = "D1"}).subject == "Q3" and last().url == API .. "/messages/D1", last().url)
		local attachments = c.attachments.list({messageId = "D1"})
		assert(attachments.value[1].id == "A1")
		assert(#c.attachments.list({nextLink = attachments["@odata.nextLink"]}).value == 0 and last().url == API .. "/messages/D1/attachments?%24skip=1", last().url)
		assert(c.attachments.get({messageId = "D1", attachmentId = "A1", path = "notes.txt"}).size == 5 and last().url == API .. "/messages/D1/attachments/A1/$value")
		assert(c.messages.get({id = "D2"}).subject == "Plan" and requests[#requests - 1].url == API .. "/messages/D2?$select=isDraft")
		assert(c.messages.update({id = "D2", subject = "Plan v2"}).subject == "Plan v2" and last().method == "PATCH")

		-- Other mail stops at that check: nothing of it is read or changed.
		for _, call in {
			function() return c.messages.get({id = "M1"}) end,
			function() return c.attachments.list({messageId = "M1"}) end,
			-- A page link names its own message.
			function() return c.attachments.list({nextLink = API .. "/messages/M1/attachments?%24skip=1"}) end,
			function() return c.attachments.get({messageId = "M1", attachmentId = "A1", path = "leak.bin"}) end,
			function() return c.messages.update({id = "M1", isRead = true}) end,
			function() return c.messages.delete({id = "M1"}) end,
		} do
			responses = {{body = '{"isDraft":false}'}}
			local before = #requests
			local ok, err = pcall(call)
			assert(not ok and string.find(tostring(err), "applies only to drafts", 1, true), tostring(err))
			assert(#requests == before + 1 and last().url == API .. "/messages/M1?$select=isDraft", "mail that is not a draft was reached: " .. last().url)
		end

		local before = #requests
		for _, call in {
			function() return c.messages.list({folderId = "inbox"}) end,
			function() return c.attachments.list({nextLink = API .. "/messages?%24skip=1"}) end,
		} do assert(not pcall(call)) end
		assert(#requests == before and #responses == 0, "a read outside drafts reached Graph")
	end,
}
