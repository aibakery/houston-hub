return {
	contract = function(m)
		local graph = "https://graph.microsoft.com/v1.0"
		local publisher = {client_id = "publisher-client", client_secret = "publisher-secret"}
		local defaults, defaultError = m.resolve(publisher, {drive_id = "library"}, nil, "oauth")
		assert(defaults and not defaultError, tostring(defaultError))
		assert(defaults.Access.data == "read" and defaults.PublicConfig.access_mode == "read")
		m.sortedEqual(defaults.Scopes, {"offline_access", "User.Read", "Sites.Read.All"})
		local _, invalidError = m.resolve(publisher, {drive_id = "library", access_mode = "invalid"}, nil, "oauth")
		assert(invalidError and string.find(invalidError, "access_mode", 1, true), "invalid file access must be rejected")
		local reading = {"sites.search", "sites.get", "sites.listFollowed", "sites.listSubsites", "sites.listLibraries",
			"lists.list", "lists.get", "lists.listColumns", "lists.listItems", "lists.getItem", "pages.list", "pages.get"}
		for access, expected in {read = reading, write = m.concat(reading, {"lists.createItem", "lists.updateItem", "lists.deleteItem"})} do
			local result, err = m.exports({access_mode = "read", root = "/", drive_id = "library"}, "oauth", nil, nil, {data = access})
			assert(result and not err and result.type == "result", tostring(err or result.error))
			m.sortedEqual(expected, result.exports)
		end
		for _, files in {"read", "write", "custom"} do
			for _, lists in {"read", "write"} do
				local config = {access_mode = files, root = "/Reports", drive_id = "library", path_access = '{"/Finance":"read-only"}'}
				local r, err = m.resolve(publisher, config, nil, "oauth", {data = lists})
				assert(r and not err, tostring(err))
				local volumes, volumeError = m.volumes(r)
				assert(not volumeError and volumes["."].native == "storage")
				assert(volumes["."].writable == (files == "write"), "list write permission must not grant file write access")
				local scope = if files == "read" and lists == "read" then "Sites.Read.All" else "Sites.ReadWrite.All"
				assert(m.equal(r.Scopes, {"offline_access", "User.Read", scope}))
				r.Context.Auth.oauth.access_token = "fixture-token"
				local reads = {
					"GET " .. graph .. "/sites?search=marketing", "GET " .. graph .. "/sites/root",
					"GET " .. graph .. "/sites/contoso.sharepoint.com:/sites/marketing",
					"GET " .. graph .. "/sites/root/drives", "GET " .. graph .. "/sites/root/lists",
					"GET " .. graph .. "/sites/root/lists/projects?$select=list",
					"GET " .. graph .. "/sites/root/lists/projects/items?$expand=fields",
					"GET " .. graph .. "/sites/root/pages/page/microsoft.graph.sitePage?$expand=canvasLayout",
				}
				m.routes(r, "Bearer fixture-token", true, reads)
				m.rejectOverrides(r, reads)
				local writes = {
					"POST " .. graph .. "/sites/root/lists/projects/items",
					"PATCH " .. graph .. "/sites/root/lists/projects/items/5/fields",
					"DELETE " .. graph .. "/sites/root/lists/projects/items/5",
				}
				m.routes(r, "Bearer fixture-token", lists == "write", writes)
				if lists == "write" then m.rejectOverrides(r, writes) end
				-- HTTP file access must not bypass the configured volume's root and path policy.
				m.routes(r, "Bearer fixture-token", false, {
					"GET " .. graph .. "/drives/library/items/file/content",
					"GET " .. graph .. "/drives/library/root/children",
					"PUT " .. graph .. "/drives/library/items/file/content",
					"DELETE " .. graph .. "/drives/library/items/file",
					"POST " .. graph .. "/search/query",
					"GET https://contoso.sharepoint.com/download.aspx?tempauth=token",
					"POST " .. graph .. "/$batch",
					"GET https://graph.microsoft.com.evil.test/v1.0/sites/root",
				})
			end
		end
	end,
}
