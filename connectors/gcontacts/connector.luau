-- Google People API v1 for contacts. Arguments and results keep Google's native field names.
local API = "https://people.googleapis.com/v1"

-- Request layer shared verbatim by the Google connectors (tools/validate checks they match).
type Options = {[string]: any}
type Endpoint = {method: string, path: string, access: string?, query: {string}?, body: boolean?, defaults: Options?, list: string?, required: {[string]: string}?, help: string}

local function text(value: any, field: string): string
	assert(type(value) == "string" and value ~= "", field .. " must be a nonempty string")
	return value
end

local function options(value: any): Options
	if value == nil then return {} end
	assert(type(value) == "table", "opts must be an object")
	for key in value do assert(type(key) == "string", "opts must have named fields") end
	return table.clone(value)
end

-- Moves the named fields from args into a query string; arrays repeat the key.
local function query(args: Options, names: {string}): string
	local parts: {string} = {}
	for _, name in names do
		local value = args[name]
		args[name] = nil
		for key, item in (if type(value) == "table" then value else {value}) do
			assert(type(key) == "number" and (type(item) == "string" or type(item) == "number" or type(item) == "boolean"), name .. " must be a string, number, boolean or an array of them")
			table.insert(parts, url.encode(name) .. "=" .. url.encode(item))
		end
	end
	return if #parts > 0 then "?" .. table.concat(parts, "&") else ""
end

-- Older APIs name the reason in errors[], newer ones in an ErrorInfo detail.
local function reasonOf(problem: any): string?
	for _, list in {problem.errors, problem.details} :: {any} do
		if type(list) == "table" then
			for _, item in list do
				if type(item) == "table" and type(item.reason) == "string" then return item.reason end
			end
		end
	end
	return nil
end

local function fail(operation: string, response: HttpResponse): never
	local ok, decoded = pcall(json.decode, await(response.body:readPrefix(4096)))
	local problem = if ok and type(decoded) == "table" and type(decoded.error) == "table" then decoded.error else {}
	local reason = reasonOf(problem)
	local message = "Google HTTP " .. tostring(response.statusCode)
	if type(problem.status) == "string" then message ..= " (" .. problem.status .. ")" end
	if type(problem.message) == "string" then message ..= ": " .. string.sub(problem.message, 1, 600) end
	if reason then message ..= " [" .. reason .. "]" end
	local retry = response.headers["retry-after"]
	if retry and retry[1] then message ..= "; Retry-After: " .. retry[1] end
	local limited = reason ~= nil and string.find(string.lower(reason), "ratelimitexceeded", 1, true) ~= nil
	return houston.fail({operation = operation, layer = "upstream", upstream_status = response.statusCode,
		retryable = response.statusCode == 429 or response.statusCode >= 500 or limited, message = message})
end

local function decode(operation: string, response: HttpResponse): any
	if response.statusCode < 200 or response.statusCode >= 300 then fail(operation, response) end
	local raw = await(response.body:readAll())
	if raw == "" then return {success = true} end
	local ok, value = pcall(json.decode, raw)
	if not ok or type(value) ~= "table" or not string.match(raw, "^%s*{") then
		houston.fail({operation = operation, layer = "upstream", upstream_status = response.statusCode,
			retryable = false, message = "Google returned an invalid JSON object"})
	end
	return value
end

local function call(operation: string, method: string, href: string, body: any?): any
	return decode(operation, await(http.request({method = method, url = href,
		headers = if body ~= nil then {["Content-Type"] = {"application/json"}} else nil,
		body = if body ~= nil then json.encode(body) else nil})))
end

