return {
	scenario = {
		publisher = {client_id = "houston-client", client_secret = "houston-secret"},
		config = {own_app = true, client_id = "dev-client", client_secret = "dev-secret"},
		access = {data = "write"},
		auth_method = "sandbox", auth_config = {},
		facts = {realm_id = "9130357426981234"},
	},
	configure = function()
		requests = {}
		http = {request = function(req)
			table.insert(requests, req)
			return fixture.operation({statusCode = 200, headers = {}, body = fixture.reader('{"Invoice":{"Id":"1"}}')})
		end}
	end,
	run = function(qb)
		assert(qb.get({entity = "Invoice", id = "1"}).Invoice.Id == "1")
		assert(requests[1].url == "https://sandbox-quickbooks.api.intuit.com/v3/company/9130357426981234/invoice/1?minorversion=75", requests[1].url)
		qb.update({entity = "Vendor", body = {Id = "56", SyncToken = "2", Active = false}})
		assert(requests[#requests].method == "POST" and requests[#requests].url == "https://sandbox-quickbooks.api.intuit.com/v3/company/9130357426981234/vendor?minorversion=75", requests[#requests].url)
	end,
}
