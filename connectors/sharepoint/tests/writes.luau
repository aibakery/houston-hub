return {
	scenario = {publisher = {client_id = "fixture-client", client_secret = "fixture-private-secret"}, config = {access_mode = "read", root = "/", drive_id = "fixture-library"}, auth_method = "oauth", auth_config = {}},
	access = {data = "write"},
	configure = function()
		requests, responses = {}, {}
		fs = fixture.files()
		http = {request = function(req)
			assert(req.headers == nil or req.headers.Authorization == nil, "the proxy injects Authorization")
			if string.find(req.url, "?$select=list", 1, true) then
				return fixture.operation({statusCode = 200, headers = {}, body = fixture.reader('{"list":{"template":"genericList"}}')})
			end
			table.insert(requests, req)
			if req.body ~= nil and type(req.body) ~= "string" then req.body = await(req.body:readAll()) end
			assert(#responses > 0, "unexpected request: " .. req.url)
			local response = table.remove(responses, 1)
			return fixture.operation({statusCode = response.status or 200, headers = response.headers or {}, body = fixture.reader(response.body or "")})
		end}
	end,
	run = function(c)
		local GRAPH = "https://graph.microsoft.com/v1.0"
		local SITE_ID = "contoso.sharepoint.com,2c3f5e86,712a596e"
		local SITE = GRAPH .. "/sites/contoso.sharepoint.com%2C2c3f5e86%2C712a596e"
		local function last() return requests[#requests] end

		-- List items take column values keyed by internal name.
		responses = {{status = 201, body = '{"id":"5","fields":{"Title":"Launch plan"}}'}, {body = '{"Status":"Done"}'}, {status = 204}}
		assert(c.lists.createItem({siteId = SITE_ID, listId = "L1", fields = {Title = "Launch plan", Status = "Planned"}}).id == "5")
		local body = json.decode(last().body)
		assert(last().method == "POST" and last().url == SITE .. "/lists/L1/items" and body.fields.Title == "Launch plan" and body.fields.Status == "Planned", last().body)
		assert(c.lists.updateItem({siteId = SITE_ID, listId = "L1", itemId = "5", fields = {Status = "Done"}}).Status == "Done")
		assert(last().method == "PATCH" and last().url == SITE .. "/lists/L1/items/5/fields" and last().body == '{"Status":"Done"}', last().body)
		assert(c.lists.deleteItem({siteId = SITE_ID, listId = "L1", itemId = "5"}).success)
		assert(last().method == "DELETE" and last().url == SITE .. "/lists/L1/items/5")

		-- Invalid writes never reach Graph.
		local sent = #requests
		for _, call in {
			function() return c.lists.createItem({siteId = SITE_ID, listId = "L1"}) end,
			function() return c.lists.createItem({siteId = SITE_ID, listId = "L1", fields = {}}) end,
			function() return c.lists.createItem({siteId = SITE_ID, listId = "L1", fields = {"Title"}}) end,
			function() return c.lists.updateItem({siteId = SITE_ID, listId = "L1", fields = {Status = "Done"}}) end,
			function() return c.lists.updateItem({siteId = SITE_ID, listId = "L1", itemId = "5", fields = {Status = "Done"}, extra = 1}) end,
			function() return c.lists.deleteItem({siteId = SITE_ID, listId = "L1", itemId = "5/../6"}) end,
		} do assert(not pcall(call)) end
		assert(#requests == sent, "invalid writes reached Graph")

		-- A failed write reports Graph's error without retrying.
		responses = {{status = 409, body = '{"error":{"code":"nameAlreadyExists","message":"Name already exists"}}'}}
		local ok, err = pcall(c.lists.createItem, {siteId = SITE_ID, listId = "L1", fields = {Title = "Reports"}})
		assert(not ok and string.find(tostring(err), "Microsoft Graph HTTP 409 (nameAlreadyExists)", 1, true) and string.find(tostring(err), '"retryable":false', 1, true), tostring(err))
		responses = {{status = 503, body = '{"error":{"code":"serviceNotAvailable","message":"Try later"}}'}}
		ok, err = pcall(c.lists.updateItem, {siteId = SITE_ID, listId = "L1", itemId = "5", fields = {Status = "Done"}})
		assert(not ok and string.find(tostring(err), '"retryable":false', 1, true), "a write that failed with a server error may have been applied")
		assert(#responses == 0)
	end,
}