-- Accepts a docs.google.com editor URL in place of its file ID; published and responder links (/d/e/...) carry no ID.
local function docsId(value: any, product: string, field: string): any
	if type(value) ~= "string" then return value end
	local rest = string.match(value, "^https://docs%.google%.com/" .. product .. "/d/(.*)$")
		or string.match(value, "^https://docs%.google%.com/" .. product .. "/u/%d+/d/(.*)$")
		or string.match(value, "^https://docs%.google%.com/a/[^/]+/" .. product .. "/d/(.*)$")
	local id: string = if rest then string.match(rest, "^[^/?#]*") or "" else value
	assert(string.match(id, "^[%w_%-]+$") and id ~= "e", field .. " must be an ID or its https://docs.google.com/" .. product .. "/d/<id> URL")
	return id
end

-- Moves {placeholders} and declared query fields from args into the URL; remaining fields form the JSON body.
local function target(name: string, endpoint: Endpoint, args: Options): string
	local defaults: Options = endpoint.defaults or {}
	for key, value in defaults do
		if args[key] == nil then args[key] = value end
	end
	local required: {[string]: string} = endpoint.required or {}
	for field, kind in required do
		local value = args[field]
		assert(if kind == "array" then type(value) == "table" and value[1] ~= nil elseif kind == "string" then type(value) == "string" and value ~= "" elseif kind == "object" then type(value) == "table" and next(value) ~= nil and value[1] == nil else false,
			name .. " requires " .. field .. " as a nonempty " .. kind)
	end
	local path = string.gsub(endpoint.path, "{(%w+)}", function(field: string)
		local value = url.segment(text(args[field], field), field)
		args[field] = nil
		return value
	end)
	path ..= query(args, endpoint.query or {})
	if not endpoint.body then assert(next(args) == nil, name .. " received an unknown option") end
	return API .. path
end

local function invoke(name: string, endpoint: Endpoint, input: any): any
	local args = options(input)
	local result = call(name, endpoint.method, target(name, endpoint, args), if endpoint.body then args else nil)
	if endpoint.list and result[endpoint.list] == nil then result[endpoint.list] = json.decode("[]") end
	return result
end

local exports: {[string]: any} = {}
local help: {[string]: string} = {}

-- Exposes an operation when the connection allows the access it needs, if any.
local function export(name: string, access: string?, fn: (any) -> any, doc: string)
	if access == nil or houston.allows(access) then
		exports[name], help[name] = fn, doc
	end
end

local function exportEndpoints(endpoints: {[string]: Endpoint})
	for name, endpoint in endpoints do
		export(name, endpoint.access, function(args: Options?): any return invoke(name, endpoint, args) end, endpoint.help)
	end
end

-- help() introduces the API, then documents exactly the configured operations.
local function helpWith(overview: {string}): () -> string
	return function(): string
		local names: {string} = {}
		for name in help do table.insert(names, name) end
		table.sort(names)
		local lines = table.clone(overview)
		for _, name in names do table.insert(lines, help[name]) end
		return table.concat(lines, "\n")
	end
end
-- End of the shared request layer.

local WRITES = houston.allows("contacts:write")
local OTHERS = houston.allows("other_contacts:read")
local reference = {
	text = "Google People API v1 for the connected account's Google Contacts. Call operations directly, without await: each takes one named options object with Google's camelCase fields and returns Google's JSON unchanged. Contacts and groups are named by Google's resourceName, such as people/c1234567890 or contactGroups/myContacts, as reads return it. Reads return the fields in personFields (readMask for searches); left out, the connector asks for names, emailAddresses, phoneNumbers, organizations, addresses, biographies, birthdays and memberships. Lists return one page: pass nextPageToken as pageToken, with the other options unchanged, until it is absent; empty lists are []. Use help({section='operationName'}) for a complete signature and example.",
	functions = {} :: {[string]: any},
	sections = {
		errors = "No hidden paging or retries. Errors report the HTTP status, Google's message and reason, such as HTTP 404 (NOT_FOUND) for a contact that does not exist. HTTP 429 (RESOURCE_EXHAUSTED) and 5xx are retryable after a pause.",
		search = "searchContacts searches your contacts (not Other contacts) by the start of names, nicknames, email addresses, phone numbers and organizations, and returns at most 30 results. Google refreshes its search index on request: the connector sends that refresh before each search, but a contact added or changed in the last minutes may still be missing; listContacts always reflects the latest changes. A search that finds nothing does not prove a contact is missing: check listContacts before creating one.",
	} :: {[string]: string},
}
if OTHERS then
	reference.sections.otherContacts = "Other contacts are the addresses Google saves when you exchange mail with someone you have not added to your contacts. Google returns only their names, emailAddresses and phoneNumbers, and they cannot be changed; copyOtherContactToMyContactsGroup, with Contacts at Write, adds one to your contacts."
