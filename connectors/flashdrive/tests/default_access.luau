return {
	scenario = {config = {drive_id = "drive-1", access_mode = "custom"}, auth_method = "api_key", auth_config = {api_key = "fixture-key"}},
	configure = function()
		mutations = 0
		http = {request = function(req)
			local result, status = {}, 200
			if req.method == "DELETE" then
				mutations += 1
				assert(req.url == "https://api.flashdrive.space/v1/drives/drive-1/documents/incoming")
				result, status = {operation_id = "delete-operation"}, 202
			else
				local id = string.match(req.url, "/documents/([^/]+)$")
				if id then
					result = {id = id, filename = "document.md", folder_id = id, latest_revision = "1"}
				else
					local folder = string.match(req.url, "/folders/([^/]+)$")
					local paths = {handbook = "Handbooks", incoming = "Incoming", outside = "Private", sibling = "Incoming private"}
					assert(folder and paths[folder], "unexpected request: " .. req.url)
					result = {id = folder, path = paths[folder]}
				end
			end
			return fixture.operation({statusCode = status, headers = {}, body = fixture.reader(json.encode(result))})
		end}
	end,
	run = function(c)
		assert(c.getFile("handbook").id == "handbook", "default read-only folder is not readable")
		assert(c.getFile("incoming").id == "incoming", "default writable folder is not readable")
		for _, id in {"handbook", "outside", "sibling"} do
			if id ~= "handbook" then assert(not pcall(c.getFile, id), "default permits an unlisted folder") end
			assert(not pcall(c.deleteFile, {document_id = id, expected_revision = "1", idempotency_key = "delete-" .. id}), "default permits a write outside its writable folder")
		end
		assert(mutations == 0, "default sent an unauthorized write")
		assert(c.deleteFile({document_id = "incoming", expected_revision = "1", idempotency_key = "delete-incoming"}).operation_id == "delete-operation")
		assert(mutations == 1, "default writable folder did not allow its write")
	end,
}
