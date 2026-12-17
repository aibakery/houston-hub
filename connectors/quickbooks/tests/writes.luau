return {
	scenario = {
		publisher = {client_id = "fixture-client", client_secret = "fixture-secret"},
		access = {data = "write"}, config = {}, auth_method = "intuit", auth_config = {},
		facts = {realm_id = "9341453000000001"},
	},
	configure = function()
		requests = {}
		bodies = {}
		status = 200
		payload = "{}"
		fs = fixture.files()
		http = {request = function(req)
			table.insert(requests, req)
			table.insert(bodies, if req.body == nil then "" elseif type(req.body) == "string" then req.body else await(req.body:readAll()))
			return fixture.operation({statusCode = status, headers = {}, body = fixture.reader(payload)})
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
		assert(table.concat(names, ",") == "create,downloadAttachment,get,getChanges,getCompanyInfo,getPdf,getPreferences,getReport,query,update,uploadAttachment", "wrong write surface: " .. table.concat(names, ","))

		-- manifest.luau pins the same list to the write routes.
		local WRITABLE = {"Account", "Attachable", "Bill", "BillPayment", "Budget", "Class", "CompanyCurrency", "CreditCardPayment", "CreditMemo", "Customer", "Department", "Deposit", "Employee", "Estimate", "InventoryAdjustment", "Invoice", "Item", "JournalEntry", "Payment", "PaymentMethod", "Purchase", "PurchaseOrder", "RefundReceipt", "SalesReceipt", "Term", "TimeActivity", "Transfer", "Vendor", "VendorCredit"}
		payload = "{}"
		for _, entity in WRITABLE do
			qb.create({entity = entity, body = {}})
			assert(requests[#requests].url == "https://quickbooks.api.intuit.com/v3/company/9341453000000001/" .. string.lower(entity) .. "?minorversion=75")
		end
		for _, entity in {"ChangeOrder", "CustomerType", "JournalCode", "RecurringTransaction", "ReimburseCharge", "TaxAgency", "TaxClassification", "TaxCode", "TaxPayment", "TaxRate"} do
			assert(not pcall(qb.create, {entity = entity, body = {}}) and not pcall(qb.update, {entity = entity, body = {Id = "1", SyncToken = "0"}}), entity .. " must stay read-only")
		end
		assert(#requests == #WRITABLE, "a read-only entity reached QuickBooks")
		requests, bodies = {}, {}

		payload = '{"Invoice":{"Id":"130","SyncToken":"0","DocNumber":"1037"},"time":"2026-12-17T08:00:00-08:00"}'
		local invoice = {CustomerRef = {value = "58"}, Line = {{DetailType = "SalesItemLineDetail", Amount = 1500, SalesItemLineDetail = {ItemRef = {value = "1"}}}}}
		assert(qb.create({entity = "Invoice", body = invoice, requestId = "invoice-acme-1"}).Invoice.Id == "130")
		assert(last().method == "POST" and last().url == API .. "/invoice?requestid=invoice-acme-1&minorversion=75", last().url)
		assert(last().headers["Content-Type"][1] == "application/json" and last().headers.Accept[1] == "application/json" and last().headers.Authorization == nil)
		assert(sent().CustomerRef.value == "58" and sent().Line[1].Amount == 1500 and sent().Id == nil)
		qb.create({entity = "Customer", body = {DisplayName = "Acme Corp"}})
		assert(last().url == API .. "/customer?minorversion=75" and sent().DisplayName == "Acme Corp", last().url)

		payload = '{"Purchase":{"Id":"212","SyncToken":"2"}}'
		assert(qb.update({entity = "Purchase", body = {Id = "212", SyncToken = "1", PrivateNote = "Software"}}).Purchase.SyncToken == "2")
		assert(last().url == API .. "/purchase?minorversion=75" and sent().sparse == true and sent().Id == "212" and sent().PrivateNote == "Software", last().url)
		local full = {Id = "58", SyncToken = "4", Name = "Office", AccountType = "Expense"}
		qb.update({entity = "Account", body = full, sparse = false, requestId = "acct-58-rename"})
		assert(last().url == API .. "/account?requestid=acct-58-rename&minorversion=75" and sent().sparse == false and full.sparse == nil, "caller body was modified or sparse ignored")

		local file = fs.open("receipt.pdf", "w")
		file:write("%PDF-1.4 receipt")
		await(file:close())
		payload = '{"AttachableResponse":[{"Attachable":{"Id":"100000000004190865","FileName":"Acme receipt.pdf"}}]}'
		local uploaded = qb.uploadAttachment({path = "receipt.pdf", contentType = "application/pdf", fileName = "Acme receipt.pdf", attachTo = {entity = "Bill", id = "146"}, note = "From Acme", requestId = "upload-1"})
		assert(uploaded.AttachableResponse[1].Attachable.Id == "100000000004190865")
		assert(last().url == API .. "/upload?requestid=upload-1&minorversion=75", last().url)
		local form = bodies[#bodies]
		assert(tonumber(last().headers["Content-Length"][1]) == #form, "Content-Length " .. last().headers["Content-Length"][1] .. " does not match the " .. #form .. " bytes sent")
		local boundary = string.match(last().headers["Content-Type"][1], "^multipart/form%-data; boundary=(.+)$")
		assert(boundary and string.find(form, 'name="file_content_01"; filename="Acme receipt.pdf"\r\nContent-Type: application/pdf\r\n\r\n%PDF-1.4 receipt\r\n', 1, true))
		local _, header = string.find(form, 'name="file_metadata_01"\r\nContent-Type: application/json\r\n\r\n', 1, true)
		local finish = string.find(form, "\r\n--" .. boundary, header, true)
		local metadata = json.decode(string.sub(form, header + 1, finish - 1))
		assert(metadata.FileName == "Acme receipt.pdf" and metadata.ContentType == "application/pdf" and metadata.Note == "From Acme")
		assert(metadata.AttachableRef[1].EntityRef.type == "Bill" and metadata.AttachableRef[1].EntityRef.value == "146")
		qb.uploadAttachment({path = "receipt.pdf", contentType = "application/pdf"})
		assert(tonumber(last().headers["Content-Length"][1]) == #bodies[#bodies] and string.find(bodies[#bodies], 'filename="receipt.pdf"', 1, true))
		payload = '{"AttachableResponse":[{"Fault":{"Error":[{"Message":"Invalid Uploaded File","code":"6041"}],"type":"ValidationFault"}}]}'
		local ok, err = pcall(qb.uploadAttachment, {path = "receipt.pdf", contentType = "application/pdf"})
		assert(not ok and string.find(tostring(err), "6041 Invalid Uploaded File", 1, true), tostring(err))

		status, payload = 503, ""
		ok, err = pcall(qb.create, {entity = "Bill", body = {VendorRef = {value = "56"}}})
		assert(not ok and string.find(tostring(err), "may have been applied", 1, true) and string.find(tostring(err), '"retryable":false', 1, true), tostring(err))
		ok, err = pcall(qb.create, {entity = "Bill", body = {VendorRef = {value = "56"}}, requestId = "bill-1"})
		assert(not ok and string.find(tostring(err), "same requestId", 1, true) and string.find(tostring(err), '"retryable":true', 1, true), tostring(err))
		status = 200

		rejected(function() qb.create({entity = "Invoice", body = {Id = "130", CustomerRef = {value = "58"}}}) end, "must not have an Id")
		rejected(function() qb.create({entity = "Invoice", body = {CustomerRef = {value = "58"}, EmailStatus = "NeedToSend", BillEmail = {Address = "a@example.com"}}}) end, "NeedToSend is refused")
		rejected(function() qb.update({entity = "Estimate", body = {Id = "4", SyncToken = "0", EmailStatus = "NeedToSend"}}) end, "NeedToSend is refused")
		for _, entity in {"Batch", "Query", "Preferences", "CompanyInfo", "TaxCode", "TaxService", "Upload", "invoice"} do
			rejected(function() qb.create({entity = entity, body = {}}) end, "help.functions.create.inputSchema/entity")
		end
		rejected(function() qb.create({entity = "Invoice", body = {{CustomerRef = {value = "58"}}}}) end, "help.functions.create.inputSchema/body")
		rejected(function() qb.create({entity = "Invoice", body = {}, requestId = "x&operation=delete"}) end, "help.functions.create.inputSchema/requestId")
		rejected(function() qb.create({entity = "Invoice", body = {}, requestId = string.rep("a", 51)}) end, "help.functions.create.inputSchema/requestId")
		rejected(function() qb.update({entity = "Invoice", body = {SyncToken = "1"}}) end, '"Id" is a required property')
		rejected(function() qb.update({entity = "Invoice", body = {Id = "130"}}) end, "SyncToken")
		rejected(function() qb.update({entity = "Invoice", body = {Id = "130", SyncToken = 1}}) end, "SyncToken")
		rejected(function() qb.update({entity = "InventoryAdjustment", body = {Id = "5", SyncToken = "0"}, sparse = false}) end, "only sparse updates")
		rejected(function() qb.uploadAttachment({path = "receipt.pdf", contentType = "application/zip"}) end, "help.functions.uploadAttachment.inputSchema/contentType")
		rejected(function() qb.uploadAttachment({path = "receipt.pdf", contentType = "application/pdf", fileName = 'a"b.pdf'}) end, "fileName must be")
		rejected(function() qb.uploadAttachment({path = "receipt.pdf", contentType = "application/pdf", attachTo = {entity = "Bill", id = "../1"}}) end, "help.functions.uploadAttachment.inputSchema/attachTo/id")
	end,
}
