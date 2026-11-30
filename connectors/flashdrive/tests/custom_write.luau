return {
	scenario = {config = {drive_id = "drive-1", access_mode = "custom", path_access = '{"/":"read-only","/Reports":"read-write"}'}, auth_method = "api_key", auth_config = {api_key = "fixture-key"}},
	configure = function()
		mutations = 0
		http = {request = function(req)
			local result, status = {}, 200
			if req.method == "DELETE" then
				assert(req.url == "https://api.flashdrive.space/v1/drives/drive-1/documents/report")
				assert(req.headers["If-Match"][1] == '"2"' and req.headers["Idempotency-Key"][1] == "delete-report")
				mutations += 1
				result, status = {operation_id = "delete-operation"}, 202
			elseif string.match(req.url, "/documents/report$") then
				result = {id = "report", filename = "report.md", folder_id = "reports", latest_revision = "2"}
			elseif string.match(req.url, "/documents/root%-file$") then
				result = {id = "root-file", filename = "root.md", folder_id = json.decode("null"), latest_revision = "1"}
			elseif string.match(req.url, "/folders/reports$") then
				result = {id = "reports", name = "Reports", path = "Reports", parent_folder_id = json.decode("null"), version = "1"}
			else
				error("unexpected request: " .. req.url)
			end
			return fixture.operation({statusCode = status, headers = {}, body = fixture.reader(json.encode(result))})
		end}
	end,
	run = function(c)
		assert(c.getFile("root-file").id == "root-file", "read-only parent remains readable")
		assert(not pcall(c.deleteFile, {document_id = "root-file", expected_revision = "1", idempotency_key = "delete-root"}))
		assert(mutations == 0, "Custom mode sent a write outside its writable subtree")
		assert(c.deleteFile({document_id = "report", expected_revision = "2", idempotency_key = "delete-report"}).operation_id == "delete-operation")
		assert(mutations == 1, "the most specific writable rule must override its read-only parent")
	end,
}