end
if WRITES then
	reference.sections.writes = "Make changes one at a time: Google asks that one person's writes never run in parallel. updateContact replaces the fields named in updatePersonFields and needs the contact's etag from your last read; HTTP 400 (FAILED_PRECONDITION) means the contact changed since, so read it again before retrying. Deleting a contact cannot be undone through Houston. Deleting a group keeps its contacts. A failed or timed-out write may already have succeeded: check with getPerson or listContacts before repeating it, since a repeated createContact creates a duplicate."
end

-- Schemas shared by several operations.
local STRING = {type = "string"}
local ID = {type = "string", minLength = 1}
local PAGE_TOKEN = {type = "string", minLength = 1, description = "The previous page's nextPageToken."}
local PERSON_FIELDS = "names,emailAddresses,phoneNumbers,organizations,addresses,biographies,birthdays,memberships"
local OTHER_FIELDS = "names,emailAddresses,phoneNumbers"
local FIELDS = {type = "string", minLength = 1, default = PERSON_FIELDS,
	description = "Comma-separated Person fields to return, such as names,emailAddresses; also addresses, biographies, birthdays, calendarUrls, clientData, events, externalIds, genders, imClients, interests, locales, locations, memberships, metadata, miscKeywords, nicknames, occupations, organizations, phoneNumbers, photos, relations, sipAddresses, skills, urls and userDefined."}
local PERSON = {type = "string", pattern = "^people/[^/]+$", description = "A contact's resourceName, such as people/c1234567890."}
local GROUP = {type = "string", pattern = "^contactGroups/[^/]+$", description = "A group's resourceName, such as contactGroups/myContacts or contactGroups/1a2b3c."}
local OTHER = {type = "string", pattern = "^otherContacts/[^/]+$", description = "An Other contact's resourceName, such as otherContacts/c1234567890."}
local GROUP_FIELDS = {type = "string", minLength = 1, description = "Comma-separated ContactGroup fields: clientData, groupType, memberCount, metadata, name. Left out, Google returns metadata, groupType, memberCount and name."}
local NAMES = {type = "array", minItems = 1, maxItems = 1, items = {type = "object", properties = {givenName = STRING, familyName = STRING, middleName = STRING,
	honorificPrefix = STRING, honorificSuffix = STRING, unstructuredName = STRING}}, description = "A contact has at most one name."}
local TYPED = function(field: string, description: string): Options
	return {type = "array", items = {type = "object", properties = {[field] = STRING, type = {type = "string", description = description}}, required = {field}}}
