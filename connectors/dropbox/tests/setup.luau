return {
	contract = function(m)
		local publisher = {client_id = "fixture-client", client_secret = "fixture-secret"}
		-- A new form and later selections resolve the same guidance and permissions.
		for _, config in {{}, {access_mode = "write"}, {access_mode = "custom"}, {access_mode = "read"}} do
			local draft, err = m.draft(publisher, config, nil, "oauth")
			assert(draft and not err, tostring(err))
			local mode = config.access_mode or "read"
			assert(draft.PublicConfig.access_mode == mode)
			local visible = {}
			for _, field in draft.ConnectionFields do
				visible[field.name] = true
			end
			for _, choice in {"read", "write", "custom"} do
				assert((visible[choice .. "_help"] == true) == (mode == choice), "guidance must follow selected access")
			end
			assert((visible.path_access == true) == (mode == "custom"), "path rules apply only to custom access")
			local scopes = {"account_info.read", "files.metadata.read", "files.content.read"}
			if mode ~= "read" then table.insert(scopes, "files.content.write") end
			m.sortedEqual(draft.Scopes, scopes)
		end
	end,
}
