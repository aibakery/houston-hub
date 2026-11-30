return {
	scenario = {config = {drive_id = "drive-1"}, auth_method = "api_key", auth_config = {api_key = "fixture-key"}},
	access = {files = "write"},
	configure = function()
		requests, responses = {}, {}
		fs = fixture.files()
		http = {request = function(req)
			table.insert(requests, req)
			assert(#responses > 0, "unexpected request: " .. req.url)
			local response = table.remove(responses, 1)
			return fixture.operation({statusCode = response.status or 200, headers = response.headers or {}, body = response.body})
		end}
	end,
	run = function(c)
		-- Native streaming must handle data beyond readAll's default 8 MiB limit.
		local size = 8 * 1024 * 1024 + 17
		responses = {{body = fixture.reader(string.rep("d", size)), headers = {etag = {'"7"'}}}}
		local result = c.download({document_id = "doc-1", session_path = "large.bin", revision = "7"})
		assert(result.size == size and result.session_path == "large.bin" and type(result.url) == "string")
		assert(#requests == 1 and requests[1].headers["If-Match"][1] == '"7"')
		local saved = fs.open("large.bin", "r")
		local count = 0
		while true do
			local chunk = await(saved:read(1024 * 1024))
			if chunk.done then break end
			assert(chunk.data == string.rep("d", #chunk.data), "download bytes changed")
			count += #chunk.data
		end
		await(saved:close())
		assert(count == size)

		responses = {{status = 206, body = fixture.reader("range")}}
		assert(c.download({document_id = "doc-1", session_path = "range.txt", range = "bytes=5-9"}).size == 5)
		assert(requests[#requests].headers.Range[1] == "bytes=5-9", "byte ranges must run at the provider")

		local previous = fs.open("existing.txt", "w")
		previous:write("original")
		await(previous:close())
		responses = {{body = gzip.decode(fixture.reader("not a gzip stream"))}}
		assert(not pcall(c.download, {document_id = "doc-1", session_path = "existing.txt"}), "failed stream returned success")
		local unchanged = fs.open("existing.txt", "r")
		assert(await(unchanged:readAll()) == "original", "failed transfer replaced the prior session file")
		await(unchanged:close())
	end,
}
