return {
	contract = function(m)
		-- Switching TLS modes updates both the certificate input and its guidance.
		for _, mode in {"verify-full", "verify-ca", "require", "verify-full"} do
			local draft, err = m.draft(nil, {tls_mode = mode}, nil, "")
			assert(draft and not err, tostring(err))
			local visible = {}
			for _, field in draft.ConnectionFields do
				visible[field.name] = true
			end
			assert((visible.ca_certificate == true) == (mode ~= "require"))
			assert((visible.ca_help == true) == (mode ~= "require"))
			assert((visible.tls_full_help == true) == (mode == "verify-full"))
			assert((visible.tls_ca_help == true) == (mode == "verify-ca"))
			assert((visible.tls_require_help == true) == (mode == "require"))
		end

		local config = {host = "db.example.com", database = "app", username = "reader", password = "fixture-secret"}
		local connection, err = m.resolve(nil, config, nil, "")
		assert(connection and not err, tostring(err))
		local target, problem = m.database(connection)
		assert(target and not problem, tostring(problem))
		assert(target.Port == 5432 and target.TLSMode == "verify-full" and target.TLSCA == "")

		-- An irrelevant saved certificate cannot block encryption-only setup.
		config.tls_mode = "require"
		config.ca_certificate = "unused certificate"
		connection, err = m.resolve(nil, config, nil, "")
		assert(connection and not err, tostring(err))
		assert(connection.PublicConfig.ca_certificate == nil)
		target, problem = m.database(connection)
		assert(target and not problem, tostring(problem))
		assert(target.TLSMode == "require" and target.TLSCA == "")

		-- Re-enabling verification validates the retained certificate again.
		config.tls_mode = "verify-full"
		connection, err = m.resolve(nil, config, nil, "")
		assert(err and string.find(err, "config.ca_certificate", 1, true), "active CA certificates must be validated")
	end,
}
