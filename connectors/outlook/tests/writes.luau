return {
	scenario = {publisher = {client_id = "fixture-client", client_secret = "fixture-private-secret"}, config = {}, auth_method = "oauth", auth_config = {}},
	access = {messages = "organize", drafts = "manage", sending = "send"},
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
		local function last() return requests[#requests] end

		local file = fs.open("report.csv", "w")
		file:write("a,b\n1,2\n")
		await(file:close())

		responses = {{status = 202}}
		assert(c.messages.send({message = {subject = "Report", body = {contentType = "Text", content = "Attached."},
			toRecipients = {{emailAddress = {address = "ana@example.com", name = "Ana"}}}, attachments = {"report.csv"}}, saveToSentItems = false}).success)
		assert(last().method == "POST" and last().url == API .. "/sendMail", last().url)
		local body = json.decode(last().body)
		assert(body.saveToSentItems == false and body.message.subject == "Report" and body.message.attachments[1].contentBytes == "YSxiCjEsMgo=")

		responses = {{status = 202}, {status = 202}, {status = 202}}
		c.messages.reply({id = "M1", comment = "On it.", message = {attachments = {"report.csv"}}})
		body = json.decode(last().body)
		assert(last().url == API .. "/messages/M1/reply" and body.comment == "On it." and body.message.attachments[1].contentBytes == "YSxiCjEsMgo=")
		c.messages.replyAll({id = "M1", comment = "Thanks all"})
		assert(last().url == API .. "/messages/M1/replyAll")
		c.messages.forward({id = "M1", toRecipients = {{emailAddress = {address = "bo@example.com"}}}, comment = "FYI"})
		body = json.decode(last().body)
		assert(last().url == API .. "/messages/M1/forward" and body.toRecipients[1].emailAddress.address == "bo@example.com" and body.id == nil)

		-- Marks reach any message at Organize, without a draft check.
		responses = {{body = '{"id":"M1","isRead":true}'}, {status = 201, body = '{"id":"M1-moved"}'}}
		assert(c.messages.update({id = "M1", isRead = true, flag = {flagStatus = "flagged"}}).isRead)
		assert(last().method == "PATCH" and last().url == API .. "/messages/M1" and json.decode(last().body).flag.flagStatus == "flagged")
		assert(c.messages.move({id = "M2", destinationId = "archive"}).id == "M1-moved")
		assert(last().url == API .. "/messages/M2/move" and json.decode(last().body).destinationId == "archive")

		-- Content changes and deletes reach only drafts, whatever the Messages level. A draft is
		-- checked once per run.
		responses = {{body = '{"isDraft":true}'}, {body = '{"id":"D1","subject":"Q3 v2"}'}, {status = 204}}
		assert(c.messages.update({id = "D1", subject = "Q3 v2", isRead = true}).subject == "Q3 v2")
		assert(requests[#requests - 1].url == API .. "/messages/D1?$select=isDraft" and last().method == "PATCH", last().url)
		assert(c.messages.delete({id = "D1"}).success and last().method == "DELETE" and last().url == API .. "/messages/D1")
		for _, call in {
			function() return c.messages.update({id = "M1", subject = "Rewritten"}) end,
			function() return c.messages.delete({id = "M1"}) end,
		} do
			responses = {{body = '{"isDraft":false}'}}
			local sent = #requests
			local ok, refusal = pcall(call)
			assert(not ok and string.find(tostring(refusal), "applies only to drafts", 1, true), tostring(refusal))
			assert(#requests == sent + 1 and last().method == "GET", "a message that is not a draft was changed")
		end

		-- A move stays in the mailbox's folder tree, outside Deleted Items, Junk Email and the Outbox.
		-- Their names, and Recoverable Items', are refused before any request.
		local sent = #requests
		for _, name in {"deleteditems", "JunkEmail", "recoverableitemsdeletions", "Outbox"} do
			local moved, err = pcall(c.messages.move, {id = "M2", destinationId = name})
			assert(not moved and string.find(tostring(err), "nothing deletes mail", 1, true), tostring(err))
		end
		assert(#requests == sent, "a refused folder name reached Graph")
		-- A raw folder ID is followed up to the tree's root. This mailbox has no Outbox.
		local FIELDS = "?$select=id,parentFolderId"
		responses = {
			{body = '{"id":"TOP"}'}, {body = '{"id":"DEL","parentFolderId":"TOP"}'}, {body = '{"id":"JUNK","parentFolderId":"TOP"}'}, {status = 404},
			{body = '{"id":"F7","parentFolderId":"INBOX"}'}, {body = '{"id":"INBOX","parentFolderId":"TOP"}'},
			{status = 201, body = '{"id":"M2-moved"}'},
		}
		assert(c.messages.move({id = "M2", destinationId = "F7"}).id == "M2-moved")
		for i, name in {"msgfolderroot", "deleteditems", "junkemail", "outbox", "F7", "INBOX"} do
			assert(requests[sent + i].method == "GET" and requests[sent + i].url == API .. "/mailFolders/" .. name .. FIELDS, requests[sent + i].url)
		end
		assert(last().method == "POST" and json.decode(last().body).destinationId == "F7")
		-- A cleared folder is not looked up again in the same run, as a destination or as a parent.
		responses = {{status = 201, body = '{"id":"M3-moved"}'}, {body = '{"id":"F9","parentFolderId":"INBOX"}'}, {status = 201, body = '{"id":"M4-moved"}'}}
		assert(c.messages.move({id = "M3", destinationId = "F7"}).id == "M3-moved")
		assert(c.messages.move({id = "M4", destinationId = "F9"}).id == "M4-moved" and requests[#requests - 1].url == API .. "/mailFolders/F9" .. FIELDS)
		for _, case in {
			{to = "DEL", lookups = {{body = '{"id":"DEL","parentFolderId":"TOP"}'}}},
			{to = "F8", lookups = {{body = '{"id":"F8","parentFolderId":"JUNK"}'}}},
			{to = "G2", lookups = {{body = '{"id":"G2","parentFolderId":"G1"}'}, {body = '{"id":"G1","parentFolderId":"DEL"}'}}},
			-- Recoverable Items and its folders hang outside the tree.
			{to = "REC", lookups = {{body = '{"id":"REC","parentFolderId":"MAILBOX"}'}, {status = 404}}},
			{to = "PURGES", lookups = {{body = '{"id":"PURGES","parentFolderId":"PURGES"}'}}},
			{to = "GONE", lookups = {{status = 404}}, message = "found no folder GONE"},
		} do
			responses = table.clone(case.lookups)
			sent = #requests
			local moved, err = pcall(c.messages.move, {id = "M2", destinationId = case.to})
			assert(not moved and string.find(tostring(err), case.message or "nothing deletes mail", 1, true), tostring(err))
			assert(#requests == sent + #case.lookups and last().method == "GET" and #responses == 0, "mail moved to " .. case.to)
		end

		responses = {{status = 201, body = '{"id":"F1","displayName":"Clients"}'}, {status = 201, body = '{"id":"F2"}'}}
		c.folders.create({displayName = "Clients"})
		assert(last().url == API .. "/mailFolders" and json.decode(last().body).displayName == "Clients")
		c.folders.create({displayName = "Acme", parentId = "F1"})
		assert(last().url == API .. "/mailFolders/F1/childFolders" and json.decode(last().body).parentId == nil)

		local before = #requests
		for _, call in {
			function() return c.messages.send({}) end,
			function() return c.messages.send({message = {}}) end,
			function() return c.messages.send({message = {subject = "x"}, cc = "ana@example.com"}) end,
			function() return c.folders.create({}) end,
			function() return c.messages.move({id = "a/b", destinationId = "archive"}) end,
			function() return c.messages.move({id = "a/b", destinationId = "F5"}) end,
			function() return c.messages.move({id = "M2", destinationId = "F5", copy = true}) end,
			-- Extended MAPI properties could turn a message into one that looks sent or received.
			function() return c.messages.send({message = {subject = "x", singleValueExtendedProperties = {{id = "Integer 0x0E07", value = "1"}}}}) end,
			function() return c.messages.update({id = "M1", multiValueExtendedProperties = {}}) end,
		} do assert(not pcall(call)) end
		assert(#requests == before, "invalid writes reached Graph")

		-- A failed send is reported without retrying; it may still have been accepted.
		responses = {{status = 503, headers = {["retry-after"] = {"10"}}, body = '{"error":{"code":"ServiceUnavailable","message":"Try later"}}'}}
		local ok, err = pcall(c.messages.send, {message = {subject = "x"}})
		assert(not ok and string.find(tostring(err), "HTTP 503 (ServiceUnavailable): Try later; Retry-After: 10", 1, true) and string.find(tostring(err), '"retryable":false', 1, true), tostring(err))
		assert(#requests == before + 1 and #responses == 0)
	end,
}
