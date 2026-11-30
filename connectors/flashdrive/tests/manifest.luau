return {
	contract = function(m)
		local scenarios = {
			{config = {drive_id = "drive-1"}, writable = false},
			{config = {drive_id = "drive-1", access_mode = "read"}, writable = false},
			{config = {drive_id = "drive-1", access_mode = "write"}, writable = true},
			{config = {drive_id = "drive-1", access_mode = "custom"}, writable = true},
			{config = {drive_id = "drive-1", access_mode = "custom", path_access = '{"/Reports":"read-write"}'}, writable = true},
			{config = {drive_id = "drive-1", access_mode = "custom", path_access = '{"/Reports":"read-only"}'}, writable = true},
		}
		for _, scenario in scenarios do
			local connection, err = m.resolve(nil, scenario.config, {api_key = "fixture-key"}, "api_key")
			assert(connection and not err, tostring(err))
			m.routes(connection, "Bearer fixture-key", true, {
				"GET https://api.flashdrive.space/v1/drives/drive-1/files",
				"GET https://api.flashdrive.space/v1/drives/drive-1/documents/doc-1/source",
				"POST https://api.flashdrive.space/v1/drives/drive-1/documents/doc-1/source/link",
			})
			m.routes(connection, "Bearer fixture-key", scenario.writable, {
				"DELETE https://api.flashdrive.space/v1/drives/drive-1/documents/doc-1",
				"POST https://api.flashdrive.space/v1/drives/drive-1/uploads",
				"PUT https://api.flashdrive.space/v1/drives/drive-1/uploads/upload-1/content",
			})
			m.routes(connection, "", false, {
				"GET https://api.flashdrive.space.evil.test/v1/drives/drive-1/files",
				"GET https://mcp.flashdrive.space/mcp",
				"POST https://api.flashdrive.space/v1/drives/drive-1/sandbox-tokens",
			})
			m.routes(connection, "", scenario.writable, {"PUT https://storage.flashdrive.space/signed-upload?signature=private"})
			m.routes(connection, "", false, {"PUT https://untrusted.example.test/upload", "GET https://storage.flashdrive.space/signed-upload?signature=private"})
			m.rejectOverrides(connection, {"GET https://api.flashdrive.space/v1/drives/drive-1/files"})
		end
		for _, config in {
			{drive_id = "drive-1", access_mode = "unknown"},
			{drive_id = "drive-1", access_mode = "custom", path_access = ""},
		} do
			local _, err = m.resolve(nil, config, {api_key = "fixture-key"}, "api_key")
			assert(err ~= nil, "Invalid access configuration was accepted")
		end
	end,
}
