-- Microsoft Graph v1.0 for SharePoint sites, generic lists and pages.
-- Document-library file operations use the connection's native volume.
-- Arguments and results keep Graph's native field names.
type Options = {[string]: any}
type Spec = {query: {string}?, body: boolean?, list: string?, defaults: Options?, headers: HttpHeaders?, write: boolean?}
local GRAPH = "https://graph.microsoft.com/v1.0"
-- When SharePoint Online throttles, it serves traffic identified in Microsoft's ISV format first.
local USER_AGENT = "ISV|AIBakery|Houston/1.0"
-- Preauthenticated OneDrive download links, under either annotation, work without credentials,
-- so results never carry them.
local SIGNED = {"@microsoft.graph.downloadUrl", "@content.downloadUrl"}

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

local function done(name: string, args: Options)
	local unknown = next(args)
	assert(unknown == nil, name .. " received an unknown option " .. tostring(unknown))
end

-- Moves the named fields from args into a query string. A $name is an OData option taken from
-- the field without $ (select, top, ...); arrays join with commas, as OData lists do.
local function query(args: Options, names: {string}): string
	local parts: {string} = {}
	for _, name in names do
		local field = if string.sub(name, 1, 1) == "$" then string.sub(name, 2) else name
		local value = args[field]
		args[field] = nil
		if value ~= nil then
			local items: {string} = {}
			for key, item in (if type(value) == "table" then value else {value}) do
				assert(type(key) == "number" and (type(item) == "string" or type(item) == "number" or type(item) == "boolean"), field .. " must be a string, number, boolean or an array of them")
				table.insert(items, url.encode(item))
			end
			assert(#items > 0, field .. " must not be an empty array")
			table.insert(parts, (if field == name then url.encode(name) else name) .. "=" .. table.concat(items, ","))
		end
	end
	return if #parts > 0 then "?" .. table.concat(parts, "&") else ""
end

-- Graph errors are {error = {code, message, innerError?}}; Excel puts its actionable code, such as
-- invalidSessionReCreatable, in innerError.code. Throttling answers 429 or 503 with Retry-After.
-- Quota (507) and other server refusals are not transient. A write that failed with a server error
-- may still have been applied, so only a refused (429) write is retryable.
local function fail(operation: string, response: HttpResponse, write: boolean?): never
	local ok, decoded = pcall(json.decode, await(response.body:readPrefix(4096)))
	local problem = if ok and type(decoded) == "table" and type(decoded.error) == "table" then decoded.error else {}
	local status = response.statusCode
	local message = "Microsoft Graph HTTP " .. tostring(status)
	if type(problem.code) == "string" then message ..= " (" .. problem.code .. ")" end
	if type(problem.message) == "string" then message ..= ": " .. string.sub(problem.message, 1, 600) end
	local detail = problem.innerError or problem.innererror
	local inner = if type(detail) == "table" then detail.code else nil
	if type(inner) == "string" and string.lower(inner) ~= string.lower(tostring(problem.code)) and not string.match(inner, "^%d+$") then
		message ..= "; innerError: " .. inner
	end
	local retry = response.headers["retry-after"]
	if retry and retry[1] then message ..= "; Retry-After: " .. retry[1] end
	return houston.fail({operation = operation, layer = "upstream", upstream_status = status, message = message,
		retryable = status == 429 or (not write and (status == 500 or status == 502 or status == 503 or status == 504 or status == 509))})
end

local function decode(operation: string, response: HttpResponse, write: boolean?): any
	if response.statusCode < 200 or response.statusCode >= 300 then fail(operation, response, write) end
	local raw = await(response.body:readAll())
	if string.match(raw, "^%s*$") then return {success = true} end
	local ok, value = pcall(json.decode, raw)
	if not ok or type(value) ~= "table" or not string.match(raw, "^%s*{") then
		houston.fail({operation = operation, layer = "upstream", upstream_status = response.statusCode,
			retryable = false, message = "Microsoft Graph returned an invalid JSON object"})
	end
	for _, key in SIGNED do
		value[key] = nil
		for _, item in (if type(value.value) == "table" then value.value else {}) :: {any} do
			if type(item) == "table" then item[key] = nil end
		end
	end
	return value
end

-- Headers for every request to Graph, with the extra ones given.
local function identified(extra: HttpHeaders?): HttpHeaders
	local sent: HttpHeaders = if extra then table.clone(extra) else {}
	sent["User-Agent"] = {USER_AGENT}
	return sent
end

-- A request other than GET counts as a write unless write says otherwise, as for a read-only POST.
local function call(operation: string, method: string, href: string, body: any?, headers: HttpHeaders?, write: boolean?): any
	-- SharePoint document libraries also expose list-item mutation routes. Refuse those
	-- routes before any content read or mutation so only the volume can access files.
	local list = string.match(href, "^(https://graph%.microsoft%.com/v1%.0/sites/[^/]+/lists/[^/]+)/items[/?]?")
	if list then
		local metadata = call(operation, "GET", list .. "?$select=list")
		assert(type(metadata.list) == "table" and metadata.list.template == "genericList",
			"Document libraries must be accessed through the mounted filesystem; list item operations require a generic list")
	end
	local sent = identified(headers)
	if body ~= nil then sent["Content-Type"] = {"application/json"} end
	return decode(operation, await(http.request({method = method, url = href, headers = sent,
		body = if body ~= nil then json.encode(body) elseif method == "POST" then "" else nil})), if write == nil then method ~= "GET" else write)
end

local function unescape(value: string): string
	return (string.gsub(value, "%%(%x%x)", function(hex: string): string return string.char(tonumber(hex, 16) or 0) end))
end

-- Follows an @odata.nextLink of the list whose path ends with the pattern ending. It may carry only
-- paging options and a calendar view's time range: an $expand, or another route such as
-- thumbnails, could return attachment bytes or signed links. Graph may name entities by OData
-- key, as in mailFolders('inbox'), which the routes accept in their path form, mailFolders/inbox.
local PAGING = {select = true, top = true, skip = true, skiptoken = true, orderby = true, filter = true, search = true, count = true,
	startdatetime = true, enddatetime = true}
local function pageLink(link: string, ending: string): string
	local raw, search = string.match(link, "^([^?#]*)(%??[^#]*)$")
	assert(raw and search and string.sub(raw, 1, #GRAPH + 1) == GRAPH .. "/", "nextLink must be an @odata.nextLink from Microsoft Graph")
	local path = string.gsub((string.gsub(raw, "%%27", "'")), "/(%w+)%('([^'/]+)'%)", "/%1/%2")
	assert(string.find(path, ending), "nextLink must come from the same list")
	for pair in string.gmatch(string.sub(search, 2), "[^&]+") do
		local name = string.lower(unescape(string.match(pair, "^[^=]*") or ""))
		assert(PAGING[(string.gsub(name, "^%$", ""))], "nextLink may carry only paging options")
	end
	return path .. search
end

-- A list's nextLink, the previous page's @odata.nextLink, replaces every other option.
local function nextLink(name: string, args: Options, ending: string): string?
	if args.nextLink == nil then return nil end
	local link = text(args.nextLink, "nextLink")
	args.nextLink = nil
	assert(next(args) == nil, name .. " takes nextLink alone, from a previous page of the same list")
	return pageLink(link, ending)
end

-- One Graph request built from args, on a path under v1.0 such as /me/events: {field} placeholders
-- take URL-encoded path segments, query names the query fields and, with body, the other fields
-- form the JSON body. A list (the Lua pattern its path ends with) also accepts nextLink and always
-- returns a value array. write = false marks a POST that only reads, so it stays retryable.
local function request(name: string, method: string, path: string, input: any, spec: Spec?): any
	local args = options(input)
	local s: Spec = spec or {}
	local href = if s.list then nextLink(name, args, s.list) else nil
	if not href then
		local defaults: Options = s.defaults or {}
		for key, value in defaults do
			if args[key] == nil then args[key] = value end
		end
		local route = string.gsub(path, "{(%w+)}", function(field: string)
			local value = url.segment(text(args[field], field), field)
			args[field] = nil
			return value
		end)
		href = GRAPH .. route .. query(args, s.query or {})
		if not s.body then done(name, args) end
	end
	local result = call(name, method, href :: string, if s.body then args else nil, s.headers, s.write)
	if s.list and result.value == nil then result.value = json.decode("[]") end
	return result
end

-- An operation namespace, whose help lists the functions added to it.
local function namespace(summary: string): Options
	return {help = {text = summary, functions = {} :: {[string]: any}}}
end
-- End of the shared request layer.

local SITE = "id,displayName,name,webUrl,description,lastModifiedDateTime"
local DRIVE = "id,name,driveType,webUrl"
local LIST = "id,name,displayName,description,webUrl,list,lastModifiedDateTime"
-- Without this header, Graph refuses to filter or sort list items on a column that is not indexed,
-- even in small lists; lists over 5,000 items still refuse it.
local UNINDEXED: HttpHeaders = {Prefer = {"HonorNonIndexedQueriesWarningMayFailRandomly"}}
local WRITES = houston.allows("data:write")
local help = {
	text = [[Read SharePoint sites, lists and pages through these functions. Mount this connection with await(fs.mount(connection)) to access its configured document library through fs. Files use only the mounted filesystem and its separate root/path permissions. Connector functions return completed values without await. Lists return one page; pass @odata.nextLink back as nextLink alone. A failed write may have succeeded: check before repeating.]],
	functions = {} :: {[string]: any},
}
local sites = namespace("Find sites by search, URL or following, and list their subsites.")
local lists = namespace((if WRITES then "Read lists, their columns and items; create, change and delete items." else "Read lists, their columns and items."))
local pages = namespace("Read a site's modern pages with their sections and web parts.")
local exports: {[string]: any} = {help = help, sites = sites, lists = lists, pages = pages}

-- Schemas and hints shared by several operations.
local ID = {type = "string", minLength = 1}
local SITE_ID = {type = "string", minLength = 1, description = "A site's id ('host,siteCollectionId,webId'), 'root', or a hostname for its root site."}
local LIST_ID = {type = "string", minLength = 1, description = "The list's GUID or display name."}
local NEXT = {type = "string", description = "The previous page's @odata.nextLink; pass it alone."}
local TOP = {type = "integer", minimum = 1, maximum = 999}
local FIELDS = {type = {"string", "array"}, items = {type = "string", pattern = "^[A-Za-z0-9_]+$"}, minItems = 1,
	description = "Internal column names, comma-separated or as an array, such as Title or Project_x0020_Name; all columns by default."}
local VALUES = {type = "object", minProperties = 1, description = "Column values keyed by internal column name."}
local READ = {readOnlyHint = true, openWorldHint = true}
local WRITE = {readOnlyHint = false, destructiveHint = false, openWorldHint = true}
local DESTRUCTIVE = {readOnlyHint = false, destructiveHint = true, openWorldHint = true}
local SITE_EXAMPLE = "contoso.sharepoint.com,2c3f5e86-9b5e-4b8a-a2a5-4e3c1d5a7b90,712a596e-90a1-49e3-9b48-bfa80bee8740"
local LIST_EXAMPLE = "2a7d3b2e-5f1c-4c9e-8d3a-6b1f0e9c4d21"

local function selected(default: string): Options
	return {type = {"string", "array"}, items = {type = "string"}, description = "Fields, comma-separated or as an array; defaults to " .. default .. "."}
end

-- query() for a URL that already carries a query string.
local function more(args: Options, names: {string}): string
	local rest = query(args, names)
	return if rest == "" then "" else "&" .. string.sub(rest, 2)
end

-- A nextLink's whole path, after Graph's own prefix, so a link cannot reach another route through
-- the proxy's path-addressed rules.
local function ending(path: string): string
	return "^https://graph%.microsoft%.com/v1%.0" .. path .. "$"
end

local function sitePath(siteId: any): string
	return "/sites/" .. url.segment(text(siteId, "siteId"), "siteId")
end

-- A site URL's site: /sites/<name>, /teams/<name> and a OneDrive's /personal/<name> name one; any other
-- URL on the host, such as a page or a document, belongs to the host's root site. A URL cannot tell a
-- subsite from a folder, so subsites resolve to their parent site. Office's copied links put a
-- /:<app>:/<kind> prefix before the path: r and g keep the full path, s abbreviates /sites.
local function siteByUrl(webUrl: string): string
	local host = string.match(webUrl, "^https://([%w%.%-]+)") or ""
	local rest = string.sub(webUrl, #"https://" + #host + 1)
	assert(string.find(string.lower(host), "%.sharepoint%.com$") and (rest == "" or string.find(rest, "^[/?#]")),
		"webUrl must be an https:// URL on a sharepoint.com host")
	host = string.lower(host)
	if string.find(rest, "^/:") then
		local link, path = string.match(rest, "^/:%a+:/(%a)(/.*)$")
		assert(link == "r" or link == "g" or link == "s", "webUrl is a sharing link that names no site; find the file with search instead")
		rest = (if link == "s" then "/sites" else "") .. (path :: string)
	end
	local kind = string.lower(string.match(rest, "^/(%a+)/") or "")
	local name = string.match(rest, "^/%a+/([^/?#]+)") or ""
	if (kind ~= "sites" and kind ~= "teams" and kind ~= "personal") or name == "" then return "/sites/" .. host end
	assert(string.match(name, "^[%w_%-][%w_%-%.]*$"), "webUrl's site name may contain only letters, digits, '-', '_' and '.'")
	return "/sites/" .. host .. ":/" .. kind .. "/" .. name
end


local function listPath(siteId: any, listId: any): string
	return sitePath(siteId) .. "/lists/" .. url.segment(text(listId, "listId"), "listId")
end

local function expandFields(value: any): string
	if value == nil then return "fields" end
	local names: {string} = {}
	if type(value) == "string" then
		for name in string.gmatch(value, "[^,%s]+") do table.insert(names, name) end
	else
		assert(type(value) == "table", "fields must be a string or an array of column names")
		for key, name in value do
			assert(type(key) == "number" and type(name) == "string", "fields must be a string or an array of column names")
			table.insert(names, name)
		end
	end
	assert(#names > 0, "fields must name at least one column")
	for _, name in names do
		assert(string.match(name, "^[%w_]+$"), "fields must be internal column names, such as Title or Project_x0020_Name")
	end
	return "fields(select=" .. table.concat(names, ",") .. ")"
end

-- Item pages keep the first page's $expand of fields, which the shared paging check refuses: it is
-- taken out, checked, and put back on the checked link.
local function itemsLink(link: string): string
	local base, search = string.match(link, "^([^?#]*)%??([^#]*)$")
	assert(base and search, "nextLink must be an @odata.nextLink from Microsoft Graph")
	local kept: {string} = {}
	local expand: string? = nil
	for pair in string.gmatch(search, "[^&]+") do
		local name, value = string.match(pair, "^([^=]*)=?(.*)$")
		if string.match(string.lower(unescape(name or "")), "^%$?expand$") then
			local fields = unescape(value or "")
			assert(expand == nil and (fields == "fields" or string.match(fields, "^fields%(%$?select=[%w_,]+%)$")),
				"nextLink may expand only the items' fields")
			expand = pair
		else
			table.insert(kept, pair)
		end
	end
	local checked = pageLink(if #kept > 0 then base .. "?" .. table.concat(kept, "&") else base, ending("/sites/[^/]+/lists/[^/]+/items"))
	if expand == nil then return checked end
	return checked .. (if string.find(checked, "?", 1, true) then "&" else "?") .. expand
end

-- A JSON object of column values for list item writes.
local function values(value: any, field: string): Options
	assert(type(value) == "table" and next(value) ~= nil, field .. " must be a nonempty object of column values")
	for key in value do assert(type(key) == "string", field .. " must be keyed by internal column name") end
	return value
end

sites.help.functions.search = {
	description = "One page of sites whose name or description match search: {value={site}, ['@odata.nextLink']?}, each with " .. SITE .. " by default.",
	inputSchema = {
		type = "object",
		properties = {search = {type = "string", minLength = 1}, select = selected(SITE), top = TOP, nextLink = NEXT},
		additionalProperties = false,
		examples = {{search = "marketing", top = 10}},
	},
	annotations = READ,
}
function sites.search(input: any): Options
	local args = options(input)
	assert(args.search ~= nil or args.nextLink ~= nil, "sites.search needs search, or a nextLink")
	return request("sites.search", "GET", "/sites", args, {list = ending("/sites"), query = {"search", "$select", "$top"}, defaults = {select = SITE}})
end

sites.help.functions.get = {
	description = [[One site by siteId, or by webUrl: https://contoso.sharepoint.com/sites/<name>, /teams/<name> and
a OneDrive's https://contoso-my.sharepoint.com/personal/<name> name a site, and any other URL on the
host, such as a page or document, finds the host's root site. A subsite's URL finds its parent site: check
the result's webUrl, and reach subsites with sites.listSubsites.]],
	inputSchema = {
		type = "object",
		properties = {siteId = SITE_ID, webUrl = {type = "string", minLength = 1}, select = selected(SITE)},
		oneOf = {{required = {"siteId"}}, {required = {"webUrl"}}},
		additionalProperties = false,
		examples = {{webUrl = "https://contoso.sharepoint.com/sites/marketing"}, {siteId = "root"}} :: {any},
	},
	annotations = READ,
}
function sites.get(input: any): Options
	local args = options(input)
	local path: string
	if args.webUrl ~= nil then
		assert(args.siteId == nil, "sites.get takes siteId or webUrl, not both")
		path = siteByUrl(text(args.webUrl, "webUrl"))
	else
		path = sitePath(args.siteId)
	end
	args.siteId, args.webUrl = nil, nil
	if args.select == nil then args.select = SITE end
	local href = GRAPH .. path .. query(args, {"$select"})
	done("sites.get", args)
	return call("sites.get", "GET", href)
end

sites.help.functions.listFollowed = {
	description = "One page of the sites the user follows: {value={site}, ['@odata.nextLink']?}. Microsoft notes this list can be incomplete.",
	inputSchema = {type = "object", properties = {select = selected(SITE), nextLink = NEXT}, additionalProperties = false, examples = {{select = "id,displayName,webUrl"}}},
	annotations = READ,
}
function sites.listFollowed(args: Options?): Options
	return request("sites.listFollowed", "GET", "/me/followedSites", args, {list = ending("/me/followedSites"), query = {"$select"}, defaults = {select = SITE}})
end

sites.help.functions.listSubsites = {
	description = "One page of a site's direct subsites: {value={site}, ['@odata.nextLink']?}.",
	inputSchema = {
		type = "object",
		properties = {siteId = SITE_ID, select = selected(SITE), top = TOP, nextLink = NEXT},
		additionalProperties = false,
		examples = {{siteId = SITE_EXAMPLE}},
	},
	annotations = READ,
}
function sites.listSubsites(args: Options?): Options
	return request("sites.listSubsites", "GET", "/sites/{siteId}/sites", args, {list = ending("/sites/[^/]+/sites"), query = {"$select", "$top"}, defaults = {select = SITE}})
end

sites.help.functions.listLibraries = {
	description = "One page of a site's document libraries: {value={drive}, ['@odata.nextLink']?}, each with " .. DRIVE .. " by default.",
	inputSchema = {
		type = "object",
		properties = {siteId = SITE_ID, select = selected(DRIVE), nextLink = NEXT},
		additionalProperties = false,
		examples = {{siteId = SITE_EXAMPLE}},
	},
	annotations = READ,
}
function sites.listLibraries(args: Options?): Options
	return request("sites.listLibraries", "GET", "/sites/{siteId}/drives", args, {list = ending("/sites/[^/]+/drives"), query = {"$select"}, defaults = {select = DRIVE}})
end

lists.help.functions.list = {
	description = "One page of a site's lists and libraries: {value={list}, ['@odata.nextLink']?}, each with " .. LIST .. " by default; list.template tells a genericList from a documentLibrary, and list.hidden marks lists hidden from site navigation.",
	inputSchema = {
		type = "object",
		properties = {siteId = SITE_ID, select = selected(LIST), top = TOP, nextLink = NEXT},
		additionalProperties = false,
		examples = {{siteId = SITE_EXAMPLE}},
	},
	annotations = READ,
}
function lists.list(args: Options?): Options
	return request("lists.list", "GET", "/sites/{siteId}/lists", args, {list = ending("/sites/[^/]+/lists"), query = {"$select", "$top"}, defaults = {select = LIST}})
end

lists.help.functions.get = {
	description = "One list, with " .. LIST .. " by default.",
	inputSchema = {
		type = "object",
		properties = {siteId = SITE_ID, listId = LIST_ID, select = selected(LIST)},
		required = {"siteId", "listId"},
		additionalProperties = false,
		examples = {{siteId = SITE_EXAMPLE, listId = "Projects"}},
	},
	annotations = READ,
}
function lists.get(args: Options?): Options
	return request("lists.get", "GET", "/sites/{siteId}/lists/{listId}", args, {query = {"$select"}, defaults = {select = LIST}})
end

lists.help.functions.listColumns = {
	description = [[One page of a list's columns: {value={columnDefinition}, ['@odata.nextLink']?}. name is the internal
name that item fields use (Project_x0020_Name for 'Project Name'); displayName is the label people see.
indexed columns filter efficiently; readOnly columns cannot be written; a facet such as text, number,
choice={choices}, dateTime, lookup or personOrGroup gives the type.]],
	inputSchema = {
		type = "object",
		properties = {siteId = SITE_ID, listId = LIST_ID, select = {type = {"string", "array"}, items = {type = "string"}}, nextLink = NEXT},
		additionalProperties = false,
		examples = {{siteId = SITE_EXAMPLE, listId = LIST_EXAMPLE}},
	},
	annotations = READ,
}
function lists.listColumns(args: Options?): Options
	return request("lists.listColumns", "GET", "/sites/{siteId}/lists/{listId}/columns", args, {list = ending("/sites/[^/]+/lists/[^/]+/columns"), query = {"$select"}})
end

lists.help.functions.listItems = {
	description = [[One page of a list's items with their column values: {value={{id, fields={...}, webUrl, lastModifiedDateTime,
...}}, ['@odata.nextLink']?}. fields narrows the columns returned. filter is OData on fields, such as
"fields/Status eq 'Done'"; lists over 5,000 items accept a filter or orderby only on an indexed
column (see lists.listColumns). Lookup and person columns return <Name>LookupId unless named in fields;
a query reads at most 12 lookup columns.]],
	inputSchema = {
		type = "object",
		properties = {siteId = SITE_ID, listId = LIST_ID, fields = FIELDS, filter = {type = "string", minLength = 1}, orderby = {type = "string", minLength = 1}, top = TOP, nextLink = NEXT},
		additionalProperties = false,
		examples = {{siteId = SITE_EXAMPLE, listId = LIST_EXAMPLE, fields = {"Title", "Status"}, filter = "fields/Status eq 'Done'", top = 50}},
	},
	annotations = READ,
}
function lists.listItems(input: any): Options
	local args = options(input)
	local href: string
	if args.nextLink ~= nil then
		local link = text(args.nextLink, "nextLink")
		args.nextLink = nil
		assert(next(args) == nil, "lists.listItems takes nextLink alone, from a previous page of the same list")
		href = itemsLink(link)
	else
		href = GRAPH .. listPath(args.siteId, args.listId) .. "/items?$expand=" .. expandFields(args.fields)
		args.siteId, args.listId, args.fields = nil, nil, nil
		href ..= more(args, {"$filter", "$orderby", "$top"})
		done("lists.listItems", args)
	end
	local result = call("lists.listItems", "GET", href, nil, UNINDEXED)
	if result.value == nil then result.value = json.decode("[]") end
	return result
end

lists.help.functions.getItem = {
	description = "One list item with its column values: {id, fields={...}, webUrl, ...}. fields narrows the columns returned.",
	inputSchema = {
		type = "object",
		properties = {siteId = SITE_ID, listId = LIST_ID, itemId = {type = "string", minLength = 1, description = "The item's id, a number as a string such as '4'."}, fields = FIELDS},
		required = {"siteId", "listId", "itemId"},
		additionalProperties = false,
		examples = {{siteId = SITE_EXAMPLE, listId = LIST_EXAMPLE, itemId = "4", fields = "Title,Status"}},
	},
	annotations = READ,
}
function lists.getItem(input: any): Options
	local args = options(input)
	local href = GRAPH .. listPath(args.siteId, args.listId)
		.. "/items/" .. url.segment(text(args.itemId, "itemId"), "itemId") .. "?$expand=" .. expandFields(args.fields)
	args.siteId, args.listId, args.itemId, args.fields = nil, nil, nil, nil
	done("lists.getItem", args)
	return call("lists.getItem", "GET", href)
end

pages.help.functions.list = {
	description = "One page of a site's modern pages: {value={sitePage}, ['@odata.nextLink']?}, each with id, name, title, webUrl, pageLayout and publishingState.",
	inputSchema = {
		type = "object",
		properties = {siteId = SITE_ID, select = {type = {"string", "array"}, items = {type = "string"}}, top = TOP, filter = {type = "string", minLength = 1}, nextLink = NEXT},
		additionalProperties = false,
		examples = {{siteId = SITE_EXAMPLE, top = 20}},
	},
	annotations = READ,
}
function pages.list(args: Options?): Options
	return request("pages.list", "GET", "/sites/{siteId}/pages", args, {list = ending("/sites/[^/]+/pages"), query = {"$select", "$top", "$filter"}})
end

pages.help.functions.get = {
	description = "One modern page with its content: {id, title, webUrl, canvasLayout={horizontalSections={{columns={{webparts}}}}, verticalSection?}}; text web parts carry innerHtml.",
	inputSchema = {
		type = "object",
		properties = {siteId = SITE_ID, pageId = ID, select = {type = {"string", "array"}, items = {type = "string"}}},
		required = {"siteId", "pageId"},
		additionalProperties = false,
		examples = {{siteId = SITE_EXAMPLE, pageId = "8f1f6a2e-3b4c-4d5e-9f60-7a8b9c0d1e2f"}},
	},
	annotations = READ,
}
function pages.get(input: any): Options
	local args = options(input)
	local href = GRAPH .. sitePath(args.siteId) .. "/pages/" .. url.segment(text(args.pageId, "pageId"), "pageId") .. "/microsoft.graph.sitePage?$expand=canvasLayout"
	args.siteId, args.pageId = nil, nil
	href ..= more(args, {"$select"})
	done("pages.get", args)
	return call("pages.get", "GET", href)
end

if WRITES then
	lists.help.functions.createItem = {
		description = "Adds an item with fields, column values keyed by internal name (see lists.listColumns), and returns it: {id, fields={...}, ...}.",
		inputSchema = {
			type = "object",
			properties = {siteId = SITE_ID, listId = LIST_ID, fields = VALUES},
			required = {"siteId", "listId", "fields"},
			additionalProperties = false,
			examples = {{siteId = SITE_EXAMPLE, listId = LIST_EXAMPLE, fields = {Title = "Launch plan", Status = "Planned"}}},
		},
		annotations = WRITE,
	}
	function lists.createItem(input: any): Options
		local args = options(input)
		local href = GRAPH .. listPath(args.siteId, args.listId) .. "/items"
		local body = {fields = values(args.fields, "fields")}
		args.siteId, args.listId, args.fields = nil, nil, nil
		done("lists.createItem", args)
		return call("lists.createItem", "POST", href, body)
	end

	lists.help.functions.updateItem = {
		description = "Changes an item's column values, given as fields keyed by internal name, and returns its updated fields.",
		inputSchema = {
			type = "object",
			properties = {siteId = SITE_ID, listId = LIST_ID, itemId = ID, fields = VALUES},
			required = {"siteId", "listId", "itemId", "fields"},
			additionalProperties = false,
			examples = {{siteId = SITE_EXAMPLE, listId = LIST_EXAMPLE, itemId = "4", fields = {Status = "Done"}}},
		},
		annotations = WRITE,
	}
	function lists.updateItem(input: any): Options
		local args = options(input)
		local href = GRAPH .. listPath(args.siteId, args.listId)
			.. "/items/" .. url.segment(text(args.itemId, "itemId"), "itemId") .. "/fields"
		local body = values(args.fields, "fields")
		args.siteId, args.listId, args.itemId, args.fields = nil, nil, nil, nil
		done("lists.updateItem", args)
		return call("lists.updateItem", "PATCH", href, body)
	end

	lists.help.functions.deleteItem = {
		description = "Deletes a list item and returns {success=true}.",
		inputSchema = {
			type = "object",
			properties = {siteId = SITE_ID, listId = LIST_ID, itemId = ID},
			required = {"siteId", "listId", "itemId"},
			additionalProperties = false,
			examples = {{siteId = SITE_EXAMPLE, listId = LIST_EXAMPLE, itemId = "4"}},
		},
		annotations = DESTRUCTIVE,
	}
	function lists.deleteItem(args: Options?): Options
		return request("lists.deleteItem", "DELETE", "/sites/{siteId}/lists/{listId}/items/{itemId}", args)
	end
end

return exports
