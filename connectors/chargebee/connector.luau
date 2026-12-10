-- Chargebee Billing API v2, Product Catalog 2.0 (https://apidocs.chargebee.com/docs/api). Arguments and results keep Chargebee's native field names.
type Options = {[string]: any}

local SITE = if type(config.site) == "string" then string.lower(config.site) else ""
local READ = {readOnlyHint = true, openWorldHint = true}

-- Body parameters that carry card or bank details or payment tokens. Chargebee's terms require PCI-compliant
-- handling of cardholder data, so the connector never sends them. List filters of the same name stay allowed.
local PAYMENT_DETAILS = {card = true, bank_account = true, payment_method = true, payment_intent = true, token_id = true, tmp_token = true}
-- Parameters Chargebee takes as one JSON text value.
local JSON_PARAMS = {meta_data = true, metadata = true, exemption_details = true, additional_information = true}
-- Filter operators whose whole array is one value, such as status[in]=["active","paused"].
local ARRAY_OPERATORS = {["in"] = true, not_in = true, between = true}

-- One DNS label of at most 50 characters, the rule Chargebee's own CLI applies, so the name can't
-- reach another host.
local function api(): string
	local valid = #SITE <= 50 and (string.match(SITE, "^[%l%d]$") ~= nil or string.match(SITE, "^[%l%d][%l%d%-]*[%l%d]$") ~= nil)
	assert(valid, "The connection's site name must be the Chargebee site name, such as acme or acme-test, without .chargebee.com")
	return "https://" .. SITE .. ".chargebee.com/api/v2"
end

local function scalar(value: any, field: string): string
	local kind = type(value)
	if kind == "string" then return value end
	if kind == "boolean" then return if value then "true" else "false" end
	assert(kind == "number", field .. " must be a string, number, boolean, array or object")
	if value == math.floor(value) and math.abs(value) < 2 ^ 53 then return string.format("%d", value) end
	return tostring(value)
end

-- A table's sorted field names, or nil when it is a nonempty array.
local function fields(value: Options, field: string): {string}?
	local names: {string} = {}
	local count = 0
	for key in value do
		count += 1
		if type(key) == "string" then
			assert(string.match(key, "^[%a_][%w_]*$") ~= nil, field .. " has a key that is not a Chargebee parameter name")
			table.insert(names, key)
		end
	end
	assert(count > 0, field .. " must not be empty")
	if #names == 0 and #value == count then return nil end
	assert(#names == count, field .. " must be an array or an object, not both")
	table.sort(names)
	return names
end

local function jsonArray(value: {any}, field: string): string
	local items: {string} = {}
	for _, item in value do
		assert(type(item) ~= "table", field .. " must hold strings, numbers or booleans")
		table.insert(items, if type(item) == "string" then json.encode(item) else scalar(item, field))
	end
	return "[" .. table.concat(items, ",") .. "]"
end

-- Chargebee's bracket notation, as its SDKs write it: customer[email]=…, subscription_items[item_price_id][0]=…,
-- status[in]=["a","b"]. Query strings send other arrays as JSON text; form bodies index them.
local function encode(parts: {string}, object: Options, query: boolean, scope: string?, index: number?)
	local names = fields(object, scope or "params")
	assert(names ~= nil, (scope or "params") .. " must be an object")
	for _, key in names do
		local value = object[key]
		local name = if scope then scope .. "[" .. key .. "]" else key
		if index ~= nil then name ..= "[" .. index .. "]" end
		assert(query or scope ~= nil or not PAYMENT_DETAILS[key], key .. " is not accepted: this connection never sends card, bank or payment token details")
		local function add(text: string) table.insert(parts, url.encode(name) .. "=" .. url.encode(text)) end
		local nested = if type(value) == "table" and not JSON_PARAMS[key] then fields(value, name) else nil
		if type(value) ~= "table" then
			add(scalar(value, name))
		elseif JSON_PARAMS[key] then
			add(json.encode(value))
		elseif ARRAY_OPERATORS[key] or (query and nested == nil) then
			assert(nested == nil, name .. " must be a nonempty array")
			add(jsonArray(value, name))
		elseif nested == nil then
			for position, item in value do
				if type(item) == "table" then
					encode(parts, item, query, name, position - 1)
				else
					table.insert(parts, url.encode(name .. "[" .. (position - 1) .. "]") .. "=" .. url.encode(scalar(item, name)))
				end
			end
		else
			encode(parts, value, query, name)
		end
	end
end

local function id(value: any, field: string): string
	assert((type(value) == "string" and value ~= "") or (type(value) == "number" and value == math.floor(value)), field .. " must be a nonempty string ID")
	local ok, segment = pcall(url.segment, scalar(value, field), field)
	assert(ok, field .. " must not contain /, \\ or %, nor be only dots")
	return segment
end

local function fail(operation: string, response: HttpResponse): never
	local raw = await(response.body:readPrefix(16384))
	local ok, decoded = pcall(json.decode, raw)
	local problem = if ok and type(decoded) == "table" then decoded else {}
	local message = "Chargebee HTTP " .. response.statusCode
	if type(problem.api_error_code) == "string" then message ..= " " .. string.sub(problem.api_error_code, 1, 100) end
	local text = if type(problem.message) == "string" then problem.message else raw
	if text ~= "" then message ..= ": " .. string.sub(text, 1, 600) end
	if type(problem.param) == "string" then message ..= " (param " .. string.sub(problem.param, 1, 200) .. ")" end
	local retry = response.headers["retry-after"]
	if retry and retry[1] then message ..= "; Retry-After: " .. string.sub(retry[1], 1, 100) end
	return houston.fail({operation = operation, layer = "upstream", upstream_status = response.statusCode,
		retryable = response.statusCode == 429 or response.statusCode >= 500, message = message})
end

local function request(operation: string, method: string, path: string, params: Options?, list: boolean?): any
	local base = api()
	assert(params == nil or type(params) == "table", operation .. " params must be an object")
	if params ~= nil and next(params) ~= nil then assert(fields(params, "params") ~= nil, operation .. " params must be an object") end
	local args: Options = if params then table.clone(params) else {}
	if list then
		if args.limit == nil then args.limit = 100 end
		local limit = args.limit
		assert(type(limit) == "number" and limit == math.floor(limit) and limit >= 1 and limit <= 100, "limit must be an integer from 1 to 100")
	end
	local parts: {string} = {}
	if next(args) ~= nil then encode(parts, args, method == "GET") end
	local target = base .. path
	local headers: HttpHeaders = {Accept = {"application/json"}}
	local body: string? = nil
	if method == "GET" then
		if #parts > 0 then target ..= "?" .. table.concat(parts, "&") end
	else
		headers["Content-Type"] = {"application/x-www-form-urlencoded"}
		body = table.concat(parts, "&")
	end
	local response = await(http.request({method = method, url = target, headers = headers, body = body})) :: HttpResponse
	if response.statusCode ~= 200 then fail(operation, response) end
	local raw = await(response.body:readAll())
	local ok, value = pcall(json.decode, raw)
	if not ok or type(value) ~= "table" or string.match(raw, "^%s*{") == nil or (list and type(value.list) ~= "table") then
		houston.fail({operation = operation, layer = "upstream", upstream_status = response.statusCode, retryable = false,
			message = "Chargebee returned an invalid JSON object"})
	end
	return value
end

-- Filter schemas. Each filter is an object of operators, such as {is = 'active'} or {after = 1767225600}.
local SCALAR = {type = {"string", "number", "boolean"}}
local OPERATORS: {[string]: any} = {
	is = SCALAR, is_not = SCALAR, starts_with = {type = "string"},
	["in"] = {type = "array", items = SCALAR, minItems = 1}, not_in = {type = "array", items = SCALAR, minItems = 1},
	is_present = {type = "boolean"},
	lt = {type = "number"}, lte = {type = "number"}, gt = {type = "number"}, gte = {type = "number"},
	between = {type = "array", items = {type = "number"}, minItems = 2, maxItems = 2, description = "[low, high], inclusive."},
	after = {type = "integer", description = "Unix time in seconds."}, before = {type = "integer", description = "Unix time in seconds."},
	on = {type = "integer", description = "Unix time in seconds."},
}
local function filter(...: string): Options
	local properties: Options = {}
	for _, operator in {...} do properties[operator] = OPERATORS[operator] end
	return {type = "object", properties = properties, additionalProperties = false, minProperties = 1}
end
local ID = filter("is", "is_not", "starts_with", "in", "not_in")
local OPTIONAL_ID = filter("is", "is_not", "starts_with", "is_present", "in", "not_in")
local TEXT = filter("is", "is_not", "starts_with", "is_present")
local ENUM = filter("is", "is_not", "in", "not_in")
local TIME = filter("after", "before", "on", "between")
local AMOUNT = filter("is", "is_not", "lt", "lte", "gt", "gte", "between")
local FLAG = filter("is")
local function sortBy(...: string): Options
	local by = {type = "string", enum = {...}}
	return {type = "object", properties = {asc = by, desc = by}, additionalProperties = false, minProperties = 1, maxProperties = 1}
end
local LIMIT = {type = "integer", minimum = 1, maximum = 100, default = 100}
local OFFSET = {type = "string", minLength = 1, description = "next_offset from the previous page."}
local INCLUDE_DELETED = {type = "boolean", default = false, description = "Include deleted records, marked deleted: true."}

-- An options object of list filters. Other Chargebee parameters, such as custom-field filters, pass through.
local function listInput(filters: Options, examples: {any}): Options
	local properties: Options = {limit = LIMIT, offset = OFFSET}
	for key, schema in filters do properties[key] = schema end
	return {type = "object", properties = properties, additionalProperties = true, examples = examples}
end
local LIST_OUTPUT = {
	type = "object",
	properties = {list = {type = "array", items = {type = "object"}}, next_offset = {type = "string"}},
	required = {"list"},
}
local function returns(...: string): Options
	local properties: Options = {}
	for _, key in {...} do properties[key] = {type = "object"} end
	return {type = "object", properties = properties, required = {...}}
end
local function byId(name: string, example: string, extra: Options?): Options
	local properties: Options = {id = {type = "string", minLength = 1, description = name .. " ID."}}
	local sample: Options = {id = example}
	if extra then
		properties.params = extra
		sample.params = extra.examples[1]
	end
	return {type = "object", properties = properties, required = {"id"}, additionalProperties = false, examples = {sample}}
end
local PDF_PARAMS = {
	type = "object",
	properties = {disposition_type = {type = "string", enum = {"attachment", "inline"}, default = "attachment"}},
	additionalProperties = false, examples = {{disposition_type = "inline"}},
}

local help = {
	text = [[Chargebee Billing: customers, subscriptions, invoices, credit notes, transactions, the product catalog
(item families, items, item prices), coupons, estimates and events of one Chargebee site, through API v2 for
Product Catalog 2.0. Functions return completed values: use them directly, without await.

Arguments keep Chargebee's names and nest as its SDKs do: filters are objects of operators, such as
customers.list({email = {is = 'ann@example.com'}}), subscriptions.list({status = {['in'] = {'active', 'non_renewing'}},
sort_by = {desc = 'updated_at'}}) or invoices.list({date = {after = 1767225600}}). Luau reserves in: write ['in'].
Results are Chargebee's JSON unchanged. Lists return {list, next_offset}: each list entry wraps its records by type,
such as {subscription, customer, card}. Pass next_offset as offset for the next page; there is no total count.
limit is 1 to 100 and defaults to 100. Lists can lag behind recent changes; read one record back with retrieve.

Amounts are integers in the currency's minor unit (49999 is 499.99 USD); *_in_decimal fields are strings.
Timestamps are Unix seconds; resource_version is milliseconds. IDs are strings and can't contain /, \ or %.
Cards appear masked only. Event content omits virtual bank accounts, payment tokens and payment intents.
Sites still running Product Catalog 1.0 alongside 2.0 may return plan_id and addons instead of subscription_items.

Errors report the HTTP status, Chargebee's api_error_code, message and param. Chargebee limits each site to as few
as 150 requests a minute, shared with its other integrations; 429 and 5xx are retryable, with Retry-After when sent.]],
	functions = {} :: {[string]: any},
	namespaces = {
		configurations = "The site's name and product catalog version.",
		customers = "Read customers and their contacts.",
		subscriptions = "Read subscriptions, their scheduled changes and discounts.",
		invoices = "Read invoices and get their PDFs.",
		creditNotes = "Read credit notes and get their PDFs.",
		transactions = "Read payments, refunds and other transactions.",
		paymentSources = "Read customers' payment sources, with masked card and bank details.",
		itemFamilies = "Read product families.",
		items = "Read plans, addons and charges.",
		itemPrices = "Read the prices of items.",
		attachedItems = "Read the addons and charges attached to a plan.",
		coupons = "Read coupons.",
		couponCodes = "Read coupon codes.",
		estimates = "Preview invoices: upcoming invoices, renewals and the cost of new or changed subscriptions.",
		events = "Read the site's change history.",
		comments = "Read comments on customers, subscriptions, invoices and other records.",
		promotionalCredits = "Read promotional credits given to or taken from customers.",
	},
}
local function namespace(name: string): Options
	return {help = {text = help.namespaces[name], functions = {} :: {[string]: any}}}
end
local configurations = namespace("configurations")
local customers = namespace("customers")
local subscriptions = namespace("subscriptions")
local invoices = namespace("invoices")
local creditNotes = namespace("creditNotes")
local transactions = namespace("transactions")
local paymentSources = namespace("paymentSources")
local itemFamilies = namespace("itemFamilies")
local items = namespace("items")
local itemPrices = namespace("itemPrices")
local attachedItems = namespace("attachedItems")
local coupons = namespace("coupons")
local couponCodes = namespace("couponCodes")
local estimates = namespace("estimates")
local events = namespace("events")
local comments = namespace("comments")
local promotionalCredits = namespace("promotionalCredits")

configurations.help.functions.list = {
	description = "The site's configuration: {configurations = {{domain, product_catalog_version, chargebee_response_schema_type}}}. product_catalog_version v2 is Product Catalog 2.0; v1 with plans_addons is 1.0 only; v1 with compat or items runs both.",
	args = {},
	inputSchema = {type = "object", properties = {}, additionalProperties = false, examples = {{}}},
	annotations = READ,
	outputSchema = {type = "object", properties = {configurations = {type = "array", items = {type = "object"}}}, required = {"configurations"}},
}
function configurations.list(): any
	return request("configurations.list", "GET", "/configurations")
end

customers.help.functions.list = {
	description = "List customers; each entry is {customer, card?}. Filters: id, first_name, last_name, email, company, phone, auto_collection, taxability, created_at, updated_at, offline_payment_method, auto_close_invoices, channel, business_entity_id, relationship (parent_id, payment_owner_id, invoice_owner_id: {is = ...}); sort_by created_at or updated_at.",
	inputSchema = listInput({
		include_deleted = INCLUDE_DELETED, id = ID, first_name = TEXT, last_name = TEXT, email = TEXT, company = TEXT, phone = TEXT,
		auto_collection = ENUM, taxability = ENUM, created_at = TIME, updated_at = TIME, offline_payment_method = ENUM,
		auto_close_invoices = FLAG, channel = ENUM, business_entity_id = FLAG, sort_by = sortBy("created_at", "updated_at"),
		relationship = {type = "object", properties = {parent_id = ID, payment_owner_id = ID, invoice_owner_id = ID}, additionalProperties = false},
	}, {{email = {is = "ann@example.com"}}, {company = {starts_with = "Acme"}, sort_by = {desc = "updated_at"}, limit = 20}}),
	annotations = READ,
	outputSchema = LIST_OUTPUT,
}
function customers.list(params: Options?): any
	return request("customers.list", "GET", "/customers", params, true)
end

customers.help.functions.retrieve = {
	description = "One customer: {customer, card?}.",
	args = {"id"},
	inputSchema = byId("Customer", "16BjgETyVrQbiGhA"),
	annotations = READ,
	outputSchema = returns("customer"),
}
function customers.retrieve(customerId: string): any
	return request("customers.retrieve", "GET", "/customers/" .. id(customerId, "id"))
end

customers.help.functions.contactsForCustomer = {
	description = "A customer's contacts, each entry {contact}.",
	args = {"id", "params"},
	inputSchema = byId("Customer", "16BjgETyVrQbiGhA", listInput({}, {{limit = 10}})),
	annotations = READ,
	outputSchema = LIST_OUTPUT,
}
function customers.contactsForCustomer(customerId: string, params: Options?): any
	return request("customers.contactsForCustomer", "GET", "/customers/" .. id(customerId, "id") .. "/contacts", params, true)
end

subscriptions.help.functions.list = {
	description = "List subscriptions; each entry is {subscription, customer, card?}. status is future, in_trial, active, non_renewing, paused, cancelled or transferred. Filters: id, customer_id, item_id, item_price_id, status, cancel_reason, cancel_reason_code, remaining_billing_cycles, created_at, activated_at, next_billing_at, cancelled_at, has_scheduled_changes, updated_at, offline_payment_method, auto_close_invoices, override_relationship, business_entity_id, channel, decommissioned; sort_by created_at or updated_at.",
	inputSchema = listInput({
		include_deleted = INCLUDE_DELETED, id = ID, customer_id = ID, item_id = ID, item_price_id = ID, status = ENUM,
		cancel_reason = filter("is", "is_not", "in", "not_in", "is_present"), cancel_reason_code = ID,
		remaining_billing_cycles = filter("is", "is_not", "lt", "lte", "gt", "gte", "between", "is_present"),
		created_at = TIME, activated_at = filter("after", "before", "on", "between", "is_present"), next_billing_at = TIME,
		cancelled_at = TIME, has_scheduled_changes = FLAG, updated_at = TIME, offline_payment_method = ENUM,
		auto_close_invoices = FLAG, override_relationship = FLAG, business_entity_id = FLAG, channel = ENUM, decommissioned = FLAG,
		sort_by = sortBy("created_at", "updated_at"),
	}, {{customer_id = {is = "16BjgETyVrQbiGhA"}}, {status = {["in"] = {"active", "non_renewing"}}, next_billing_at = {before = 1769904000}}}),
	annotations = READ,
	outputSchema = LIST_OUTPUT,
}
function subscriptions.list(params: Options?): any
	return request("subscriptions.list", "GET", "/subscriptions", params, true)
end

subscriptions.help.functions.retrieve = {
	description = "One subscription: {subscription, customer, card?}. subscription_items lists its item prices and quantities.",
	args = {"id"},
	inputSchema = byId("Subscription", "AzZlGJTgO9I1t3Kk"),
	annotations = READ,
	outputSchema = returns("subscription", "customer"),
}
function subscriptions.retrieve(subscriptionId: string): any
	return request("subscriptions.retrieve", "GET", "/subscriptions/" .. id(subscriptionId, "id"))
end

subscriptions.help.functions.retrieveWithScheduledChanges = {
	description = "A subscription as it will be once its scheduled changes apply: {subscription, customer, card?}. Fails when it has none (has_scheduled_changes false).",
	args = {"id"},
	inputSchema = byId("Subscription", "AzZlGJTgO9I1t3Kk"),
	annotations = READ,
	outputSchema = returns("subscription", "customer"),
}
function subscriptions.retrieveWithScheduledChanges(subscriptionId: string): any
	return request("subscriptions.retrieveWithScheduledChanges", "GET", "/subscriptions/" .. id(subscriptionId, "id") .. "/retrieve_with_scheduled_changes")
end

subscriptions.help.functions.listDiscounts = {
	description = "A subscription's discounts, each entry {discount}.",
	args = {"id", "params"},
	inputSchema = byId("Subscription", "AzZlGJTgO9I1t3Kk", listInput({}, {{limit = 10}})),
	annotations = READ,
	outputSchema = LIST_OUTPUT,
}
function subscriptions.listDiscounts(subscriptionId: string, params: Options?): any
	return request("subscriptions.listDiscounts", "GET", "/subscriptions/" .. id(subscriptionId, "id") .. "/discounts", params, true)
end

invoices.help.functions.list = {
	description = "List invoices; each entry is {invoice}. status is paid, posted, payment_due, not_paid, voided or pending. Filters: id, subscription_id, customer_id, recurring, status, price_type, date, paid_at, total, amount_paid, amount_adjusted, credits_applied, amount_due, dunning_status, payment_owner, updated_at, channel, voided_at, void_reason_code; sort_by date or updated_at.",
	inputSchema = listInput({
		include_deleted = INCLUDE_DELETED, id = ID, subscription_id = OPTIONAL_ID, customer_id = ID, recurring = FLAG, status = ENUM,
		price_type = ENUM, date = TIME, paid_at = TIME, total = AMOUNT, amount_paid = AMOUNT, amount_adjusted = AMOUNT,
		credits_applied = AMOUNT, amount_due = AMOUNT, dunning_status = filter("is", "is_not", "in", "not_in", "is_present"),
		payment_owner = ID, updated_at = TIME, channel = ENUM, voided_at = TIME, void_reason_code = ID,
		sort_by = sortBy("date", "updated_at"),
	}, {{status = {["in"] = {"payment_due", "not_paid"}}, sort_by = {asc = "date"}}, {customer_id = {is = "16BjgETyVrQbiGhA"}, date = {after = 1767225600}}}),
	annotations = READ,
	outputSchema = LIST_OUTPUT,
}
function invoices.list(params: Options?): any
	return request("invoices.list", "GET", "/invoices", params, true)
end

invoices.help.functions.retrieve = {
	description = "One invoice: {invoice}, with line_items, discounts, taxes, linked_payments and amount_due. line_items_limit (1 to 300) and line_items_offset page through long invoices.",
	args = {"id", "params"},
	inputSchema = byId("Invoice", "1043", {
		type = "object",
		properties = {line_items_limit = {type = "integer", minimum = 1, maximum = 300}, line_items_offset = {type = "string", minLength = 1}},
		additionalProperties = false, examples = {{line_items_limit = 50}},
	}),
	annotations = READ,
	outputSchema = returns("invoice"),
}
function invoices.retrieve(invoiceId: string, params: Options?): any
	return request("invoices.retrieve", "GET", "/invoices/" .. id(invoiceId, "id"), params)
end

invoices.help.functions.pdf = {
	description = "A link to the invoice PDF: {download = {download_url, valid_till, mime_type}}. The link works without signing in and expires after 60 minutes. disposition_type inline opens it in a browser instead of downloading.",
	args = {"id", "params"},
	inputSchema = byId("Invoice", "1043", PDF_PARAMS),
	annotations = READ,
	outputSchema = returns("download"),
}
function invoices.pdf(invoiceId: string, params: Options?): any
	return request("invoices.pdf", "POST", "/invoices/" .. id(invoiceId, "id") .. "/pdf", params)
end

creditNotes.help.functions.list = {
	description = "List credit notes; each entry is {credit_note}. type is adjustment or refundable; status is adjusted, refunded, refund_due or voided. Filters: id, customer_id, subscription_id, reference_invoice_id, type, reason_code, create_reason_code, status, date, total, price_type, amount_allocated, amount_refunded, amount_available, voided_at, updated_at, channel; sort_by date.",
	inputSchema = listInput({
		include_deleted = INCLUDE_DELETED, id = ID, customer_id = ID, subscription_id = OPTIONAL_ID, reference_invoice_id = OPTIONAL_ID,
		type = ENUM, reason_code = ENUM, create_reason_code = ID, status = ENUM, date = TIME, total = AMOUNT, price_type = ENUM,
		amount_allocated = AMOUNT, amount_refunded = AMOUNT, amount_available = AMOUNT, voided_at = TIME, updated_at = TIME,
		channel = ENUM, sort_by = sortBy("date"),
	}, {{customer_id = {is = "16BjgETyVrQbiGhA"}}, {status = {is = "refund_due"}, sort_by = {desc = "date"}}}),
	annotations = READ,
	outputSchema = LIST_OUTPUT,
}
function creditNotes.list(params: Options?): any
	return request("creditNotes.list", "GET", "/credit_notes", params, true)
end

creditNotes.help.functions.retrieve = {
	description = "One credit note: {credit_note}, with line_items, allocations and linked_refunds. line_items_limit (1 to 300) and line_items_offset page through long credit notes.",
	args = {"id", "params"},
	inputSchema = byId("Credit note", "CN-12", {
		type = "object",
		properties = {line_items_limit = {type = "integer", minimum = 1, maximum = 300}, line_items_offset = {type = "string", minLength = 1}},
		additionalProperties = false, examples = {{line_items_limit = 50}},
	}),
	annotations = READ,
	outputSchema = returns("credit_note"),
}
function creditNotes.retrieve(creditNoteId: string, params: Options?): any
	return request("creditNotes.retrieve", "GET", "/credit_notes/" .. id(creditNoteId, "id"), params)
end

creditNotes.help.functions.pdf = {
	description = "A link to the credit note PDF: {download = {download_url, valid_till, mime_type}}. The link works without signing in and expires after 60 minutes.",
	args = {"id", "params"},
	inputSchema = byId("Credit note", "CN-12", PDF_PARAMS),
	annotations = READ,
	outputSchema = returns("download"),
}
function creditNotes.pdf(creditNoteId: string, params: Options?): any
	return request("creditNotes.pdf", "POST", "/credit_notes/" .. id(creditNoteId, "id") .. "/pdf", params)
end

transactions.help.functions.list = {
	description = "List transactions; each entry is {transaction}. type is authorization, payment, refund or payment_reversal; status is in_progress, success, voided, failure, timeout, needs_attention or late_failure. Filters: id, customer_id, subscription_id, payment_source_id, payment_method, gateway, gateway_account_id, id_at_gateway, reference_number, type, date, amount, amount_capturable, status, updated_at; sort_by date or updated_at.",
	inputSchema = listInput({
		include_deleted = INCLUDE_DELETED, id = ID, customer_id = OPTIONAL_ID, subscription_id = OPTIONAL_ID, payment_source_id = OPTIONAL_ID,
		payment_method = ENUM, gateway = ENUM, gateway_account_id = ID, id_at_gateway = filter("is", "is_not", "starts_with"),
		reference_number = TEXT, type = ENUM, date = TIME, amount = AMOUNT, amount_capturable = AMOUNT, status = ENUM,
		updated_at = TIME, sort_by = sortBy("date", "updated_at"),
	}, {{status = {is = "failure"}, date = {after = 1767225600}}, {customer_id = {is = "16BjgETyVrQbiGhA"}, type = {is = "refund"}}}),
	annotations = READ,
	outputSchema = LIST_OUTPUT,
}
function transactions.list(params: Options?): any
	return request("transactions.list", "GET", "/transactions", params, true)
end

transactions.help.functions.retrieve = {
	description = "One transaction: {transaction}, with linked_invoices, linked_credit_notes and linked_refunds.",
	args = {"id"},
	inputSchema = byId("Transaction", "txn_AzZlGJTgO9I1t3Kk"),
	annotations = READ,
	outputSchema = returns("transaction"),
}
function transactions.retrieve(transactionId: string): any
	return request("transactions.retrieve", "GET", "/transactions/" .. id(transactionId, "id"))
end

paymentSources.help.functions.list = {
	description = "List payment sources; each entry is {payment_source}, with masked card or bank details. Filters: customer_id, type, status, updated_at, created_at; subscription_id (a plain value) lists the sources a subscription pays with; sort_by created_at or updated_at.",
	inputSchema = listInput({
		include_deleted = INCLUDE_DELETED, subscription_id = {type = "string", minLength = 1}, customer_id = ID, type = ENUM,
		status = ENUM, updated_at = TIME, created_at = TIME, sort_by = sortBy("created_at", "updated_at"),
	}, {{customer_id = {is = "16BjgETyVrQbiGhA"}}, {status = {is = "expiring"}}}),
	annotations = READ,
	outputSchema = LIST_OUTPUT,
}
function paymentSources.list(params: Options?): any
	return request("paymentSources.list", "GET", "/payment_sources", params, true)
end

paymentSources.help.functions.retrieve = {
	description = "One payment source: {payment_source}, with masked card or bank details.",
	args = {"id"},
	inputSchema = byId("Payment source", "pm_AzZlGJTgO9I1t3Kk"),
	annotations = READ,
	outputSchema = returns("payment_source"),
}
function paymentSources.retrieve(paymentSourceId: string): any
	return request("paymentSources.retrieve", "GET", "/payment_sources/" .. id(paymentSourceId, "id"))
end

itemFamilies.help.functions.list = {
	description = "List item families; each entry is {item_family}. Filters: id, name, updated_at, business_entity_id, include_site_level_resources.",
	inputSchema = listInput({
		id = ID, name = filter("is", "is_not", "starts_with"), updated_at = TIME, business_entity_id = filter("is_present", "is"),
		include_site_level_resources = FLAG,
	}, {{}, {name = {starts_with = "Cloud"}}}),
	annotations = READ,
	outputSchema = LIST_OUTPUT,
}
function itemFamilies.list(params: Options?): any
	return request("itemFamilies.list", "GET", "/item_families", params, true)
end

itemFamilies.help.functions.retrieve = {
	description = "One item family: {item_family}.",
	args = {"id"},
	inputSchema = byId("Item family", "cloud-storage"),
	annotations = READ,
	outputSchema = returns("item_family"),
}
function itemFamilies.retrieve(itemFamilyId: string): any
	return request("itemFamilies.retrieve", "GET", "/item_families/" .. id(itemFamilyId, "id"))
end

items.help.functions.list = {
	description = "List items; each entry is {item}. type is plan, addon or charge. Filters: id, item_family_id, type, name, item_applicability, status, is_giftable, updated_at, enabled_for_checkout, enabled_in_portal, metered, usage_calculation, channel, business_entity_id, include_site_level_resources, bundle_configuration (type: {is = ...}); sort_by name, id or updated_at.",
	inputSchema = listInput({
		id = ID, item_family_id = ID, type = ENUM, name = filter("is", "is_not", "starts_with"), item_applicability = ENUM,
		status = ENUM, is_giftable = FLAG, updated_at = TIME, enabled_for_checkout = FLAG, enabled_in_portal = FLAG, metered = FLAG,
		usage_calculation = ENUM, channel = ENUM, business_entity_id = filter("is_present", "is"), include_site_level_resources = FLAG,
		sort_by = sortBy("name", "id", "updated_at"),
		bundle_configuration = {type = "object", properties = {type = ENUM}, additionalProperties = false},
	}, {{type = {is = "plan"}, status = {is = "active"}}, {item_family_id = {is = "cloud-storage"}}}),
	annotations = READ,
	outputSchema = LIST_OUTPUT,
}
function items.list(params: Options?): any
	return request("items.list", "GET", "/items", params, true)
end

items.help.functions.retrieve = {
	description = "One item: {item}.",
	args = {"id"},
	inputSchema = byId("Item", "silver-plan"),
	annotations = READ,
	outputSchema = returns("item"),
}
function items.retrieve(itemId: string): any
	return request("items.retrieve", "GET", "/items/" .. id(itemId, "id"))
end

itemPrices.help.functions.list = {
	description = "List item prices; each entry is {item_price}. pricing_model is flat_fee, per_unit, tiered, volume or stairstep; price is in the minor unit. Filters: id, name, pricing_model, item_id, item_family_id, item_type, currency_code, price_variant_id, trial_period, trial_period_unit, status, updated_at, business_entity_id, include_site_level_resources, period_unit, period, channel; sort_by name, id or updated_at.",
	inputSchema = listInput({
		id = ID, name = ID, pricing_model = ENUM, item_id = ID, item_family_id = ID, item_type = ENUM, currency_code = ID,
		price_variant_id = ID, trial_period = AMOUNT, trial_period_unit = ENUM, status = ENUM, updated_at = TIME,
		business_entity_id = filter("is_present", "is"), include_site_level_resources = FLAG, period_unit = ENUM, period = AMOUNT,
		channel = ENUM, sort_by = sortBy("name", "id", "updated_at"),
	}, {{item_id = {is = "silver-plan"}}, {currency_code = {is = "EUR"}, period_unit = {is = "year"}, status = {is = "active"}}}),
	annotations = READ,
	outputSchema = LIST_OUTPUT,
}
function itemPrices.list(params: Options?): any
	return request("itemPrices.list", "GET", "/item_prices", params, true)
end

itemPrices.help.functions.retrieve = {
	description = "One item price: {item_price}, with tiers for tiered, volume and stairstep pricing.",
	args = {"id"},
	inputSchema = byId("Item price", "silver-plan-USD-monthly"),
	annotations = READ,
	outputSchema = returns("item_price"),
}
function itemPrices.retrieve(itemPriceId: string): any
	return request("itemPrices.retrieve", "GET", "/item_prices/" .. id(itemPriceId, "id"))
end

attachedItems.help.functions.list = {
	description = "The addons and charges attached to a plan item; each entry is {attached_item}. type is recommended, mandatory or optional. Filters: id, item_id, type, item_type, charge_on_event, updated_at.",
	args = {"id", "params"},
	inputSchema = byId("Plan item", "silver-plan", listInput({
		id = ID, item_id = ID, type = ENUM, item_type = ENUM, charge_on_event = ENUM, updated_at = TIME,
	}, {{type = {is = "mandatory"}}})),
	annotations = READ,
	outputSchema = LIST_OUTPUT,
}
function attachedItems.list(itemId: string, params: Options?): any
	return request("attachedItems.list", "GET", "/items/" .. id(itemId, "id") .. "/attached_items", params, true)
end

coupons.help.functions.list = {
	description = "List coupons; each entry is {coupon}. discount_type is fixed_amount or percentage; status is active, expired, archived or deleted. Filters: id, name, discount_type, duration_type, status, apply_on, created_at, updated_at, currency_code, applicable_item_price_ids ({['in'] = {...}} or {is = ...}); sort_by created_at.",
	inputSchema = listInput({
		id = ID, name = ID, discount_type = ENUM, duration_type = ENUM, status = ENUM, apply_on = ENUM, created_at = TIME,
		updated_at = TIME, currency_code = ID, applicable_item_price_ids = filter("in", "is"), sort_by = sortBy("created_at"),
	}, {{status = {is = "active"}}}),
	annotations = READ,
	outputSchema = LIST_OUTPUT,
}
function coupons.list(params: Options?): any
	return request("coupons.list", "GET", "/coupons", params, true)
end

coupons.help.functions.retrieve = {
	description = "One coupon: {coupon}.",
	args = {"id"},
	inputSchema = byId("Coupon", "SUMMER20"),
	annotations = READ,
	outputSchema = returns("coupon"),
}
function coupons.retrieve(couponId: string): any
	return request("coupons.retrieve", "GET", "/coupons/" .. id(couponId, "id"))
end

couponCodes.help.functions.list = {
	description = "List coupon codes from coupon sets; each entry is {coupon_code}. status is not_redeemed, redeemed or archived. Filters: code, coupon_id, coupon_set_name, status.",
	inputSchema = listInput({
		code = ID, coupon_id = ID, coupon_set_name = filter("is", "is_not", "starts_with"), status = ENUM,
	}, {{coupon_id = {is = "SUMMER20"}, status = {is = "not_redeemed"}}}),
	annotations = READ,
	outputSchema = LIST_OUTPUT,
}
function couponCodes.list(params: Options?): any
	return request("couponCodes.list", "GET", "/coupon_codes", params, true)
end

estimates.help.functions.upcomingInvoicesEstimate = {
	description = "The invoices a customer's subscriptions will produce at their next renewals: {estimate = {invoice_estimates}}. include_usage_charges adds metered usage so far.",
	args = {"id", "params"},
	inputSchema = byId("Customer", "16BjgETyVrQbiGhA", {
		type = "object", properties = {include_usage_charges = {type = "boolean"}}, additionalProperties = false,
		examples = {{include_usage_charges = true}},
	}),
	annotations = READ,
	outputSchema = returns("estimate"),
}
function estimates.upcomingInvoicesEstimate(customerId: string, params: Options?): any
	return request("estimates.upcomingInvoicesEstimate", "GET", "/customers/" .. id(customerId, "id") .. "/upcoming_invoices_estimate", params)
end

estimates.help.functions.renewalEstimate = {
	description = "The invoice a subscription's next renewal will produce: {estimate = {subscription_estimate, invoice_estimate}}.",
	args = {"id", "params"},
	inputSchema = byId("Subscription", "AzZlGJTgO9I1t3Kk", {
		type = "object",
		properties = {
			include_delayed_charges = {type = "boolean"}, use_existing_balances = {type = "boolean"},
			ignore_scheduled_cancellation = {type = "boolean"}, ignore_scheduled_changes = {type = "boolean"},
			exclude_tax_type = {type = "string", enum = {"exclusive", "none"}},
		},
		additionalProperties = false, examples = {{ignore_scheduled_cancellation = true}},
	}),
	annotations = READ,
	outputSchema = returns("estimate"),
}
function estimates.renewalEstimate(subscriptionId: string, params: Options?): any
	return request("estimates.renewalEstimate", "GET", "/subscriptions/" .. id(subscriptionId, "id") .. "/renewal_estimate", params)
end

-- Shared shapes of the estimate bodies.
local SUBSCRIPTION_ITEMS = {
	type = "array", minItems = 1,
	items = {
		type = "object", required = {"item_price_id"}, additionalProperties = true,
		properties = {item_price_id = {type = "string", minLength = 1}, quantity = {type = "integer", minimum = 1}, unit_price = {type = "integer"}, billing_cycles = {type = "integer"}},
	},
}
local ADDRESS = {type = "object", properties = {line1 = {type = "string"}, city = {type = "string"}, state_code = {type = "string"}, zip = {type = "string"}, country = {type = "string", description = "ISO 3166-1 alpha-2."}}, additionalProperties = true}
local COUPON_IDS = {type = "array", items = {type = "string", minLength = 1}, minItems = 1}

estimates.help.functions.createSubItemEstimate = {
	description = "What a new subscription would cost, without creating anything: {estimate = {subscription_estimate, invoice_estimate?, next_invoice_estimate?}}. Give subscription_items with item_price_id and quantity; billing_address or customer tax details refine taxes. Taxes may be computed by the site's tax provider.",
	inputSchema = {
		type = "object", required = {"subscription_items"}, additionalProperties = true,
		properties = {
			subscription_items = SUBSCRIPTION_ITEMS, coupon_ids = COUPON_IDS, billing_address = ADDRESS, shipping_address = ADDRESS,
			subscription = {type = "object", properties = {trial_end = {type = "integer"}, start_date = {type = "integer"}}, additionalProperties = true},
			customer = {type = "object", properties = {vat_number = {type = "string"}, taxability = {type = "string", enum = {"taxable", "exempt"}}}, additionalProperties = true},
			billing_cycles = {type = "integer", minimum = 1}, invoice_immediately = {type = "boolean"},
		},
		examples = {{subscription_items = {{item_price_id = "silver-plan-USD-monthly", quantity = 3}}, billing_address = {country = "US", zip = "94105"}}},
	},
	annotations = READ,
	outputSchema = returns("estimate"),
}
function estimates.createSubItemEstimate(params: Options): any
	return request("estimates.createSubItemEstimate", "POST", "/estimates/create_subscription_for_items", params)
end

estimates.help.functions.updateSubscriptionForItems = {
	description = "What changing a subscription would cost, without changing it: {estimate = {subscription_estimate, invoice_estimate?, credit_note_estimates?, unbilled_charge_estimates?}}. subscription.id names it; subscription_items are added or updated (replace_items_list = true replaces them all); end_of_term = true applies the change at renewal; prorate controls proration.",
	inputSchema = {
		type = "object", required = {"subscription"}, additionalProperties = true,
		properties = {
			subscription = {type = "object", required = {"id"}, properties = {id = {type = "string", minLength = 1}}, additionalProperties = true},
			subscription_items = SUBSCRIPTION_ITEMS, replace_items_list = {type = "boolean"}, coupon_ids = COUPON_IDS,
			end_of_term = {type = "boolean"}, prorate = {type = "boolean"}, changes_scheduled_at = {type = "integer"},
			change_option = {type = "string", enum = {"immediately", "end_of_term", "specific_date"}}, billing_address = ADDRESS,
		},
		examples = {{subscription = {id = "AzZlGJTgO9I1t3Kk"}, subscription_items = {{item_price_id = "gold-plan-USD-monthly", quantity = 3}}, replace_items_list = true}},
	},
	annotations = READ,
	outputSchema = returns("estimate"),
}
function estimates.updateSubscriptionForItems(params: Options): any
	return request("estimates.updateSubscriptionForItems", "POST", "/estimates/update_subscription_for_items", params)
end

estimates.help.functions.createInvoiceForItems = {
	description = "What a one-off invoice would come to, without creating it: {estimate = {invoice_estimate}}. invoice.customer_id names the customer; item_prices are charge item prices with quantities; charges are ad hoc amounts with descriptions.",
	inputSchema = {
		type = "object", required = {"invoice"}, additionalProperties = true,
		properties = {
			invoice = {type = "object", required = {"customer_id"}, properties = {customer_id = {type = "string", minLength = 1}, subscription_id = {type = "string"}}, additionalProperties = true},
			item_prices = {type = "array", minItems = 1, items = {type = "object", required = {"item_price_id"}, properties = {item_price_id = {type = "string", minLength = 1}, quantity = {type = "integer", minimum = 1}, unit_price = {type = "integer"}}, additionalProperties = true}},
			charges = {type = "array", minItems = 1, items = {type = "object", required = {"amount", "description"}, properties = {amount = {type = "integer", minimum = 1}, description = {type = "string", minLength = 1}}, additionalProperties = true}},
			currency_code = {type = "string"}, coupon_ids = COUPON_IDS,
		},
		examples = {{invoice = {customer_id = "16BjgETyVrQbiGhA"}, charges = {{amount = 2500, description = "Onboarding session"}}}},
	},
	annotations = READ,
	outputSchema = returns("estimate"),
}
function estimates.createInvoiceForItems(params: Options): any
	return request("estimates.createInvoiceForItems", "POST", "/estimates/create_invoice_for_items", params)
end

-- Event content can carry records this connection doesn't otherwise return: full virtual bank account
-- numbers, payment tokens and gateway payment intents.
local function redact(event: any)
	local content = if type(event) == "table" then event.content else nil
	if type(content) == "table" then
		content.virtual_bank_account = nil
		content.token = nil
		content.payment_intent = nil
	end
end

events.help.functions.list = {
	description = "List events, the site's change history; each entry is {event = {id, occurred_at, source, user, event_type, content}}. content snapshots the records affected at that time; retrieve them for their current state. Filters: id, webhook_status, event_type (such as subscription_cancelled or payment_failed), source, occurred_at; sort_by occurred_at. Use occurred_at = {after = ...} with sort_by = {asc = 'occurred_at'} to follow changes.",
	inputSchema = listInput({
		id = ID, webhook_status = ENUM, event_type = ENUM, source = ENUM, occurred_at = TIME, sort_by = sortBy("occurred_at"),
	}, {{event_type = {["in"] = {"subscription_cancelled", "payment_failed"}}, occurred_at = {after = 1767225600}, sort_by = {asc = "occurred_at"}}}),
	annotations = READ,
	outputSchema = LIST_OUTPUT,
}
function events.list(params: Options?): any
	local page = request("events.list", "GET", "/events", params, true)
	for _, entry in page.list do redact(if type(entry) == "table" then entry.event else nil) end
	return page
end

events.help.functions.retrieve = {
	description = "One event: {event}. Chargebee keeps events retrievable for 90 days.",
	args = {"id"},
	inputSchema = byId("Event", "ev_16BPgETyVrQbiGhA"),
	annotations = READ,
	outputSchema = returns("event"),
}
function events.retrieve(eventId: string): any
	local result = request("events.retrieve", "GET", "/events/" .. id(eventId, "id"))
	redact(result.event)
	return result
end

comments.help.functions.list = {
	description = "List comments; each entry is {comment}. entity_type with entity_id narrows to one record's comments; sort_by created_at.",
	inputSchema = listInput({
		entity_type = {type = "string", enum = {"customer", "subscription", "invoice", "quote", "credit_note", "transaction", "plan", "addon", "coupon", "order", "business_entity", "item_family", "item", "item_price", "price_variant", "task"}},
		entity_id = {type = "string", minLength = 1}, created_at = TIME, sort_by = sortBy("created_at"),
	}, {{entity_type = "customer", entity_id = "16BjgETyVrQbiGhA"}}),
	annotations = READ,
	outputSchema = LIST_OUTPUT,
}
function comments.list(params: Options?): any
	return request("comments.list", "GET", "/comments", params, true)
end

comments.help.functions.retrieve = {
	description = "One comment: {comment}.",
	args = {"id"},
	inputSchema = byId("Comment", "cmt_16BPgETyVrQbiGhA"),
	annotations = READ,
	outputSchema = returns("comment"),
}
function comments.retrieve(commentId: string): any
	return request("comments.retrieve", "GET", "/comments/" .. id(commentId, "id"))
end

promotionalCredits.help.functions.list = {
	description = "List promotional credits added to or deducted from customers; each entry is {promotional_credit}. type is increment or decrement. Filters: id, created_at, type, customer_id.",
	inputSchema = listInput({
		id = filter("is", "is_not", "starts_with"), created_at = TIME, type = ENUM, customer_id = filter("is", "is_not", "starts_with"),
	}, {{customer_id = {is = "16BjgETyVrQbiGhA"}}}),
	annotations = READ,
	outputSchema = LIST_OUTPUT,
}
function promotionalCredits.list(params: Options?): any
	return request("promotionalCredits.list", "GET", "/promotional_credits", params, true)
end

promotionalCredits.help.functions.retrieve = {
	description = "One promotional credit: {promotional_credit}.",
	args = {"id"},
	inputSchema = byId("Promotional credit", "pc_16BPgETyVrQbiGhA"),
	annotations = READ,
	outputSchema = returns("promotional_credit"),
}
function promotionalCredits.retrieve(creditId: string): any
	return request("promotionalCredits.retrieve", "GET", "/promotional_credits/" .. id(creditId, "id"))
end

return {
	help = help,
	configurations = configurations, customers = customers, subscriptions = subscriptions, invoices = invoices,
	creditNotes = creditNotes, transactions = transactions, paymentSources = paymentSources, itemFamilies = itemFamilies,
	items = items, itemPrices = itemPrices, attachedItems = attachedItems, coupons = coupons, couponCodes = couponCodes,
	estimates = estimates, events = events, comments = comments, promotionalCredits = promotionalCredits,
}
