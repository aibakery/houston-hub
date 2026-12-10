return {
	scenario = {publisher = {}, config = {site = "acme"}, auth_method = "key", auth_config = {api_key = "test_fixture_key"}},
	configure = function()
		calls = 0
		status = 200
		payload = '{"list":[]}'
		responseHeaders = {}
		http = {request = function()
			calls += 1
			return fixture.operation({statusCode = status, headers = responseHeaders, body = fixture.reader(payload)})
		end}
	end,
	run = function(cb)
		local function rejected(fn: () -> (), expected: string)
			local before = calls
			local ok, err = pcall(fn)
			assert(not ok and string.find(tostring(err), expected, 1, true), "wrong validation error: " .. tostring(err))
			assert(calls == before, "invalid input reached Chargebee")
		end
		for _, value in {"", "a/b", "50%", "..", "a\\b", {}, true, 1.5} do
			rejected(function() cb.customers.retrieve(value :: any) end, "id must")
		end
		rejected(function() cb.customers.retrieve(nil :: any) end, "id must be a nonempty string ID")
		rejected(function() cb.customers.list("active" :: any) end, "params must be an object")
		rejected(function() cb.customers.list({"active"} :: any) end, "params must be an object")
		for _, limit in {0, 101, 1.5, "20"} do
			rejected(function() cb.customers.list({limit = limit}) end, "limit must be an integer from 1 to 100")
		end
		-- Card, bank and payment token details never leave the connection.
		for _, key in {"card", "bank_account", "payment_method", "payment_intent", "token_id", "tmp_token"} do
			rejected(function() cb.estimates.createSubItemEstimate({[key] = {number = "4111111111111111"}, subscription_items = {{item_price_id = "p"}}}) end,
				key .. " is not accepted")
		end
		rejected(function() cb.customers.list({["email]=x&limit"] = "1"}) end, "not a Chargebee parameter name")
		rejected(function() cb.customers.list({email = {["is]"] = "x"}}) end, "not a Chargebee parameter name")
		rejected(function() cb.customers.list({email = {}}) end, "email must not be empty")
		rejected(function() cb.subscriptions.list({status = {["in"] = json.decode("[]")}}) end, "status[in] must not be empty")
		rejected(function() cb.subscriptions.list({status = {["in"] = {{"active"}}}}) end, "status[in] must hold strings, numbers or booleans")
		rejected(function() cb.subscriptions.list({status = {"active", is = "active"} :: any}) end, "status must be an array or an object, not both")
		assert(calls == 0)

		local function upstream(code: number, body: string, headers: {[string]: {string}}, expected: {string})
			status, payload, responseHeaders = code, body, headers
			local before = calls
			local ok, err = pcall(function() cb.invoices.pdf("1043") end)
			for _, text in expected do
				assert(not ok and string.find(tostring(err), text, 1, true), "missing " .. text .. " in " .. tostring(err))
			end
			assert(calls == before + 1, "a failed request was repeated")
		end
		upstream(404, '{"message":"Sorry, we couldn\'t find that resource","type":"invalid_request","api_error_code":"resource_not_found","param":"invoice_id","http_status_code":404}', {},
			{"Chargebee HTTP 404 resource_not_found", "couldn't find that resource", "param invoice_id", '"retryable":false'})
		upstream(401, '{"message":"Sorry, authentication failed. Invalid api key","api_error_code":"api_authentication_failed","http_status_code":401}', {},
			{"HTTP 401 api_authentication_failed", "Invalid api key", '"retryable":false'})
		upstream(429, '{"message":"Sorry, access has been blocked temporarily due to request count exceeding acceptable limits.","type":"operation_failed","api_error_code":"api_request_limit_exceeded"}',
			{["retry-after"] = {"30"}}, {"HTTP 429 api_request_limit_exceeded", "Retry-After: 30", '"retryable":true'})
		upstream(429, '{"message":"Lock timed out","type":"operation_failed","api_error_code":"lock_timeout"}', {}, {"lock_timeout", '"retryable":true'})
		upstream(503, '{"message":"Site is under maintenance","api_error_code":"site_not_ready"}', {}, {"HTTP 503 site_not_ready", '"retryable":true'})
		upstream(502, "<html>Bad gateway</html>", {}, {"HTTP 502: <html>Bad gateway</html>", '"retryable":true'})
		upstream(400, json.encode({message = string.rep("x", 5000), api_error_code = "param_wrong_value"}), {}, {"param_wrong_value"})
		upstream(200, "<html>Maintenance</html>", {}, {"invalid JSON object"})
		upstream(200, "[]", {}, {"invalid JSON object"})

		status, payload = 200, '{"customer":{}}'
		local ok, err = pcall(function() cb.customers.list() end)
		assert(not ok and string.find(tostring(err), "invalid JSON object", 1, true), "a list without list was accepted: " .. tostring(err))
	end,
}
