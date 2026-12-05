return {
	contract = function(m)
		-- TestDropboxScopesAndRoutes
		do
			local fileScopes = {"account_info.read", "files.metadata.read", "files.content.read"}
			local allScopes = m.concat(fileScopes, {"sharing.read", "file_requests.read", "files.content.write", "sharing.write", "file_requests.write"})
			local method = "oauth"
			for _, case in {
				{mode = "read", scopes = fileScopes},
				{mode = "write", scopes = m.concat(fileScopes, {"files.content.write"})},
				{mode = "custom", scopes = m.concat(fileScopes, {"files.content.write"})},
				{mode = "custom", access = {sharing = "write", file_requests = "write"}, scopes = m.concat(fileScopes, {"files.content.write"})},
				{mode = "write", access = {sharing = "write", file_requests = "write"}, scopes = allScopes},
				{mode = "read", access = {sharing = "read", file_requests = "read"}, scopes = m.concat(fileScopes, {"sharing.read", "file_requests.read"})},
			} do
				local publisher = {client_id = "publisher-key", client_secret = "publisher-secret"}
				local r, err = m.resolve(publisher, {access_mode = case.mode}, nil, method, case.access)
				assert(not err, tostring(err))
				if case.mode == "custom" then
					assert(r.Access.sharing == "none" and r.Access.file_requests == "none", "Custom must disable optional access even when previously enabled")
				end
				if not (m.equal(r.Scopes, case.scopes)) then
					m.fail("access=%s scopes %s", case.access and json.encode(case.access) or "default", r.Scopes)
				end
				r.Context.Auth[method].access_token = "fixture-token"
				m.routes(r, "Bearer fixture-token", true, {
					"POST https://api.dropboxapi.com/2/files/list_folder",
					"POST https://api.dropboxapi.com/2/sharing/revoke_shared_link",
					"POST https://content.dropboxapi.com/2/files/download",
					"POST https://content.dropboxapi.com/2/files/upload",
				})
				m.routes(r, "Bearer fixture-token", false, {
					"POST https://api.dropboxapi.com/oauth2/token",
					"GET https://api.dropboxapi.com/2/files/list_folder",
					"POST https://notify.dropboxapi.com/2/files/list_folder/longpoll",
					"GET https://dl.dropboxusercontent.com/apitl/1/file",
					"POST https://api.dropboxapi.com.evil.test/2/files/list_folder",
				})
			end
		end
		-- File access must be chosen explicitly; no old inputs may broaden access on upgrade.
		do
			local publisher = {client_id = "publisher-key", client_secret = "publisher-secret"}
			for _, config in {{}, {access_mode = "invalid"}, {access_mode = ""}} do
				local _, err = m.resolve(publisher, config, nil, "oauth")
				assert(err ~= nil, "unselected or invalid file access was accepted")
			end
			for _, mode in {"read", "write", "custom"} do
				local r, err = m.resolve(publisher, {access_mode = mode}, nil, "oauth")
				assert(not err, tostring(err))
				local folderInput = false
				for _, field in r.ConnectionFields do
					if field.name == "path_access" then folderInput = true end
				end
				assert(folderInput == (mode == "custom"), "folder rules must follow Custom file access")
			end
		end
		-- TestDropboxPublisherClient
		do
			local publisher = { client_id = "publisher-key", client_secret = "publisher-secret" }
			local r, err = m.resolve(publisher, {access_mode = "read"}, nil, "oauth")
			assert(not err, tostring(err))
			local client, err = m.render(m.raw.auth["oauth"].client_id, r.Context)
			if
				((err ~= nil) or (client ~= "publisher-key")) or not (m.publisherClient(m.raw.auth["oauth"]))
			then
				m.fail("wrong OAuth client: %s %s", client, err)
			end
			for _, field in r.ConnectionFields do
				if
					((field.name == "client_id") or (field.name == "client_secret"))
					or (field.name == "own_app")
				then
					m.fail("connection exposes app credentials")
				end
			end
			for _, missing in { "client_id", "client_secret" } do
				local inputs = table.clone(publisher)
				inputs[missing] = nil
				do
					local _, err = m.resolve(inputs, {access_mode = "read"}, nil, "oauth")
					if err == nil then
						m.fail("missing %s accepted", missing)
					end
				end
			end
		end
	end,
}
