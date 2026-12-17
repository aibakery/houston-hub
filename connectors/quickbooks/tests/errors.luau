return {
	scenario = {
		publisher = {client_id = "fixture-client", client_secret = "fixture-secret"},
		config = {}, auth_method = "intuit", auth_config = {},
		facts = {realm_id = "9341453000000001"},
	},
	configure = function()
		calls = 0
		fs = fixture.files()
		status = 200
		payload = "{}"
		responseHeaders = {}
		http = {request = function(req)
			calls += 1
			return fixture.operation({statusCode = status, headers = responseHeaders, body = fixture.reader(payload)})
		end}
	end,
	run = function(qb)
		local function upstream(code, body, headers, expected, call)
			status, payload, responseHeaders = code, body, headers or {}
			local before = calls
			local ok, err = pcall(call or function() qb.get({entity = "Invoice", id = "130"}) end)
			local text = tostring(err)
			assert(not ok, "a QuickBooks failure was reported as success")
			for _, piece in expected do
				assert(string.find(text, piece, 1, true), "missing " .. piece .. " in " .. text)
			end
			assert(calls == before + 1, "a failed read was retried")
			return text
		end
		local tid = {intuit_tid = {"1-6762c5f4-1a2b3c4d"}}
		upstream(400, '{"Fault":{"Error":[{"Message":"Invalid ID","Detail":"Customer Acme Corp with Id 130 not found","code":"2030","element":"id"}],"type":"ValidationFault"},"time":"2026-12-17T08:00:00.000-08:00"}', tid,
			{"QuickBooks HTTP 400 ValidationFault: 2030 Invalid ID", '"upstream_status":400', '"retryable":false', "1-6762c5f4-1a2b3c4d"})
		local hidden = upstream(400, '{"Fault":{"Error":[{"Message":"Duplicate Name Exists Error","Detail":"The name supplied already exists. : Acme Corp","code":"6240"}],"type":"ValidationFault"}}', {}, {"6240 Duplicate Name Exists Error"})
		assert(not string.find(hidden, "Acme Corp", 1, true), "error messages must not carry record contents")
		hidden = upstream(400, '{"Fault":{"Error":[{"Message":"A business validation error has occurred while processing your request","Detail":"Business Validation Error: Acme Corp owes 1200.00","code":"6000"}],"type":"ValidationFault"}}', {}, {"6000 A business validation error"})
		assert(not string.find(hidden, "Acme Corp", 1, true) and not string.find(hidden, "1200", 1, true), "business validation details must not carry record contents")
		upstream(400, '{"Fault":{"Error":[{"Message":"Error parsing query","Detail":"QueryParserError: Encountered \\" <INTEGER> \\"1 \\"\\" at line 1, column 15.","code":"4000"}],"type":"ValidationFault"}}', {},
			{"4000 Error parsing query: QueryParserError: Encountered"}, function() qb.query({query = "SELECT * FROM 1"}) end)
		upstream(401, '{"warnings":null,"fault":{"error":[{"message":"message=AuthenticationFailed; errorCode=003200; statusCode=401","detail":"Token expired: abc","code":"3200","element":null}],"type":"AUTHENTICATION"},"time":1797363096263}', {},
			{"QuickBooks HTTP 401 AUTHENTICATION: 3200 message=AuthenticationFailed", '"retryable":false'})
		upstream(403, '{"Fault":{"Error":[{"Message":"ApplicationAuthorizationFailed","code":"3100"}],"type":"AuthorizationFault"}}', {}, {"HTTP 403 AuthorizationFault: 3100", '"retryable":false'})
		upstream(400, '{"Fault":{"Error":[{"Message":"Invalid Company Status","code":"6190"}],"type":"ValidationFault"}}', {}, {"6190 Invalid Company Status"})
		upstream(429, '{"Fault":{"Error":[{"Message":"message=ThrottleExceeded; errorCode=003001; statusCode=429","code":"003001"}],"type":"SERVICE"}}', {["retry-after"] = {"17"}},
			{"retry after 17s", '"retryable":true', '"retry_after":17'})
		upstream(429, "<Fault>throttled</Fault>", {}, {"QuickBooks HTTP 429; retry after 60s", '"retry_after":60'})
		upstream(503, "", {}, {"QuickBooks HTTP 503", '"retryable":true'})
		upstream(504, "upstream request timeout", {}, {"QuickBooks HTTP 504", '"retryable":true'}, function() qb.getReport({report = "GeneralLedger"}) end)
		upstream(200, '{"Fault":{"Error":[{"Message":"Result Set Big","code":"10100"}],"type":"ValidationFault"},"time":"2026-12-17T08:00:00-08:00"}', {},
			{"QuickBooks HTTP 200 ValidationFault: 10100 Result Set Big"}, function() qb.query({query = "SELECT * FROM Purchase"}) end)
		upstream(404, '{"Fault":{"Error":[{"Message":"Object Not Found","code":"610"}],"type":"ValidationFault"}}', {}, {"610 Object Not Found"},
			function() qb.getPdf({entity = "Invoice", id = "999"}) end)
		local previous = fs.open("invoice-130.pdf", "w")
		previous:write("previous PDF")
		await(previous:close())
		upstream(200, '{"Fault":{"Error":[{"Message":"Object Not Found","code":"610"}],"type":"ValidationFault"}}', {["content-type"] = {"application/json"}},
			{"QuickBooks HTTP 200 ValidationFault: 610 Object Not Found"}, function() qb.getPdf({entity = "Invoice", id = "130"}) end)
		upstream(200, "<html>maintenance</html>", {["content-type"] = {"text/html"}}, {"QuickBooks HTTP 200"}, function() qb.getPdf({entity = "Invoice", id = "130"}) end)
		local kept = fs.open("invoice-130.pdf", "r")
		assert(await(kept:readAll()) == "previous PDF", "a response that isn't a PDF replaced the file")
		kept:close()
		local long = upstream(400, json.encode({Fault = {Error = {{Message = string.rep("m", 1000), code = "2000"}, {Message = "two", code = "2010"}, {Message = "three", code = "2020"}, {Message = "four", code = "2050"}}, type = "ValidationFault"}}), {}, {"2000 mmm", "2020 three"})
		assert(not string.find(long, string.rep("m", 121), 1, true) and not string.find(long, "four", 1, true), "error message not bounded")
	end,
}
