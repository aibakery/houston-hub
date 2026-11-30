return {
	scenario = {config = {drive_id = "drive-1", access_mode = "custom", path_access = '{"/Allowed":"read-only"}'}, auth_method = "api_key", auth_config = {api_key = "fixture-key"}},
	configure = function()
		reads, folderReads = 0, 0
		fs = fixture.files()
		http = {request = function(req)
			local result
			if string.match(req.url, "/documents/doc%-1$") then
				reads += 1
				-- Moving an ancestor need not bump the file's own revision or folder ID.
				result = {id = "doc-1", filename = "report.md", folder_id = "folder-1", latest_revision = "7"}
			elseif string.match(req.url, "/folders/folder%-1$") then
				folderReads += 1
				result = {id = "folder-1", path = if folderReads == 1 then "Allowed" else "Private", version = tostring(folderReads)}
			elseif string.find(req.url, "/text", 1, true) then
				result = {document_id = "doc-1", revision = "7", text = "private content", mode = "lines"}
			elseif string.match(req.url, "/source/link$") then
				result = {url = "https://storage.flashdrive.space/signed?private", etag = '"7"'}
			elseif string.match(req.url, "/source$") then
				return fixture.operation({statusCode = 200, headers = {}, body = fixture.reader("private content")})
			else
				error("unexpected request: " .. req.url)
			end
			return fixture.operation({statusCode = 200, headers = {}, body = fixture.reader(json.encode(result))})
		end}
	end,
	run = function(c)
		local previous = fs.open("report.md", "w")
		previous:write("existing local file")
		await(previous:close())
		assert(not pcall(c.download, {document_id = "doc-1", session_path = "report.md"}), "download published bytes after its folder moved outside access")
		assert(reads == 2 and folderReads == 2, "download must recheck current location before publishing")
		local saved = fs.open("report.md", "r")
		assert(await(saved:readAll()) == "existing local file", "denied download replaced existing session content")
		await(saved:close())
	end,
}
