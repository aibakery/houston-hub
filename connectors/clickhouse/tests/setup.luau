return {
	contract = function(m)
		-- Guidance follows access on an unfinished form, including switching back.
		for _, access in {"read", "write", "read"} do
			local draft, err = m.draft(nil, nil, nil, "", {data = access})
			assert(draft and not err, tostring(err))
			local visible = {}
			for _, field in draft.ConnectionFields do
				visible[field.name] = true
			end
			assert(visible.read_help, "read guidance must accompany both access levels")
			assert((visible.write_help == true) == (access == "write"))
			for _, name in {"host", "port", "database", "username", "password"} do
				assert(visible[name], "connection details must remain available")
			end
		end

		local config = {host = "database.example.com", username = "reader", password = "synthetic-secret"}
		local connection, err = m.resolve(nil, config, nil, "")
		assert(connection and not err, tostring(err))
		assert(connection.Access.data == "read")
		assert(connection.PublicConfig.password == nil, "credentials must stay out of public inputs")
		local target, targetErr = m.database(connection)
		assert(target and not targetErr, tostring(targetErr))
		assert(target.Host == config.host and target.Port == 8443 and target.Database == "default")
		assert(target.User == config.username and target.Password == config.password)
		assert(target.TLSMode == "verify-full", "connections verify TLS fully by default")
	end,
}
