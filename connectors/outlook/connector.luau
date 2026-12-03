-- Microsoft Graph v1.0 for the connected account's Outlook mailbox. Arguments and results keep
-- Graph's native field names; attachments move through session files, never base64.

-- Request layer shared verbatim by the Microsoft Graph connectors; Hub runs each copy against
-- every consumer's fixtures.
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

-- Headers for every request to Graph or its download hosts, with the extra ones given.
local function identified(extra: HttpHeaders?): HttpHeaders
	local sent: HttpHeaders = if extra then table.clone(extra) else {}
	sent["User-Agent"] = {USER_AGENT}
	return sent
end

-- A request other than GET counts as a write unless write says otherwise, as for a read-only POST.
local function call(operation: string, method: string, href: string, body: any?, headers: HttpHeaders?, write: boolean?): any
	local sent = identified(headers)
	if body ~= nil then sent["Content-Type"] = {"application/json"} end
	return decode(operation, await(http.request({method = method, url = href, headers = sent,
		body = if body ~= nil then json.encode(body) elseif method == "POST" then "" else nil})), if write == nil then method ~= "GET" else write)
end

-- Streams fetch()'s response to a session file; the path changes only when the whole body arrived.
local function save(operation: string, path: string, fetch: () -> HttpResponse): Options
	local output = fs.open(path, "w")
	local ok, err = pcall(function()
		local response = fetch()
		if response.statusCode ~= 200 then fail(operation, response) end
		output:write(response.body)
		await(output:close())
	end)
	if not ok then
		output:cancel()
		pcall(function() await(output:close()) end)
		error(err, 0)
	end
	return {path = path, url = await(fs.signedGetUrl(path)), size = await(fs.stat(path)).size}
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

-- Each access row turns on its own operations, and replies and forwards also need Messages at
-- Read. Without it, Drafts at Manage reads drafts only.
local READS = houston.allows("messages:read")
local ORGANIZES = houston.allows("messages:organize")
local CREATES = houston.allows("drafts:create")
local MANAGES = houston.allows("drafts:manage")
local SENDS = houston.allows("sending:send")
local VIEWS = READS or MANAGES
local LIST = "id,subject,from,toRecipients,ccRecipients,receivedDateTime,sentDateTime,isRead,isDraft,hasAttachments,importance,flag,categories,conversationId,parentFolderId,bodyPreview,webLink"
local DRAFTS_LIST = GRAPH .. "/me/mailFolders/drafts/messages"
-- Graph refuses requests over 4 MB, and base64 makes attachments a third larger.
local MAX_REQUEST = 4000000
local MAX_ATTACHMENTS = 2900000

local overview: {string} = {
	[[Microsoft Graph v1.0 for the connected Outlook mailbox. Operations take one named options object
with Graph's camelCase fields and return Graph's JSON unchanged; sends and deletes return
{success=true}. Connector calls return completed values: use them directly, without await.]],
	"Access: messages " .. access.messages .. ", drafts " .. access.drafts .. ", sending " .. access.sending .. [[. Only the operations it
allows appear below. Nothing deletes mail, moves it to Deleted Items, Junk Email or the Outbox, or
sends an existing draft.]],
}
if READS then
	table.insert(overview, [[Messages carry decoded bodies; attachments save to session files. A list without folderId covers
every folder, Junk Email and Deleted Items included. Lists return one page: while
['@odata.nextLink'] is present, pass it back as nextLink (alone, with bodyFormat or maxBodyBytes if
used). listMailFolders alone walks the whole folder tree.]])
elseif MANAGES then
	table.insert(overview, [[This connection reads drafts only: messages.list covers the Drafts folder, and messages.get
and attachments refuse a message that is not a draft. Drafts carry decoded bodies; attachments save
to session files. Lists return one page: while ['@odata.nextLink'] is present, pass it back as
nextLink (alone, with bodyFormat or maxBodyBytes if used).]])
end
if CREATES or SENDS then
	table.insert(overview, "Composing reads attachments from session paths: never base64-encode anything yourself."
		.. (if CREATES then " Drafts are saved for the person to review and send from Outlook." else ""))
end
if ORGANIZES then table.insert(overview, "Moving a message gives it a new id.") end
table.insert(overview, [[Houston itself retries only a short 429 wait. Errors report the HTTP status and Graph's code and
message, e.g. 'Microsoft Graph HTTP 404 (ErrorItemNotFound)'; 429 is retryable, and so are
503 and other transient server errors on reads.]])
if ORGANIZES or CREATES or SENDS then
	table.insert(overview, "A failed or timed-out write may already have succeeded: " .. (if READS then "check Sent Items or Drafts before repeating."
		elseif MANAGES then "check Drafts before repeating; this connection cannot read Sent Items, so tell the person before sending again."
		else "this connection cannot read the mailbox, so tell the person before repeating."))
end
local help = {text = table.concat(overview, "\n"), functions = {} :: {[string]: any}}

local function summary(parts: {string}): string
	local joined = table.concat(parts, "; ")
	return string.upper(string.sub(joined, 1, 1)) .. string.sub(joined, 2) .. "."
end
local covers: {string} = {}
if VIEWS then table.insert(covers, if READS then "read and search messages and whole conversations" else "read and search drafts") end
if CREATES then table.insert(covers, if READS then "save drafts, replies and forwards for the person to send" else "save drafts for the person to send") end
if MANAGES then table.insert(covers, "change and delete drafts") end
if ORGANIZES then table.insert(covers, "mark, categorize and move messages, one or up to 100 at a time") end
if SENDS then table.insert(covers, if READS then "send, reply and forward" else "send") end
local messages = namespace(summary(covers))
local attaches: {string} = {(if READS then "save message attachments" else "save draft attachments") .. " to session files"}
if MANAGES then table.insert(attaches, "attach session files to drafts and remove a draft's attachments") end
local attachments = namespace(summary(attaches))
local folders = namespace(summary({if ORGANIZES then "read, create and rename mail folders, and delete empty ones" else "read a mail folder", "the root listMailFolders lists every folder"}))
local exports: {[string]: any} = {help = help, messages = messages}
if VIEWS then exports.attachments = attachments end
if READS then exports.folders = folders end

