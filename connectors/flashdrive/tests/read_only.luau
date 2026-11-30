return {
	scenario = {config = {drive_id = "drive-1", path_access = '{"/":"read-write"}'}, auth_method = "api_key", auth_config = {api_key = "fixture-key"}},
	run = function(c)
		for _, name in {"getFile", "listFiles", "listFolders", "readFile", "download", "search", "getDownloadLink", "getUpload"} do
			assert(type(c[name]) == "function", "read access hides " .. name)
		end
		for _, name in {"upload", "createFolder", "moveFile", "moveFolder", "deleteFile", "deleteFolder", "editFile"} do
			assert(c[name] == nil, "read access exposes " .. name)
		end
	end,
}
