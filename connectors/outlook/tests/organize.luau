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
			if response.lost then error(response.lost, 0) end
			return fixture.operation({statusCode = response.status or 200, headers = {}, body = fixture.reader(response.body or "")})
		end}
	end,
	run = function(c)
		local API = "https://graph.microsoft.com/v1.0/me"
		local function last() return requests[#requests] end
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

		-- A bulk change sends one request per message and reports each one. A message Graph refuses
		-- does not stop the others.
		local ids = {"B1", "B2", "B3", "B4", "B5", "B6"}
		responses = {}
		for _, id in ids do table.insert(responses, {body = '{"id":"' .. id .. '"}'}) end
		responses[3] = {status = 404, body = '{"error":{"code":"ErrorItemNotFound","message":"Gone"}}'}
		local before = #requests
		local result = c.messages.updateMany({ids = ids, isRead = true, categories = {"Travel"}})
		assert(#result.succeeded == 5 and result.succeeded[3].id == "B4" and result.succeeded[3].newId == nil and #result.notAttempted == 0)
		assert(#result.failed == 1 and result.failed[1].id == "B3" and result.failed[1].message == "Microsoft Graph HTTP 404 (ErrorItemNotFound): Gone", result.failed[1].message)
		for i, id in ids do
			local request = requests[before + i]
			local body = json.decode(request.body)
			assert(request.method == "PATCH" and request.url == API .. "/messages/" .. id, request.url)
			assert(body.isRead == true and body.categories[1] == "Travel" and body.ids == nil and request.headers.Authorization == nil)
		end

		-- Four requests go out at a time. Once Graph throttles one, the messages after those four
		-- are not attempted.
		responses = {
			{body = '{"id":"B1"}'}, {status = 429, body = '{"error":{"code":"ApplicationThrottled","message":"Slow down"}}'},
			{body = '{"id":"B3"}'}, {body = '{"id":"B4"}'},
		}
		before = #requests
		result = c.messages.updateMany({ids = ids, flag = {flagStatus = "flagged"}})
		assert(#requests == before + 4 and #responses == 0, "a bulk change went on after Graph throttled it")
		assert(#result.succeeded == 3 and result.failed[1].id == "B2" and string.find(result.failed[1].message, "HTTP 429 (ApplicationThrottled)", 1, true), result.failed[1].message)
		assert(json.encode(result.notAttempted) == '["B5","B6"]', json.encode(result.notAttempted))

		-- A moved message has a new id. A request that gets no answer may have moved its message,
		-- so it is reported and nothing more is sent.
		responses = {
			{status = 201, body = '{"id":"B1-moved"}'}, {lost = "connection reset"},
			{status = 201, body = '{"id":"B3-moved"}'}, {status = 201, body = '{"id":"B4-moved"}'},
		}
		before = #requests
		result = c.messages.moveMany({ids = ids, destinationId = "archive"})
		assert(#requests == before + 4 and #responses == 0, "a bulk move went on after a lost request")
		assert(#result.succeeded == 3 and result.succeeded[2].id == "B3" and result.succeeded[2].newId == "B3-moved")
		assert(result.failed[1].id == "B2" and string.find(result.failed[1].message, "connection reset", 1, true), result.failed[1].message)
		assert(json.encode(result.notAttempted) == '["B5","B6"]', json.encode(result.notAttempted))
		assert(requests[before + 1].method == "POST" and requests[before + 1].url == API .. "/messages/B1/move" and requests[before + 1].body == '{"destinationId":"archive"}', requests[before + 1].url)

		-- When no change is confirmed, the call fails with what stopped it, not with the first
		-- refusal, and the error keeps every message's outcome.
		local GONE = {status = 404, body = '{"error":{"code":"ErrorItemNotFound","message":"Gone"}}'}
		local THROTTLED = {status = 429, body = '{"error":{"code":"ApplicationThrottled","message":"Slow down"}}'}
		responses = {GONE, THROTTLED, THROTTLED, THROTTLED}
		local ok, err = pcall(c.messages.updateMany, {ids = ids, isRead = true})
		for _, expected in {"no change was confirmed: Microsoft Graph HTTP 429 (ApplicationThrottled): Slow down", '"upstream_status":429', '"retryable":true', '"notAttempted":["B5","B6"]', '{"id":"B1","message":"Microsoft Graph HTTP 404 (ErrorItemNotFound): Gone"}'} do
			assert(not ok and string.find(tostring(err), expected, 1, true), "missing " .. expected .. " in " .. tostring(err))
		end
		responses = {{status = 403, body = '{"error":{"code":"ErrorAccessDenied","message":"Denied"}}'}, {status = 403, body = '{"error":{"code":"ErrorAccessDenied","message":"Denied"}}'}}
		ok, err = pcall(c.messages.updateMany, {ids = {"B1", "B2"}, isRead = true})
		assert(not ok and string.find(tostring(err), "HTTP 403 (ErrorAccessDenied): Denied", 1, true) and string.find(tostring(err), '"retryable":false', 1, true), tostring(err))

		-- Messages that are gone never stop a run, so a call can be repeated after a timeout: the
		-- ones already moved are refused as not found and the others move.
		responses = {GONE, GONE, GONE, GONE, {status = 201, body = '{"id":"B5-moved"}'}, {status = 201, body = '<html>'}}
		result = c.messages.moveMany({ids = ids, destinationId = "archive"})
		assert(#result.failed == 4 and #result.notAttempted == 0 and #responses == 0, "a repeated move stopped at messages already moved")
		-- A move Graph accepted counts even when its answer cannot be read; only its new id is unknown.
		assert(#result.succeeded == 2 and result.succeeded[1].newId == "B5-moved" and result.succeeded[2].id == "B6" and result.succeeded[2].newId == nil)
		-- A change Graph accepted needs no answer read at all.
		responses = {{body = "<html>"}}
		assert(c.messages.updateMany({ids = {"B1"}, isRead = true}).succeeded[1].id == "B1")

		-- Four requests refused together as invalid point at the change itself: the rest are not sent.
		local INVALID = {status = 400, body = '{"error":{"code":"ErrorInvalidRequest","message":"Bad flag"}}'}
		responses = {{body = "{}"}, {body = "{}"}, {body = "{}"}, {body = "{}"}, INVALID, INVALID, INVALID, INVALID}
		before = #requests
		result = c.messages.updateMany({ids = {"B1", "B2", "B3", "B4", "B5", "B6", "B7", "B8", "B9", "B10"}, flag = {flagStatus = "bogus"}})
		assert(#requests == before + 8 and #result.succeeded == 4 and #result.failed == 4 and json.encode(result.notAttempted) == '["B9","B10"]', json.encode(result.notAttempted))

		-- No category is an empty array, in one message or many.
		responses = {{body = '{"id":"M1"}'}, {body = '{"id":"M1"}'}}
		c.messages.update({id = "M1", categories = {}})
		assert(last().body == '{"categories":[]}', last().body)
		c.messages.updateMany({ids = {"M1"}, categories = {}})
		assert(last().body == '{"categories":[]}', last().body)

		-- A bulk move follows the rules of a single one, and bulk changes are marks only.
		local many = {}
		for i = 1, 101 do many[i] = "N" .. tostring(i) end
		before = #requests
		for _, call in {
			function() return c.messages.moveMany({ids = ids, destinationId = "deleteditems"}) end,
			function() return c.messages.moveMany({ids = {}, destinationId = "archive"}) end,
			function() return c.messages.moveMany({ids = {"B1", "B1"}, destinationId = "archive"}) end,
			function() return c.messages.moveMany({ids = {"B1", "a/b"}, destinationId = "archive"}) end,
			function() return c.messages.moveMany({ids = ids}) end,
			function() return c.messages.updateMany({ids = ids}) end,
			function() return c.messages.updateMany({ids = ids, subject = "Rewritten"}) end,
			function() return c.messages.updateMany({ids = many, isRead = true}) end,
			function() return c.messages.updateMany({ids = "B1", isRead = true}) end,
		} do assert(not pcall(call)) end
		assert(#requests == before, "an invalid bulk change reached Graph")

		responses = {{body = '{"id":"F1","displayName":"Clients 2026"}'}}
		assert(c.folders.update({id = "F1", displayName = "Clients 2026"}).displayName == "Clients 2026")
		assert(last().method == "PATCH" and last().url == API .. "/mailFolders/F1" and last().body == '{"displayName":"Clients 2026"}', last().body)

		-- Graph deletes a folder with what it holds, so only a folder that holds nothing is deleted:
		-- no item and no folder, hidden ones included.
		responses = {{body = '{"id":"F1","totalItemCount":0}'}, {body = '{"value":[]}'}, {status = 204}}
		assert(c.folders.delete({id = "F1"}).success)
		assert(requests[#requests - 2].url == API .. "/mailFolders/F1?$select=totalItemCount", requests[#requests - 2].url)
		assert(requests[#requests - 1].url == API .. "/mailFolders/F1/childFolders?includeHiddenFolders=true&$top=1&$select=id", requests[#requests - 1].url)
		assert(last().method == "DELETE" and last().url == API .. "/mailFolders/F1", last().url)
		for _, checks in {
			{{body = '{"id":"F2","totalItemCount":3}'}, {body = '{"value":[]}'}},
			{{body = '{"id":"F2","totalItemCount":0}'}, {body = '{"value":[{"id":"HIDDEN"}]}'}},
			-- A count Graph did not give is not an empty folder.
			{{body = '{"id":"F2"}'}, {body = '{"value":[]}'}},
			{{body = '{"id":"F2","totalItemCount":0}'}, {body = '{}'}},
		} do
			responses = table.clone(checks)
			before = #requests
			local deleted, refusal = pcall(c.folders.delete, {id = "F2"})
			assert(not deleted and string.find(tostring(refusal), "only an empty folder", 1, true), tostring(refusal))
			assert(#requests == before + 2 and last().method == "GET" and #responses == 0, "a folder that was not empty was deleted")
		end

		before = #requests
		for _, call in {
			function() return c.folders.update({id = "F1"}) end,
			function() return c.folders.update({id = "F1", displayName = "Clients", parentFolderId = "F9"}) end,
			function() return c.folders.delete({}) end,
			function() return c.folders.delete({id = "F1", permanent = true}) end,
		} do assert(not pcall(call)) end
		assert(#requests == before, "an invalid folder change reached Graph")
	end,
}
