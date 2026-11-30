return {
	scenario = {config = {drive_id = "drive-1", access_mode = "custom", path_access = '{"/Team/Reports":"read-only"}'}, auth_method = "api_key", auth_config = {api_key = "fixture-key"}},
	configure = function()
		requests = {}
		http = {request = function(req)
			table.insert(requests, req)
			local result
			local id = string.match(req.url, "/folders/([^/?]+)$")
			local paths = {team = "Team", other = "Other", reports = "Team/Reports", hidden = "Team/Hidden"}
			if id then
				result = {id = id, path = paths[id], version = "1"}
			elseif string.find(req.url, "parent_folder_id=team", 1, true) then
				result = {data = {{id = "reports", name = "Reports", file_count = 4}, {id = "hidden", name = "Hidden", file_count = 9}}, complete = true}
			elseif string.find(req.url, "/folders?", 1, true) then
				result = {data = {{id = "team", name = "Team", file_count = 99, folder_count = 12, item_count = 111}, {id = "other", name = "Other"}}, complete = true}
			else
				error("unexpected request: " .. req.url)
			end
			return fixture.operation({statusCode = 200, headers = {}, body = fixture.reader(json.encode(result))})
		end}
	end,
	run = function(c)
		local root = c.listFolders()
		assert(#root.data == 1 and root.data[1].id == "team" and root.data[1].restricted == true)
		assert(root.data[1].file_count == nil and root.data[1].folder_count == nil and root.data[1].item_count == nil, "ancestor navigation leaked counts of restricted siblings")
		local child = c.listFolders({parent_folder_id = "team"})
		assert(#child.data == 1 and child.data[1].id == "reports" and child.data[1].file_count == 4)
		local before = #requests
		assert(not pcall(c.listFiles, {folder_id = "team"}), "navigation permission granted read access to ancestor files")
		assert(#requests == before, "ancestor file query reached the provider")
	end,
}
