return {
	scenario = {
		publisher = {client_id = "fixture-client", client_secret = "fixture-secret"},
		config = {}, auth_method = "intuit", auth_config = {},
		facts = {realm_id = "9341453000000001"},
	},
	configure = function()
		requests = {}
		fs = fixture.files()
		http = {request = function(req)
			table.insert(requests, req)
			local file = string.find(req.url, "/pdf?", 1, true) or string.find(req.url, "https://financialdocument.platform.intuit.com/", 1, true) == 1
			local body = if file then "%PDF-1.4"
				elseif string.find(req.url, "/attachable/", 1, true) then '{"Attachable":{"Id":"9","TempDownloadUri":"https://financialdocument.platform.intuit.com/v2/no-user-cred/documents/d/sources/1?user-auth-info=s"}}'
				else '{"QueryResponse":{}}'
			local headers = if file then {["content-type"] = {"application/pdf"}} else {}
			return fixture.operation({statusCode = 200, headers = headers, body = fixture.reader(body)})
		end}
	end,
	run = function(qb)
		local initial = houston.rateLimit.get("reads")
		assert(initial.enabled and initial.connection.used == 0 and initial.connection.limit == 20000 and initial.user == nil)
		assert(not pcall(qb.query, {query = "UPDATE Invoice"}))
		assert(not pcall(qb.get, {entity = "Invoice", id = "x"}))
		assert(houston.rateLimit.get("reads").connection.used == 0 and #requests == 0, "invalid calls must not spend the read budget")
		qb.query({query = "SELECT * FROM Invoice"})
		qb.getReport({report = "BalanceSheet"})
		qb.getChanges({entities = {"Bill"}, changedSince = "2026-12-01"})
		qb.getPdf({entity = "Estimate", id = "4"})
		qb.getCompanyInfo()
		qb.getPreferences()
		qb.get({entity = "Bill", id = "4"})
		assert(houston.rateLimit.get("reads").connection.used == 7 and #requests == 7, "each request must count one read")
		qb.downloadAttachment({id = "9"})
		assert(houston.rateLimit.get("reads").connection.used == 8 and #requests == 9, "an attachment download counts its Attachable read")
		houston.rateLimit.consume("reads", initial.connection.limit - 9)
		qb.query({query = "SELECT * FROM Bill"})
		local ok, err = pcall(qb.query, {query = "SELECT * FROM Bill"})
		assert(not ok and err.code == "rate_limited" and string.find(tostring(err), "reads", 1, true), tostring(err))
		assert(not pcall(qb.getPdf, {entity = "Estimate", id = "4", path = "again.pdf"}))
		assert(not pcall(qb.downloadAttachment, {id = "9", path = "again.bin"}))
		assert(#requests == 10, "an exhausted budget must not reach QuickBooks")
	end,
}
