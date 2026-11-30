return {
	scenario = {config = {drive_id = "drive-1", access_mode = "custom", path_access = '{"/Reports":"read-only"}'}, auth_method = "api_key", auth_config = {api_key = "fixture-key"}},
	run = function(c)
		assert(type(c.readFile) == "function" and type(c.download) == "function")
		for _, name in {"upload", "createFolder", "moveFile", "moveFolder", "deleteFile", "deleteFolder", "editFile"} do
			assert(c[name] == nil, "path rules with no writable scope expose " .. name)
		end
	end,
}
