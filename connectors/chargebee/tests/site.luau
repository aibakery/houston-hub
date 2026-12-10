-- A web address instead of a site name never reaches the network.
return {
	scenario = {publisher = {}, config = {site = "acme.chargebee.com"}, auth_method = "key", auth_config = {api_key = "test_fixture_key"}},
	configure = function()
		calls = 0
		http = {request = function()
			calls += 1
			return fixture.operation({statusCode = 200, headers = {}, body = fixture.reader("{}")})
		end}
	end,
	run = function(cb)
		assert(string.find(cb.help(), "Chargebee", 1, true), "help needs no valid site")
		for _, call in {function() cb.customers.list() end, function() cb.invoices.pdf("1043") end} do
			local ok, err = pcall(call)
			assert(not ok and string.find(tostring(err), "site name must be the Chargebee site name", 1, true), tostring(err))
		end
		assert(calls == 0, "an invalid site reached the network")
	end,
}
