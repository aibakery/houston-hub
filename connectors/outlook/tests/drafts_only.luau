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

		-- The list is the Drafts folder's, also on the next page, however Graph's link names the folder.
		responses = {{body = '{"value":[{"id":"D1","isDraft":true}],"@odata.nextLink":"https://graph.microsoft.com/v1.0/me/mailFolders(\'AAMkDraftsId\')/messages?%24top=1&%24skip=1"}'}, {body = '{"value":[]}'}, {body = '{"value":[]}'}}
		local page = c.messages.list({top = 1, select = "id,isDraft"})
		assert(page.value[1].id == "D1" and last().url == DRAFTS .. "?$select=id%2CisDraft&$top=1", last().url)
		assert(#c.messages.list({nextLink = page["@odata.nextLink"]}).value == 0 and last().url == DRAFTS .. "?%24top=1&%24skip=1", last().url)
		c.messages.list({nextLink = API .. "/messages?%24skip=5"})
		assert(last().url == DRAFTS .. "?%24skip=5", "a page link for another list left the Drafts folder: " .. last().url)

		-- A draft is read after the check that it is one.
		responses = {{body = '{"isDraft":true}'}, {body = '{"id":"D1","subject":"Q3","isDraft":true}'}, {body = '{"isDraft":true}'}, {body = '{"value":[{"id":"A1","name":"notes.txt"}]}'}, {body = '{"isDraft":true}'}, {body = "hello"}}
		assert(c.messages.get({id = "D1"}).subject == "Q3")
		assert(requests[#requests - 1].url == API .. "/messages/D1?$select=isDraft" and last().url == API .. "/messages/D1", last().url)
		assert(c.attachments.list({messageId = "D1"}).value[1].id == "A1")
		assert(c.attachments.get({messageId = "D1", attachmentId = "A1", path = "notes.txt"}).size == 5 and last().url == API .. "/messages/D1/attachments/A1/$value")

		-- Other mail stops at that check: nothing of it is read or changed.
		for _, call in {
			function() return c.messages.get({id = "M1"}) end,
			function() return c.attachments.list({messageId = "M1"}) end,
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
			-- A page link names its own message, which the draft check would not cover.
			function() return c.attachments.list({nextLink = API .. "/messages/M1/attachments?%24skip=1"}) end,
		} do assert(not pcall(call)) end
		assert(#requests == before and #responses == 0, "a read outside drafts reached Graph")
	end,
}
