-- Generated from shared/filesystem/setup.fixture.luau; run go run ./tools/filesystemgen.
local scenario = {config = {drive_id = "fixture-drive"}, publisher = {client_id = "fixture-client", client_secret = "fixture-secret"}, auth_method = "oauth"}
return {
	contract = function(m)
		local connection, err = m.resolve(scenario.publisher, scenario.config, scenario.auth_config, scenario.auth_method)
		assert(connection and not err, tostring(err))
		assert(connection.PublicConfig.access_mode == "read", "new connections must default to read access")
		local volumes, volumeError = m.volumes(connection)
		assert(not volumeError and volumes["."].native == "storage" and not volumes["."].writable)
		-- Guidance follows the resolved default immediately and each later selection.
		for _, mode in {"", "write", "custom", "read"} do
			local config = table.clone(scenario.config)
			if mode ~= "" then config.access_mode = mode end
			local draft, problem = m.draft(scenario.publisher, config, scenario.auth_config, scenario.auth_method)
			assert(draft and not problem, tostring(problem))
			local selected = if mode == "" then "read" else mode
			assert(draft.PublicConfig.access_mode == selected)
			local visible = {}
			for _, field in draft.ConnectionFields do
				visible[field.name] = true
			end
			for _, choice in {"read", "write", "custom"} do
				assert((visible[choice .. "_help"] == true) == (selected == choice), "guidance must follow selected access")
			end
			assert((visible.path_access == true) == (selected == "custom"), "path rules apply only to custom access")
		end
	end,
}
