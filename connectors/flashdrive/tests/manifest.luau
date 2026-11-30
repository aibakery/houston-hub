return {
	contract = function(m)
		for _, access in {"read", "write"} do
			local connection, err = m.resolve(nil, {drive_id = "drive-1"}, {api_key = "fixture-key"}, "api_key", {files = access})
			assert(connection and not err, tostring(err))
			m.routes(connection, "Bearer fixture-key", true, {
				"GET https://api.flashdrive.space/v1/drives/drive-1/files",
				"GET https://api.flashdrive.space/v1/drives/drive-1/documents/doc-1/source",
				"POST https://api.flashdrive.space/v1/drives/drive-1/documents/doc-1/source/link",
			})
			m.routes(connection, "Bearer fixture-key", access == "write", {
				"DELETE https://api.flashdrive.space/v1/drives/drive-1/documents/doc-1",
				"POST https://api.flashdrive.space/v1/drives/drive-1/uploads",
				"PUT https://api.flashdrive.space/v1/drives/drive-1/uploads/upload-1/content",
			})
			m.routes(connection, "", false, {
				"GET https://api.flashdrive.space.evil.test/v1/drives/drive-1/files",
				"GET https://mcp.flashdrive.space/mcp",
				"POST https://api.flashdrive.space/v1/drives/drive-1/sandbox-tokens",
			})
			m.routes(connection, "", access == "write", {"PUT https://storage.flashdrive.space/signed-upload?signature=private"})
			m.routes(connection, "", false, {"PUT https://untrusted.example.test/upload", "GET https://storage.flashdrive.space/signed-upload?signature=private"})
			m.rejectOverrides(connection, {"GET https://api.flashdrive.space/v1/drives/drive-1/files"})
		end
	end,
}
