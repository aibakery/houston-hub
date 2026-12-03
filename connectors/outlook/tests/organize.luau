-- Messages at Organize without Drafts: marks reach any message, and nothing edits a draft's content.
return {
	scenario = {publisher = {client_id = "fixture-client", client_secret = "fixture-private-secret"}, config = {}, auth_method = "oauth", auth_config = {}},
	access = {messages = "organize", drafts = "none", sending = "none"},
	configure = function()
		requests, responses = {}, {}
		http = {request = function(req)
			table.insert(requests, req)
			assert(#responses > 0, "unexpected request: " .. req.url)
			local response = table.remove(responses, 1)
			return fixture.operation({statusCode = response.status or 200, headers = {}, body = fixture.reader(response.body or "")})
		end}
	end,
	run = function(c)
		local API = "https://graph.microsoft.com/v1.0/me"
		responses = {{body = '{"id":"M1","isRead":true}'}}
		assert(c.messages.update({id = "M1", isRead = true, categories = {"Travel"}, flag = {flagStatus = "flagged"}, importance = "high"}).isRead)
		assert(#requests == 1 and requests[1].method == "PATCH" and requests[1].url == API .. "/messages/M1", requests[1].url)
		local sent = json.decode(requests[1].body)
		assert(sent.categories[1] == "Travel" and sent.importance == "high" and sent.id == nil)

		for _, fields in {
			{id = "D1", subject = "Edited"},
			{id = "D1", isRead = true, body = {contentType = "Text", content = "Edited"}},
			{id = "D1", toRecipients = {{emailAddress = {address = "bo@example.com"}}}},
			{id = "D1", singleValueExtendedProperties = {{id = "Integer 0x0E07", value = "1"}}},
		} do
			local ok, err = pcall(c.messages.update, fields)
			assert(not ok and string.find(tostring(err), "Drafts access set to Manage", 1, true), tostring(err))
		end
		assert(#requests == 1 and #responses == 0, "a content change reached Graph without Drafts access")
	end,
}
