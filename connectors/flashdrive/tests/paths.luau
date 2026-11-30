return {
	scenario = {config = {drive_id = "drive-1", path_access = '{"/Team":"read-write","/Team/Private":"read-only","/Published":"read-only"}'}, auth_method = "api_key", auth_config = {api_key = "fixture-key"}},
	access = {files = "write"},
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
		requests, mutations = {}, {}
		folders = {
			team = {id = "team", name = "Team", path = "Team", version = "1", parent_folder_id = json.decode("null")},
			private = {id = "private", name = "Private", path = "Team/Private", version = "1", parent_folder_id = "team"},
			published = {id = "published", name = "Published", path = "Published", version = "1", parent_folder_id = json.decode("null")},
			secret = {id = "secret", name = "Secret", path = "Secret", version = "1", parent_folder_id = json.decode("null")},
			prefix = {id = "prefix", name = "Teamwork", path = "Teamwork", version = "1", parent_folder_id = json.decode("null")},
		}
		documents = {
			allowed = {id = "allowed", external_id = "Old/report.md", filename = "report.md", folder_id = "team", latest_revision = "7"},
			private = {id = "private", external_id = "Team/open.md", filename = "secret.md", folder_id = "private", latest_revision = "7"},
			outside = {id = "outside", external_id = "Team/allowed.md", filename = "outside.md", folder_id = "secret", latest_revision = "7"},
			prefix = {id = "prefix", external_id = "Team/allowed.md", filename = "outside.md", folder_id = "prefix", latest_revision = "7"},
		}
		http = {request = function(req)
			table.insert(requests, req)
			local result
			local document = string.match(req.url, "/documents/([^/?]+)$")
			local folder = string.match(req.url, "/folders/([^/?]+)$")
			if req.method ~= "GET" then
				table.insert(mutations, req)
				result = {operation_id = "op-1", documents = {{id = document, revision = "8"}}}
			elseif document then
				result = documents[document]
			elseif folder then
				result = folders[folder]
			elseif string.find(req.url, "/files", 1, true) then
				result = {data = {
					{document_id = "outside", path = "Team/allowed.md", filename = "outside.md", folder_id = "secret", revision = "7"},
					{document_id = "allowed", path = "Old/report.md", filename = "report.md", folder_id = "team", revision = "7"},
					{document_id = "allowed", path = "Old/report2.md", filename = "report2.md", folder_id = "team", revision = "7"},
				}, next_cursor = "page-2", complete = false}
				if onlyOutside then result.data = {result.data[1]} end
			else
				error("unexpected request: " .. req.url)
			end
			assert(result ~= nil, "unknown fixture resource: " .. req.url)
			return fixture.operation({statusCode = 200, headers = {}, body = fixture.reader(json.encode(result))})
		end}
	end,
	run = function(c)
		assert(c.getFile("allowed").id == "allowed", "external_id must not override actual folder location")
		assert(c.getFile("private").id == "private", "nested read-only files remain readable")
		assert(not pcall(c.getFile, "outside"), "stale external_id escaped actual folder restrictions")
		assert(not pcall(c.getFile, "prefix"), "folder rules must match a whole path component")

		local before = #requests
		local page = c.listFiles({limit = 10})
		assert(#page.data == 2 and page.data[1].document_id == "allowed", "listing leaked a file outside its current path")
		assert(type(page.next_cursor) == "string" and page.complete == false, "filtering lost pagination state")
		local teamReads = 0
		for i = before + 1, #requests do
			if string.find(requests[i].url, "/folders/team", 1, true) then teamReads += 1 end
		end
		assert(teamReads <= 1, "listing fetched the same folder for every file")
		onlyOutside = true
		local empty = c.listFiles({limit = 10})
		assert(json.encode(empty.data) == "[]" and type(empty.next_cursor) == "string", "fully filtered pages must preserve array shape and continuation")

		assert(not pcall(c.deleteFile, {document_id = "private", expected_revision = "7", idempotency_key = "delete-private"}))
		assert(not pcall(c.moveFile, {document_id = "private", expected_revision = "7", folder_id = "team", idempotency_key = "move-private"}))
		assert(not pcall(c.moveFile, {document_id = "allowed", expected_revision = "7", folder_id = "private", idempotency_key = "move-to-private"}))
		assert(not pcall(c.moveFile, {document_id = "allowed", expected_revision = "7", folder_id = "secret", idempotency_key = "move-to-secret"}))
		assert(not pcall(c.createFolder, {name = "child", parent_folder_id = "private", idempotency_key = "create-private"}))
		assert(not pcall(c.moveFolder, {folder_id = "team", expected_revision = "1", name = "Moved", idempotency_key = "move-team"}), "moving an ancestor changes a read-only subtree")
		assert(not pcall(c.deleteFolder, {folder_id = "team", expected_revision = "1", idempotency_key = "delete-team"}), "deleting an ancestor must honor read-only descendant rules")
		assert(#mutations == 0, "a forbidden write reached the provider")

		local moved = c.moveFile({document_id = "allowed", expected_revision = "7", folder_id = "team", filename = "renamed.md", idempotency_key = "rename-allowed"})
		assert(moved.operation_id == "op-1" and #mutations == 1)
		local body = json.decode(mutations[1].body)
		assert(body.folder_id == "team" and body.filename == "renamed.md", "rename must be a server-side metadata operation")
		assert(mutations[1].headers["Idempotency-Key"][1] == "rename-allowed")
	end,
}
