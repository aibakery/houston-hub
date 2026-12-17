return {
	scenario = {
		publisher = {client_id = "fixture-client", client_secret = "fixture-secret"},
		config = {}, auth_method = "intuit", auth_config = {},
	},
	configure = function()
		calls = 0
		http = {request = function(req)
			calls += 1
			return fixture.operation({statusCode = 200, headers = {}, body = fixture.reader("{}")})
		end}
	end,
	run = function(qb)
		local ok, err = pcall(qb.getCompanyInfo)
		assert(not ok and string.find(tostring(err), "reconnect", 1, true) and calls == 0, tostring(err))
	end,
}
