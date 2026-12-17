return {
	scenario = {
		publisher = {client_id = "fixture-client", client_secret = "fixture-secret"},
		access = {data = "full"}, config = {}, auth_method = "intuit", auth_config = {},
		facts = {realm_id = "9341453000000001"},
	},
	configure = function()
		requests = {}
		bodies = {}
		payloads = {}
		http = {request = function(req)
			table.insert(requests, req)
			table.insert(bodies, if type(req.body) == "string" then req.body else "")
			return fixture.operation({statusCode = 200, headers = {}, body = fixture.reader(table.remove(payloads, 1) or "{}")})
		end}
	end,
	run = function(qb)
		local API = "https://quickbooks.api.intuit.com/v3/company/9341453000000001"
		local function last() return requests[#requests] end
		local function sent() return json.decode(bodies[#bodies]) end
		local function rejected(call, expected)
			local before = #requests
			local ok, err = pcall(call)
			assert(not ok and string.find(tostring(err), expected, 1, true), "wrong validation error: " .. tostring(err))
			assert(#requests == before, "invalid input reached QuickBooks")
		end
		local names = {}
		for exported in qb do if exported ~= "help" then table.insert(names, exported) end end
		table.sort(names)
		assert(table.concat(names, ",") == "create,delete,downloadAttachment,get,getChanges,getCompanyInfo,getPdf,getPreferences,getReport,query,update,uploadAttachment,void", table.concat(names, ","))

		payloads = {'{"Invoice":{"status":"Deleted","domain":"QBO","Id":"130"}}'}
		assert(qb.delete({entity = "Invoice", id = "130", syncToken = "2", requestId = "del-130"}).Invoice.status == "Deleted")
		assert(last().method == "POST" and last().url == API .. "/invoice?operation=delete&requestid=del-130&minorversion=75", last().url)
		assert(sent().Id == "130" and sent().SyncToken == "2" and sent().sparse == nil)

		local before = houston.rateLimit.get("reads").connection.used
		payloads = {'{"Transfer":{"Id":"9","SyncToken":"3","Amount":120,"FromAccountRef":{"value":"35"},"ToAccountRef":{"value":"36"}}}', '{"Transfer":{"status":"Deleted","Id":"9"}}'}
		qb.delete({entity = "Transfer", id = "9", syncToken = "3"})
		assert(requests[#requests - 1].method == "GET" and requests[#requests - 1].url == API .. "/transfer/9?minorversion=75")
		assert(last().url == API .. "/transfer?operation=delete&minorversion=75" and sent().Amount == 120 and sent().FromAccountRef.value == "35", last().url)
		assert(houston.rateLimit.get("reads").connection.used == before + 1, "reading the record first counts one read")
		payloads = {'{"CreditCardPaymentTxn":{"Id":"77","SyncToken":"0","Amount":50}}', "{}"}
		qb.delete({entity = "CreditCardPayment", id = "77", syncToken = "0"})
		assert(last().url == API .. "/creditcardpayment?operation=delete&minorversion=75" and sent().Amount == 50)
		payloads = {'{"Attachable":{"Id":"100000000004190865","SyncToken":"1","FileName":"a.pdf"}}'}
		local count = #requests
		local ok, err = pcall(qb.delete, {entity = "Attachable", id = "100000000004190865", syncToken = "0"})
		assert(not ok and string.find(tostring(err), "syncToken is stale", 1, true) and #requests == count + 1, "a stale delete must stop after the read")

		payloads = {'{"Invoice":{"Id":"129","SyncToken":"1","PrivateNote":"Voided"}}'}
		assert(qb.void({entity = "Invoice", id = "129", syncToken = "0"}).Invoice.PrivateNote == "Voided")
		assert(last().url == API .. "/invoice?operation=void&minorversion=75" and sent().Id == "129" and sent().sparse == nil, last().url)
		for entity, segment in {Payment = "payment", SalesReceipt = "salesreceipt", BillPayment = "billpayment"} do
			qb.void({entity = entity, id = "33", syncToken = "1", requestId = "void-33"})
			assert(last().url == API .. "/" .. segment .. "?operation=update&include=void&requestid=void-33&minorversion=75", last().url)
			assert(sent().Id == "33" and sent().SyncToken == "1" and sent().sparse == true)
		end

		rejected(function() qb.delete({entity = "Customer", id = "58", syncToken = "0"}) end, "help.functions.delete.inputSchema/entity")
		rejected(function() qb.delete({entity = "Account", id = "1", syncToken = "0"}) end, "help.functions.delete.inputSchema/entity")
		rejected(function() qb.delete({entity = "Invoice", id = "130"}) end, '"syncToken" is a required property')
		rejected(function() qb.delete({entity = "Invoice", id = "130", syncToken = "2", requestId = "a b"}) end, "help.functions.delete.inputSchema/requestId")
		rejected(function() qb.void({entity = "Bill", id = "1", syncToken = "0"}) end, "help.functions.void.inputSchema/entity")
		rejected(function() qb.void({entity = "Purchase", id = "1", syncToken = "0"}) end, "help.functions.void.inputSchema/entity")
		rejected(function() qb.void({entity = "CreditMemo", id = "1", syncToken = "0"}) end, "help.functions.void.inputSchema/entity")
	end,
}