end
-- The Person fields a contact can be created or changed with.
local CONTACT = {
	names = NAMES,
	emailAddresses = TYPED("value", "home, work, other or a custom label."),
	phoneNumbers = TYPED("value", "home, work, mobile, homeFax, workFax, otherFax, pager, workMobile, workPager, main, googleVoice, other or a custom label."),
	organizations = {type = "array", items = {type = "object", properties = {name = STRING, title = STRING, department = STRING}}},
	addresses = {type = "array", items = {type = "object", properties = {streetAddress = STRING, extendedAddress = STRING, city = STRING, region = STRING,
		postalCode = STRING, country = STRING, countryCode = STRING, poBox = STRING, type = STRING}}},
	biographies = {type = "array", maxItems = 1, items = {type = "object", properties = {value = STRING, contentType = {type = "string", enum = {"TEXT_PLAIN", "TEXT_HTML"}}}, required = {"value"}}, description = "The contact's notes."},
	birthdays = {type = "array", maxItems = 1, items = {type = "object", properties = {date = {type = "object", properties = {year = {type = "integer"}, month = {type = "integer"}, day = {type = "integer"}}}}}},
	urls = TYPED("value", "home, work, blog, profile, homePage, ftp, reservations, appInstallPage, other or a custom label."),
	nicknames = TYPED("value", "DEFAULT, INITIALS or OTHER_NAME."),
	memberships = {type = "array", items = {type = "object", properties = {contactGroupMembership = {type = "object", properties = {contactGroupResourceName = GROUP}, required = {"contactGroupResourceName"}}}},
		description = "The groups the contact belongs to; on a new contact, Google adds contactGroups/myContacts."},
	userDefined = {type = "array", items = {type = "object", properties = {key = STRING, value = STRING}, required = {"key", "value"}}},
}

local function with(base: Options, extra: Options): Options
	local merged = table.clone(base)
	for key, value in extra do merged[key] = value end
	return merged
end

