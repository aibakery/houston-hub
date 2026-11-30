return {
	scenario = {config = {drive_id = "drive-1"}, auth_method = "api_key", auth_config = {api_key = "fixture-key"}},
	configure = function()
		local tokens, count = {}, 0
		houston = table.clone(houston)
		houston.seal = function(value)
			count += 1
			local token = "protected:" .. tostring(count)
			tokens[token] = json.encode(value)
			return token
		end
		houston.unseal = function(token)
			assert(tokens[token], "Invalid continuation token")
			return json.decode(tokens[token])
		end
		requests, responses = {}, {}
		http = {request = function(req)
			table.insert(requests, req)
			for name in req.headers or {} do assert(string.lower(name) ~= "authorization", "credentials belong to the proxy") end
			assert(#responses > 0, "unexpected request: " .. req.url)
			return fixture.operation({statusCode = 200, headers = {}, body = fixture.reader(json.encode(table.remove(responses, 1)))})
		end}
	end,
	run = function(c)
		-- Empty provider pages can still have more results. Do not auto-fetch or discard the cursor.
		responses = {{data = json.decode("[]"), next_cursor = "page+/=2", complete = false}}
		local page = c.listFiles({pattern = "reports/**/*.md", limit = 17})
		assert(#page.data == 0 and type(page.next_cursor) == "string" and page.complete == false)
		assert(#requests == 1 and #responses == 0, "listing must consume one bounded page")
		assert(not pcall(c.listFiles, {pattern = "private/**", limit = 17, cursor = page.next_cursor}), "cursor must stay bound to its original query")
		responses = {{data = json.decode("[]"), complete = true}}
		local last = c.listFiles({pattern = "reports/**/*.md", limit = 17, cursor = page.next_cursor})
		assert(last.complete == true and #requests == 2)
		local query = requests[2].url
		assert(string.find(query, "/v1/drives/drive-1/files?", 1, true))
		assert(string.find(query, "limit=17", 1, true) and string.find(query, "cursor=page%2B%2F%3D2", 1, true))

		responses = {{mode = "bytes", document_id = "doc-1", revision = "7", text = "world", offset = 6, length = 5, next_offset = 11, total_bytes = 20}}
		local text = c.readFile({document_id = "doc-1", offset = 6, length = 5, revision = "7"})
		assert(text.text == "world" and text.next_offset == 11 and text.revision == "7")
		query = requests[#requests].url
		assert(string.find(query, "/documents/doc-1/text?", 1, true) and string.find(query, "offset=6", 1, true))
		assert(string.find(query, "length=5", 1, true) and string.find(query, "revision=7", 1, true))

		responses = {
			{id = "doc-1", latest_revision = "7", filename = "report.md", folder_id = json.decode("null")},
			{url = "https://storage.flashdrive.space/signed-file?signature=private", method = "GET", etag = '"7"', size_bytes = 500000000},
		}
		local link = c.getDownloadLink({document_id = "doc-1", revision = "7", ttl_seconds = 60})
		assert(link.size_bytes == 500000000 and link.etag == '"7"', "delegated download should avoid downloading a large body")
		local body = json.decode(requests[#requests].body)
		assert(body.ttl_seconds == 60 and body.disposition == "attachment")
		responses = {
			{id = "doc-1", latest_revision = "7", filename = "report.md", folder_id = json.decode("null")},
			{url = "https://storage.flashdrive.space/signed-file", etag = '"8"'},
		}
		assert(not pcall(c.getDownloadLink, {document_id = "doc-1", revision = "7"}), "link created after a revision change was accepted")

		local before = #requests
		for _, args in {{limit = 101}, {limit = 0}, {limit = 1.5}} do
			assert(not pcall(c.listFiles, args), "invalid page size was accepted")
		end
		assert(not pcall(c.readFile, {document_id = "doc-1", length = 32769}), "unbounded text read accepted")
		assert(not pcall(c.getFile, "../another-drive"), "path traversal was accepted as an ID")
		assert(not pcall(c.listFiles, {drive_id = "another-drive"}), "caller overrode the connection's configured drive")
		assert(#requests == before, "invalid arguments reached the provider")
	end,
}
