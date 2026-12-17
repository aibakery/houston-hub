-- Chargebee Billing API v2, Product Catalog 2.0 (https://apidocs.chargebee.com/docs/api). Arguments and results keep Chargebee's native field names.
type Options = {[string]: any}

local SITE = if type(config.site) == "string" then string.lower(config.site) else ""
local WRITE = houston.allows("data:write")
local READ = {readOnlyHint = true, openWorldHint = true}
local CHANGE = {readOnlyHint = false, destructiveHint = false, idempotentHint = false, openWorldHint = true}
local DESTRUCTIVE = {readOnlyHint = false, destructiveHint = true, idempotentHint = false, openWorldHint = true}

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

-- Whether the site runs Product Catalog 1.0 only, which rejects the catalog 2.0 writes this connection makes.
-- Any failure of the check counts as no, so the original error is reported.
local function catalogV1Only(): boolean
	local ok, value = pcall(function(): any
		local response = await(http.request({method = "GET", url = api() .. "/configurations", headers = {Accept = {"application/json"}}})) :: HttpResponse
		if response.statusCode ~= 200 then
			response.body:close()
			return nil
		end
		return json.decode(await(response.body:readPrefix(16384)))
	end)
	local site = if ok and type(value) == "table" and type(value.configurations) == "table" then value.configurations[1] else nil
	return type(site) == "table" and site.product_catalog_version == "v1" and site.chargebee_response_schema_type == "plans_addons"
end

local function fail(operation: string, response: HttpResponse, catalog: boolean?): never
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
	if catalog and (response.statusCode == 400 or response.statusCode == 404) and catalogV1Only() then
		message = "This Chargebee site runs Product Catalog 1.0 only, and this connection supports Product Catalog 2.0. " .. message
	end
	return houston.fail({operation = operation, layer = "upstream", upstream_status = response.statusCode,
		retryable = response.statusCode == 429 or response.statusCode >= 500, message = message})
end

-- kind is "list" for paged lists, "write" for changes, and "catalogWrite" for changes that only Product Catalog 2.0
-- sites accept.
local function request(operation: string, method: string, path: string, params: Options?, kind: string?): any
	local base = api()
	assert(params == nil or type(params) == "table", operation .. " params must be an object")
	if params ~= nil and next(params) ~= nil then assert(fields(params, "params") ~= nil, operation .. " params must be an object") end
	local args: Options = if params then table.clone(params) else {}
	local headers: HttpHeaders = {Accept = {"application/json"}}
	if kind == "write" or kind == "catalogWrite" then
		local key = args.idempotencyKey
		args.idempotencyKey = nil
		if key ~= nil then
			assert(type(key) == "string" and key ~= "" and #key <= 100 and string.find(key, "%c") == nil,
				"idempotencyKey must be 1 to 100 characters without control characters")
			headers["chargebee-idempotency-key"] = {key}
		end
	end
	if kind == "list" then
		if args.limit == nil then args.limit = 100 end
		local limit = args.limit
		assert(type(limit) == "number" and limit == math.floor(limit) and limit >= 1 and limit <= 100, "limit must be an integer from 1 to 100")
	end
	local parts: {string} = {}
	if next(args) ~= nil then encode(parts, args, method == "GET") end
	local target = base .. path
	local body: string? = nil
	if method == "GET" then
		if #parts > 0 then target ..= "?" .. table.concat(parts, "&") end
	else
		headers["Content-Type"] = {"application/x-www-form-urlencoded"}
		body = table.concat(parts, "&")
	end
	local response = await(http.request({method = method, url = target, headers = headers, body = body})) :: HttpResponse
	if response.statusCode ~= 200 then fail(operation, response, kind == "catalogWrite") end
	local raw = await(response.body:readAll())
	local ok, value = pcall(json.decode, raw)
	if not ok or type(value) ~= "table" or string.match(raw, "^%s*{") == nil or (kind == "list" and type(value.list) ~= "table") then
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
	local properties: Options = {id = {type = {"string", "integer"}, minLength = 1, description = name .. " ID."}}
	local sample: Options = {id = example}
	if extra then
		properties.params = extra
		sample.params = extra.examples[1]
	end
	local required = if extra and extra.required then {"id", "params"} else {"id"}
	return {type = "object", properties = properties, required = required, additionalProperties = false, examples = {sample}}
end
-- The options object of a write: Chargebee's parameters, of which the most useful are listed, and idempotencyKey.
local function writeParams(properties: Options, example: Options, required: {string}?): Options
	properties.idempotencyKey = {
		type = "string", minLength = 1, maxLength = 100,
		description = "Optional. A unique key, such as a UUID, for this one intended change. Within 30 minutes, the same key with the same parameters returns the first result instead of repeating the change.",
	}
	return {type = "object", properties = properties, required = required, additionalProperties = true, examples = {example}}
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
as 150 requests a minute, shared with its other integrations; 429 and 5xx are retryable, with Retry-After when sent.]]
		.. (if WRITE then [[


Writes act on the live site as the Chargebee app would: they can charge or refund customers' payment methods and send
Chargebee's emails and webhooks. Read the record first and preview subscription changes with estimates. A write takes
idempotencyKey in its options: one unique key, such as a UUID, per intended change. Retrying with the same key and
parameters within 30 minutes returns the first result instead of repeating the change. Chargebee also stores 5xx
replies under the key, so after a 5xx or a timeout, retrieve the record to see whether the change happened, and only
then retry with a new key. 409 invalid_state_for_request means the record's state doesn't allow the change; it is not
retryable.]] else ""),
	functions = {} :: {[string]: any},
	namespaces = {
		configurations = "The site's name and product catalog version.",
		customers = if WRITE then "Read, create, update and delete customers." else "Read customers and their contacts.",
		subscriptions = if WRITE then "Read, create and change subscriptions: change items, pause, resume, cancel and reactivate."
			else "Read subscriptions, their scheduled changes and discounts.",
		invoices = if WRITE then "Read invoices and get their PDFs; create one-off invoices, record or collect payments, refund, void and apply credits."
			else "Read invoices and get their PDFs.",
		creditNotes = if WRITE then "Read, create, refund and void credit notes, and get their PDFs." else "Read credit notes and get their PDFs.",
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
		comments = if WRITE then "Read, add and delete comments on customers, subscriptions, invoices and other records."
			else "Read comments on customers, subscriptions, invoices and other records.",
		promotionalCredits = if WRITE then "Read, add and deduct customers' promotional credits."
			else "Read promotional credits given to or taken from customers.",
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
	return request("customers.list", "GET", "/customers", params, "list")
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
	return request("customers.contactsForCustomer", "GET", "/customers/" .. id(customerId, "id") .. "/contacts", params, "list")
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
	return request("subscriptions.list", "GET", "/subscriptions", params, "list")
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
	return request("subscriptions.listDiscounts", "GET", "/subscriptions/" .. id(subscriptionId, "id") .. "/discounts", params, "list")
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
	return request("invoices.list", "GET", "/invoices", params, "list")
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
	return request("creditNotes.list", "GET", "/credit_notes", params, "list")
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
	return request("transactions.list", "GET", "/transactions", params, "list")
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
	return request("paymentSources.list", "GET", "/payment_sources", params, "list")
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
	return request("itemFamilies.list", "GET", "/item_families", params, "list")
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
	return request("items.list", "GET", "/items", params, "list")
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
	return request("itemPrices.list", "GET", "/item_prices", params, "list")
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
	return request("attachedItems.list", "GET", "/items/" .. id(itemId, "id") .. "/attached_items", params, "list")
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
	return request("coupons.list", "GET", "/coupons", params, "list")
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
	return request("couponCodes.list", "GET", "/coupon_codes", params, "list")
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
	local page = request("events.list", "GET", "/events", params, "list")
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
	return request("comments.list", "GET", "/comments", params, "list")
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
	return request("promotionalCredits.list", "GET", "/promotional_credits", params, "list")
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

if WRITE then
	local TEXT_VALUE = {type = "string", minLength = 1}
	local TIMESTAMP = {type = "integer", description = "Unix time in seconds."}
	local AMOUNT_VALUE = {type = "integer", minimum = 1, description = "In the currency's minor unit."}
	local AUTO_COLLECTION = {type = "string", enum = {"on", "off"}}
	local META_DATA = {type = "object", description = "Key-value pairs, sent as JSON."}
	local CREDIT_NOTE_REASON = {type = "object", properties = {
		reason_code = {type = "string", enum = {"product_unsatisfactory", "service_unsatisfactory", "order_change", "order_cancellation", "waiver", "other"}},
		create_reason_code = {type = "string", description = "A reason code from the site's settings, instead of reason_code."},
	}, additionalProperties = false}

	customers.help.functions.create = {
		description = "Create a customer: {customer}. id is generated unless given. Card, bank and payment token details are refused: customers add their payment methods in Chargebee's own pages.",
		inputSchema = writeParams({
			id = {type = "string", minLength = 1, maxLength = 50}, first_name = TEXT_VALUE, last_name = TEXT_VALUE, email = TEXT_VALUE,
			company = TEXT_VALUE, phone = TEXT_VALUE, preferred_currency_code = TEXT_VALUE, locale = TEXT_VALUE,
			auto_collection = AUTO_COLLECTION, net_term_days = {type = "integer", minimum = 0}, vat_number = TEXT_VALUE,
			taxability = {type = "string", enum = {"taxable", "exempt", "zero_rated"}}, billing_address = ADDRESS,
			invoice_notes = TEXT_VALUE, meta_data = META_DATA,
		}, {first_name = "Ann", last_name = "Lee", email = "ann@example.com", company = "Acme", billing_address = {country = "US", zip = "94105"}}),
		annotations = CHANGE,
		outputSchema = returns("customer"),
	}
	function customers.create(params: Options?): any
		return request("customers.create", "POST", "/customers", params, "write")
	end

	customers.help.functions.update = {
		description = "Update a customer's details: {customer}. Only the given fields change. Use updateBillingInfo for the billing address and VAT number.",
		args = {"id", "params"},
		inputSchema = byId("Customer", "16BjgETyVrQbiGhA", writeParams({
			first_name = TEXT_VALUE, last_name = TEXT_VALUE, email = TEXT_VALUE, company = TEXT_VALUE, phone = TEXT_VALUE,
			locale = TEXT_VALUE, auto_collection = AUTO_COLLECTION, net_term_days = {type = "integer", minimum = 0},
			taxability = {type = "string", enum = {"taxable", "exempt", "zero_rated"}}, invoice_notes = TEXT_VALUE, meta_data = META_DATA,
		}, {email = "billing@acme.example", idempotencyKey = "6f1c2a0e-7b0d-4a35-9d7e-3c1f2b8a9e10"})),
		annotations = CHANGE,
		outputSchema = returns("customer"),
	}
	function customers.update(customerId: string, params: Options?): any
		local segment = id(customerId, "id")
		-- POST /customers/{id} is also the shape of /customers/move and /customers/merge.
		assert(string.lower(segment) ~= "move" and string.lower(segment) ~= "merge", "id must be a customer ID, not move or merge")
		return request("customers.update", "POST", "/customers/" .. segment, params, "write")
	end

	customers.help.functions.updateBillingInfo = {
		description = "Update a customer's billing address and tax details: {customer}.",
		args = {"id", "params"},
		inputSchema = byId("Customer", "16BjgETyVrQbiGhA", writeParams({
			billing_address = ADDRESS, vat_number = TEXT_VALUE, business_customer_without_vat_number = {type = "boolean"},
		}, {billing_address = {line1 = "1 Market St", city = "San Francisco", state_code = "CA", zip = "94105", country = "US"}})),
		annotations = CHANGE,
		outputSchema = returns("customer"),
	}
	function customers.updateBillingInfo(customerId: string, params: Options?): any
		return request("customers.updateBillingInfo", "POST", "/customers/" .. id(customerId, "id") .. "/update_billing_info", params, "write")
	end

	customers.help.functions.delete = {
		description = "Permanently delete a customer, with their subscriptions, after a few minutes: {customer}. This can't be undone; to stop billing and keep the records, cancel or pause the subscriptions instead. delete_payment_method true also removes their payment methods from the gateway.",
		args = {"id", "params"},
		inputSchema = byId("Customer", "16BjgETyVrQbiGhA", writeParams({delete_payment_method = {type = "boolean"}}, {delete_payment_method = false})),
		annotations = DESTRUCTIVE,
		outputSchema = returns("customer"),
	}
	function customers.delete(customerId: string, params: Options?): any
		return request("customers.delete", "POST", "/customers/" .. id(customerId, "id") .. "/delete", params, "write")
	end

	subscriptions.help.functions.createWithItems = {
		description = "Create a subscription for a customer: {subscription, customer, card?, invoice?, unbilled_charges?}. It starts at once unless start_date or trial_end says otherwise, and with auto_collection on Chargebee charges the customer's payment method immediately. Preview it with estimates.createSubItemEstimate first.",
		args = {"id", "params"},
		inputSchema = byId("Customer", "16BjgETyVrQbiGhA", writeParams({
			subscription_items = SUBSCRIPTION_ITEMS, coupon_ids = COUPON_IDS, start_date = TIMESTAMP, trial_end = TIMESTAMP,
			billing_cycles = {type = "integer", minimum = 1}, auto_collection = AUTO_COLLECTION, payment_source_id = TEXT_VALUE,
			po_number = TEXT_VALUE, invoice_immediately = {type = "boolean"}, shipping_address = ADDRESS, meta_data = META_DATA,
		}, {subscription_items = {{item_price_id = "silver-plan-USD-monthly", quantity = 3}}, idempotencyKey = "0b3d8c6e-1f4a-4e2b-8c5d-7a9e1b2c3d4f"},
			{"subscription_items"})),
		annotations = DESTRUCTIVE,
		outputSchema = returns("subscription", "customer"),
	}
	function subscriptions.createWithItems(customerId: string, params: Options): any
		return request("subscriptions.createWithItems", "POST", "/customers/" .. id(customerId, "id") .. "/subscription_for_items", params, "catalogWrite")
	end

	subscriptions.help.functions.updateForItems = {
		description = "Change a subscription's items, quantities, coupons or terms: {subscription, customer, card?, invoice?, unbilled_charges?, credit_notes?}. subscription_items are added or updated; replace_items_list true replaces them all. change_option end_of_term applies the change at renewal; prorate controls credits and charges for a change mid-term. Preview it with estimates.updateSubscriptionForItems first.",
		args = {"id", "params"},
		inputSchema = byId("Subscription", "AzZlGJTgO9I1t3Kk", writeParams({
			subscription_items = SUBSCRIPTION_ITEMS, replace_items_list = {type = "boolean"}, coupon_ids = COUPON_IDS,
			replace_coupon_list = {type = "boolean"}, change_option = {type = "string", enum = {"immediately", "end_of_term", "specific_date"}},
			changes_scheduled_at = TIMESTAMP, prorate = {type = "boolean"}, invoice_immediately = {type = "boolean"},
			auto_collection = AUTO_COLLECTION, po_number = TEXT_VALUE, meta_data = META_DATA,
		}, {subscription_items = {{item_price_id = "gold-plan-USD-monthly", quantity = 3}}, replace_items_list = true, change_option = "end_of_term"})),
		annotations = DESTRUCTIVE,
		outputSchema = returns("subscription", "customer"),
	}
	function subscriptions.updateForItems(subscriptionId: string, params: Options?): any
		return request("subscriptions.updateForItems", "POST", "/subscriptions/" .. id(subscriptionId, "id") .. "/update_for_items", params, "catalogWrite")
	end

	subscriptions.help.functions.changeTermEnd = {
		description = "Move the end of a subscription's current term, which is its next billing date: {subscription, customer, card?, invoice?, unbilled_charges?, credit_notes?}. term_ends_at must be in the future; prorate adds prorated charges or credits.",
		args = {"id", "params"},
		inputSchema = byId("Subscription", "AzZlGJTgO9I1t3Kk", writeParams({
			term_ends_at = TIMESTAMP, prorate = {type = "boolean"}, invoice_immediately = {type = "boolean"},
		}, {term_ends_at = 1769904000, prorate = false}, {"term_ends_at"})),
		annotations = CHANGE,
		outputSchema = returns("subscription", "customer"),
	}
	function subscriptions.changeTermEnd(subscriptionId: string, params: Options): any
		return request("subscriptions.changeTermEnd", "POST", "/subscriptions/" .. id(subscriptionId, "id") .. "/change_term_end", params, "write")
	end

	subscriptions.help.functions.pause = {
		description = "Pause a subscription: {subscription, customer, card?, invoice?, unbilled_charges?, credit_notes?}. pause_option is immediately, end_of_term, specific_date (with pause_date) or billing_cycles (with skip_billing_cycles); resume_date schedules the resumption.",
		args = {"id", "params"},
		inputSchema = byId("Subscription", "AzZlGJTgO9I1t3Kk", writeParams({
			pause_option = {type = "string", enum = {"immediately", "end_of_term", "specific_date", "billing_cycles"}},
			pause_date = TIMESTAMP, resume_date = TIMESTAMP, skip_billing_cycles = {type = "integer", minimum = 1},
			unbilled_charges_handling = {type = "string", enum = {"no_action", "invoice"}},
			invoice_dunning_handling = {type = "string", enum = {"continue", "stop"}},
		}, {pause_option = "end_of_term", resume_date = 1772323200})),
		annotations = CHANGE,
		outputSchema = returns("subscription", "customer"),
	}
	function subscriptions.pause(subscriptionId: string, params: Options?): any
		return request("subscriptions.pause", "POST", "/subscriptions/" .. id(subscriptionId, "id") .. "/pause", params, "write")
	end

	subscriptions.help.functions.resume = {
		description = "Resume a paused subscription: {subscription, customer, card?, invoice?, unbilled_charges?}. resume_option is immediately or specific_date (with resume_date). Resuming immediately can invoice and charge the customer.",
		args = {"id", "params"},
		inputSchema = byId("Subscription", "AzZlGJTgO9I1t3Kk", writeParams({
			resume_option = {type = "string", enum = {"immediately", "specific_date"}}, resume_date = TIMESTAMP,
			charges_handling = {type = "string", enum = {"invoice_immediately", "add_to_unbilled_charges"}},
			unpaid_invoices_handling = {type = "string", enum = {"no_action", "schedule_payment_collection"}},
		}, {resume_option = "immediately"})),
		annotations = DESTRUCTIVE,
		outputSchema = returns("subscription", "customer"),
	}
	function subscriptions.resume(subscriptionId: string, params: Options?): any
		return request("subscriptions.resume", "POST", "/subscriptions/" .. id(subscriptionId, "id") .. "/resume", params, "write")
	end

	subscriptions.help.functions.cancelForItems = {
		description = "Cancel a subscription: {subscription, customer, card?, invoice?, unbilled_charges?, credit_notes?}. cancel_option is immediately, end_of_term, specific_date (with cancel_at) or end_of_billing_term; subscriptions with a contract term take contract_term_cancel_option instead. credit_option_for_current_term_charges, unbilled_charges_option, account_receivables_handling and refundable_credits_handling decide credits, final invoices, write-offs and refunds. An immediate cancellation can't be undone except by reactivate.",
		args = {"id", "params"},
		inputSchema = byId("Subscription", "AzZlGJTgO9I1t3Kk", writeParams({
			cancel_option = {type = "string", enum = {"immediately", "end_of_term", "specific_date", "end_of_billing_term"}},
			cancel_at = TIMESTAMP,
			contract_term_cancel_option = {type = "string", enum = {"terminate_immediately", "end_of_contract_term", "specific_date", "end_of_subscription_billing_term"}},
			credit_option_for_current_term_charges = {type = "string", enum = {"none", "prorate", "full", "consumption_based"}},
			unbilled_charges_option = {type = "string", enum = {"invoice", "delete"}},
			account_receivables_handling = {type = "string", enum = {"no_action", "schedule_payment_collection", "write_off"}},
			refundable_credits_handling = {type = "string", enum = {"no_action", "schedule_refund"}},
			cancel_reason_code = TEXT_VALUE,
		}, {cancel_option = "end_of_term", cancel_reason_code = "Not satisfied"})),
		annotations = DESTRUCTIVE,
		outputSchema = returns("subscription", "customer"),
	}
	function subscriptions.cancelForItems(subscriptionId: string, params: Options?): any
		return request("subscriptions.cancelForItems", "POST", "/subscriptions/" .. id(subscriptionId, "id") .. "/cancel_for_items", params, "catalogWrite")
	end

	subscriptions.help.functions.removeScheduledCancellation = {
		description = "Keep a subscription that is set to cancel at the end of its term (status non_renewing): {subscription, customer, card?}. billing_cycles limits how many more cycles it runs.",
		args = {"id", "params"},
		inputSchema = byId("Subscription", "AzZlGJTgO9I1t3Kk", writeParams({billing_cycles = {type = "integer", minimum = 0}}, {billing_cycles = 12})),
		annotations = CHANGE,
		outputSchema = returns("subscription", "customer"),
	}
	function subscriptions.removeScheduledCancellation(subscriptionId: string, params: Options?): any
		return request("subscriptions.removeScheduledCancellation", "POST", "/subscriptions/" .. id(subscriptionId, "id") .. "/remove_scheduled_cancellation", params, "write")
	end

	subscriptions.help.functions.removeScheduledPause = {
		description = "Remove a subscription's scheduled pause: {subscription, customer, card?}.",
		args = {"id", "params"},
		inputSchema = byId("Subscription", "AzZlGJTgO9I1t3Kk", writeParams({}, {idempotencyKey = "9e2f4b1a-3c5d-4e6f-8a7b-1c2d3e4f5a6b"})),
		annotations = CHANGE,
		outputSchema = returns("subscription", "customer"),
	}
	function subscriptions.removeScheduledPause(subscriptionId: string, params: Options?): any
		return request("subscriptions.removeScheduledPause", "POST", "/subscriptions/" .. id(subscriptionId, "id") .. "/remove_scheduled_pause", params, "write")
	end

	subscriptions.help.functions.reactivate = {
		description = "Reactivate a cancelled subscription: {subscription, customer, card?, invoice?, unbilled_charges?}. A new term starts at once or at reactivate_from, and Chargebee may invoice and charge the customer; trial_end restarts it in trial.",
		args = {"id", "params"},
		inputSchema = byId("Subscription", "AzZlGJTgO9I1t3Kk", writeParams({
			reactivate_from = TIMESTAMP, trial_end = TIMESTAMP, billing_cycles = {type = "integer", minimum = 1}, invoice_immediately = {type = "boolean"},
		}, {invoice_immediately = true})),
		annotations = DESTRUCTIVE,
		outputSchema = returns("subscription", "customer"),
	}
	function subscriptions.reactivate(subscriptionId: string, params: Options?): any
		return request("subscriptions.reactivate", "POST", "/subscriptions/" .. id(subscriptionId, "id") .. "/reactivate", params, "write")
	end

	invoices.help.functions.createForChargeItemsAndCharges = {
		description = "Create a one-off invoice for a customer or subscription: {invoice}. item_prices are prices of charge items; charges are ad hoc amounts with descriptions. With auto_collection on, Chargebee charges the customer's payment method at once; create_pending_invoice true creates it without collecting. Preview it with estimates.createInvoiceForItems first.",
		inputSchema = writeParams({
			customer_id = TEXT_VALUE, subscription_id = TEXT_VALUE, currency_code = TEXT_VALUE,
			item_prices = {type = "array", minItems = 1, items = {type = "object", required = {"item_price_id"}, additionalProperties = true,
				properties = {item_price_id = TEXT_VALUE, quantity = {type = "integer", minimum = 1}, unit_price = {type = "integer"}, date_from = TIMESTAMP, date_to = TIMESTAMP}}},
			charges = {type = "array", minItems = 1, items = {type = "object", required = {"amount", "description"}, additionalProperties = true,
				properties = {amount = AMOUNT_VALUE, description = TEXT_VALUE, date_from = TIMESTAMP, date_to = TIMESTAMP}}},
			coupon_ids = COUPON_IDS, invoice_note = TEXT_VALUE, po_number = TEXT_VALUE, auto_collection = AUTO_COLLECTION,
			create_pending_invoice = {type = "boolean"}, payment_source_id = TEXT_VALUE, invoice_date = TIMESTAMP,
		}, {customer_id = "16BjgETyVrQbiGhA", charges = {{amount = 2500, description = "Onboarding session"}}, auto_collection = "off",
			idempotencyKey = "4a7c9e1b-2d3f-4b5a-9c8d-6e7f1a2b3c4d"}),
		annotations = DESTRUCTIVE,
		outputSchema = returns("invoice"),
	}
	invoices.help.functions.createForChargeItemsAndCharges.inputSchema.anyOf = {{required = {"customer_id"}}, {required = {"subscription_id"}}}
	function invoices.createForChargeItemsAndCharges(params: Options): any
		return request("invoices.createForChargeItemsAndCharges", "POST", "/invoices/create_for_charge_items_and_charges", params, "catalogWrite")
	end

	invoices.help.functions.recordPayment = {
		description = "Record a payment received outside Chargebee, such as a check or bank transfer, against an invoice: {invoice, transaction}. transaction.payment_method is cash, check, bank_transfer, other or custom; amount defaults to the amount due.",
		args = {"id", "params"},
		inputSchema = byId("Invoice", "1043", writeParams({
			transaction = {type = "object", required = {"payment_method"}, additionalProperties = true, properties = {
				payment_method = {type = "string", enum = {"cash", "check", "bank_transfer", "other", "custom"}}, amount = AMOUNT_VALUE,
				date = TIMESTAMP, reference_number = TEXT_VALUE,
			}},
			comment = TEXT_VALUE,
		}, {transaction = {payment_method = "bank_transfer", amount = 49999, date = 1767225600, reference_number = "WIRE-2026-118"}}, {"transaction"})),
		annotations = CHANGE,
		outputSchema = returns("invoice", "transaction"),
	}
	function invoices.recordPayment(invoiceId: string, params: Options): any
		return request("invoices.recordPayment", "POST", "/invoices/" .. id(invoiceId, "id") .. "/record_payment", params, "write")
	end

	invoices.help.functions.collectPayment = {
		description = "Charge the customer's payment method for an invoice now: {invoice, transaction}. This moves money. amount defaults to the amount to collect; payment_source_id picks a payment method other than the primary one.",
		args = {"id", "params"},
		inputSchema = byId("Invoice", "1043", writeParams({
			amount = AMOUNT_VALUE, payment_source_id = TEXT_VALUE, comment = TEXT_VALUE,
		}, {amount = 49999, idempotencyKey = "c2e4f6a8-1b3d-4f5a-8c7e-9d1b3f5a7c9e"})),
		annotations = DESTRUCTIVE,
		outputSchema = returns("invoice", "transaction"),
	}
	function invoices.collectPayment(invoiceId: string, params: Options?): any
		return request("invoices.collectPayment", "POST", "/invoices/" .. id(invoiceId, "id") .. "/collect_payment", params, "write")
	end

	invoices.help.functions.refund = {
		description = "Refund an online payment on an invoice to the customer's payment method: {invoice, transaction, credit_note?}. This moves money and can't be undone. refund_amount defaults to the whole refundable amount; an invoice with several payments is refunded one payment at a time.",
		args = {"id", "params"},
		inputSchema = byId("Invoice", "1043", writeParams({
			refund_amount = AMOUNT_VALUE, comment = TEXT_VALUE, customer_notes = TEXT_VALUE, credit_note = CREDIT_NOTE_REASON,
		}, {refund_amount = 1000, credit_note = {reason_code = "service_unsatisfactory"}, idempotencyKey = "d3f5a7c9-2e4b-4a6c-9e8f-1a3c5e7b9d2f"})),
		annotations = DESTRUCTIVE,
		outputSchema = returns("invoice", "transaction"),
	}
	function invoices.refund(invoiceId: string, params: Options?): any
		return request("invoices.refund", "POST", "/invoices/" .. id(invoiceId, "id") .. "/refund", params, "write")
	end

	invoices.help.functions.recordRefund = {
		description = "Record a refund made outside Chargebee, such as by check or bank transfer, for a paid invoice: {invoice, transaction?, credit_note?}. transaction needs payment_method and date; amount defaults to the refundable amount.",
		args = {"id", "params"},
		inputSchema = byId("Invoice", "1043", writeParams({
			transaction = {type = "object", required = {"payment_method", "date"}, additionalProperties = true, properties = {
				payment_method = {type = "string", enum = {"cash", "check", "chargeback", "bank_transfer", "other", "custom"}}, amount = AMOUNT_VALUE,
				date = TIMESTAMP, reference_number = TEXT_VALUE,
			}},
			comment = TEXT_VALUE, customer_notes = TEXT_VALUE, credit_note = CREDIT_NOTE_REASON,
		}, {transaction = {payment_method = "bank_transfer", amount = 1000, date = 1767225600}, credit_note = {reason_code = "waiver"}}, {"transaction"})),
		annotations = CHANGE,
		outputSchema = returns("invoice"),
	}
	function invoices.recordRefund(invoiceId: string, params: Options): any
		return request("invoices.recordRefund", "POST", "/invoices/" .. id(invoiceId, "id") .. "/record_refund", params, "write")
	end

	invoices.help.functions.voidInvoice = {
		description = "Void an invoice created in error: {invoice, credit_note?}. It stays on record as voided and can't be reopened. Payments and credits applied to it must be removed first.",
		args = {"id", "params"},
		inputSchema = byId("Invoice", "1043", writeParams({comment = TEXT_VALUE, void_reason_code = TEXT_VALUE}, {comment = "Created with the wrong quantity"})),
		annotations = DESTRUCTIVE,
		outputSchema = returns("invoice"),
	}
	function invoices.voidInvoice(invoiceId: string, params: Options?): any
		return request("invoices.voidInvoice", "POST", "/invoices/" .. id(invoiceId, "id") .. "/void", params, "write")
	end

	invoices.help.functions.applyCredits = {
		description = "Apply a customer's refundable credit notes to an unpaid invoice: {invoice}. Without credit_notes, Chargebee applies the available ones automatically.",
		args = {"id", "params"},
		inputSchema = byId("Invoice", "1043", writeParams({
			credit_notes = {type = "array", minItems = 1, items = {type = "object", required = {"id"}, additionalProperties = false,
				properties = {id = TEXT_VALUE, amount = AMOUNT_VALUE}}},
			comment = TEXT_VALUE,
		}, {credit_notes = {{id = "CN-12", amount = 1000}}})),
		annotations = CHANGE,
		outputSchema = returns("invoice"),
	}
	function invoices.applyCredits(invoiceId: string, params: Options?): any
		return request("invoices.applyCredits", "POST", "/invoices/" .. id(invoiceId, "id") .. "/apply_credits", params, "write")
	end

	creditNotes.help.functions.create = {
		description = "Create a credit note: {credit_note, invoice?}. type adjustment reduces what reference_invoice_id still owes; refundable credits a paid invoice and can then be refunded or applied to other invoices. Give total, or line_items with reference_line_item_id, and reason_code or create_reason_code.",
		inputSchema = writeParams({
			type = {type = "string", enum = {"adjustment", "refundable", "store"}}, reference_invoice_id = TEXT_VALUE, customer_id = TEXT_VALUE,
			total = AMOUNT_VALUE, line_items = {type = "array", minItems = 1, items = {type = "object", additionalProperties = true, properties = {
				reference_line_item_id = TEXT_VALUE, amount = AMOUNT_VALUE, quantity = {type = "integer", minimum = 1}, description = TEXT_VALUE,
			}}},
			reason_code = CREDIT_NOTE_REASON.properties.reason_code, create_reason_code = TEXT_VALUE, date = TIMESTAMP,
			customer_notes = TEXT_VALUE, comment = TEXT_VALUE, currency_code = TEXT_VALUE,
		}, {type = "refundable", reference_invoice_id = "1043", total = 1000, reason_code = "service_unsatisfactory", idempotencyKey = "e4a6c8e1-3f5b-4b7d-8f9a-2b4d6f8a1c3e"},
			{"type"}),
		annotations = CHANGE,
		outputSchema = returns("credit_note"),
	}
	function creditNotes.create(params: Options): any
		return request("creditNotes.create", "POST", "/credit_notes", params, "write")
	end

	creditNotes.help.functions.voidCreditNote = {
		description = "Void a credit note created in error: {credit_note}. It stays on record as voided and can't be reopened. A refundable credit note's allocations and offline refunds must be removed first.",
		args = {"id", "params"},
		inputSchema = byId("Credit note", "CN-12", writeParams({comment = TEXT_VALUE}, {comment = "Issued for the wrong invoice"})),
		annotations = DESTRUCTIVE,
		outputSchema = returns("credit_note"),
	}
	function creditNotes.voidCreditNote(creditNoteId: string, params: Options?): any
		return request("creditNotes.voidCreditNote", "POST", "/credit_notes/" .. id(creditNoteId, "id") .. "/void", params, "write")
	end

	creditNotes.help.functions.refund = {
		description = "Refund a refundable credit note to the customer's payment method, for online payments only: {credit_note, transaction}. This moves money and can't be undone. refund_amount defaults to the credit note's refundable amount.",
		args = {"id", "params"},
		inputSchema = byId("Credit note", "CN-12", writeParams({
			refund_amount = AMOUNT_VALUE, customer_notes = TEXT_VALUE, refund_reason_code = TEXT_VALUE,
		}, {refund_amount = 1000, idempotencyKey = "f5b7d9f2-4a6c-4c8e-9a1b-3c5e7a9b2d4f"})),
		annotations = DESTRUCTIVE,
		outputSchema = returns("credit_note", "transaction"),
	}
	function creditNotes.refund(creditNoteId: string, params: Options?): any
		return request("creditNotes.refund", "POST", "/credit_notes/" .. id(creditNoteId, "id") .. "/refund", params, "write")
	end

	comments.help.functions.create = {
		description = "Add an internal comment to a record: {comment}. Comments are visible to the site's team, not to customers.",
		inputSchema = writeParams({
			entity_type = comments.help.functions.list.inputSchema.properties.entity_type, entity_id = TEXT_VALUE, notes = TEXT_VALUE,
		}, {entity_type = "customer", entity_id = "16BjgETyVrQbiGhA", notes = "Asked to move to annual billing in March."}, {"entity_type", "entity_id", "notes"}),
		annotations = CHANGE,
		outputSchema = returns("comment"),
	}
	function comments.create(params: Options): any
		return request("comments.create", "POST", "/comments", params, "write")
	end

	comments.help.functions.delete = {
		description = "Delete a comment: {comment}.",
		args = {"id", "params"},
		inputSchema = byId("Comment", "cmt_16BPgETyVrQbiGhA", writeParams({}, {idempotencyKey = "a6c8e1a3-5b7d-4d9f-8b2c-4d6f8b1c3e5a"})),
		annotations = DESTRUCTIVE,
		outputSchema = returns("comment"),
	}
	function comments.delete(commentId: string, params: Options?): any
		return request("comments.delete", "POST", "/comments/" .. id(commentId, "id") .. "/delete", params, "write")
	end

	local PROMOTIONAL_CREDIT = {
		customer_id = TEXT_VALUE, amount = AMOUNT_VALUE, currency_code = TEXT_VALUE, description = TEXT_VALUE,
		credit_type = {type = "string", enum = {"loyalty_credits", "referral_rewards", "general"}}, reference = TEXT_VALUE,
	}

	promotionalCredits.help.functions.add = {
		description = "Give a customer promotional credits, which Chargebee applies to their next invoices: {customer, promotional_credit}.",
		inputSchema = writeParams(table.clone(PROMOTIONAL_CREDIT),
			{customer_id = "16BjgETyVrQbiGhA", amount = 2000, description = "Referral reward", credit_type = "referral_rewards"}, {"customer_id", "amount", "description"}),
		annotations = CHANGE,
		outputSchema = returns("customer", "promotional_credit"),
	}
	function promotionalCredits.add(params: Options): any
		return request("promotionalCredits.add", "POST", "/promotional_credits/add", params, "write")
	end

	promotionalCredits.help.functions.deduct = {
		description = "Take promotional credits back from a customer: {customer, promotional_credit}. Without amount, Chargebee deducts the whole balance.",
		inputSchema = writeParams(table.clone(PROMOTIONAL_CREDIT),
			{customer_id = "16BjgETyVrQbiGhA", amount = 500, description = "Correction of a duplicate reward"}, {"customer_id", "description"}),
		annotations = CHANGE,
		outputSchema = returns("customer", "promotional_credit"),
	}
	function promotionalCredits.deduct(params: Options): any
		return request("promotionalCredits.deduct", "POST", "/promotional_credits/deduct", params, "write")
	end
end

return {
	help = help,
	configurations = configurations, customers = customers, subscriptions = subscriptions, invoices = invoices,
	creditNotes = creditNotes, transactions = transactions, paymentSources = paymentSources, itemFamilies = itemFamilies,
	items = items, itemPrices = itemPrices, attachedItems = attachedItems, coupons = coupons, couponCodes = couponCodes,
	estimates = estimates, events = events, comments = comments, promotionalCredits = promotionalCredits,
}
