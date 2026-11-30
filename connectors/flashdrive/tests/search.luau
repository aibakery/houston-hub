return {
	scenario = {config = {drive_id = "drive-1", access_mode = "custom", path_access = '{"/Team":"read-only"}'}, auth_method = "api_key", auth_config = {api_key = "fixture-key"}},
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
		requests = {}
		http = {request = function(req)
			table.insert(requests, req)
			local result
			if string.find(req.url, "/full-text-search", 1, true) then
				local body = json.decode(req.body)
				assert(body.query == "refund.*" and body.mode == "regex" and body.path_glob == "**/*.md")
				assert(body.limit == 5 and body.context_lines == 1)
				result = {results = {
					{document_id = "allowed", path = "Old/report.md", filename = "report.md", revision = "7", text = "refund policy", start_line = 1},
					{document_id = "outside", path = "Team/leak.md", filename = "leak.md", revision = "7", text = "private refund policy", start_line = 1},
					{document_id = "allowed", path = "Old/report.md", filename = "report.md", revision = "7", text = "refund date", start_line = 2},
				}, next_cursor = "more", complete = false, index = {state = "building"}}
			elseif string.find(req.url, "/documents/allowed", 1, true) then
				result = {id = "allowed", filename = "report.md", folder_id = "team", latest_revision = "7"}
			elseif string.find(req.url, "/documents/outside", 1, true) then
				result = {id = "outside", filename = "leak.md", folder_id = "secret", latest_revision = "7"}
			elseif string.find(req.url, "/folders/team", 1, true) then
				result = {id = "team", path = "Team", version = "1"}
			elseif string.find(req.url, "/folders/secret", 1, true) then
				result = {id = "secret", path = "Secret", version = "1"}
			else
				error("unexpected request: " .. req.url)
			end
			return fixture.operation({statusCode = 200, headers = {}, body = fixture.reader(json.encode(result))})
		end}
	end,
	run = function(c)
		local page = c.search({query = "refund.*", mode = "regex", glob = "**/*.md", limit = 5, context_lines = 1})
		assert(#page.results == 2 and page.results[1].text == "refund policy" and page.results[2].text == "refund date")
		assert(page.complete == false and page.index.state == "building" and type(page.next_cursor) == "string")
		local lookups = 0
		for _, req in requests do
			if string.find(req.url, "/documents/allowed", 1, true) then lookups += 1 end
		end
		assert(lookups == 1, "multiple hits for one file must share a metadata lookup")
	end,
}