-- An operation's input: its properties, the required ones, and complete example calls.
local function input(properties: Options, required: {string}, ...: Options): Options
	return {type = "object", properties = properties, required = if #required > 0 then required else json.decode("[]"), additionalProperties = false, examples = {...}}
end

-- resource names the collection whose resourceName the operation takes; warmup marks a search
-- whose index Google refreshes on an empty query; some lists fields of which one must be given.
type DocumentedEndpoint = Endpoint & {inputSchema: Options, destructive: boolean?, resource: string?, warmup: boolean?, some: {string}?}
local ANA = "people/c1234567890"
local endpoints: {[string]: DocumentedEndpoint} = {
	listContacts = {method = "GET", path = "/people/me/connections", list = "connections", defaults = {personFields = PERSON_FIELDS},
		query = {"personFields", "pageSize", "pageToken", "sortOrder"},
		help = "One page of your contacts (Google's people.connections.list): {connections=[person], nextPageToken?, totalPeople, totalItems}. Each person carries resourceName, etag and the fields asked for.",
		inputSchema = input({personFields = FIELDS, pageSize = {type = "integer", minimum = 1, maximum = 1000, default = 100}, pageToken = PAGE_TOKEN,
			sortOrder = {type = "string", enum = {"LAST_MODIFIED_ASCENDING", "LAST_MODIFIED_DESCENDING", "FIRST_NAME_ASCENDING", "LAST_NAME_ASCENDING"}}}, {},
			json.decode("{}"), {personFields = "names,emailAddresses", pageSize = 1000, sortOrder = "LAST_MODIFIED_DESCENDING"})},
	getPerson = {method = "GET", path = "/people/{resourceName}", resource = "people", defaults = {personFields = PERSON_FIELDS}, query = {"personFields"},
		help = "One contact: {resourceName, etag, names?, emailAddresses?, ...}. people/me is your own profile.",
		inputSchema = input({resourceName = PERSON, personFields = FIELDS}, {"resourceName"}, {resourceName = ANA}, {resourceName = ANA, personFields = "names,phoneNumbers"})},
	getPeople = {method = "GET", path = "/people:batchGet", list = "responses", defaults = {personFields = PERSON_FIELDS}, query = {"resourceNames", "personFields"},
		required = {resourceNames = "array"},
		help = "Several contacts at once: {responses=[{requestedResourceName, person?, status}]}. A contact that does not exist has a status with an error code instead of a person.",
		inputSchema = input({resourceNames = {type = "array", minItems = 1, maxItems = 200, items = PERSON}, personFields = FIELDS}, {"resourceNames"},
			{resourceNames = {ANA, "people/c9876543210"}, personFields = "names,emailAddresses"})},
	searchContacts = {method = "GET", path = "/people:searchContacts", list = "results", warmup = true, defaults = {readMask = PERSON_FIELDS},
		query = {"query", "readMask", "pageSize"}, required = {query = "string"},
		help = "Your contacts whose names, nicknames, email addresses, phone numbers or organizations start with query: {results=[{person}]}. See help({section='search'}).",
		inputSchema = input({query = ID, readMask = with(FIELDS, {description = "Comma-separated Person fields to return, as personFields."}),
			pageSize = {type = "integer", minimum = 1, maximum = 30, default = 10}}, {"query"}, {query = "ana"}, {query = "+33 6", readMask = "names,phoneNumbers"})},
	listContactGroups = {method = "GET", path = "/contactGroups", list = "contactGroups", query = {"pageSize", "pageToken", "groupFields"},
		help = "One page of your contact groups, system groups such as contactGroups/myContacts and contactGroups/starred included: {contactGroups=[{resourceName, etag, name, groupType, memberCount}], nextPageToken?, totalItems}.",
		inputSchema = input({pageSize = {type = "integer", minimum = 1, maximum = 1000, default = 30}, pageToken = PAGE_TOKEN, groupFields = GROUP_FIELDS}, {},
			json.decode("{}"), {pageSize = 1000})},
	getContactGroup = {method = "GET", path = "/contactGroups/{resourceName}", resource = "contactGroups", defaults = {maxMembers = 1000}, query = {"maxMembers", "groupFields"},
		help = "One group with its members: {resourceName, etag, name, groupType, memberCount, memberResourceNames?}. memberResourceNames lists up to maxMembers people/... names; read them with getPeople, 200 at a time.",
		inputSchema = input({resourceName = GROUP, maxMembers = {type = "integer", minimum = 0, default = 1000}, groupFields = GROUP_FIELDS}, {"resourceName"},
			{resourceName = "contactGroups/myContacts"}, {resourceName = "contactGroups/1a2b3c", maxMembers = 0})},
	listOtherContacts = {method = "GET", path = "/otherContacts", access = "other_contacts:read", list = "otherContacts", defaults = {readMask = OTHER_FIELDS},
		query = {"readMask", "pageSize", "pageToken"},
		help = "One page of your Other contacts: {otherContacts=[{resourceName, etag, names?, emailAddresses?, phoneNumbers?}], nextPageToken?, totalSize}. See help({section='otherContacts'}).",
		inputSchema = input({readMask = {type = "string", minLength = 1, default = OTHER_FIELDS, description = "Comma-separated: names, emailAddresses, phoneNumbers."},
			pageSize = {type = "integer", minimum = 1, maximum = 1000, default = 100}, pageToken = PAGE_TOKEN}, {}, json.decode("{}"), {pageSize = 1000})},
	searchOtherContacts = {method = "GET", path = "/otherContacts:search", access = "other_contacts:read", list = "results", warmup = true, defaults = {readMask = OTHER_FIELDS},
		query = {"query", "readMask", "pageSize"}, required = {query = "string"},
		help = "Other contacts whose names, email addresses or phone numbers start with query: {results=[{person}]}. Freshness as in help({section='search'}).",
		inputSchema = input({query = ID, readMask = {type = "string", minLength = 1, default = OTHER_FIELDS, description = "Comma-separated: names, emailAddresses, phoneNumbers."},
			pageSize = {type = "integer", minimum = 1, maximum = 30, default = 10}}, {"query"}, {query = "ana@"})},
	createContact = {method = "POST", path = "/people:createContact", access = "contacts:write", body = true, defaults = {personFields = PERSON_FIELDS}, query = {"personFields"},
		some = {"names", "emailAddresses", "phoneNumbers", "organizations"},
		help = "Adds a contact to your contacts and returns it with its resourceName and etag. personFields chooses the fields returned.",
		inputSchema = input(with(CONTACT, {personFields = FIELDS}), {},
			{names = {{givenName = "Ana", familyName = "Silva"}}, emailAddresses = {{value = "ana@example.com", type = "work"}}, phoneNumbers = {{value = "+33 6 12 34 56 78", type = "mobile"}},
				organizations = {{name = "Example Corp", title = "CTO"}}})},
	updateContact = {method = "PATCH", path = "/people/{resourceName}:updateContact", resource = "people", access = "contacts:write", body = true, destructive = true,
		defaults = {personFields = PERSON_FIELDS}, query = {"updatePersonFields", "personFields"}, required = {etag = "string", updatePersonFields = "string"},
		help = "Replaces the fields named in updatePersonFields with the given ones and returns the contact. A field named but left out is cleared; a list such as emailAddresses is replaced whole, so send every entry to keep. etag is the one your last read returned. See help({section='writes'}).",
		inputSchema = input(with(CONTACT, {resourceName = PERSON, etag = ID,
			updatePersonFields = {type = "string", minLength = 1, description = "Comma-separated fields to replace: addresses, biographies, birthdays, calendarUrls, clientData, emailAddresses, events, externalIds, genders, imClients, interests, locales, locations, memberships, miscKeywords, names, nicknames, occupations, organizations, phoneNumbers, relations, sipAddresses, urls, userDefined."},
			personFields = FIELDS}), {"resourceName", "etag", "updatePersonFields"},
			{resourceName = ANA, etag = "%EgUBAi43PRoEAQIFByIMR0xQYzRwTnN0TkU9", updatePersonFields = "emailAddresses",
				emailAddresses = {{value = "ana@example.com", type = "work"}, {value = "ana.silva@example.org", type = "home"}}})},
	deleteContact = {method = "DELETE", path = "/people/{resourceName}:deleteContact", resource = "people", access = "contacts:write", destructive = true,
		help = "Deletes a contact and returns {}. Houston cannot restore it.",
		inputSchema = input({resourceName = PERSON}, {"resourceName"}, {resourceName = ANA})},
	createContactGroup = {method = "POST", path = "/contactGroups", access = "contacts:write", body = true, required = {contactGroup = "object"},
		help = "Creates a group and returns it: {resourceName, etag, name, ...}. Group names must be unique.",
		inputSchema = input({contactGroup = {type = "object", properties = {name = ID}, required = {"name"}}, readGroupFields = GROUP_FIELDS}, {"contactGroup"},
			{contactGroup = {name = "Suppliers"}})},
	updateContactGroup = {method = "PUT", path = "/contactGroups/{resourceName}", resource = "contactGroups", access = "contacts:write", body = true, required = {contactGroup = "object"},
		help = "Renames a group and returns it. Pass the group's etag from your last read to refuse the rename if it changed since. System groups cannot be renamed.",
		inputSchema = input({resourceName = GROUP, contactGroup = {type = "object", properties = {name = ID, etag = STRING}, required = {"name"}},
			updateGroupFields = {type = "string", description = "Comma-separated: name (default), clientData."}, readGroupFields = GROUP_FIELDS}, {"resourceName", "contactGroup"},
			{resourceName = "contactGroups/1a2b3c", contactGroup = {name = "Key suppliers"}})},
	deleteContactGroup = {method = "DELETE", path = "/contactGroups/{resourceName}", resource = "contactGroups", access = "contacts:write", destructive = true,
		help = "Deletes a group and returns {}. Its contacts stay in your contacts. System groups cannot be deleted.",
		inputSchema = input({resourceName = GROUP}, {"resourceName"}, {resourceName = "contactGroups/1a2b3c"})},
	modifyContactGroupMembers = {method = "POST", path = "/contactGroups/{resourceName}/members:modify", resource = "contactGroups", access = "contacts:write", body = true, destructive = true,
		some = {"resourceNamesToAdd", "resourceNamesToRemove"},
		help = "Adds contacts to a group and removes others: up to 1000 names in all per call. Returns {notFoundResourceNames?, canNotRemoveLastContactGroupResourceNames?}: contacts that do not exist, and contacts that would be left in no group. Among system groups, only contactGroups/myContacts and contactGroups/starred accept new members.",
		inputSchema = input({resourceName = GROUP, resourceNamesToAdd = {type = "array", items = PERSON}, resourceNamesToRemove = {type = "array", items = PERSON}}, {"resourceName"},
			{resourceName = "contactGroups/1a2b3c", resourceNamesToAdd = {ANA}}, {resourceName = "contactGroups/starred", resourceNamesToRemove = {ANA}})},
	copyOtherContactToMyContactsGroup = {method = "POST", path = "/otherContacts/{resourceName}:copyOtherContactToMyContactsGroup", access = "contacts:write other_contacts:read",
		resource = "otherContacts", body = true, defaults = {copyMask = OTHER_FIELDS},
		help = "Adds an Other contact to your contacts and returns the new contact, with its people/... resourceName.",
		inputSchema = input({resourceName = OTHER, copyMask = {type = "string", minLength = 1, default = OTHER_FIELDS, description = "Comma-separated fields to copy: names, emailAddresses, phoneNumbers."},
			readMask = {type = "string", minLength = 1, description = "Comma-separated Person fields of the new contact to return; left out, Google returns only its resourceName and etag."}},
			{"resourceName"}, {resourceName = "otherContacts/c1234567890"})},
}

local warmed: {[string]: boolean} = {}

-- Turns a resourceName such as people/c1 into the path segment its operation takes.
local function resource(name: string, value: any, collection: string): string
	local id = string.match(text(value, "resourceName"), "^" .. collection .. "/([^/]+)$")
	assert(id, name .. " requires resourceName as " .. collection .. "/<id>")
	return id
end

for name, endpoint in endpoints do
	-- The schema and the endpoint name the same options: what help documents is what the call takes.
	local properties: Options = endpoint.inputSchema.properties
	local accepted: {[string]: boolean} = {}
	for field in string.gmatch(endpoint.path, "{(%w+)}") do accepted[field] = true end
	for _, field in endpoint.query or {} :: {string} do accepted[field] = true end
	for field in accepted do assert(properties[field], name .. " does not document " .. field) end
	if not endpoint.body then
		for field in properties do assert(accepted[field], name .. " documents " .. field .. ", which it does not take") end
	end
	if endpoint.access == nil or houston.allows(endpoint.access) then
		-- Body fields pass through to Google; the other operations refuse unknown options.
		endpoint.inputSchema.additionalProperties = endpoint.body == true
		if endpoint.some then
			local choices = {}
			for _, field in endpoint.some do table.insert(choices, {required = {field}}) end
			endpoint.inputSchema.anyOf = choices
		end
		reference.functions[name] = {description = endpoint.help, inputSchema = endpoint.inputSchema,
			annotations = {readOnlyHint = endpoint.method == "GET", destructiveHint = endpoint.destructive == true, openWorldHint = true}}
		exports[name] = function(given: any): any
			local args = options(given)
			local collection = endpoint.resource
			if collection then args.resourceName = resource(name, args.resourceName, collection) end
			local some = endpoint.some
			if some then
				local present = false
				for _, field in some do
					local value = args[field]
					present = present or (value ~= nil and not (type(value) == "table" and next(value) == nil))
				end
				assert(present, name .. " requires one of " .. table.concat(some, ", "))
			end
			if not endpoint.warmup then return invoke(name, endpoint, args) end
			-- Google refreshes the search index when it receives an empty query: once per run and
			-- search, after the input is checked.
			local href = target(name, endpoint, args)
			if not warmed[name] then
				call(name, "GET", API .. endpoint.path .. "?query=&readMask=names")
				warmed[name] = true
			end
			local result = call(name, "GET", href)
			local list = endpoint.list :: string
			if result[list] == nil then result[list] = json.decode("[]") end
			return result
		end
	end
end

exports.help = reference
return exports
