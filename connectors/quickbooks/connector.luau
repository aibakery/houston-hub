-- QuickBooks Online Accounting API v3, minorversion 75. Arguments and results keep QuickBooks' native field names.
type Options = {[string]: any}

local MINOR_VERSION = "75"
local HOST = if auth.method == "sandbox" then "https://sandbox-quickbooks.api.intuit.com" else "https://quickbooks.api.intuit.com"
local DOCUMENTS = "https://financialdocument.platform.intuit.com/v2/no-user-cred/documents/"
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
local NO_CHANGES = {JournalCode = true, TaxAgency = true, TaxCode = true, TaxRate = true, TimeActivity = true}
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
	text = [[quickbooks: one QuickBooks Online company. Arguments and results keep QuickBooks' PascalCase names,
and results are QuickBooks' JSON unchanged. IDs are strings; never convert them to numbers (some exceed 2^53).
Find records with query (QuickBooks' SELECT language), read one with get, and run reports with getReport.
Write access adds create, update and uploadAttachment; Full adds delete and void. Each entity's required fields
and an example body are in help({section = "<Entity>"}), such as "Invoice". Nothing is ever emailed.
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
		tax = [[US companies using automated sales tax keep tax on each transaction's TxnTaxDetail, with TaxCodeRef
'TAX' or 'NON' on lines. Those two are line markers, not TaxCode records; TxnTaxCodeRef names a TaxCode by
its numeric Id. Other regions use TaxCode and TaxRate records: query them (SELECT * FROM TaxCode) and read
TaxRateRef from each code's SalesTaxRateList or PurchaseTaxRateList. getPreferences tells which applies.]],
		multicurrency = [[When getPreferences shows CurrencyPrefs.MultiCurrencyEnabled, transactions carry CurrencyRef and
ExchangeRate, and amounts are in the transaction currency; Home* fields hold the home-currency amounts.
CompanyCurrency lists the currencies in use; query ExchangeRate for rates.]],
		budget = [[Every request counts one against the connection's QuickBooks reads budget, set by the connection's
admin, and against Intuit's monthly read quota for the whole Houston app. A query page, a report, a change
feed, a PDF and an attachment download each count once. When the budget is exhausted, calls fail with
rate_limited until the window resets. Prefer filtered queries with MAXRESULTS up to 1000, reports and
getChanges over many single reads.]],
		errors = [[Failures report QuickBooks' HTTP status, fault type, error code and Intuit's transaction ID
(request_id), never record contents. Common codes: 610 object not found, 2030 invalid ID, 4000 and 4001
query syntax, 3200 sign-in expired (reconnect), 3100 or 403 missing permission, 6190 company subscription
inactive, 429 throttled (details.retry_after seconds, otherwise 60). 5xx and 429 are retryable.]],
		Invoice = [[Invoice (transaction). Create requires CustomerRef and at least one Line; CurrencyRef when
multicurrency is on. Example: {CustomerRef = {value = "58"}, Line = {{DetailType = "SalesItemLineDetail",
Amount = 100, SalesItemLineDetail = {ItemRef = {value = "1"}, Qty = 1, UnitPrice = 100}}}}.
TotalAmt and Balance are computed. Query fields include DocNumber, TxnDate, DueDate, Balance, CustomerRef.
Operations: query, get, getPdf; create and update at Write; delete and void at Full. Never sends email.]],
		Bill = [[Bill (transaction). Create requires VendorRef and at least one Line. Example: {VendorRef = {value = "56"},
Line = {{DetailType = "AccountBasedExpenseLineDetail", Amount = 200, AccountBasedExpenseLineDetail = {AccountRef = {value = "7"}}}}}.
Pay bills with BillPayment. Operations: query, get; create and update at Write; delete at Full (no void).]],
		BillPayment = [[BillPayment (transaction). Create requires VendorRef, TotalAmt, PayType (Check or CreditCard),
Line linking the bills, and CheckPayment.BankAccountRef or CreditCardPayment.CCAccountRef. Example:
{VendorRef = {value = "56"}, TotalAmt = 200, PayType = "Check", Line = {{Amount = 200, LinkedTxn = {{TxnId = "234",
TxnType = "Bill"}}}}, CheckPayment = {BankAccountRef = {value = "35"}}}. Delete and void at Full.]],
		Purchase = [[Purchase (an expense, check or credit card charge; transaction). Create requires PaymentType (Cash,
Check or CreditCard), AccountRef (the paying account) and Line. Example: {PaymentType = "CreditCard",
AccountRef = {value = "42"}, Line = {{DetailType = "AccountBasedExpenseLineDetail", Amount = 10,
AccountBasedExpenseLineDetail = {AccountRef = {value = "13"}}}}}. Recategorize by updating each line's
AccountBasedExpenseLineDetail.AccountRef, ClassRef or the transaction's DepartmentRef, sending every line
(Line replaces all lines). Delete at Full; QuickBooks' API can't void purchases.]],
		Deposit = [[Deposit (transaction). Create requires DepositToAccountRef and Line with DepositLineDetail.AccountRef
or LinkedTxn. Example: {DepositToAccountRef = {value = "35"}, Line = {{DetailType = "DepositLineDetail", Amount = 20,
DepositLineDetail = {AccountRef = {value = "87"}}}}}. Send DepositToAccountRef on every update. Delete at Full.]],
		JournalEntry = [[JournalEntry (transaction). Lines need at least one Debit and one Credit that balance. Example:
{Line = {{DetailType = "JournalEntryLineDetail", Amount = 100, JournalEntryLineDetail = {PostingType = "Debit",
AccountRef = {value = "39"}}}, {DetailType = "JournalEntryLineDetail", Amount = 100, JournalEntryLineDetail =
{PostingType = "Credit", AccountRef = {value = "44"}}}}}. Delete at Full.]],
		Payment = [[Payment (a customer payment; transaction). Create requires CustomerRef and TotalAmt; apply it with
Line LinkedTxn to invoices, or leave it unapplied. Example: {CustomerRef = {value = "20"}, TotalAmt = 25}.
Lines update all or none. getPdf works. Delete and void at Full; remove it from any deposit before voiding.]],
		SalesReceipt = [[SalesReceipt (transaction). Create requires Line. Example: {Line = {{DetailType = "SalesItemLineDetail",
Amount = 35, SalesItemLineDetail = {ItemRef = {value = "10"}, Qty = 1, UnitPrice = 35}}}}. getPdf works.
Delete and void at Full.]],
		Estimate = [[Estimate (a quote; the nearest QuickBooks has to a draft invoice). Create requires CustomerRef and Line,
as for Invoice. getPdf works. Delete at Full (no void).]],
		CreditMemo = [[CreditMemo (transaction). Create requires CustomerRef and Line, as for Invoice. getPdf works.
Delete at Full.]],
		RefundReceipt = [[RefundReceipt (transaction). Create requires DepositToAccountRef and Line. getPdf works. Delete at Full.]],
		VendorCredit = [[VendorCredit (transaction). Create requires VendorRef and Line, as for Bill. Delete at Full.]],
		PurchaseOrder = [[PurchaseOrder (non-posting). Create requires APAccountRef, VendorRef and Line with
ItemBasedExpenseLineDetail. getPdf works. Delete at Full.]],
		Transfer = [[Transfer (between accounts; transaction). Create requires Amount, FromAccountRef and ToAccountRef.
Example: {Amount = 120, FromAccountRef = {value = "35"}, ToAccountRef = {value = "36"}}. Delete at Full reads the
record first.]],
		TimeActivity = [[TimeActivity. Create requires NameOf (Employee or Vendor) with EmployeeRef or VendorRef, and Hours
and Minutes or StartTime and EndTime; TxnDate for another day. Delete at Full.]],
		Customer = [[Customer (list). Create requires DisplayName (unique across customers, vendors and employees; no colon,
tab or newline). Example: {DisplayName = "Acme Corp", PrimaryEmailAddr = {Address = "billing@acme.example"}}.
QuickBooks never deletes list records: update with Active = false. Queries hide inactive ones unless you add
Active IN (true, false).]],
		Vendor = [[Vendor (list). Create requires DisplayName, unique across customers, vendors and employees.
TaxIdentifier comes back masked. Deactivate with Active = false.]],
		Employee = [[Employee (list). Create requires GivenName or FamilyName. SSN comes back masked and can't be sent back.
With QuickBooks Payroll some fields are read-only. Deactivate with Active = false.]],
		Item = [[Item (a product or service; list). Create requires Name and Type: Service needs IncomeAccountRef;
NonInventory needs ExpenseAccountRef; Inventory needs TrackQtyOnHand, QtyOnHand, InvStartDate, AssetAccountRef,
IncomeAccountRef and ExpenseAccountRef. Example: {Name = "Consulting", Type = "Service", IncomeAccountRef = {value = "79"}}.
Deactivate with Active = false.]],
		Account = [[Account (chart of accounts; list). Create requires Name and AccountType or AccountSubType. Example:
{Name = "Software subscriptions", AccountType = "Expense"}. Update with sparse = false and the full record.
Deactivate with Active = false.]],
		Attachable = [[Attachable (a file or note linked to records). uploadAttachment uploads a file; create makes a note:
{Note = "Paid by card", AttachableRef = {{EntityRef = {type = "Invoice", value = "95"}}}}. Find a record's
attachments with SELECT * FROM Attachable WHERE AttachableRef.EntityRef.Type = 'Invoice' AND
AttachableRef.EntityRef.value = '95'. downloadAttachment saves a file. Delete at Full reads the record first.]],
		Class = [[Class (list). Create requires Name; ParentRef for a subclass. Deactivate with Active = false.]],
		Department = [[Department (a location; list). Create requires Name; ParentRef for a sublocation. Deactivate with
Active = false.]],
		Term = [[Term (payment terms; list). Create requires Name and DueDays or DayOfMonthDue. Deactivate with Active = false.]],
		PaymentMethod = [[PaymentMethod (list). Create requires Name. Deactivate with Active = false.]],
		Budget = [[Budget. Create requires StartDate and EndDate, with BudgetType, BudgetEntryType and BudgetDetail
amounts. Delete at Full.]],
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

-- Intuit's Detail can quote record contents; query syntax errors only echo the caller's statement.
local DETAIL_CODES = {["4000"] = true, ["4001"] = true}

-- A write without a requestId may have been applied when QuickBooks fails with a 5xx, so only a
-- write the caller can replay with the same requestId is retryable.
type Write = {requestId: string?}
local function fail(operation: string, response: HttpResponse, body: any, write: Write?): never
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
				if code and DETAIL_CODES[code] then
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
	local replayable = write == nil or write.requestId ~= nil
	if write and status >= 500 then
		message ..= if write.requestId then "; retry with the same requestId" else "; the change may have been applied, so read the record before retrying"
	end
	return houston.fail({
		operation = operation, layer = "upstream", upstream_status = status,
		retryable = status == 429 or (status >= 500 and replayable), message = message,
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

local function failResponse(operation: string, response: HttpResponse, write: Write?): never
	local prefix = await(response.body:readPrefix(4096))
	response.body:close()
	local ok, body = pcall(json.decode, prefix)
	return fail(operation, response, if ok then body else nil, write)
end

local function decode(operation: string, response: HttpResponse, write: Write?): any
	if response.statusCode ~= 200 then return failResponse(operation, response, write) end
	local body = json.decode(await(response.body:readAll()))
	if fault(body) then return fail(operation, response, body, write) end
	return body
end

local function name(value: any, field: string, allowed: {[string]: any}): string
	if type(value) ~= "string" or allowed[value] == nil then
		houston.invalidArgument(field .. " must be one of " .. table.concat(sorted(allowed), ", "))
	end
	return value
end

-- IDs are digits, except TaxCode's, which may contain letters, and TaxClassification's
-- hyphenated codes (EUC-01010101-V1-00100000).
local ID_FORMATS: {[string]: {pattern: string, hint: string}} = {
	TaxCode = {pattern = "^%w+$", hint = " of letters or digits"},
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

local function sessionPath(value: any, default: string): string
	local path = if value == nil then default else value
	if type(path) ~= "string" or path == "" then houston.invalidArgument("path must be a session file path") end
	return path
end

-- Streams a 200 response that accept approves into a session file; a failure leaves no partial file.
local function save(operation: string, path: string, request: {[string]: any}, accept: (HttpResponse) -> boolean): any
	local output = fs.open(path, "w")
	local ok, result = pcall(function()
		await(output)
		local response = await(http.request(request))
		if response.statusCode ~= 200 or not accept(response) then failResponse(operation, response) end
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
		examples = {{entity = "Invoice", id = "130"}, {entity = "TaxCode", id = "2"}} :: {any},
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
	local path = sessionPath(args.path, string.lower(entity) .. "-" .. recordId .. ".pdf")
	local target = HOST .. "/v3/company/" .. realm() .. "/" .. READABLE[entity] .. "/" .. recordId .. "/pdf?minorversion=" .. MINOR_VERSION
	houston.rateLimit.consume("reads")
	return save("getPdf", path, {method = "GET", url = target, headers = {Accept = {"application/pdf"}}}, function(response)
		return string.find(string.lower(header(response, "content-type") or ""), "application/pdf", 1, true) ~= nil
	end)
end

help.functions.downloadAttachment = {
	description = [[Save an Attachable's file to a session file. Returns {path, size, url, FileName, ContentType};
  url is a short-lived download link. Counts one read. An Attachable that is only a note has no file and fails.]],
	inputSchema = {
		type = "object",
		properties = {
			id = idSchema,
			path = {type = "string", minLength = 1, description = "Session file path; defaults to attachable-<id> with the file's extension."},
		},
		required = {"id"},
		additionalProperties = false,
		examples = {{id = "5000000000000123456", path = "receipts/acme-1042.pdf"}},
	},
	annotations = {readOnlyHint = true, openWorldHint = true},
}
function exports.downloadAttachment(input: Options): any
	local args = options(input)
	local recordId = id(args.id, "Attachable")
	if args.path ~= nil then sessionPath(args.path, "") end -- refuse a bad path before spending a read
	local record = decode("downloadAttachment", read("/attachable/" .. recordId)).Attachable or {}
	local link = record.TempDownloadUri
	if type(link) ~= "string" then houston.invalidArgument("Attachable " .. recordId .. " has no file: it is a note") end
	if string.sub(link, 1, #DOCUMENTS) ~= DOCUMENTS then
		houston.fail({operation = "downloadAttachment", layer = "upstream", upstream_status = 200, retryable = false,
			message = "QuickBooks returned a download link outside " .. DOCUMENTS})
	end
	local extension = if type(record.FileName) == "string" then string.match(record.FileName, "%.%w+$") else nil
	local path = sessionPath(args.path, "attachable-" .. recordId .. (extension or ""))
	local saved = save("downloadAttachment", path, {method = "GET", url = link}, function() return true end)
	saved.FileName = record.FileName
	saved.ContentType = record.ContentType
	return saved
end

local requestIdSchema = {
	type = "string", pattern = "^[A-Za-z0-9_-]{1,50}$",
	description = "Idempotency key, unique per company: retrying with the same one returns the first result instead of writing twice.",
}

local function requestId(value: any): string?
	if value ~= nil and (type(value) ~= "string" or #value > 50 or not string.match(value, "^[%w_%-]+$")) then
		houston.invalidArgument("requestId must be 1 to 50 letters, digits, hyphens or underscores")
	end
	return value
end

-- Every write builds its own query string, so no caller value can add operation= or include=.
local function post(operation: string, segment: string, body: any, query: string?, key: string?): any
	local target = HOST .. "/v3/company/" .. realm() .. "/" .. segment .. "?" .. (if query then query .. "&" else "") ..
		(if key then "requestid=" .. key .. "&" else "") .. "minorversion=" .. MINOR_VERSION
	local response = await(http.request({
		method = "POST", url = target, body = json.encode(body),
		headers = {Accept = {"application/json"}, ["Content-Type"] = {"application/json"}},
	}))
	return decode(operation, response, {requestId = key})
end

if houston.allows("data:write") then
	-- Entities created and updated with POST /{entity}. CompanyInfo, Preferences, tax setup,
	-- recurring templates and France's JournalCode stay read-only.
	local WRITABLE = set({
		"Account", "Attachable", "Bill", "BillPayment", "Budget", "Class", "CompanyCurrency", "CreditCardPayment",
		"CreditMemo", "Customer", "Department", "Deposit", "Employee", "Estimate", "InventoryAdjustment", "Invoice",
		"Item", "JournalEntry", "Payment", "PaymentMethod", "Purchase", "PurchaseOrder", "RefundReceipt",
		"SalesReceipt", "Term", "TimeActivity", "Transfer", "Vendor", "VendorCredit",
	})
	local UPLOAD_TYPES = set({
		"application/msword", "application/pdf", "application/postscript", "application/vnd.ms-excel",
		"application/vnd.oasis.opendocument.spreadsheet",
		"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
		"application/vnd.openxmlformats-officedocument.wordprocessingml.document",
		"image/gif", "image/jpeg", "image/jpg", "image/png", "image/tiff", "text/csv", "text/plain", "text/rtf", "text/xml",
	})
	local MAX_UPLOAD = 100 * 1024 * 1024
	local writableNames = sorted(WRITABLE)
	-- QuickBooks emails an invoice marked NeedToSend when the company turned on automatic sending,
	-- so no write may set it.
	local function record(value: any, entity: string): Options
		if type(value) ~= "table" or #value > 0 then houston.invalidArgument("body must be a " .. entity .. " object") end
		if value.EmailStatus == "NeedToSend" then
			houston.invalidArgument("EmailStatus NeedToSend is refused: this connection never emails QuickBooks forms")
		end
		return value
	end

	help.functions.create = {
		description = [[Create a record: POST the entity's JSON body as QuickBooks defines it, without Id. Returns
  {<Entity> = {...}}, with the new Id and SyncToken. Required fields and an example body for each entity are in
  help({section = "<Entity>"}). Pass a requestId to make retries safe. List entities (Customer, Vendor, Account,
  Item, ...) must be created one at a time.]],
		inputSchema = {
			type = "object",
			properties = {
				entity = {type = "string", enum = writableNames},
				body = {type = "object", description = "The record in QuickBooks' JSON, PascalCase fields."},
				requestId = requestIdSchema,
			},
			required = {"entity", "body"},
			additionalProperties = false,
			examples = {
				{entity = "Invoice", body = {CustomerRef = {value = "58"}, Line = {{DetailType = "SalesItemLineDetail", Amount = 1500, SalesItemLineDetail = {ItemRef = {value = "1"}, Qty = 10, UnitPrice = 150}}}}, requestId = "invoice-acme-2026-12"},
				{entity = "Customer", body = {DisplayName = "Acme Corp", PrimaryEmailAddr = {Address = "billing@acme.example"}}},
			} :: {any},
		},
		annotations = {readOnlyHint = false, destructiveHint = false, idempotentHint = false, openWorldHint = true},
	}
	function exports.create(input: Options): any
		local args = options(input)
		local entity = name(args.entity, "entity", WRITABLE)
		local body = record(args.body, entity)
		if body.Id ~= nil then houston.invalidArgument("body must not have an Id; use update to change an existing record") end
		return post("create", READABLE[entity], body, nil, requestId(args.requestId))
	end

	help.functions.update = {
		description = [[Update a record. body needs the record's Id and its current SyncToken from get or query.
  sparse (default true) changes only the fields you send; sparse = false replaces the whole record, clearing
  every writable field you omit. A Line array always replaces all lines. A stale SyncToken fails with 5010:
  read the record again. Deactivate list entities (Customer, Vendor, Account, Item, Class, ...) with
  Active = false, since QuickBooks never deletes them. Account needs sparse = false with its Name;
  InventoryAdjustment accepts only sparse updates; Deposit needs DepositToAccountRef on every update.]],
		inputSchema = {
			type = "object",
			properties = {
				entity = {type = "string", enum = writableNames},
				body = {type = "object", required = {"Id", "SyncToken"}, description = "Id, SyncToken and the fields to change."},
				sparse = {type = "boolean", default = true},
				requestId = requestIdSchema,
			},
			required = {"entity", "body"},
			additionalProperties = false,
			examples = {
				{entity = "Purchase", body = {Id = "212", SyncToken = "1", Line = {{Id = "1", DetailType = "AccountBasedExpenseLineDetail", Amount = 49, AccountBasedExpenseLineDetail = {AccountRef = {value = "57"}}}}}},
				{entity = "Customer", body = {Id = "58", SyncToken = "4", Active = false}},
			} :: {any},
		},
		annotations = {readOnlyHint = false, destructiveHint = true, idempotentHint = true, openWorldHint = true},
	}
	function exports.update(input: Options): any
		local args = options(input)
		local entity = name(args.entity, "entity", WRITABLE)
		local body = record(args.body, entity)
		id(body.Id, entity)
		if type(body.SyncToken) ~= "string" or not string.match(body.SyncToken, "^%d+$") then
			houston.invalidArgument("body.SyncToken must be the record's current SyncToken string")
		end
		if args.sparse ~= nil and type(args.sparse) ~= "boolean" then houston.invalidArgument("sparse must be a boolean") end
		local sparse = args.sparse ~= false
		if entity == "InventoryAdjustment" and not sparse then houston.invalidArgument("InventoryAdjustment accepts only sparse updates") end
		local copy = table.clone(body)
		copy.sparse = sparse
		return post("update", READABLE[entity], copy, nil, requestId(args.requestId))
	end

	help.functions.uploadAttachment = {
		description = [[Attach a session file to QuickBooks (at most 100 MB), optionally linked to a record, as an
  Attachable. contentType must be one of QuickBooks' accepted types (PDF, images, Office documents, CSV, text).
  Returns {AttachableResponse = {{Attachable = {...}}}}. A note without a file is a create of an Attachable.]],
		inputSchema = {
			type = "object",
			properties = {
				path = {type = "string", minLength = 1, description = "Session file to upload."},
				contentType = {type = "string", enum = sorted(UPLOAD_TYPES)},
				fileName = {type = "string", minLength = 1, maxLength = 200, description = "Name shown in QuickBooks; defaults to the file's name."},
				attachTo = {
					type = "object",
					properties = {entity = {type = "string", enum = ENTITY_NAMES}, id = idSchema},
					required = {"entity", "id"},
					additionalProperties = false,
				},
				note = {type = "string", maxLength = 2000},
				requestId = requestIdSchema,
			},
			required = {"path", "contentType"},
			additionalProperties = false,
			examples = {{path = "receipts/acme-1042.pdf", contentType = "application/pdf", attachTo = {entity = "Bill", id = "146"}, note = "Supplier invoice"}},
		},
		annotations = {readOnlyHint = false, destructiveHint = false, idempotentHint = false, openWorldHint = true},
	}
	function exports.uploadAttachment(input: Options): any
		local args = options(input)
		local path = args.path
		if type(path) ~= "string" or path == "" then houston.invalidArgument("path must be a session file path") end
		local contentType = name(args.contentType, "contentType", UPLOAD_TYPES)
		local fileName = args.fileName or string.match(path, "([^/]+)$")
		if type(fileName) ~= "string" or fileName == "" or #fileName > 200 or string.find(fileName, '[%c"\\]') then
			houston.invalidArgument("fileName must be 1 to 200 characters without quotes, backslashes or control characters")
		end
		local metadata: Options = {FileName = fileName, ContentType = contentType}
		if args.note ~= nil then
			if type(args.note) ~= "string" or #args.note > 2000 then houston.invalidArgument("note must be text of at most 2000 characters") end
			metadata.Note = args.note
		end
		if args.attachTo ~= nil then
			local target = options(args.attachTo)
			local entity = name(target.entity, "attachTo.entity", READABLE)
			metadata.AttachableRef = {{EntityRef = {type = entity, value = id(target.id, entity)}}}
		end
		local key = requestId(args.requestId)
		local size = await(fs.stat(path)).size
		if size > MAX_UPLOAD then houston.invalidArgument("QuickBooks accepts uploads of at most 100 MB") end
		local metadataJson = json.encode(metadata)
		local form = multipart.create({
			{name = "file_metadata_01", contentType = "application/json", body = metadataJson},
			{name = "file_content_01", filename = fileName, contentType = contentType, body = fs.open(path, "r")},
		})
		-- QuickBooks refuses chunked uploads, so declare the exact length of Houston's multipart framing.
		local boundary = string.match(form.contentType, "boundary=(.+)$") :: string
		local framing = #("--" .. boundary .. '\r\nContent-Disposition: form-data; name="file_metadata_01"\r\nContent-Type: application/json\r\n\r\n')
			+ #metadataJson + 2
			+ #("--" .. boundary .. '\r\nContent-Disposition: form-data; name="file_content_01"; filename="' .. fileName .. '"\r\nContent-Type: ' .. contentType .. "\r\n\r\n")
			+ 2 + #("--" .. boundary .. "--\r\n")
		local target = HOST .. "/v3/company/" .. realm() .. "/upload?" .. (if key then "requestid=" .. key .. "&" else "") .. "minorversion=" .. MINOR_VERSION
		local response = await(http.request({
			method = "POST", url = target, body = form.body,
			headers = {Accept = {"application/json"}, ["Content-Type"] = {form.contentType}, ["Content-Length"] = {tostring(framing + size)}},
		}))
		local result = decode("uploadAttachment", response, {requestId = key})
		local items = result.AttachableResponse
		local first = if type(items) == "table" then items[1] else nil
		if type(first) == "table" and fault(first) then return fail("uploadAttachment", response, first, {requestId = key}) end
		return result
	end
end

if houston.allows("data:full") then
	-- Transactions QuickBooks deletes from their Id and SyncToken; the second set needs the
	-- complete record, which delete reads first. List entities are deactivated with update instead.
	local DELETE_BY_ID = set({
		"Bill", "BillPayment", "Budget", "CreditMemo", "Deposit", "Estimate", "InventoryAdjustment", "Invoice",
		"JournalEntry", "Payment", "Purchase", "PurchaseOrder", "RefundReceipt", "SalesReceipt", "TimeActivity", "VendorCredit",
	})
	local DELETE_WITH_RECORD = set({"Attachable", "CreditCardPayment", "Transfer"})
	local DELETABLE: {[string]: boolean} = table.clone(DELETE_BY_ID)
	for entity in DELETE_WITH_RECORD do DELETABLE[entity] = true end
	-- Invoice voids with operation=void; the others with a sparse update that includes void.
	local VOIDABLE = set({"BillPayment", "Invoice", "Payment", "SalesReceipt"})

	local function syncToken(value: any): string
		if type(value) ~= "string" or not string.match(value, "^%d+$") then
			houston.invalidArgument("syncToken must be the record's current SyncToken string")
		end
		return value
	end

	help.functions.delete = {
		description = [[Permanently delete a transaction, given its Id and current SyncToken. QuickBooks can't delete
  list entities (Customer, Vendor, Account, Item, ...): deactivate them with update and Active = false.
  Unlink linked transactions first. Attachable, CreditCardPayment and Transfer are read first (one read).
  Returns {<Entity> = {status = "Deleted", Id}}.]],
		inputSchema = {
			type = "object",
			properties = {
				entity = {type = "string", enum = sorted(DELETABLE)},
				id = idSchema,
				syncToken = {type = "string", pattern = "^[0-9]+$"},
				requestId = requestIdSchema,
			},
			required = {"entity", "id", "syncToken"},
			additionalProperties = false,
			examples = {{entity = "Invoice", id = "130", syncToken = "2"}},
		},
		annotations = {readOnlyHint = false, destructiveHint = true, idempotentHint = true, openWorldHint = true},
	}
	function exports.delete(input: Options): any
		local args = options(input)
		local entity = name(args.entity, "entity", DELETABLE)
		local recordId = id(args.id, entity)
		local token = syncToken(args.syncToken)
		local key = requestId(args.requestId)
		local body: any = {Id = recordId, SyncToken = token}
		if DELETE_WITH_RECORD[entity] then
			local current = decode("delete", read("/" .. READABLE[entity] .. "/" .. recordId))
			body = current[if entity == "CreditCardPayment" then "CreditCardPaymentTxn" else entity]
			if type(body) ~= "table" or body.SyncToken ~= token then
				houston.invalidArgument("syncToken is stale: read the " .. entity .. " again")
			end
		end
		return post("delete", READABLE[entity], body, "operation=delete", key)
	end

	help.functions.void = {
		description = [[Void an Invoice, Payment, SalesReceipt or BillPayment, given its Id and current SyncToken. The
  record stays, with every amount zeroed and "Voided" added to PrivateNote. A deposited Payment or SalesReceipt
  must be removed from its deposit first. Returns the voided record.]],
		inputSchema = {
			type = "object",
			properties = {
				entity = {type = "string", enum = sorted(VOIDABLE)},
				id = idSchema,
				syncToken = {type = "string", pattern = "^[0-9]+$"},
				requestId = requestIdSchema,
			},
			required = {"entity", "id", "syncToken"},
			additionalProperties = false,
			examples = {{entity = "Payment", id = "33", syncToken = "1"}},
		},
		annotations = {readOnlyHint = false, destructiveHint = true, idempotentHint = true, openWorldHint = true},
	}
	function exports.void(input: Options): any
		local args = options(input)
		local entity = name(args.entity, "entity", VOIDABLE)
		local recordId = id(args.id, entity)
		local token = syncToken(args.syncToken)
		local key = requestId(args.requestId)
		if entity == "Invoice" then
			return post("void", "invoice", {Id = recordId, SyncToken = token}, "operation=void", key)
		end
		return post("void", READABLE[entity], {Id = recordId, SyncToken = token, sparse = true}, "operation=update&include=void", key)
	end
end

return exports
