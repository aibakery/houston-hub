-- QuickBooks Online Accounting API v3, minorversion 75. Arguments and results keep QuickBooks' native field names.
type Options = {[string]: any}

local MINOR_VERSION = "75"
local HOST = if auth.method == "sandbox" then "https://sandbox-quickbooks.api.intuit.com" else "https://quickbooks.api.intuit.com"
local MAX_QUERY = 4000

-- Entities read by ID, with their URL segment. Intuit's API reference, checked on 2026-12-17.
local READABLE: {[string]: string} = {
	Account = "account", Attachable = "attachable", Bill = "bill", BillPayment = "billpayment", Budget = "budget",
	ChangeOrder = "changeorder", Class = "class", CompanyCurrency = "companycurrency", CreditCardPayment = "creditcardpayment",
	CreditMemo = "creditmemo", Customer = "customer", CustomerType = "customertype", Department = "department",
	Deposit = "deposit", Employee = "employee", Estimate = "estimate", InventoryAdjustment = "inventoryadjustment",
	Invoice = "invoice", Item = "item", JournalCode = "journalcode", JournalEntry = "journalentry", Payment = "payment",
	PaymentMethod = "paymentmethod", Purchase = "purchase", PurchaseOrder = "purchaseorder",
	RecurringTransaction = "recurringtransaction", RefundReceipt = "refundreceipt", ReimburseCharge = "reimbursecharge",
	SalesReceipt = "salesreceipt", TaxAgency = "taxagency", TaxClassification = "taxclassification", TaxCode = "taxcode",
	TaxPayment = "taxpayment", TaxRate = "taxrate", Term = "term", TimeActivity = "timeactivity", Transfer = "transfer",
	Vendor = "vendor", VendorCredit = "vendorcredit",
}
local PDF = {"CreditMemo", "Estimate", "Invoice", "Payment", "PurchaseOrder", "RefundReceipt", "SalesReceipt"}
-- Change data capture covers every readable entity except these.
local NO_CHANGES = {JournalCode = true, TaxAgency = true, TaxClassification = true, TaxCode = true, TaxRate = true, TimeActivity = true}
local REPORTS = {
	"AccountList", "AgedPayableDetail", "AgedPayables", "AgedReceivableDetail", "AgedReceivables", "BalanceSheet", "CashFlow",
	"ClassSales", "CustomerBalance", "CustomerBalanceDetail", "CustomerIncome", "CustomerSales", "DepartmentSales",
	"FECReport", "GeneralLedger", "GeneralLedgerFR", "InventoryValuationDetail", "InventoryValuationSummary", "ItemSales",
	"JournalReport", "JournalReportFR", "ProfitAndLoss", "ProfitAndLossDetail", "TaxSummary", "TransactionList",
	"TransactionListByCustomer", "TransactionListByVendor", "TransactionListWithSplits", "TrialBalance", "TrialBalanceFR",
	"VendorBalance", "VendorBalanceDetail", "VendorExpenses",
}

local function sorted(set: {[string]: any}): {string}
	local out = {}
	for name in set do table.insert(out, name) end
	table.sort(out)
	return out
end
local ENTITY_NAMES = sorted(READABLE)
local CHANGE_NAMES = {}
for _, name in ENTITY_NAMES do
	if not NO_CHANGES[name] then table.insert(CHANGE_NAMES, name) end
end

