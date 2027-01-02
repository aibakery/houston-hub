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
		local function selected(methods, selection)
			for name, method in methods do
				assert(method.eligible == (name == selection), "only the selected app may authorize")
			end
			assert(methods[selection], "the selected app must have an authorization method")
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

		-- The default needs no app credentials or method choice outside Advanced.
		local methods, fields = draft({})
		selected(methods, "gusto")
		assert(methods.gusto.available and methods.gusto.publisher_client)
		assert(fields.app and fields.app.advanced and fields.app.default == "gusto")
		assert(not fields.client_id and not fields.client_secret,
			"shared sign-in must not request connection-owned credentials")
		credentials({}, "gusto", publisher.client_id, publisher.client_secret)

		for _, settings in {{}, {client_id = "publisher-client"}, {client_secret = "publisher-secret"}} do
			local missing = draft({}, settings)
			selected(missing, "gusto")
			assert(not missing.gusto.available,
				"incomplete publisher credentials must not offer working authorization")
			local _, err = m.resolve(settings, {}, nil, "gusto")
			assert(err, "authorization must reject incomplete publisher credentials")
		end

		for _, method in {"own_app", "demo"} do
			-- Selecting a custom app exposes its required inputs inside Advanced.
			methods, fields = draft({app = method})
			selected(methods, method)
			assert(not methods[method].available and not methods[method].publisher_client)
			for _, name in {"client_id", "client_secret"} do
				assert(fields[name] and fields[name].advanced and fields[name].required,
					"custom authorization requires both Advanced credential inputs")
			end
			for _, partial in {{}, {client_id = "custom-client"}, {client_secret = "custom-secret"},
				{client_id = "", client_secret = "custom-secret"}} do
				partial.app = method
				methods = draft(partial)
				selected(methods, method)
				assert(not methods[method].available)
				local _, err = m.resolve(publisher, partial, nil, method)
				assert(err, "custom authorization must not borrow publisher credentials")
			end
			local custom = {app = method, client_id = "custom-client", client_secret = "custom-secret"}
			methods = draft(custom, {})
			selected(methods, method)
			assert(methods[method].available,
				"custom apps must work independently of publisher provisioning")
			credentials(custom, method, custom.client_id, custom.client_secret)

			-- Switching back to the shared app ignores saved custom credentials.
			custom.app = "gusto"
			methods, fields = draft(custom)
			selected(methods, "gusto")
			assert(methods.gusto.available and not fields.client_id and not fields.client_secret)
			credentials(custom, "gusto", publisher.client_id, publisher.client_secret)
			local _, err = m.resolve({}, custom, nil, "gusto")
			assert(err, "shared authorization must not borrow custom credentials")
		end
	end,
}
