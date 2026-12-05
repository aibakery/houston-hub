return {
	-- A narrowed token cannot write, but Custom must still restrict readable paths.
	scenario = {publisher = {client_id = "fixture-app-key", client_secret = "fixture-private-secret"}, auth_method = "oauth", granted_scopes = {"files.metadata.read", "files.content.read"}},
	config = {access_mode = "custom", path_access = '{"/Reports":"read-only","/Incoming":"read-write"}'},
	configure = function()
		http = {request = function(req)
			assert(req.url == "https://api.dropboxapi.com/2/files/get_metadata")
			local path = string.lower(json.decode(req.body).path)
			return fixture.operation({statusCode = 200, headers = {}, body = fixture.reader(json.encode({[".tag"] = "folder", path_lower = path, name = "folder", id = "id:" .. path}))})
		end}
	end,
	run = function(c)
		for _, name in {"upload", "createFolder", "move", "copy", "delete", "restore", "getCurrentAccount", "listSharedLinks", "listFileRequests"} do assert(c[name] == nil, "Read folder limits expose " .. name) end
		assert(type(c.listFolder) == "function" and type(c.download) == "function", "Read folder limits lack reads")
		assert(c.getMetadata({path = "/Incoming"}).path_lower == "/incoming", "Read folder limits denied a configured folder")
		assert(fixture.example("getMetadata").path_lower == "/incoming/report.pdf", "example must use a configured folder")
		local stat = fixture.example("statFile")
		assert(stat.id == "id:/incoming/report.pdf" and stat.isFolder, "positional example must use a configured folder")
		assert(not pcall(c.getMetadata, {path = "/Outside"}), "Read folder limits reached an unlisted folder")
	end,
}
