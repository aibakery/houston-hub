return {
	scenario = {
		publisher = {client_id = "fixture-client", client_secret = "fixture-secret"},
		config = {}, auth_method = "intuit", auth_config = {},
		facts = {realm_id = "9341453000000001"},
	},
	configure = function()
		requests = {}
		status = 200
		payload = "{}"
		responseHeaders = {}
		document = {status = 200, body = ""}
		fs = fixture.files()
		http = {request = function(req)
			table.insert(requests, req)
			if string.find(req.url, "https://financialdocument.platform.intuit.com/", 1, true) == 1 then
				return fixture.operation({statusCode = document.status, headers = {["content-type"] = {"application/pdf"}}, body = fixture.reader(document.body)})
			end
			return fixture.operation({statusCode = status, headers = responseHeaders, body = fixture.reader(payload)})
		end}
	end,
	run = function(qb)
		local API = "https://quickbooks.api.intuit.com/v3/company/9341453000000001"
		local function last() return requests[#requests] end
		local function rejected(call, expected)
			local before = #requests
			local ok, err = pcall(call)
			assert(not ok and string.find(tostring(err), expected, 1, true), "wrong validation error: " .. tostring(err))
			assert(#requests == before, "invalid input reached QuickBooks")
		end

		local names = {}
		for exported in qb do if exported ~= "help" then table.insert(names, exported) end end
		table.sort(names)
		assert(table.concat(names, ",") == "downloadAttachment,get,getChanges,getCompanyInfo,getPdf,getPreferences,getReport,query", "wrong read surface: " .. table.concat(names, ","))
		assert(#requests == 0, "initialization reached QuickBooks")

		payload = '{"CompanyInfo":{"Id":"9341453000000001","CompanyName":"Acme Books","Country":"US"},"time":"2026-12-17T08:00:00-08:00"}'
		assert(qb.getCompanyInfo().CompanyInfo.CompanyName == "Acme Books")
		assert(last().method == "GET" and last().url == API .. "/companyinfo/9341453000000001?minorversion=75" and last().body == nil, last().url)
		assert(last().headers.Accept[1] == "application/json" and last().headers.Authorization == nil)

		payload = '{"Preferences":{"CurrencyPrefs":{"MultiCurrencyEnabled":false}}}'
		assert(qb.getPreferences().Preferences.CurrencyPrefs.MultiCurrencyEnabled == false)
		assert(last().url == API .. "/preferences?minorversion=75", last().url)

		payload = '{"QueryResponse":{"Invoice":[{"Id":"130","DocNumber":"1037","Balance":120.5},{"Id":"131","Balance":0}],"startPosition":1,"maxResults":2},"time":"2026-12-17T08:00:00-08:00"}'
		local page = qb.query({query = "SELECT * FROM Invoice WHERE CustomerRef = '58' AND DocNumber LIKE 'A&B%' MAXRESULTS 2"})
		assert(#page.QueryResponse.Invoice == 2 and page.QueryResponse.Invoice[1].Id == "130" and page.QueryResponse.startPosition == 1)
		assert(last().url == API .. "/query?query=SELECT%20%2A%20FROM%20Invoice%20WHERE%20CustomerRef%20%3D%20%2758%27%20AND%20DocNumber%20LIKE%20%27A%26B%25%27%20MAXRESULTS%202&minorversion=75", last().url)
		payload = '{"QueryResponse":{},"time":"2026-12-17T08:00:00-08:00"}'
		local empty = qb.query({query = "  select * from Vendor where Active = false"})
		assert(empty.QueryResponse.Vendor == nil and next(empty.QueryResponse) == nil, "an empty page must stay QuickBooks' empty QueryResponse")
		payload = '{"QueryResponse":{"totalCount":42}}'
		assert(qb.query({query = "SELECT COUNT(*) FROM Customer"}).QueryResponse.totalCount == 42)

		payload = '{"Invoice":{"Id":"130","SyncToken":"3","Line":[]},"time":"2026-12-17T08:00:00-08:00"}'
		assert(qb.get({entity = "Invoice", id = "130"}).Invoice.SyncToken == "3")
		assert(last().url == API .. "/invoice/130?minorversion=75", last().url)
		payload = '{"TaxCode":{"Id":"TAX","Name":"TAX"}}'
		assert(qb.get({entity = "TaxCode", id = "TAX"}).TaxCode.Id == "TAX")
		assert(last().url == API .. "/taxcode/TAX?minorversion=75")
		payload = '{"CreditCardPaymentTxn":{"Id":"77"}}'
		assert(qb.get({entity = "CreditCardPayment", id = "77"}).CreditCardPaymentTxn.Id == "77")
		assert(last().url == API .. "/creditcardpayment/77?minorversion=75")
		payload = '{"Class":{"Id":"5000000000000005250"}}'
		assert(qb.get({entity = "Class", id = "5000000000000005250"}).Class.Id == "5000000000000005250", "IDs beyond 2^53 must stay strings")

		payload = '{"TaxClassification":{"Id":"EUC-01010101-V1-00100000","Code":"EUC-01010101"}}'
		assert(qb.get({entity = "TaxClassification", id = "EUC-01010101-V1-00100000"}).TaxClassification.Code == "EUC-01010101")
		assert(last().url == API .. "/taxclassification/EUC-01010101-V1-00100000?minorversion=75", last().url)

		payload = '{"Header":{"ReportName":"ProfitAndLoss","Option":[{"Name":"NoReportData","Value":"false"}]},"Columns":{"Column":[]},"Rows":{"Row":[{"type":"Section","Rows":{"Row":[]}}]}}'
		local report = qb.getReport({report = "ProfitAndLoss", params = {start_date = "2026-07-01", end_date = "2026-09-30", summarize_column_by = "Month", accounting_method = "Cash", class = "5,6"}})
		assert(report.Header.ReportName == "ProfitAndLoss" and report.Rows.Row[1].type == "Section")
		assert(last().url == API .. "/reports/ProfitAndLoss?accounting_method=Cash&class=5%2C6&end_date=2026-09-30&start_date=2026-07-01&summarize_column_by=Month&minorversion=75", last().url)
		qb.getReport({report = "AgedReceivables"})
		assert(last().url == API .. "/reports/AgedReceivables?minorversion=75", last().url)
		qb.getReport({report = "TaxSummary", params = {agency_id = 3, qzurl = true}})
		assert(last().url == API .. "/reports/TaxSummary?agency_id=3&qzurl=true&minorversion=75", last().url)

		payload = '{"CDCResponse":[{"QueryResponse":[{"Customer":[{"Id":"58","DisplayName":"Acme"},{"domain":"QBO","status":"Deleted","Id":"979"}],"startPosition":1,"maxResults":2},{}]}],"time":"2026-12-17T08:00:00-08:00"}'
		local changes = qb.getChanges({entities = {"Invoice", "Customer", "Invoice"}, changedSince = "2026-12-01T00:00:00-08:00"})
		assert(changes.CDCResponse[1].QueryResponse[1].Customer[2].status == "Deleted")
		assert(last().url == API .. "/cdc?entities=Customer,Invoice&changedSince=2026-12-01T00%3A00%3A00-08%3A00&minorversion=75", last().url)

		payload = "%PDF-1.4 invoice" .. string.char(0, 255)
		responseHeaders = {["content-type"] = {"application/pdf"}}
		local pdf = qb.getPdf({entity = "Invoice", id = "130"})
		assert(pdf.path == "invoice-130.pdf" and pdf.size == 18 and type(pdf.url) == "string", json.encode(pdf))
		assert(last().url == API .. "/invoice/130/pdf?minorversion=75" and last().headers.Accept[1] == "application/pdf", last().url)
		local file = fs.open("invoice-130.pdf", "r")
		assert(await(file:readAll()) == "%PDF-1.4 invoice" .. string.char(0, 255), "PDF bytes changed")
		file:close()
		assert(qb.getPdf({entity = "PurchaseOrder", id = "12", path = "orders/po-12.pdf"}).path == "orders/po-12.pdf")
		assert(last().url == API .. "/purchaseorder/12/pdf?minorversion=75")
		responseHeaders = {}

		local LINK = "https://financialdocument.platform.intuit.com/v2/no-user-cred/documents/c5225ea3-77c7-4b39-8c26-8bcdc73c578c/sources/1?realmId=9341453000000001&user-auth-info=signed%2Bticket"
		payload = json.encode({Attachable = {Id = "1000000011", FileName = "Acme receipt.PDF", ContentType = "application/pdf", TempDownloadUri = LINK}})
		document.body = "%PDF-1.4 receipt" .. string.char(0, 255)
		local before = #requests
		local saved = qb.downloadAttachment({id = "1000000011"})
		assert(saved.path == "attachable-1000000011.PDF" and saved.size == 18 and type(saved.url) == "string", json.encode(saved))
		assert(saved.FileName == "Acme receipt.PDF" and saved.ContentType == "application/pdf", json.encode(saved))
		assert(#requests == before + 2 and requests[before + 1].url == API .. "/attachable/1000000011?minorversion=75", requests[before + 1].url)
		assert(last().method == "GET" and last().url == LINK and (last().headers == nil or last().headers.Authorization == nil), "the download must use QuickBooks' signed link unchanged")
		local attachment = fs.open("attachable-1000000011.PDF", "r")
		assert(await(attachment:readAll()) == "%PDF-1.4 receipt" .. string.char(0, 255), "attachment bytes changed")
		await(attachment:close())
		payload = json.encode({Attachable = {Id = "1000000012", TempDownloadUri = LINK}})
		assert(qb.downloadAttachment({id = "1000000012", path = "receipts/acme.pdf"}).path == "receipts/acme.pdf")
		assert(qb.downloadAttachment({id = "1000000012"}).path == "attachable-1000000012", "a file without a name keeps no extension")

		local function refusedDownload(record, expected)
			payload = json.encode({Attachable = record})
			local count = #requests
			local ok, err = pcall(qb.downloadAttachment, {id = record.Id, path = "refused.bin"})
			assert(not ok and string.find(tostring(err), expected, 1, true), tostring(err))
			assert(#requests == count + 1, "only the Attachable read may reach QuickBooks")
			assert(not pcall(function() await(fs.stat("refused.bin")) end), "a refused download created a file")
		end
		refusedDownload({Id = "1000000013", Note = "Paid by card"}, "has no file")
		refusedDownload({Id = "1000000014", TempDownloadUri = "https://evil.test/v2/no-user-cred/documents/x/sources/1"}, "download link outside")
		refusedDownload({Id = "1000000015", TempDownloadUri = "https://financialdocument.platform.intuit.com.evil.test/v2/no-user-cred/documents/x/sources/1"}, "download link outside")
		payload = json.encode({Attachable = {Id = "1000000016", TempDownloadUri = LINK}})
		document.status, document.body = 403, '{"error":"expired"}'
		local previous = fs.open("kept.pdf", "w")
		previous:write("previous file")
		await(previous:close())
		assert(not pcall(qb.downloadAttachment, {id = "1000000016", path = "kept.pdf"}), "a failed download was reported as success")
		local kept = fs.open("kept.pdf", "r")
		assert(await(kept:readAll()) == "previous file", "a failed download replaced the file")
		await(kept:close())

		rejected(function() qb.get({entity = "Batch", id = "1"}) end, "help.functions.get.inputSchema/entity")
		rejected(function() qb.get({entity = "invoice", id = "1"}) end, "help.functions.get.inputSchema/entity")
		rejected(function() qb.get({entity = "Invoice", id = "../preferences"}) end, "help.functions.get.inputSchema/id")
		rejected(function() qb.get({entity = "Invoice", id = 130}) end, "help.functions.get.inputSchema/id")
		rejected(function() qb.get({entity = "Invoice", id = "TAX"}) end, "id must be a QuickBooks Invoice ID")
		rejected(function() qb.get({entity = "TaxCode", id = "TA/X"}) end, "help.functions.get.inputSchema/id")
		rejected(function() qb.get({entity = "TaxCode", id = "T-1"}) end, "id must be a QuickBooks TaxCode ID")
		rejected(function() qb.get({entity = "TaxClassification", id = "EUC/../1"}) end, "help.functions.get.inputSchema/id")
		rejected(function() qb.query({query = "DELETE FROM Invoice"}) end, "query must be one SELECT statement")
		rejected(function() qb.query({query = "SELECT * FROM Invoice WHERE Memo = '" .. string.rep("x", 4000) .. "'"}) end, "help.functions.query.inputSchema/query")
		rejected(function() qb.query({}) end, '"query" is a required property')
		rejected(function() qb.getReport({report = "Payroll"}) end, "help.functions.getReport.inputSchema/report")
		rejected(function() qb.getReport({report = "BalanceSheet", params = {minorversion = "4"}}) end, "snake_case")
		rejected(function() qb.getReport({report = "BalanceSheet", params = {["start_date&x"] = "1"}}) end, "help.functions.getReport.inputSchema/params")
		rejected(function() qb.getReport({report = "BalanceSheet", params = {customer = {"1"}}}) end, "help.functions.getReport.inputSchema/params/customer")
		rejected(function() qb.getChanges({entities = {}, changedSince = "2026-12-01"}) end, "help.functions.getChanges.inputSchema/entities")
		rejected(function() qb.getChanges({entities = {"TaxCode"}, changedSince = "2026-12-01"}) end, "help.functions.getChanges.inputSchema/entities/0")
		rejected(function() qb.getChanges({entities = {"Invoice"}, changedSince = "yesterday"}) end, "help.functions.getChanges.inputSchema/changedSince")
		rejected(function() qb.getPdf({entity = "Bill", id = "1"}) end, "help.functions.getPdf.inputSchema/entity")
		rejected(function() qb.getPdf({entity = "Invoice", id = "1", path = ""}) end, "help.functions.getPdf.inputSchema/path")
		rejected(function() qb.downloadAttachment({id = "../1"}) end, "help.functions.downloadAttachment.inputSchema/id")
		rejected(function() qb.downloadAttachment({id = "1", path = ""}) end, "help.functions.downloadAttachment.inputSchema/path")
	end,
}
