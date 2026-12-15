-- Brex API-token connections. Credentials are injected by the manifest, never read here.
type Options = {[string]: any}
type Parameter = {name: string, wire: string, location: string, required: boolean, schema: string, description: string?}
type Endpoint = {method: string, path: string, access: string, description: string,
	parameters: {Parameter}, body: string?, bodyRequired: boolean?, responses: {[string]: string}, example: string}
local endpoints: {[string]: Endpoint} = require("lib/endpoints.luau")
local schemas = require("lib/schemas.luau")
local validate = require("lib/validate.luau")
local NULL = json.decode("null")
local MAX_JSON = 8 * 1024 * 1024
local MAX_RECEIPT = 50000000
local namespaceDescriptions = {
	accounts = "Card and cash accounts, balances and statements.",
	transactions = "Settled card and cash transactions.",
	expenses = "Expenses, accounting details and receipt files.",
	budgets = "Budgets, spend limits and budget programs.",
	cards = "Issue and manage cards; separately authorized card-number access.",
	team = "People, company and organizational records.",
	payments = "Linked accounts and incoming or outgoing money transfers.",
	vendors = "Vendors and payment instruments.",
	fields = "Custom field definitions and values.",
	travel = "Trips and travel bookings.",
	accounting = "Accounting records, ERP integrations, amortization and tax configuration.",
	webhooks = "Webhook subscriptions, groups and signing secrets.",
}
local usage = [[Call namespace functions directly with one options table; do not await them. IDs and query fields are top-level options; request JSON goes under body. Native Brex names and JSON nulls are preserved. Use json.decode('[]') for empty arrays. Arrays repeat the query key, including keys such as ['expand[]']; accounting date-range objects use bracketed query fields.
List calls fetch one page. Supply cursor=result.next_cursor while it is nonempty and not JSON null. limit defaults to 100, maximum 1000 (expenses maximum 100); accounting defaults to 10, maximum 100. listCashAccounts has no documented cursor or limit input. No connector-level paging or retries; the native HTTP transport may retry brief rate limits. JSON responses are limited to 8 MiB. Transaction syncs should overlap earlier dates and deduplicate IDs because settled transactions may arrive late.
Each function's help.schema documents its full request shape and response envelope. Extra provider response fields are retained. Amounts use integer minor currency units (USD cents). Brex roles, products and API-token scopes still apply. Deprecated and alpha operations are identified in their help.
Supply idempotency_key for operations that require it and retain it with the exact intended request. Reuse only for identical retries; an error or timeout may follow a successful write. Inspect the resource before retrying. Transfer creation moves money. Accounting batch updates may partially succeed: inspect every record result. Webhook operations configure delivery; this connector does not host a receiver or verify incoming events.
Receipt upload/match can return a signed upload URI, or take path and optional content_type to upload a session file up to 50 MB immediately. downloadReceipt saves one file from an expense's receipt and returns {path,size,url}, with a signed Houston download URL. Signed Brex URLs expire (upload 30 minutes, receipt download 15 minutes).]]
local exports: Options = {help = {text = "Brex REST API. Explore the enabled resource namespaces with help(), then namespace.help({section='functionName'}) for examples and namespace.help({section='functionName.schema'}) for complete schemas.", functions = {}, namespaces = {}, sections = {usage = usage}}}

local function object(value: any, label: string): Options
	assert(type(value) == "table" and value ~= NULL, label .. " must be an object")
	assert(next(value) ~= nil or string.sub(json.encode(value), 1, 1) == "{", label .. " must be an object, not an empty array")
	for key in value do assert(type(key) == "string", label .. " must have named fields") end
	return table.clone(value)
end

local function fail(name: string, status: number, message: string, read: boolean): never
	return houston.fail({operation = name, layer = "upstream", upstream_status = status,
		retryable = read and (status == 429 or status >= 500), message = message})
end

local function checkStatus(name: string, response: HttpResponse, read: boolean)
	if response.statusCode >= 200 and response.statusCode < 300 then return end
	local raw = await(response.body:readPrefix(4096))
	response.body:close()
	local message = "Brex HTTP " .. tostring(response.statusCode)
	local ok, value = pcall(json.decode, raw)
	if ok and type(value) == "table" then
		-- Error codes identify failure classes without echoing financial data or URLs.
		local code = value.code or (if type(value.error) == "table" then value.error.code else nil)
		if type(code) == "string" and string.match(code, "^[%w_%-]+$") then message ..= " (" .. string.sub(code, 1, 80) .. ")" end
	end
	local retry = response.headers["retry-after"]
	if retry and retry[1] then message ..= "; Retry-After: " .. string.sub(retry[1], 1, 80) end
	if response.statusCode == 401 then message ..= "; check the API token and its owner" end
	if response.statusCode == 403 then message ..= "; check Brex scopes, role and product access" end
	if not read then message ..= "; inspect the resource before retrying an ambiguous write" end
	fail(name, response.statusCode, message, read)
end

local function responseJSON(name: string, endpoint: Endpoint, response: HttpResponse): any
	checkStatus(name, response, endpoint.method == "GET")
	local schema = endpoint.responses[tostring(response.statusCode)]
	if schema == nil then
		response.body:close()
		return fail(name, response.statusCode, "Brex returned an undocumented success status; inspect the resource before retrying", false)
	end
	if schema == "" then response.body:close(); return {ok = true} end
	local ok, raw = pcall(function() return await(response.body:readAll(MAX_JSON)) end)
	response.body:close()
	if not ok then error(raw, 0) end
	local decoded, value = pcall(json.decode, raw)
	if not decoded then return fail(name, response.statusCode, "Brex returned invalid JSON", false) end
	if type(value) == "table" and value.error ~= nil then
		return fail(name, response.statusCode, "Brex returned an error instead of a success confirmation", false)
	end
	local valid = pcall(validate, value, schemas[schema], "response")
	if not valid then return fail(name, response.statusCode, "Brex returned an unexpected response shape; inspect the resource before retrying", false) end
	return value
end

local function query(parts: {string}, key: string, value: any, depth: number)
	assert(depth <= 3, "query parameters are nested too deeply")
	assert(value ~= NULL, key .. " must be omitted instead of null")
	if type(value) == "table" then
		if #value > 0 then
			for _, item in value do query(parts, key, item, depth + 1) end
		else
			for child, item in value do
				assert(type(child) == "string", "query objects require named fields")
				query(parts, key .. "[" .. child .. "]", item, depth + 1)
			end
		end
	else
		assert(type(value) == "string" or type(value) == "boolean" or type(value) == "number", "invalid query value")
		table.insert(parts, url.encode(key) .. "=" .. url.encode(value))
	end
	assert(#parts <= 1000, "too many query values")
end

local function request(name: string, endpoint: Endpoint, input: Options?): any
	assert(houston.allows(endpoint.access), "This operation is not enabled")
	local args = object(if input == nil then {} else input, "options")
	local path = endpoint.path
	local parts: {string} = {}
	local headers: HttpHeaders = {Accept = {"application/json"}}
	for _, parameter in endpoint.parameters do
		local field = parameter.name
		local value = args[field]
		args[field] = nil
		if value == nil and field == "limit" then value = schemas[parameter.schema].default end
		assert(not parameter.required or value ~= nil, field .. " is required")
		if value ~= nil then
			validate(value, schemas[parameter.schema], field)
			if parameter.location == "path" then
				local segment = url.segment(value, field)
				path = string.gsub(path, "{" .. field .. "}", function() return segment end)
			elseif parameter.location == "header" then
				assert(not string.find(value, "%c"), field .. " cannot contain control characters")
				headers[parameter.wire] = {value}
			else query(parts, parameter.wire, value, 0) end
		end
	end
	local body = args.body
	args.body = nil
	if endpoint.body then
		assert(not endpoint.bodyRequired or body ~= nil, "body is required")
		if body ~= nil then validate(body, schemas[endpoint.body], "body") end
	else assert(body == nil, "This operation does not accept a body") end
	assert(next(args) == nil, "Unknown operation option or unsupported filter")
	if name == "payments.createTransfer" or name == "payments.createIncomingTransfer" then
		assert(body.amount.amount > 0, "Transfer amount must be positive")
		assert(body.amount.currency == nil or body.amount.currency == NULL or body.amount.currency == "USD", "Transfers require USD")
	end
	local encoded: string? = nil
	if body ~= nil then
		local bytes = json.encode(body)
		assert(#bytes <= MAX_JSON, "Request JSON is too large")
		encoded = bytes
		headers["Content-Type"] = {"application/json"}
	end
	table.sort(parts)
	if #parts > 0 then path ..= "?" .. table.concat(parts, "&") end
	return responseJSON(name, endpoint, await(http.request({method = endpoint.method,
		url = "https://api.brex.com" .. path, headers = headers, body = encoded})))
end

local function signedS3(value: any): string
	assert(type(value) == "string" and #value <= 16384, "Brex did not return a valid receipt URL")
	local host, path = string.match(value, "^https://([a-z0-9%.%-]+)(/[^#%s]*)$")
	assert(host and path, "Brex did not return an HTTPS receipt URL")
	local accepted = host == "s3.amazonaws.com" or string.match(host, "^[a-z0-9%.%-]+%.s3%.amazonaws%.com$")
		or string.match(host, "^s3%.[a-z][a-z]%-[a-z0-9%-]+%-%d%.amazonaws%.com$")
		or string.match(host, "^[a-z0-9%.%-]+%.s3%.[a-z][a-z]%-[a-z0-9%-]+%-%d%.amazonaws%.com$")
		or string.match(host, "^s3%-[a-z][a-z]%-[a-z0-9%-]+%-%d%.amazonaws%.com$")
		or string.match(host, "^[a-z0-9%.%-]+%.s3%-[a-z][a-z]%-[a-z0-9%-]+%-%d%.amazonaws%.com$")
	assert(accepted, "Brex returned an unsupported receipt storage host")
	assert(string.find(path, "[?&]X%-Amz%-Signature=") or string.find(path, "[?&]Signature="), "Brex receipt URL is not signed")
	return value
end

local function uploadReceipt(name: string, endpoint: Endpoint, input: Options?): any
	local args = object(if input == nil then {} else input, "options")
	local path = args.path
	local contentType = args.content_type
	args.path, args.content_type = nil, nil
	if path == nil then
		assert(contentType == nil, "content_type requires path")
		return request(name, endpoint, args)
	end
	assert(type(path) == "string" and path ~= "", "path must be a session file path")
	assert(contentType == nil or (type(contentType) == "string" and #contentType > 0 and not string.find(contentType, "%c")), "content_type must be a valid media type")
	local stat = await(fs.stat(path))
	assert(stat.size <= MAX_RECEIPT, "Receipts cannot exceed 50 MB")
	local source = fs.open(path, "r")
	local ok, result = pcall(function()
		await(source)
		local upload = request(name, endpoint, args)
		local response = await(http.request({method = "PUT", url = signedS3(upload.uri),
			headers = {["Content-Type"] = {contentType or "application/octet-stream"}}, body = source}))
		checkStatus(name, response, false)
		response.body:close()
		return {id = upload.id, uploaded = true}
	end)
	pcall(function() await(source:close()) end)
	if not ok then error(result, 0) end
	return result
end

for name, endpoint in endpoints do
	if houston.allows(endpoint.access) then
		local group, localName = string.match(name, "^([^.]+)%.(.+)$")
		assert(group and localName, "Invalid operation name")
		if exports[group] == nil then
			local description = namespaceDescriptions[group]
			exports[group] = {help = {text = description, functions = {}, sections = {usage = usage}}}
			exports.help.namespaces[group] = description
		end
		local properties: Options = {}
		local required: {string} = json.decode("[]")
		for _, parameter in endpoint.parameters do
			local schema = table.clone(schemas[parameter.schema])
			if parameter.description then schema.description = parameter.description end
			properties[parameter.name] = schema
			if parameter.required then table.insert(required, parameter.name) end
		end
		if endpoint.body then
			properties.body = schemas[endpoint.body]
			if endpoint.bodyRequired then table.insert(required, "body") end
		end
		local responses: {any} = {}
		for _, schema in endpoint.responses do
			table.insert(responses, if schema == "" then {type = "object", properties = {ok = {const = true}}, required = {"ok"}} else schemas[schema])
		end
		local receipt = name == "expenses.receiptUpload" or name == "expenses.receiptMatch"
		if receipt then
			properties.path = {type = "string", minLength = 1, description = "Optional session file to upload immediately; maximum 50 MB."}
			properties.content_type = {type = "string", minLength = 1, description = "Upload Content-Type; default application/octet-stream. Requires path."}
			table.insert(responses, {type = "object", properties = {id = {type = "string"}, uploaded = {const = true}}, required = {"id", "uploaded"}})
		end
		exports[group].help.functions[localName] = {
			description = endpoint.description .. " Returns native Brex JSON, or {ok=true} for a documented empty success. See this namespace's usage section for pagination, amounts and retry behavior.",
			inputSchema = {type = "object", properties = properties, required = required, additionalProperties = false, examples = {json.decode(endpoint.example)}},
			outputSchema = if #responses == 1 then responses[1] else {anyOf = responses},
			annotations = {readOnlyHint = endpoint.method == "GET", openWorldHint = true},
		}
		exports[group][localName] = if receipt then function(args: Options?): any return uploadReceipt(name, endpoint, args) end
			else function(args: Options?): any return request(name, endpoint, args) end
	end
end

if houston.allows("expenses:read") then
	local inputSchema = {type = "object", properties = {
		id = {type = "string", minLength = 1, description = "Expense ID."},
		receipt_id = {type = "string", minLength = 1},
		path = {type = "string", minLength = 1, description = "Destination session path."},
		index = {type = "integer", minimum = 1, default = 1, description = "One-based file index when a receipt has several files."},
	}, required = {"id", "receipt_id", "path"}, additionalProperties = false,
		examples = {{id = "expense-id", receipt_id = "receipt-id", path = "receipt.pdf"}}}
	exports.expenses.help.functions.downloadReceipt = {
		description = "Fetch a fresh signed URL for one file of an expense receipt and stream it to a session file. Returns {path,size,url}; url is a signed Houston download URL. A failed download leaves the destination unchanged.",
		inputSchema = inputSchema,
		outputSchema = {type = "object", properties = {path = {type = "string"}, size = {type = "integer"}, url = {type = "string"}}, required = {"path", "size", "url"}},
		annotations = {readOnlyHint = true, openWorldHint = true},
	}
	function exports.expenses.downloadReceipt(input: Options): any
		validate(input, inputSchema, "options")
		local expense = request("expenses.getExpense", endpoints["expenses.getExpense"], {id = input.id, ["expand[]"] = {"receipts.download_uris"}})
		local uri: string? = nil
		local receipts = expense.receipts
		assert(type(receipts) == "table" and receipts ~= NULL, "Expense has no downloadable receipts")
		for _, receipt in receipts do
			if receipt.id == input.receipt_id then
				local links = receipt.download_uris
				assert(type(links) == "table" and links ~= NULL, "Receipt has no downloadable files")
				uri = signedS3(links[input.index or 1])
				break
			end
		end
		assert(uri, "Receipt was not found on this expense")
		local output = fs.open(input.path, "w")
		local response: HttpResponse? = nil
		local ok, result = pcall(function()
			await(output)
			local downloaded = await(http.request({method = "GET", url = uri :: string}))
			response = downloaded
			checkStatus("expenses.downloadReceipt", downloaded, true)
			output:write(downloaded.body)
			await(output:close())
			return {path = input.path, size = await(fs.stat(input.path)).size, url = await(fs.signedGetUrl(input.path))}
		end)
		if response then response.body:close() end
		if not ok then output:cancel(); pcall(function() await(output:close()) end); error(result, 0) end
		return result
	end
end
return exports
