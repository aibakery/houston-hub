return {
	contract = function(m)
		local publisher = {client_id = "publisher-client", client_secret = "publisher-secret"}
		local function draft(config, settings)
			local form, err = m.draft(settings or publisher, config, nil, "")
			assert(form and not err, tostring(err))
			local methods, fields = {}, {}
			for _, method in form.Methods do methods[method.key] = method end
			for _, field in form.ConnectionFields do fields[field.name] = field.field end
			return methods, fields
		end
		local function credentials(config, method, client, secret)
			local connection, err = m.resolve(publisher, config, nil, method)
			assert(connection and not err, tostring(err))
			local id, idError = m.render(m.raw.auth[method].client_id, connection.Context)
			local password, secretError = m.render(m.raw.auth[method].client_secret, connection.Context)
			assert(not idError and not secretError and id == client and password == secret,
				"authorization must use the selected app's credentials")
			assert(connection.PublicConfig.client_secret == nil, "app secrets must not enter public settings")
		end

		-- Leaving Advanced untouched uses the publisher's app without extra inputs.
		local methods, fields = draft({})
		assert(methods.gusto.eligible and methods.gusto.available and methods.gusto.publisher_client)
		assert(methods.own_app.eligible and not methods.own_app.available)
		assert(methods.demo.eligible and not methods.demo.available)
		for _, name in {"client_id", "client_secret"} do
			assert(fields[name] and fields[name].advanced and not fields[name].required,
				"custom app inputs belong in optional Advanced settings")
		end
		credentials({}, "gusto", publisher.client_id, publisher.client_secret)

		for _, settings in {{}, {client_id = "publisher-client"}, {client_secret = "publisher-secret"}} do
			local missing = draft({}, settings)
			assert(missing.gusto.eligible and not missing.gusto.available,
				"incomplete publisher credentials must not offer working authorization")
			local _, err = m.resolve(settings, {}, nil, "gusto")
			assert(err, "authorization must reject incomplete publisher credentials")
		end

		-- Partial custom credentials cannot block the shared app or authorize a custom app.
		for _, partial in {{client_id = "custom-client"}, {client_secret = "custom-secret"}} do
			methods = draft(partial)
			assert(methods.gusto.eligible and methods.gusto.available)
			credentials(partial, "gusto", publisher.client_id, publisher.client_secret)
			for _, method in {"own_app", "demo"} do
				assert(methods[method].eligible and not methods[method].available and not methods[method].publisher_client)
				local _, err = m.resolve(publisher, partial, nil, method)
				assert(err, "custom authorization requires both client credentials")
			end
		end

		local custom = {client_id = "custom-client", client_secret = "custom-secret"}
		methods = draft(custom, {})
		for _, method in {"own_app", "demo"} do
			assert(methods[method].eligible and methods[method].available,
				"custom apps must work independently of publisher provisioning")
			credentials(custom, method, custom.client_id, custom.client_secret)
			local _, err = m.resolve(publisher, {}, nil, method)
			assert(err, "custom authorization must not borrow publisher credentials")
		end
		credentials(custom, "gusto", publisher.client_id, publisher.client_secret)
		local _, err = m.resolve({}, custom, nil, "gusto")
		assert(err, "shared authorization must not borrow custom credentials")

		-- Clearing the ID disables custom authorization even if a saved secret remains.
		for _, cleared in {{client_id = "", client_secret = "custom-secret"}, {client_secret = "custom-secret"}} do
			methods, fields = draft(cleared)
			assert(methods.gusto.eligible and methods.gusto.available)
			assert(not methods.own_app.available and not methods.demo.available)
			credentials(cleared, "gusto", publisher.client_id, publisher.client_secret)
		end
	end,
}
