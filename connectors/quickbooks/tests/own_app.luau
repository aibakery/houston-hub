return {
	scenario = {
		publisher = {client_id = "houston-client", client_secret = "houston-secret"},
		config = {own_app = true, client_id = "own-client", client_secret = "own-secret"},
		access = {data = "write"},
		auth_method = "own_app", auth_config = {},
		facts = {realm_id = "123145812345678"},
	},
	configure = function()
		requests = {}
		http = {request = function(req)
			table.insert(requests, req)
			return fixture.operation({statusCode = 200, headers = {}, body = fixture.reader('{"QueryResponse":{"Customer":[{"Id":"1"}]}}')})
		end}
	end,
	run = function(qb)
		assert(qb.query({query = "SELECT * FROM Customer"}).QueryResponse.Customer[1].Id == "1")
		assert(requests[1].url == "https://quickbooks.api.intuit.com/v3/company/123145812345678/query?query=SELECT%20%2A%20FROM%20Customer&minorversion=75", requests[1].url)
		assert(requests[1].headers.Authorization == nil)
		qb.update({entity = "Vendor", body = {Id = "56", SyncToken = "2", Active = false}})
		assert(requests[#requests].method == "POST" and requests[#requests].url == "https://quickbooks.api.intuit.com/v3/company/123145812345678/vendor?minorversion=75", requests[#requests].url)
	end,
}