-- Schemas and hints shared by several operations.
local ID = {type = "string", minLength = 1}
local MESSAGE_ID = "AAMkAGI2THVSAAA="
local SELECT = {type = {"string", "array"}, items = {type = "string"}, description = "Message fields, comma-separated or as an array."}
local NEXT = {type = "string", description = "The previous page's @odata.nextLink; pass it alone, with bodyFormat or maxBodyBytes if used."}
local BODY_FORMAT = {type = "string", enum = {"text", "html"}, description = "Format of body and uniqueBody; defaults to text."}
local MAX_BODY = {type = "integer", minimum = 0, description = "Caps body and uniqueBody content in bytes and sets bodyTruncated; defaults to 65536, 0 for no cap."}
local RECIPIENTS = {
	type = "array",
	items = {
		type = "object",
		properties = {emailAddress = {type = "object", properties = {address = ID, name = {type = "string"}}, required = {"address"}}},
		required = {"emailAddress"},
	},
}
local ATTACHMENTS = {
	type = "array",
	minItems = 1,
	items = {anyOf = {
		{type = "string", minLength = 1},
		{type = "object", properties = {path = ID, name = ID, contentType = ID}, required = {"path"}, additionalProperties = false},
	} :: {any}},
	description = "Session files to attach, about 2.9 MB in total; share larger files from OneDrive.",
}
local MESSAGE = {
	type = "object",
	properties = {
		subject = {type = "string"},
		body = {type = "object", properties = {contentType = {type = "string", description = "Text or HTML."}, content = {type = "string"}}, required = {"content"}},
		toRecipients = RECIPIENTS, ccRecipients = RECIPIENTS, bccRecipients = RECIPIENTS, replyTo = RECIPIENTS,
		importance = {type = "string", enum = {"low", "normal", "high"}},
		attachments = ATTACHMENTS,
	},
	additionalProperties = true,
	description = "Graph message fields; attachments are session files.",
}
local MAX_BULK = 100
local IDS = {type = "array", items = ID, minItems = 1, maxItems = MAX_BULK, uniqueItems = true, description = "1 to 100 message IDs."}
local BULK = [[ a message Graph refuses does not stop the others. The rest are not attempted once a request is
throttled, fails on Microsoft's side or gets no answer, or once four requests together are refused as invalid. A
message in failed after a timeout or a server error may still have been changed. When no change is confirmed, the call
fails and its error carries failed and notAttempted. Repeating a call is safe, also after it timed out: a message
already moved is refused as not found.]]
local READ = {readOnlyHint = true, openWorldHint = true}
local WRITE = {readOnlyHint = false, destructiveHint = false, openWorldHint = true}
local DESTRUCTIVE = {readOnlyHint = false, destructiveHint = true, openWorldHint = true}

-- Prefer selects the body format; Graph defaults to HTML.
local function bodyFormat(args: Options): HttpHeaders
	local format = if args.bodyFormat == nil then "text" else args.bodyFormat
	args.bodyFormat = nil
	assert(format == "text" or format == "html", "bodyFormat must be text or html")
	return {Prefer = {"outlook.body-content-type=\"" .. format .. "\""}}
end

local function messagePath(id: any, field: string): string
	return GRAPH .. "/me/messages/" .. url.segment(text(id, field), field)
end

local function folderPath(id: any, field: string): string
	return GRAPH .. "/me/mailFolders/" .. url.segment(text(id, field), field)
end

-- The message routes serve drafts and other mail alike, so where only Drafts access allows a
-- call, Houston checks that the message is a draft first, once per run: a sent draft gets a new id.
local drafts: {[string]: boolean} = {}
local function requireDraft(operation: string, id: any, field: string)
	local href = messagePath(id, field)
	if drafts[id] then return end
	local message = call(operation, "GET", href .. "?$select=isDraft")
	assert(message.isDraft == true, operation .. " applies only to drafts with this connection's access")
	drafts[id] = true
end

-- The field names a select asks for, lowercased, whether it is a string or an array of strings.
local function selected(select: any): {string}
	local names: {string} = {}
	for _, field in (if type(select) == "table" then select else {select}) :: {any} do
		for name in string.gmatch(if type(field) == "string" then string.lower(field) else "", "[^,%s]+") do table.insert(names, name) end
	end
	return names
end

-- A caller's select with one more field, which Houston reads itself. The name is matched whatever
-- its case and spacing, so it is not sent twice.
local function selecting(select: any, name: string): {any}
	local fields: {any} = if type(select) == "table" then table.clone(select) else {select}
	if not table.find(selected(select), string.lower(name)) then table.insert(fields, name) end
	return fields
end