local help = {
	text = [[quickbooks: one QuickBooks Online company, read-only. Arguments and results keep QuickBooks' PascalCase names,
and results are QuickBooks' JSON unchanged. IDs are strings; never convert them to numbers (some exceed 2^53).
Find records with query (QuickBooks' SELECT language), read one with get, and run reports with getReport.
Every request counts one against the connection's QuickBooks reads budget and Intuit's monthly read quota,
so prefer one query or report over many single reads. Intuit allows about 10 requests a second and 500 a
minute per company; keep parallel calls small.]],
	functions = {} :: {[string]: any},
	sections = {
		queries = [=[QuickBooks queries are one SELECT statement on one entity:
  SELECT * | COUNT(*) FROM Entity [WHERE field op value [AND ...]] [ORDERBY field [ASC|DESC]] [STARTPOSITION n] [MAXRESULTS n]
Operators: =, <, >, <=, >=, IN (...), LIKE with % as the only wildcard. Id accepts only = and IN.
There is no OR, JOIN, GROUP BY or arithmetic; run several queries instead.
Quote strings and dates with single quotes and escape a quote with a backslash: Name = 'Adam\'s'.
Dates are '2026-01-31' or '2026-01-31T09:30:00-08:00'; booleans are true and false.
References filter by ID, as in CustomerRef = '58'. List entities (Customer, Vendor, Account, Item and the like)
hide inactive rows unless you add Active IN (true, false).
Paging: STARTPOSITION is 1-based and MAXRESULTS is at most 1000 (default 100). Request the next page with
STARTPOSITION + MAXRESULTS until fewer rows come back; each page counts as one read.
Results: {QueryResponse = {<Entity> = {...}, startPosition, maxResults}}. An empty result has no entity key.
SELECT COUNT(*) returns QueryResponse.totalCount only.
Examples:
  SELECT * FROM Invoice WHERE Balance > '0' ORDERBY DueDate STARTPOSITION 1 MAXRESULTS 100
  SELECT * FROM Customer WHERE DisplayName LIKE 'Acme%'
  SELECT * FROM Purchase WHERE TxnDate >= '2026-01-01' AND TxnDate <= '2026-03-31'
  SELECT * FROM Attachable WHERE AttachableRef.EntityRef.Type = 'Invoice' AND AttachableRef.EntityRef.value = '95'
  SELECT * FROM ExchangeRate WHERE SourceCurrencyCode = 'EUR'
The response key for CreditCardPayment is CreditCardPaymentTxn.]=],
		reports = [[getReport returns QuickBooks' report JSON: Header (ReportName, StartPeriod, EndPeriod, Option),
Columns.Column (ColTitle, ColType) and Rows.Row. A row is either {type = "Data", ColData = {{value, id?}}} or
{type = "Section", Header, Rows, Summary}; every value is a string. Header.Option NoReportData = "true" means empty.
Parameters keep Intuit's snake_case names and take strings:
  start_date, end_date ('YYYY-MM-DD'), or date_macro ('This Month', 'Last Fiscal Year', 'This Fiscal Year-to-date', ...);
  accounting_method ('Cash' or 'Accrual'); summarize_column_by ('Total', 'Month', 'Quarter', 'Year', 'Customers',
  'Vendors', 'Classes', 'Departments', 'ProductsAndServices'); customer, vendor, item, class, department, account
  (comma-separated IDs); report_date for aging and balance reports; columns for detail reports; sort_order.
Report names in the URL differ from QuickBooks' titles: CustomerSales is Sales by Customer, ItemSales is Sales by
Product/Service, AgedReceivables and AgedPayables are the A/R and A/P aging summaries.
TaxSummary requires agency_id (a TaxAgency ID). French companies use TrialBalanceFR, GeneralLedgerFR and
JournalReportFR. Keep date ranges to about six months for detail reports.]],
		tax = [[US companies using automated sales tax keep tax on each transaction's TxnTaxDetail, with TaxCode
'TAX' or 'NON' on lines. Other regions use TaxCode and TaxRate records: query them (SELECT * FROM TaxCode)
and read TaxRateRef from each code's SalesTaxRateList or PurchaseTaxRateList. getPreferences tells which applies.]],
		multicurrency = [[When getPreferences shows CurrencyPrefs.MultiCurrencyEnabled, transactions carry CurrencyRef and
ExchangeRate, and amounts are in the transaction currency; Home* fields hold the home-currency amounts.
CompanyCurrency lists the currencies in use; query ExchangeRate for rates.]],
		budget = [[Every request counts one against the connection's QuickBooks reads budget, set by the connection's
admin, and against Intuit's monthly read quota for the whole Houston app. A query page, a report, a change
feed and a PDF each count once. When the budget is exhausted, calls fail with rate_limited until the window
resets. Prefer filtered queries with MAXRESULTS up to 1000, reports and getChanges over many single reads.]],
		errors = [[Failures report QuickBooks' HTTP status, fault type, error code and Intuit's transaction ID
(request_id), never record contents. Common codes: 610 object not found, 2030 invalid ID, 4000 and 4001
query syntax, 3200 sign-in expired (reconnect), 3100 or 403 missing permission, 6190 company subscription
inactive, 429 throttled (details.retry_after seconds, otherwise 60). 5xx and 429 are retryable.]],
	},
}
local exports: {[string]: any} = {help = help}

local function realm(): string
	local value = auth.facts and auth.facts.realm_id
	assert(type(value) == "string" and string.match(value, "^%d+$"), "This connection has no QuickBooks company; reconnect it")
	return value
end

local function header(response: HttpResponse, name: string): string?
	local values = response.headers[name]
	return if values then values[1] else nil
end

local function bounded(value: any, limit: number): string?
	if type(value) ~= "string" or value == "" then return nil end
	return string.sub(value, 1, limit)
end

-- QuickBooks answers {Fault={Error={{Message, Detail, code}}, type}}; its gateway answers the same in
-- lowercase ({fault={error={{message, detail, code}}, type}}), and a 200 may still carry a Fault.
-- Messages keep Intuit's generic text and codes, never record contents; query syntax details echo
-- only the caller's own statement.
local function fault(body: any): any
	if type(body) ~= "table" then return nil end
	local found = body.Fault or body.fault
	return if type(found) == "table" then found else nil
end

local function fail(operation: string, response: HttpResponse, body: any): never
	local status = response.statusCode
	local found = fault(body)
	local kind = if found then bounded(found.type, 40) else nil
	local codes: {string} = {}
	local parts: {string} = {}
	local errors = if found then (found.Error or found.error) else nil
	if type(errors) == "table" then
		for _, item in errors do
			if type(item) == "table" and #parts < 3 then
				local code = bounded(item.code, 12)
				local text = bounded(item.Message or item.message, 120)
				if code then table.insert(codes, code) end
				local part = table.concat({code or "", text or ""}, " ")
				if code == "4000" or code == "4001" then
					local detail = bounded(item.Detail or item.detail, 200)
					if detail then part ..= ": " .. detail end
				end
				table.insert(parts, part)
			end
		end
	end
	local message = "QuickBooks HTTP " .. tostring(status)
	if kind then message ..= " " .. kind end
	if #parts > 0 then message ..= ": " .. table.concat(parts, "; ") end
	local retryAfter: number? = nil
	if status == 429 then
		retryAfter = tonumber(header(response, "retry-after") or "") or 60
		message ..= "; retry after " .. tostring(retryAfter) .. "s"
	end
	return houston.fail({
		operation = operation, layer = "upstream", upstream_status = status,
		retryable = status == 429 or status >= 500, message = message,
		request_id = header(response, "intuit_tid"),
		details = {fault_type = kind, codes = codes, retry_after = retryAfter},
	})
end

-- Every read is charged to the connection's budget before it reaches QuickBooks.
local function read(path: string, query: string?): HttpResponse
	local target = HOST .. "/v3/company/" .. realm() .. path .. "?" .. (if query then query .. "&" else "") .. "minorversion=" .. MINOR_VERSION
	houston.rateLimit.consume("reads")
	return await(http.request({method = "GET", url = target, headers = {Accept = {"application/json"}}}))
end

local function failResponse(operation: string, response: HttpResponse): never
	local prefix = await(response.body:readPrefix(4096))
	response.body:close()
	local ok, body = pcall(json.decode, prefix)
	return fail(operation, response, if ok then body else nil)
end

local function decode(operation: string, response: HttpResponse): any
	if response.statusCode ~= 200 then return failResponse(operation, response) end
	local body = json.decode(await(response.body:readAll()))
	if fault(body) then return fail(operation, response, body) end
	return body
end

local function name(value: any, field: string, allowed: {[string]: any}): string
	if type(value) ~= "string" or allowed[value] == nil then
		houston.invalidArgument(field .. " must be one of " .. table.concat(sorted(allowed), ", "))
	end
	return value
end

-- IDs are digits, except TaxCode's letter codes (TAX, NON) and TaxClassification's
-- hyphenated codes (EUC-01010101-V1-00100000).
local ID_FORMATS: {[string]: {pattern: string, hint: string}} = {
	TaxCode = {pattern = "^%w+$", hint = " (digits, or a code such as TAX)"},
	TaxClassification = {pattern = "^[%w%-]+$", hint = " such as EUC-01010101-V1-00100000"},
}
local function id(value: any, entity: string): string
	local format = ID_FORMATS[entity] or {pattern = "^%d+$", hint = " of digits"}
	if type(value) ~= "string" or #value > 40 or not string.match(value, format.pattern) then
		houston.invalidArgument("id must be a QuickBooks " .. entity .. " ID string" .. format.hint)
	end
	return value
end

local function options(value: any): Options
	if value ~= nil and type(value) ~= "table" then houston.invalidArgument("options must be a table") end
	return value or {}
end

local function set(list: {string}): {[string]: boolean}
	local out = {}
	for _, item in list do out[item] = true end
	return out
end
local PDF_SET = set(PDF)
local REPORT_SET = set(REPORTS)
local CHANGE_SET = set(CHANGE_NAMES)

local entitySchema = {type = "string", enum = ENTITY_NAMES, description = "Entity name in PascalCase."}
local idSchema = {type = "string", pattern = "^[0-9A-Za-z-]{1,40}$", description = "The record's Id, as a string."}

help.functions.getCompanyInfo = {
	description = "Read the connected company's CompanyInfo: name, addresses, country, fiscal year start and contact details.",
	args = {},
	inputSchema = {type = "object", properties = {}, additionalProperties = false, examples = {{}}},
	annotations = {readOnlyHint = true, openWorldHint = true},
}
function exports.getCompanyInfo(): any
	return decode("getCompanyInfo", read("/companyinfo/" .. realm()))
end

help.functions.getPreferences = {
	description = [[Read the company's Preferences: accounting (classes, departments, fiscal year), sales forms,
  multicurrency (CurrencyPrefs), tax and other settings. Check it before relying on optional features.]],
	args = {},
	inputSchema = {type = "object", properties = {}, additionalProperties = false, examples = {{}}},
	annotations = {readOnlyHint = true, openWorldHint = true},
}
function exports.getPreferences(): any
	return decode("getPreferences", read("/preferences"))
end

help.functions.query = {
	description = [[Run one QuickBooks SELECT statement (see help({section = "queries"})) and return its page as
  {QueryResponse = {<Entity> = {...}, startPosition, maxResults}}. Pages hold at most 1000 rows; each counts one read.]],
	inputSchema = {
		type = "object",
		properties = {query = {type = "string", minLength = 1, maxLength = MAX_QUERY, description = "One SELECT statement."}},
		required = {"query"},
		additionalProperties = false,
		examples = {{query = "SELECT * FROM Invoice WHERE Balance > '0' ORDERBY DueDate STARTPOSITION 1 MAXRESULTS 100"}},
	},
	annotations = {readOnlyHint = true, openWorldHint = true},
}
function exports.query(input: Options): any
	local statement = options(input).query
	if type(statement) ~= "string" or #statement > MAX_QUERY or not string.match(string.lower(statement), "^%s*select%s") then
		houston.invalidArgument("query must be one SELECT statement of at most 4000 characters")
	end
	return decode("query", read("/query", "query=" .. url.encode(statement)))
end

help.functions.get = {
	description = [[Read one record by entity and Id. Returns {<Entity> = {...}, time}; the record's SyncToken is
  what a later update needs. CreditCardPayment answers under CreditCardPaymentTxn. Use query to find Ids.]],
	inputSchema = {
		type = "object",
		properties = {entity = entitySchema, id = idSchema},
		required = {"entity", "id"},
		additionalProperties = false,
		examples = {{entity = "Invoice", id = "130"}, {entity = "TaxCode", id = "TAX"}} :: {any},
	},
	annotations = {readOnlyHint = true, openWorldHint = true},
}
function exports.get(input: Options): any
	local args = options(input)
	local entity = name(args.entity, "entity", READABLE)
	local recordId = id(args.id, entity)
	return decode("get", read("/" .. READABLE[entity] .. "/" .. recordId))
end

help.functions.getReport = {
	description = [[Run a QuickBooks report (see help({section = "reports"})). params keep Intuit's snake_case
  parameter names, such as start_date, end_date, date_macro, accounting_method and summarize_column_by.
  Returns QuickBooks' report JSON with Header, Columns and Rows.]],
	inputSchema = {
		type = "object",
		properties = {
			report = {type = "string", enum = REPORTS, description = "Report name as used in QuickBooks' API."},
			params = {
				type = "object",
				propertyNames = {pattern = "^[a-z][a-z0-9_]{0,39}$"},
				additionalProperties = {type = {"string", "number", "boolean"}},
				description = "Report parameters; values are sent as text.",
			},
		},
		required = {"report"},
		additionalProperties = false,
		examples = {
			{report = "ProfitAndLoss", params = {start_date = "2026-07-01", end_date = "2026-09-30", summarize_column_by = "Month"}},
			{report = "AgedReceivables"},
		} :: {any},
	},
	annotations = {readOnlyHint = true, openWorldHint = true},
}
function exports.getReport(input: Options): any
	local args = options(input)
	local report = name(args.report, "report", REPORT_SET)
	local params = args.params
	if params ~= nil and type(params) ~= "table" then houston.invalidArgument("params must be a table") end
	local fields: {string} = {}
	for key, value in params or {} do
		local kind = type(value)
		if type(key) ~= "string" or not string.match(key, "^[a-z][a-z0-9_]*$") or #key > 40 or key == "minorversion" then
			houston.invalidArgument("params keys must be Intuit's snake_case report parameter names")
		end
		if kind ~= "string" and kind ~= "number" and kind ~= "boolean" then
			houston.invalidArgument("params." .. key .. " must be a string, number or boolean")
		end
		table.insert(fields, url.encode(key) .. "=" .. url.encode(tostring(value)))
	end
	table.sort(fields)
	local query = if #fields > 0 then table.concat(fields, "&") else nil
	return decode("getReport", read("/reports/" .. report, query))
end

help.functions.getChanges = {
	description = [[List what changed since a time within the last 30 days (QuickBooks change data capture), for
  up to all of the named entities in one call. Returns {CDCResponse = {{QueryResponse = {{<Entity> = {...}}}}}}
  with full records; deleted ones carry status = "Deleted" and only Id. At most 1000 records come back per
  call, so narrow changedSince when you reach it. TaxCode, TaxRate, TaxAgency, JournalCode and TimeActivity
  are not tracked.]],
	inputSchema = {
		type = "object",
		properties = {
			entities = {type = "array", items = {type = "string", enum = CHANGE_NAMES}, minItems = 1, uniqueItems = true},
			changedSince = {type = "string", pattern = "^[0-9]{4}-[0-9]{2}-[0-9]{2}", description = "'2026-12-01' or '2026-12-01T09:00:00-08:00'."},
		},
		required = {"entities", "changedSince"},
		additionalProperties = false,
		examples = {{entities = {"Invoice", "Customer"}, changedSince = "2026-12-01T00:00:00-08:00"}},
	},
	annotations = {readOnlyHint = true, openWorldHint = true},
}
function exports.getChanges(input: Options): any
	local args = options(input)
	local entities = args.entities
	if type(entities) ~= "table" or #entities == 0 then
		houston.invalidArgument("entities must list at least one entity")
	end
	local seen: {[string]: boolean} = {}
	for _, entity in entities do
		seen[name(entity, "entities", CHANGE_SET)] = true
	end
	local since = args.changedSince
	if type(since) ~= "string" or #since > 40 or not string.match(since, "^%d%d%d%d%-%d%d%-%d%d[%dT:%.+%-Z]*$") then
		houston.invalidArgument("changedSince must be a date or date-time such as 2026-12-01T00:00:00-08:00")
	end
	return decode("getChanges", read("/cdc", "entities=" .. table.concat(sorted(seen), ",") .. "&changedSince=" .. url.encode(since)))
end

help.functions.getPdf = {
	description = [[Save the PDF QuickBooks renders for an Invoice, Estimate, CreditMemo, SalesReceipt, RefundReceipt,
  Payment or PurchaseOrder to a session file. Returns {path, size, url}; url is a short-lived download link.]],
	inputSchema = {
		type = "object",
		properties = {
			entity = {type = "string", enum = PDF},
			id = idSchema,
			path = {type = "string", minLength = 1, description = "Session file path; defaults to <entity>-<id>.pdf."},
		},
		required = {"entity", "id"},
		additionalProperties = false,
		examples = {{entity = "Invoice", id = "130", path = "invoice-130.pdf"}},
	},
	annotations = {readOnlyHint = true, openWorldHint = true},
}
function exports.getPdf(input: Options): any
	local args = options(input)
	local entity = name(args.entity, "entity", PDF_SET)
	local recordId = id(args.id, entity)
	local path = args.path or (string.lower(entity) .. "-" .. recordId .. ".pdf")
	if type(path) ~= "string" or path == "" then houston.invalidArgument("path must be a session file path") end
	local target = HOST .. "/v3/company/" .. realm() .. "/" .. READABLE[entity] .. "/" .. recordId .. "/pdf?minorversion=" .. MINOR_VERSION
	houston.rateLimit.consume("reads")
	local output = fs.open(path, "w")
	local ok, result = pcall(function()
		await(output)
		local response = await(http.request({
			method = "GET", url = target,
			headers = {Accept = {"application/pdf"}},
		}))
		local contentType = string.lower(header(response, "content-type") or "")
		if response.statusCode ~= 200 or not string.find(contentType, "application/pdf", 1, true) then
			failResponse("getPdf", response)
		end
		output:write(response.body)
		await(output:close())
		return {path = path, size = await(fs.stat(path)).size, url = await(fs.signedGetUrl(path))}
	end)
	if not ok then
		output:cancel()
		pcall(function() await(output:close()) end)
		error(result, 0)
	end
	return result
end

return exports
