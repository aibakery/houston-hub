return {
	scenario = {config = {drive_id = "drive-1"}, auth_method = "api_key", auth_config = {api_key = "fixture-key"}},
	access = {files = "write"},
	configure = function()
		requests, responses = {}, {}
		http = {request = function(req)
			table.insert(requests, req)
			assert(#responses > 0, "unexpected request: " .. req.url)
			local response = table.remove(responses, 1)
			return fixture.operation({statusCode = response.status or 200, headers = response.headers or {}, body = fixture.reader(response.body)})
		end}
	end,
	run = function(c)
		responses = {{status = 412, body = json.encode({error = {code = "stale_version", message = "File changed"}, request_id = "request-17"})}}
		local ok, err = pcall(c.deleteFile, {document_id = "doc-1", expected_revision = "7", idempotency_key = "delete-1"})
		assert(not ok and string.find(tostring(err), "stale_version", 1, true), tostring(err))
		assert(#requests == 1, "an ambiguous mutation must not retry automatically")
		assert(requests[1].headers["If-Match"][1] == '"7"', "deletion must protect the revision the caller read")
		assert(requests[1].headers["Idempotency-Key"][1] == "delete-1")

		responses = {{status = 503, body = "service unavailable " .. string.rep("x", 8 * 1024 * 1024) .. "UNREAD_TAIL"}}
		ok, err = pcall(c.getFile, "doc-1")
		local message = tostring(err)
		assert(not ok and string.find(message, "503", 1, true), message)
		assert(#message < 2000 and not string.find(message, "UNREAD_TAIL", 1, true), "error response was not bounded")

		for _, body in {"", "null", "42", "true", '"ok"'} do
			responses = {{body = body}}
			assert(not pcall(c.getFile, "doc-1"), "malformed metadata was reported as success")
		end
		for _, body in {"{}", "[]"} do
			responses = {{body = body}}
			assert(not pcall(c.deleteFile, {document_id = "doc-1", expected_revision = "7", idempotency_key = "delete-2"}), "deletion without an operation receipt was reported as success")
			responses = {{body = body, status = 201}}
			assert(not pcall(c.createFolder, {name = "Reports", idempotency_key = "create-1"}), "creation without a folder ID was reported as success")
		end
	end,
}