local function messageIds(value: any): {string}
	assert(type(value) == "table" and #value >= 1 and #value <= MAX_BULK, "ids must be an array of 1 to 100 message IDs")
	local seen: {[string]: boolean} = {}
	for i = 1, #value do
		local field = "ids[" .. tostring(i) .. "]"
		local id = text(value[i], field)
		url.segment(id, field)
		assert(not seen[id], "ids must not repeat a message")
		seen[id] = true
	end
	return value
end

-- Graph serves four requests at a time for one mailbox, and the proxy could not see the routes
-- inside a $batch request. A bulk change therefore sends one request per message, four at a
-- time, and reports each message. A message Graph refuses does not stop the others. The rest are
-- not attempted once Graph throttles, fails or refuses the connection, once a request gets no
-- answer, or once a whole group is refused as invalid, which points at the change itself. A
-- message that is gone (404) never stops the run, so a call can be repeated after a timeout.
-- Nothing is repeated here: a write that failed may still have been applied.
local function bulk(operation: string, ids: {string}, method: string, suffix: string, body: Options, moves: boolean): Options
	local succeeded: {Options}, failed: {Options}, notAttempted: {string} = json.decode("[]"), json.decode("[]"), json.decode("[]")
	local sent = json.encode(body)
	-- What stopped the run, or else the first refusal: the error when no change is confirmed.
	local cause: Options? = nil
	local halted = false
	for from = 1, #ids, 4 do
		if halted then
			for i = from, #ids do table.insert(notAttempted, ids[i]) end
			break
		end
		local pending: {{any}} = {}
		for i = from, math.min(from + 3, #ids) do
			table.insert(pending, {pcall(http.request, {method = method, url = messagePath(ids[i], "ids") .. suffix,
				headers = identified({["Content-Type"] = {"application/json"}}), body = sent})})
		end
		local invalid = 0
		for offset, started in pending do
			local id = ids[from + offset - 1]
			local status = 0
			local ok, result = pcall(function(): any
				if not started[1] then error(started[2], 0) end
				local response: HttpResponse = await(started[2])
				status = response.statusCode
				if status < 200 or status >= 300 then fail(operation, response, true) end
				-- The change is made. Only a move has something to read: the message's new id.
				if not moves then
					response.body:close()
					return {id = id}
				end
				local read, moved = pcall(decode, operation, response, true)
				return {id = id, newId = if read then moved.id else nil}
			end)
			if ok then
				table.insert(succeeded, result)
			else
				-- A structured failure prints as JSON on its first line.
				local read, failure = pcall(json.decode, string.match(tostring(result), "^[^\n]*") or "")
				local message = if read and type(failure) == "table" and type(failure.message) == "string" then failure.message else tostring(result)
				table.insert(failed, {id = id, message = message})
				local stops = status < 400 or status == 401 or status == 403 or status == 429 or status >= 500
				if cause == nil or (stops and not halted) then cause = {status = status, message = message} end
				halted = halted or stops
				if status == 400 then invalid += 1 end
			end
		end
		halted = halted or invalid == #pending
	end
	if #succeeded == 0 then
		local stopped = cause :: Options
		houston.fail({operation = operation, layer = "upstream", upstream_status = if stopped.status > 0 then stopped.status else nil,
			retryable = stopped.status == 429, message = "no change was confirmed: " .. stopped.message, failed = failed, notAttempted = notAttempted})
	end
	return {succeeded = succeeded, failed = failed, notAttempted = notAttempted}
end

-- Extended MAPI properties could make a draft look sent or received, so nothing sets them.
local function plain(fields: Options)
	for key in fields do
		assert(not string.find(string.lower(key), "extendedproperties", 1, true), "extended properties cannot be set")
	end
end

-- Session files become fileAttachments.
local function fileAttachments(items: any): {Options}
	assert(type(items) == "table" and items[1] ~= nil, "attachments must be an array of paths or {path, name?, contentType?}")
	local list: {Options} = json.decode("[]")
	local total = 0
	for _, entry in items do
		local spec = if type(entry) == "string" then {path = entry} else entry
		assert(type(spec) == "table", "attachments must be paths or {path, name?, contentType?}")
		local path = text(spec.path, "attachment path")
		total += await(fs.stat(path)).size
		assert(total <= MAX_ATTACHMENTS, "attachments must stay under about 2.9 MB in total; share larger files from OneDrive")
		local file = fs.open(path, "r")
		local data = await(file:readAll())
		await(file:close())
		table.insert(list, {["@odata.type"] = "#microsoft.graph.fileAttachment", name = text(spec.name or string.match(path, "[^/]+$"), "attachment name"),
			contentType = if spec.contentType == nil then nil else text(spec.contentType, "attachment contentType"), contentBytes = base64.encode(data)})
	end
	return list
end

-- A message resource with its attachments read from session files. The encoded attachments and the
-- rest of the message must fit in Graph's 4 MB request.
local function compose(value: any, field: string): Options
	local message = options(value)
	plain(message)
	if message.attachments ~= nil then
		local files = fileAttachments(message.attachments)
		message.attachments = nil
		local size = #json.encode(message)
		for _, attachment in files do size += #attachment.contentBytes + #attachment.name + 128 end
		message.attachments = files
		assert(size <= MAX_REQUEST, "the message and its attachments must stay under 4 MB; share larger files from OneDrive")
	end
	return message
end

-- Caps body.content and uniqueBody.content at maxBodyBytes without splitting a UTF-8 sequence, and
-- reports it in bodyTruncated.
local function limitBody(message: any, limit: number)
	if type(message) ~= "table" then return end
	for _, field in {"body", "uniqueBody"} do
		local body = message[field]
		if type(body) == "table" and type(body.content) == "string" then
			local content = body.content
			message.bodyTruncated = message.bodyTruncated == true or (limit > 0 and #content > limit)
			if limit > 0 and #content > limit then
				local start = limit
				while start > 1 and start > limit - 3 and string.byte(content, start) // 64 == 2 do start -= 1 end
				local lead = string.byte(content, start)
				local size = if lead >= 240 then 4 elseif lead >= 224 then 3 elseif lead >= 192 then 2 else 1
				body.content = string.sub(content, 1, if start + size - 1 > limit then start - 1 else limit)
			end
		end
	end
end

local function bodyLimit(args: Options): number
	local limit = if args.maxBodyBytes == nil then 65536 else args.maxBodyBytes
	args.maxBodyBytes = nil
	assert(type(limit) == "number" and limit >= 0 and limit % 1 == 0, "maxBodyBytes must be a nonnegative integer")
	return limit
end

-- Replies and forwards take a message whose attachments are session files, like messages.createDraft.
local function respond(verb: string, input: any): Options
	local args = options(input)
	if args.message ~= nil then args.message = compose(args.message, "message") end
	return request("messages." .. verb, "POST", "/me/messages/{id}/" .. verb, args, {body = true})
end

local function replySchema(forward: boolean, example: Options): Options
	local properties: Options = {id = ID, comment = {type = "string", description = "Text above the quoted original."}, message = MESSAGE}
	if forward then properties.toRecipients = RECIPIENTS end
	return {type = "object", properties = properties, required = if forward then {"id", "toRecipients"} else {"id"}, additionalProperties = false, examples = {example}}
end

-- The profile is the properties Graph returns for a user by default, and no other. Houston's
-- Microsoft connectors share one app, so this token may carry their permissions, and Graph would
-- then add what they open on the user, such as mailboxSettings, to a select that named it.
local PROFILE_FIELDS = {"id", "displayName", "givenName", "surname", "mail", "userPrincipalName", "jobTitle", "officeLocation", "preferredLanguage", "mobilePhone", "businessPhones"}
local PROFILE: {[string]: string} = {}
for _, field in PROFILE_FIELDS do PROFILE[string.lower(field)] = field end

help.functions.getProfile = {
	description = "The connected account: {id, displayName, mail, userPrincipalName}. select takes only profile fields: " .. table.concat(PROFILE_FIELDS, ", ") .. ".",
	inputSchema = {
		type = "object",
		properties = {select = {type = SELECT.type, items = SELECT.items, description = "Profile fields, comma-separated or as an array."}},
		additionalProperties = false,
		examples = {{select = "displayName,mail"}},
	},
	annotations = READ,
}
function exports.getProfile(input: any): Options
	local args = options(input)
	if args.select ~= nil then
		for _, field in (if type(args.select) == "table" then args.select else {args.select}) :: {any} do
			assert(type(field) == "string", "select must be a string or an array of strings")
		end
		-- Graph receives the names found here, not the caller's text.
		local fields: {string} = {}
		for _, name in selected(args.select) do
			local field = PROFILE[name]
			assert(field, "getProfile returns only profile fields: " .. table.concat(PROFILE_FIELDS, ", "))
			table.insert(fields, field)
		end
		args.select = fields
	end
	return request("getProfile", "GET", "/me", args, {defaults = {select = "id,displayName,mail,userPrincipalName"}, query = {"$select"}})
end

if READS then
	-- Fixed-signature folder list shared with other mail connectors.
	help.functions.listMailFolders = {
		description = "Every visible folder of the mailbox as {{id, name}} sorted by ID, nested names joined with '/' such as 'Inbox/Projects'.",
		args = {},
		inputSchema = {type = "object", properties = {}, additionalProperties = false, examples = {json.decode("{}")}},
		annotations = READ,
	}
	function exports.listMailFolders(...: any): {{id: string, name: string}}
		assert(select("#", ...) == 0, "listMailFolders takes no arguments")
		local FIELDS = "?$top=100&$select=id,displayName,childFolderCount"
		local found: {{id: string, name: string}} = json.decode("[]")
		local seen: {[string]: boolean} = {}
		local pending: {{href: string, prefix: string}} = {{href = GRAPH .. "/me/mailFolders" .. FIELDS, prefix = ""}}
		while #pending > 0 do
			local job = table.remove(pending) :: {href: string, prefix: string}
			local page = call("listMailFolders", "GET", job.href)
			local items: {any} = if type(page.value) == "table" then page.value else {}
			for _, folder in items do
				if type(folder) ~= "table" or type(folder.id) ~= "string" or folder.id == "" or type(folder.displayName) ~= "string" then
					houston.fail({operation = "listMailFolders", layer = "upstream", retryable = false, message = "Microsoft Graph returned invalid folder metadata"})
				end
				-- $skip paging can repeat a folder when the mailbox changes between pages.
				if not seen[folder.id] then
					seen[folder.id] = true
					local name = job.prefix .. folder.displayName
					table.insert(found, {id = folder.id, name = name})
					if type(folder.childFolderCount) == "number" and folder.childFolderCount > 0 then
						table.insert(pending, {href = folderPath(folder.id, "folder ID") .. "/childFolders" .. FIELDS, prefix = name .. "/"})
					end
				end
			end
			local link = page["@odata.nextLink"]
			if type(link) == "string" then table.insert(pending, {href = pageLink(link, "/%l+Folders$"), prefix = job.prefix}) end
		end
		table.sort(found, function(a: any, b: any) return a.id < b.id end)
		return found
	end

	folders.help.functions.get = {
		description = "One folder: {id, displayName, parentFolderId, childFolderCount, unreadItemCount, totalItemCount}. id is a folder ID or a well-known name: inbox, drafts, sentitems, deleteditems, archive, junkemail.",
		inputSchema = {type = "object", properties = {id = ID, select = SELECT}, required = {"id"}, additionalProperties = false, examples = {{id = "inbox"}}},
		annotations = READ,
	}
	function folders.get(args: Options?): Options
		return request("folders.get", "GET", "/me/mailFolders/{id}", args, {query = {"$select"}})
	end
end

if VIEWS then
	local SEARCH = [[search is KQL, e.g. 'from:ana budget' or
'subject:invoice hasAttachments:true', returns at most 1000 messages and cannot combine with
filter, orderby or skip. filter is OData, e.g. "receivedDateTime ge 2026-10-01T00:00:00Z and
isRead eq false"; with orderby, the ordered fields must also lead filter (Graph answers
InefficientFilter otherwise). top is at most 1000 (default 10). Default fields: ]] .. LIST .. [[;
add body to select for full bodies.]]
	local listProperties: Options = {
		search = {type = "string", minLength = 1}, filter = {type = "string"}, orderby = {type = "string"},
		select = SELECT, top = {type = "integer", minimum = 1, maximum = 1000}, skip = {type = "integer", minimum = 0},
		bodyFormat = BODY_FORMAT, maxBodyBytes = MAX_BODY, nextLink = NEXT,
	}
	if READS then listProperties.folderId = ID end
	messages.help.functions.list = {
		description = if READS then [[One page of messages, from every folder (Junk Email and Deleted Items included) or from
folderId (an ID or well-known name such as 'inbox'): {value={message}, ['@odata.nextLink']?}. ]] .. SEARCH .. [[ Read a whole
conversation with messages.getConversation.]]
			else "One page of the drafts in the Drafts folder: {value={message}, ['@odata.nextLink']?}. " .. SEARCH,
		inputSchema = {
			type = "object",
			properties = listProperties,
			additionalProperties = false,
			examples = if READS then {{folderId = "inbox", filter = "isRead eq false", top = 20}, {search = "from:ana budget", top = 10}} :: {any}
				else {{top = 20}, {search = "budget", top = 10}} :: {any},
		},
		annotations = READ,
	}
	function messages.list(input: any): Options
		local args = options(input)
		local headers = bodyFormat(args)
		local limit = bodyLimit(args)
		local link = nextLink("messages.list", args, "/messages$")
		local href = if READS then GRAPH .. "/me/messages" else DRAFTS_LIST
		if link then
			-- Drafts access has one list route, however Graph's link names the Drafts folder.
			if not READS then link = DRAFTS_LIST .. (string.match(link, "%?.*$") or "") end
		else
			if READS and args.folderId ~= nil then
				href = folderPath(args.folderId, "folderId") .. "/messages"
				args.folderId = nil
			end
			if args.select == nil then
				args.select = LIST
			elseif not READS then
				-- isDraft tells drafts from other mail kept in the Drafts folder.
				args.select = selecting(args.select, "isDraft")
			end
			-- $search takes a quoted string; \ and " inside it are escaped.
			if args.search ~= nil then args.search = "\"" .. (string.gsub(text(args.search, "search"), "[\\\"]", "\\%0")) .. "\"" end
			href ..= query(args, {"$select", "$filter", "$search", "$orderby", "$top", "$skip"})
			done("messages.list", args)
		end
		local page = call("messages.list", "GET", link or href, nil, headers)
		if page.value == nil then page.value = json.decode("[]") end
		if not READS then
			local found: {any} = json.decode("[]")
			for _, message in page.value do
				if type(message) == "table" and message.isDraft == true and type(message.id) == "string" then
					drafts[message.id] = true
					table.insert(found, message)
				end
			end
			page.value = found
		end
		for _, message in page.value do limitBody(message, limit) end
		return page
	end

	messages.help.functions.get = {
		description = "One " .. (if READS then "message" else "draft") .. [[ with every field unless select narrows them: {id, subject, from, toRecipients,
ccRecipients, bccRecipients, replyTo, receivedDateTime, body={contentType, content}, bodyTruncated,
uniqueBody?, isRead, isDraft, hasAttachments, conversationId, internetMessageId, webLink, ...}. The raw
headers come only when select names internetMessageHeaders, as {{name, value}}.]],
		inputSchema = {
			type = "object",
			properties = {id = ID, select = SELECT, bodyFormat = BODY_FORMAT, maxBodyBytes = MAX_BODY},
			required = {"id"},
			additionalProperties = false,
			examples = {{id = MESSAGE_ID}, {id = MESSAGE_ID, bodyFormat = "html", maxBodyBytes = 0}, {id = MESSAGE_ID, select = "subject,internetMessageHeaders"}} :: {any},
		},
		annotations = READ,
	}
	function messages.get(input: any): Options
		local args = options(input)
		local headers = bodyFormat(args)
		local limit = bodyLimit(args)
		local id = args.id
		local href = messagePath(id, "id")
		args.id = nil
		href ..= query(args, {"$select"})
		done("messages.get", args)
		if not READS then requireDraft("messages.get", id, "id") end
		local message = call("messages.get", "GET", href, nil, headers)
		limitBody(message, limit)
		return message
	end

	if READS then
		-- A conversation is read whole, so its size is bounded. Graph sends a page's bodies in full,
		-- before maxBodyBytes applies: small pages keep each response within what one read may hold.
		local MAX_CONVERSATION, PAGE = 100, 20
		local TOO_LONG = "messages.getConversation reads at most 100 messages: page through this conversation with messages.list and filter"
		messages.help.functions.getConversation = {
			description = [[Every message of a conversation, oldest first by receivedDateTime, from every folder, drafts and
Deleted Items included: {value={message}}. conversationId comes from any of its messages. Default
fields: the list fields and body; uniqueBody in select gives only what each reply added. A
conversation of more than 100 messages is refused: page through it with messages.list and
filter="conversationId eq '<id>'".]],
			inputSchema = {
				type = "object",
				properties = {conversationId = ID, select = SELECT, bodyFormat = BODY_FORMAT, maxBodyBytes = MAX_BODY},
				required = {"conversationId"},
				additionalProperties = false,
				examples = {{conversationId = "AAQkAGI2THVSAAA="}, {conversationId = "AAQkAGI2THVSAAA=", select = "from,receivedDateTime,uniqueBody", maxBodyBytes = 4096}} :: {any},
			},
			annotations = READ,
		}
		function messages.getConversation(input: any): Options
			local args = options(input)
			local headers = bodyFormat(args)
			local limit = bodyLimit(args)
			-- An OData string doubles its quotes.
			local filter = "conversationId eq '" .. string.gsub(text(args.conversationId, "conversationId"), "'", "''") .. "'"
			local fields = if args.select == nil then LIST .. ",body" else selecting(args.select, "receivedDateTime")
			args.conversationId, args.select = nil, nil
			done("messages.getConversation", args)
			local href: string? = GRAPH .. "/me/messages" .. query({select = fields, filter = filter, top = PAGE}, {"$select", "$filter", "$top"})
			local found: {any} = json.decode("[]")
			local position: {[any]: number} = {}
			local seen: {[any]: boolean} = {}
			-- A page may come short of PAGE, so twice the pages of a full conversation are followed.
			for _ = 1, 2 * MAX_CONVERSATION / PAGE do
				if not href then break end
				local page = call("messages.getConversation", "GET", href, nil, headers)
				for _, message in (if type(page.value) == "table" then page.value else {}) :: {any} do
					-- $skip paging can repeat a message when the mailbox changes between pages.
					if type(message) == "table" and not seen[message.id] then
						if message.id ~= nil then seen[message.id] = true end
						limitBody(message, limit)
						table.insert(found, message)
						position[message] = #found
					end
				end
				assert(#found <= MAX_CONVERSATION, TOO_LONG)
				local link = page["@odata.nextLink"]
				href = if type(link) == "string" then pageLink(link, "/messages$") else nil
			end
			assert(not href, TOO_LONG)
			-- Graph orders a filtered list only under conditions on the filter, so the order is set
			-- here; messages received at the same time keep Graph's order.
			local function received(message: any): string
				return if type(message.receivedDateTime) == "string" then message.receivedDateTime else ""
			end
			table.sort(found, function(a: any, b: any): boolean
				local x, y = received(a), received(b)
				if x ~= y then return x < y end
				return position[a] < position[b]
			end)
			return {value = found}
		end
	end

	attachments.help.functions.list = {
		description = "A " .. (if READS then "message" else "draft") .. "'s attachments as metadata, {value={{id, name, contentType, size, isInline}}}; save one with attachments.get.",
		inputSchema = {type = "object", properties = {messageId = ID, select = SELECT, nextLink = NEXT}, additionalProperties = false, examples = {{messageId = MESSAGE_ID}}},
		annotations = READ,
	}
	function attachments.list(input: any): Options
		local args = options(input)
		if not READS then
			local id = args.messageId
			if args.nextLink ~= nil then
				-- A page link names its own message, and that is the one checked.
				local path = string.sub(pageLink(text(args.nextLink, "nextLink"), "/attachments$"), #GRAPH + 1)
				id = unescape(string.match(path, "^/me/messages/([^/?]+)/attachments") or "")
			end
			requireDraft("attachments.list", id, "messageId")
		end
		local page = request("attachments.list", "GET", "/me/messages/{messageId}/attachments", args,
			{list = "/attachments$", defaults = {select = "id,name,contentType,size,isInline,lastModifiedDateTime"}, query = {"$select"}})
		-- Attachment bytes move through attachments.get, never inline, whatever select asks for.
		for _, attachment in page.value do
			if type(attachment) == "table" then attachment.contentBytes = nil end
		end
		return page
	end

	attachments.help.functions.get = {
		description = "Saves an attachment's bytes to a session path (an attached message saves as MIME) and returns {path, url, size}; url is a signed Houston download link.",
		inputSchema = {
			type = "object",
			properties = {messageId = ID, attachmentId = ID, path = {type = "string", minLength = 1, description = "Session file path to write."}},
			required = {"messageId", "attachmentId", "path"},
			additionalProperties = false,
			examples = {{messageId = MESSAGE_ID, attachmentId = "AAMkAGI2THVSAAABEgAQAA=", path = "invoice.pdf"}},
		},
		annotations = READ,
	}
	function attachments.get(input: any): Options
		local args = options(input)
		local messageId = args.messageId
		local href = messagePath(messageId, "messageId") .. "/attachments/" .. url.segment(text(args.attachmentId, "attachmentId"), "attachmentId") .. "/$value"
		local path = text(args.path, "path")
		args.messageId, args.attachmentId, args.path = nil, nil, nil
		done("attachments.get", args)
		if not READS then requireDraft("attachments.get", messageId, "messageId") end
		return save("attachments.get", path, function(): HttpResponse return await(http.request({method = "GET", url = href, headers = identified()})) end)
	end
end

if CREATES then
	messages.help.functions.createDraft = {
		description = "Saves a message to Drafts without sending and returns the draft; the person reviews and sends it from Outlook.",
		inputSchema = {
			type = "object",
			properties = MESSAGE.properties,
			additionalProperties = true,
			examples = {{subject = "Q3 report", body = {contentType = "Text", content = "Report attached."},
				toRecipients = {{emailAddress = {address = "ana@example.com"}}}, attachments = {"report.pdf"}}},
		},
		annotations = WRITE,
	}
	function messages.createDraft(input: any): Options
		return call("messages.createDraft", "POST", GRAPH .. "/me/messages", compose(input, "messages.createDraft options"))
	end
end

if CREATES and READS then
	local NEXT_STEP = if MANAGES then "; edit it with messages.update." else "; the person reviews and sends it from Outlook."
	messages.help.functions.createReply = {
		description = "Creates a reply draft addressed to the sender, in the conversation, and returns it" .. NEXT_STEP,
		inputSchema = replySchema(false, {id = MESSAGE_ID, comment = "Thanks, I'll review it today."}),
		annotations = WRITE,
	}
	function messages.createReply(input: any): Options
		return respond("createReply", input)
	end

	messages.help.functions.createReplyAll = {
		description = "Creates a reply draft addressed to every recipient and returns it.",
		inputSchema = replySchema(false, {id = MESSAGE_ID, comment = "Thanks all."}),
		annotations = WRITE,
	}
	function messages.createReplyAll(input: any): Options
		return respond("createReplyAll", input)
	end

	messages.help.functions.createForward = {
		description = "Creates a forward draft, with the original's attachments, and returns it.",
		inputSchema = {
			type = "object",
			properties = {id = ID, toRecipients = RECIPIENTS, comment = {type = "string"}, message = MESSAGE},
			required = {"id"},
			additionalProperties = false,
			examples = {{id = MESSAGE_ID, toRecipients = {{emailAddress = {address = "bo@example.com"}}}, comment = "FYI"}},
		},
		annotations = WRITE,
	}
	function messages.createForward(input: any): Options
		return respond("createForward", input)
	end
end

if ORGANIZES or MANAGES then
	-- What Messages at Organize changes, on any message; Drafts at Manage changes every field of a draft.
	local MARKS = {isRead = {type = "boolean"}, categories = {type = "array", items = {type = "string"}}, flag = {type = "object"}, importance = MESSAGE.properties.importance}
	local changes: Options = table.clone(MARKS)
	changes.id = ID
	if MANAGES then changes.subject, changes.body = MESSAGE.properties.subject, MESSAGE.properties.body end
	local MARKING = "isRead, categories, flag={flagStatus='flagged'|'complete'|'notFlagged'} or importance"
	-- No category is an empty array; an empty Luau table would encode as an object.
	local function marked(args: Options): Options
		if type(args.categories) == "table" and next(args.categories) == nil then args.categories = json.decode("[]") end
		return args
	end

	messages.help.functions.update = {
		description = if not MANAGES then "Changes a message's " .. MARKING .. ", and returns the message."
			elseif not ORGANIZES then "Changes a draft's fields, such as subject, body or recipients, and returns it."
			else "Changes a message: " .. MARKING .. "; drafts also take subject, body and recipients. Returns the message.",
		inputSchema = {
			type = "object",
			properties = changes,
			required = {"id"},
			minProperties = 2,
			additionalProperties = MANAGES,
			examples = {if ORGANIZES then {id = MESSAGE_ID, isRead = true} else {id = MESSAGE_ID, subject = "Q3 report (v2)"}},
		},
		annotations = WRITE,
	}
	function messages.update(input: any): Options
		local args = options(input)
		local id = text(args.id, "id")
		args.id = nil
		assert(next(args) ~= nil, "messages.update requires fields to change")
		local marks = true
		for key in args do marks = marks and MARKS[key] ~= nil end
		assert(marks or MANAGES, "messages.update changes only isRead, categories, flag and importance: editing a draft needs Drafts access set to Manage")
		if MANAGES then
			assert(args.attachments == nil, "add attachments with attachments.add")
			plain(args)
		end
		local href = messagePath(id, "id")
		-- Marks reach any message at Organize; every other change is to a draft.
		if not (marks and ORGANIZES) then requireDraft("messages.update", id, "id") end
		return call("messages.update", "PATCH", href, marked(args))
	end

	if ORGANIZES then
		local many: Options = table.clone(MARKS)
		many.ids = IDS
		messages.help.functions.updateMany = {
			description = "Makes one change to 1 to 100 messages: " .. MARKING .. [[. categories replaces each message's
categories. Returns {succeeded={{id}}, failed={{id, message}}, notAttempted={id}}:]] .. BULK,
			inputSchema = {
				type = "object",
				properties = many,
				required = {"ids"},
				minProperties = 2,
				additionalProperties = false,
				examples = {{ids = {MESSAGE_ID, "AAMkAGI2THVSAAB="}, isRead = true}},
			},
			annotations = WRITE,
		}
		function messages.updateMany(input: any): Options
			local args = options(input)
			local ids = messageIds(args.ids)
			args.ids = nil
			assert(next(args) ~= nil, "messages.updateMany requires fields to change")
			for key in args do assert(MARKS[key] ~= nil, "messages.updateMany changes only isRead, categories, flag and importance") end
			return bulk("messages.updateMany", ids, "PATCH", "", marked(args), false)
		end
	end
end

if MANAGES then
	messages.help.functions.delete = {
		description = "Deletes a draft and returns {success=true}; other messages are refused. It stays recoverable for the mailbox's retention period but does not appear in Deleted Items.",
		inputSchema = {type = "object", properties = {id = ID}, required = {"id"}, additionalProperties = false, examples = {{id = MESSAGE_ID}}},
		annotations = DESTRUCTIVE,
	}
	function messages.delete(input: any): Options
		local args = options(input)
		local id = text(args.id, "id")
		args.id = nil
		done("messages.delete", args)
		requireDraft("messages.delete", id, "id")
		return call("messages.delete", "DELETE", messagePath(id, "id"))
	end

	attachments.help.functions.add = {
		description = "Attaches a session file of up to about 2.9 MB to a draft and returns the attachment {id, name, size}.",
		inputSchema = {
			type = "object",
			properties = {messageId = ID, path = ID, name = ID, contentType = ID},
			required = {"messageId", "path"},
			additionalProperties = false,
			examples = {{messageId = MESSAGE_ID, path = "report.pdf", contentType = "application/pdf"}},
		},
		annotations = WRITE,
	}
	function attachments.add(input: any): Options
		local args = options(input)
		local id = text(args.messageId, "messageId")
		local spec = {path = args.path, name = args.name, contentType = args.contentType}
		args.messageId, args.path, args.name, args.contentType = nil, nil, nil, nil
		done("attachments.add", args)
		requireDraft("attachments.add", id, "messageId")
		return call("attachments.add", "POST", messagePath(id, "messageId") .. "/attachments", fileAttachments({spec})[1])
	end

	attachments.help.functions.delete = {
		description = "Removes an attachment from a draft and returns {success=true}; other messages are refused.",
		inputSchema = {
			type = "object",
			properties = {messageId = ID, attachmentId = ID},
			required = {"messageId", "attachmentId"},
			additionalProperties = false,
			examples = {{messageId = MESSAGE_ID, attachmentId = "AAMkAGI2THVSAAABEgAQAA="}},
		},
		annotations = DESTRUCTIVE,
	}
	function attachments.delete(input: any): Options
		local args = options(input)
		local id = text(args.messageId, "messageId")
		local href = messagePath(id, "messageId") .. "/attachments/" .. url.segment(text(args.attachmentId, "attachmentId"), "attachmentId")
		args.messageId, args.attachmentId = nil, nil
		done("attachments.delete", args)
		requireDraft("attachments.delete", id, "messageId")
		return call("attachments.delete", "DELETE", href)
	end
end

if ORGANIZES then
	-- Nothing deletes mail, so a move stays in the mailbox's folder tree, outside these folders and
	-- the folders inside them. Recoverable Items lies outside the tree. The Outbox is refused as
	-- well, until a live mailbox shows that a draft moved there is not sent.
	local REFUSED = {"deleteditems", "junkemail", "outbox"}
	-- Well-known folders that are in the tree and outside them need no lookup.
	local OPEN = {inbox = true, archive = true, drafts = true, sentitems = true, msgfolderroot = true}
	local REFUSAL = " moves mail only to the mailbox's own folders, outside Deleted Items, Junk Email and the Outbox: nothing deletes mail"
	-- Read once per run: the tree's root and the refused folders' IDs. Then every folder cleared so far.
	local rootId: string? = nil
	local refusedIds: {[string]: boolean} = {}
	local cleared: {[string]: boolean} = {}

	local function lookup(folderId: string): any
		return http.request({method = "GET", url = folderPath(folderId, "destinationId") .. "?$select=id,parentFolderId", headers = identified()})
	end

	-- A folder's {id, parentFolderId}, or nil when the mailbox has no such folder.
	local function folderOf(operation: string, response: HttpResponse): Options?
		if response.statusCode == 404 then
			response.body:close()
			return nil
		end
		return decode(operation, response)
	end

	-- A destination may be a raw folder ID. It is cleared only when the folders above it lead to the
	-- tree's root without meeting a refused folder; anything else is refused.
	local function clear(operation: string, destinationId: string)
		local name = string.lower(destinationId)
		assert(not table.find(REFUSED, name) and name ~= "recoverableitemsdeletions", operation .. REFUSAL)
		if OPEN[name] or cleared[destinationId] then return end
		if not rootId then
			local pending = {lookup("msgfolderroot")}
			for _, wellKnown in REFUSED do table.insert(pending, lookup(wellKnown)) end
			local responses = awaitAll(pending)
			for i = 2, responses.n do
				local folder = folderOf(operation, responses[i])
				if folder then refusedIds[text(folder.id, "folder id")] = true end
			end
			rootId = text(decode(operation, responses[1]).id, "folder id")
		end
		local visited: {string} = {destinationId}
		local current = destinationId
		for _ = 1, 32 do
			local folder = folderOf(operation, await(lookup(current)))
			assert(folder or current ~= destinationId, operation .. " found no folder " .. destinationId)
			if not folder then break end
			local parent = folder.parentFolderId
			if refusedIds[folder.id] or refusedIds[parent] then break end
			table.insert(visited, folder.id)
			if folder.id == rootId or parent == rootId or cleared[parent] then
				for _, id in visited do cleared[id] = true end
				return
			end
			if type(parent) ~= "string" or parent == folder.id then break end
			current = parent
		end
		error(operation .. REFUSAL, 0)
	end

	messages.help.functions.move = {
		description = "Moves a message and returns it with its new id. destinationId is a folder ID or a well-known name; 'archive' archives. Only the mailbox's own folders are destinations: Deleted Items, Junk Email, the Outbox, the folders inside them and Recoverable Items are refused.",
		inputSchema = {type = "object", properties = {id = ID, destinationId = ID}, required = {"id", "destinationId"}, additionalProperties = false, examples = {{id = MESSAGE_ID, destinationId = "archive"}}},
		annotations = WRITE,
	}
	function messages.move(input: any): Options
		local args = options(input)
		local destinationId = text(args.destinationId, "destinationId")
		local href = messagePath(args.id, "id") .. "/move"
		args.id, args.destinationId = nil, nil
		done("messages.move", args)
		clear("messages.move", destinationId)
		return call("messages.move", "POST", href, {destinationId = destinationId})
	end

	messages.help.functions.moveMany = {
		description = [[Moves 1 to 100 messages to one folder, under the same rules as messages.move. Returns
{succeeded={{id, newId}}, failed={{id, message}}, notAttempted={id}}, newId being the message's id
after the move:]] .. BULK,
		inputSchema = {type = "object", properties = {ids = IDS, destinationId = ID}, required = {"ids", "destinationId"}, additionalProperties = false,
			examples = {{ids = {MESSAGE_ID, "AAMkAGI2THVSAAB="}, destinationId = "archive"}}},
		annotations = WRITE,
	}
	function messages.moveMany(input: any): Options
		local args = options(input)
		local ids = messageIds(args.ids)
		local destinationId = text(args.destinationId, "destinationId")
		args.ids, args.destinationId = nil, nil
		done("messages.moveMany", args)
		clear("messages.moveMany", destinationId)
		return bulk("messages.moveMany", ids, "POST", "/move", {destinationId = destinationId}, true)
	end

	folders.help.functions.create = {
		description = "Creates a top-level folder, or a child of parentId, and returns it.",
		inputSchema = {type = "object", properties = {displayName = ID, parentId = ID}, required = {"displayName"}, additionalProperties = false, examples = {{displayName = "Clients"}}},
		annotations = WRITE,
	}
	function folders.create(input: any): Options
		local args = options(input)
		local href = if args.parentId == nil then GRAPH .. "/me/mailFolders" else folderPath(args.parentId, "parentId") .. "/childFolders"
		args.parentId = nil
		text(args.displayName, "displayName")
		return call("folders.create", "POST", href, args)
	end

	folders.help.functions.update = {
		description = "Renames a folder and returns it. id is a folder ID.",
		inputSchema = {type = "object", properties = {id = ID, displayName = ID}, required = {"id", "displayName"}, additionalProperties = false,
			examples = {{id = "AAMkAGI2NGVhZTVlAAA=", displayName = "Clients 2026"}}},
		annotations = WRITE,
	}
	function folders.update(input: any): Options
		local args = options(input)
		local href = folderPath(args.id, "id")
		local displayName = text(args.displayName, "displayName")
		args.id, args.displayName = nil, nil
		done("folders.update", args)
		return call("folders.update", "PATCH", href, {displayName = displayName})
	end

	folders.help.functions.delete = {
		description = "Deletes an empty folder and returns {success=true}. A folder that holds messages or other folders is refused, because nothing deletes mail: move them elsewhere first.",
		inputSchema = {type = "object", properties = {id = ID}, required = {"id"}, additionalProperties = false, examples = {{id = "AAMkAGI2NGVhZTVlAAA="}}},
		annotations = DESTRUCTIVE,
	}
	function folders.delete(input: any): Options
		local args = options(input)
		local href = folderPath(args.id, "id")
		args.id = nil
		done("folders.delete", args)
		-- Graph deletes a folder with everything in it, so it must hold nothing: no item of any
		-- kind and no folder, hidden ones included.
		local folder = call("folders.delete", "GET", href .. "?$select=totalItemCount")
		local children = call("folders.delete", "GET", href .. "/childFolders?includeHiddenFolders=true&$top=1&$select=id")
		assert(folder.totalItemCount == 0 and type(children.value) == "table" and #children.value == 0,
			"folders.delete removes only an empty folder, because nothing deletes mail: move its messages and folders elsewhere first")
		return call("folders.delete", "DELETE", href)
	end
end

if SENDS then
	messages.help.functions.send = {
		description = "Sends a message immediately and returns {success=true}. saveToSentItems defaults to true. A timeout may still have sent the mail: "
			.. (if READS then "check Sent Items before retrying." else "this connection cannot read Sent Items, so tell the person before retrying."),
		inputSchema = {
			type = "object",
			properties = {message = MESSAGE, saveToSentItems = {type = "boolean"}},
			required = {"message"},
			additionalProperties = false,
			examples = {{message = {subject = "Lunch?", body = {contentType = "Text", content = "Noon at the usual place?"},
				toRecipients = {{emailAddress = {address = "ana@example.com", name = "Ana"}}}}}},
		},
		annotations = WRITE,
	}
	function messages.send(input: any): Options
		local args = options(input)
		assert(type(args.message) == "table" and next(args.message) ~= nil, "messages.send requires a nonempty message")
		local body = {message = compose(args.message, "message"), saveToSentItems = args.saveToSentItems}
		args.message, args.saveToSentItems = nil, nil
		done("messages.send", args)
		return call("messages.send", "POST", GRAPH .. "/me/sendMail", body)
	end
end

if SENDS and READS then
	messages.help.functions.reply = {
		description = "Sends a reply to the sender and returns {success=true}.",
		inputSchema = replySchema(false, {id = MESSAGE_ID, comment = "On it."}),
		annotations = WRITE,
	}
	function messages.reply(input: any): Options
		return respond("reply", input)
	end

	messages.help.functions.replyAll = {
		description = "Sends a reply to every recipient and returns {success=true}.",
		inputSchema = replySchema(false, {id = MESSAGE_ID, comment = "Thanks all."}),
		annotations = WRITE,
	}
	function messages.replyAll(input: any): Options
		return respond("replyAll", input)
	end

	messages.help.functions.forward = {
		description = "Forwards the message to toRecipients and returns {success=true}.",
		inputSchema = replySchema(true, {id = MESSAGE_ID, toRecipients = {{emailAddress = {address = "bo@example.com"}}}, comment = "FYI"}),
		annotations = WRITE,
	}
	function messages.forward(input: any): Options
		return respond("forward", input)
	end
end

return exports
