-- Google Calendar API v3. Arguments and results keep Google's native field names.
local API = "https://www.googleapis.com/calendar/v3"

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

-- Keep Calendar documentation outside the shared Google transport contract.
local WRITES = houston.allows("data:write")
local reference = {
	text = "Google Calendar API v3 for the connected account's calendars. Call operations directly, without await: each takes one named options object with Google's camelCase fields and returns Google's JSON unchanged; deletes return {success=true}. calendarId defaults to 'primary' (the connected account's calendar); other IDs, such as team@group.calendar.google.com, come from listCalendars. Event times are {dateTime} in RFC 3339 with an offset or with timeZone, or {date='2026-10-13'} for all-day events. Luau reserves end: write event['end'] and {['end']=...}. Lists return one page: pass nextPageToken as pageToken until it is absent; empty lists are []. Use help({section='operationName'}) for a complete signature and example.",
	functions = {} :: {[string]: any},
	sections = {errors = "No hidden paging or retries. Errors report the HTTP status, Google's message and reason, such as [notFound] for a missing event or a calendar the user cannot see. Google allows about 600 requests per minute per user; HTTP 429 and 403 [rateLimitExceeded] or [userRateLimitExceeded] are retryable after a pause."} :: {[string]: string},
}
if WRITES then
	reference.sections.writes = "Writes can change only events, not calendars or their sharing. Events on calendars the user can only read fail with HTTP 403. Google emails attendees about a change when sendUpdates is 'all' or 'externalOnly'; left out, Google's default applies, which is no email. A failed or timed-out write may already have succeeded: check with getEvent or listEvents before repeating it, or give insertEvent an id and check it with getEvent({eventId=id})."
end

-- Schemas shared by several operations.
local STRING = {type = "string"}
local ID = {type = "string", minLength = 1}
local BOOLEAN = {type = "boolean"}
local CALENDAR = {type = "string", minLength = 1, default = "primary", description = "A calendar ID from listCalendars; defaults to the connected account's calendar."}
local EVENT_ID = {type = "string", minLength = 1, description = "An event ID from listEvents; a recurring event's ID names the whole series."}
local INSTANT = {type = "string", minLength = 1, description = "RFC 3339 with an offset, such as 2026-10-12T09:00:00Z."}
local ZONE = {type = "string", minLength = 1, description = "IANA time zone of the returned times, such as Europe/Paris; defaults to the calendar's."}
local PAGE_TOKEN = {type = "string", minLength = 1, description = "The previous page's nextPageToken."}
local MAX_ATTENDEES = {type = "integer", minimum = 1, description = "The most attendees to return per event; an event with more returns only the user's own entry."}
local UPDATES = {type = "string", enum = {"all", "externalOnly", "none"}, description = "Whom Google emails about the change. Left out, Google's default applies: no email."}
local RESPONSE = {type = "string", enum = {"accepted", "tentative", "declined"}}
local TIME = {
	type = "object",
	properties = {
		dateTime = {type = "string", description = "RFC 3339, with an offset unless timeZone is given: 2026-10-13T09:00:00+02:00."},
		date = {type = "string", description = "An all-day event's date, such as 2026-10-13; the end date is exclusive."},
		timeZone = {type = "string", description = "IANA name such as Europe/Paris; required on recurring events."},
	},
}
local EVENT = {
	summary = STRING, description = STRING, location = STRING, start = TIME, ["end"] = TIME,
	attendees = {
		type = "array",
		items = {
			type = "object",
			properties = {email = ID, displayName = STRING, optional = BOOLEAN, responseStatus = {type = "string", enum = {"needsAction", "accepted", "tentative", "declined"}},
				comment = STRING, additionalGuests = {type = "integer", minimum = 0}},
			required = {"email"},
		},
	},
	recurrence = {type = "array", items = STRING, description = "RFC 5545 lines such as 'RRULE:FREQ=WEEKLY;COUNT=4'."},
	reminders = {
		type = "object",
		properties = {useDefault = BOOLEAN, overrides = {type = "array", maxItems = 5, items = {type = "object",
			properties = {minutes = {type = "integer", minimum = 0, maximum = 40320}, method = {type = "string", enum = {"email", "popup"}}}, required = {"method", "minutes"}}}},
	},
	colorId = {type = "string", description = "An event color from getColors."},
	transparency = {type = "string", enum = {"opaque", "transparent"}, description = "opaque (default) shows the user as busy; transparent as available."},
	visibility = {type = "string", enum = {"default", "public", "private", "confidential"}},
	guestsCanModify = BOOLEAN, guestsCanInviteOthers = BOOLEAN, guestsCanSeeOtherGuests = BOOLEAN,
	conferenceData = {type = "object", description = "For Google Meet, with conferenceDataVersion=1: {createRequest={requestId='<unique>', conferenceSolutionKey={type='hangoutsMeet'}}}."},
}
-- What changes an event also takes, in the query string.
local CHANGE = {calendarId = CALENDAR, sendUpdates = UPDATES, conferenceDataVersion = {type = "integer", enum = {0, 1}, default = 0},
	supportsAttachments = BOOLEAN, maxAttendees = MAX_ATTENDEES}

local function with(base: Options, extra: Options): Options
	local merged = table.clone(base)
	for key, value in extra do merged[key] = value end
	return merged
end

-- An operation's input: its properties, the required ones, and complete example calls.
local function input(properties: Options, required: {string}, ...: Options): Options
	return {type = "object", properties = properties, required = if #required > 0 then required else json.decode("[]"), additionalProperties = false, examples = {...}}
end

type DocumentedEndpoint = Endpoint & {inputSchema: Options, destructive: boolean?}
local PRIMARY = {calendarId = "primary"}
local WRITE = {"sendUpdates", "conferenceDataVersion", "supportsAttachments", "maxAttendees"}
local endpoints: {[string]: DocumentedEndpoint} = {
	listCalendars = {method = "GET", path = "/users/me/calendarList", list = "items",
		query = {"maxResults", "pageToken", "minAccessRole", "showDeleted", "showHidden", "showOwnOrganizationOnly", "syncToken"},
		help = "The calendars in the user's list, subscribed ones included: {items=[{id, summary, accessRole, primary?, timeZone, backgroundColor, ...}], nextPageToken?, nextSyncToken?}. minAccessRole='writer' keeps the calendars the user can add events to.",
		inputSchema = input({maxResults = {type = "integer", minimum = 1, maximum = 250, default = 100}, pageToken = PAGE_TOKEN,
			minAccessRole = {type = "string", enum = {"freeBusyReader", "reader", "writer", "writerWithoutPrivateAccess", "owner"}},
			showDeleted = BOOLEAN, showHidden = BOOLEAN, showOwnOrganizationOnly = BOOLEAN, syncToken = ID}, {}, {minAccessRole = "writer"}, json.decode("{}"))},
	getCalendar = {method = "GET", path = "/calendars/{calendarId}", defaults = PRIMARY,
		help = "One calendar: {id, summary, description?, timeZone, ...}. getCalendar().timeZone is the user's time zone.",
		inputSchema = input({calendarId = CALENDAR}, {}, json.decode("{}"), {calendarId = "team@group.calendar.google.com"})},
	getColors = {method = "GET", path = "/colors",
		help = "The palettes behind calendar and event colorId values: {calendar={[colorId]={background, foreground}}, event={[colorId]={background, foreground}}}.",
		inputSchema = input({}, {}, json.decode("{}"))},
	listEvents = {method = "GET", path = "/calendars/{calendarId}/events", defaults = PRIMARY, list = "items",
		query = {"timeMin", "timeMax", "q", "maxResults", "pageToken", "singleEvents", "orderBy", "timeZone", "showDeleted", "updatedMin", "syncToken", "iCalUID", "eventTypes", "privateExtendedProperty", "sharedExtendedProperty", "maxAttendees", "showHiddenInvitations"},
		help = "One page of a calendar's events: {items=[event], nextPageToken?, nextSyncToken?, timeZone, ...}. Items already carry id, summary, start, end, attendees and status: don't getEvent each one. timeMin and timeMax keep events that end after timeMin and start before timeMax. singleEvents=true expands recurring events into instances and allows orderBy='startTime'. q searches text fields. A page may hold fewer events than maxResults while more remain. The last page has nextSyncToken: listEvents({syncToken}) later returns only changes, cancelled events included, and accepts none of timeMin, timeMax, q, orderBy, iCalUID, updatedMin or the extended-property filters; HTTP 410 [fullSyncRequired] or [updatedMinTooLongAgo] means list again without syncToken or updatedMin.",
		inputSchema = input({calendarId = CALENDAR, timeMin = INSTANT, timeMax = INSTANT, q = STRING, maxResults = {type = "integer", minimum = 1, maximum = 2500, default = 250},
			pageToken = PAGE_TOKEN, singleEvents = BOOLEAN, orderBy = {type = "string", enum = {"startTime", "updated"}}, timeZone = ZONE, showDeleted = BOOLEAN,
			updatedMin = INSTANT, syncToken = ID, iCalUID = ID,
			eventTypes = {type = {"string", "array"}, items = {type = "string", enum = {"birthday", "default", "focusTime", "fromGmail", "outOfOffice", "workingLocation"}}},
			privateExtendedProperty = {type = {"string", "array"}, items = STRING, description = "propertyName=value; every one given must match."},
			sharedExtendedProperty = {type = {"string", "array"}, items = STRING, description = "propertyName=value; every one given must match."},
			maxAttendees = MAX_ATTENDEES, showHiddenInvitations = BOOLEAN}, {},
			{timeMin = "2026-10-12T00:00:00Z", timeMax = "2026-10-19T00:00:00Z", singleEvents = true, orderBy = "startTime"},
			{calendarId = "team@group.calendar.google.com", q = "standup", maxResults = 50})},
	getEvent = {method = "GET", path = "/calendars/{calendarId}/events/{eventId}", defaults = PRIMARY,
		query = {"timeZone", "maxAttendees"},
		help = "One event: {id, status, summary, description?, location?, start, end, recurrence?, recurringEventId?, attendees?, organizer, conferenceData?, htmlLink, ...}. The user's own attendee entry has self=true and their responseStatus.",
		inputSchema = input({calendarId = CALENDAR, eventId = EVENT_ID, timeZone = ZONE, maxAttendees = MAX_ATTENDEES}, {"eventId"}, {eventId = "7kukuqrfedlm2f9t1qrmfpm0b8", timeZone = "Europe/Paris"})},
	listEventInstances = {method = "GET", path = "/calendars/{calendarId}/events/{eventId}/instances", defaults = PRIMARY, list = "items",
		query = {"timeMin", "timeMax", "maxResults", "pageToken", "timeZone", "showDeleted", "originalStart", "maxAttendees"},
		help = "One page of a recurring event's occurrences: {items=[event], nextPageToken?}. Each has its own id and recurringEventId.",
		inputSchema = input({calendarId = CALENDAR, eventId = EVENT_ID, timeMin = INSTANT, timeMax = INSTANT, maxResults = {type = "integer", minimum = 1, maximum = 2500, default = 250},
			pageToken = PAGE_TOKEN, timeZone = ZONE, showDeleted = BOOLEAN, originalStart = {type = "string", description = "An occurrence's original start time, to find that one."},
			maxAttendees = MAX_ATTENDEES}, {"eventId"}, {eventId = "7kukuqrfedlm2f9t1qrmfpm0b8", timeMin = "2026-10-12T00:00:00Z", timeMax = "2026-11-12T00:00:00Z"})},
	queryFreeBusy = {method = "POST", path = "/freeBusy", body = true, required = {timeMin = "string", timeMax = "string", items = "array"},
		help = "Busy intervals of calendars, without event details: {calendars={[id]={busy={{start=..., ['end']=...}}, errors?}}}. Works for colleagues whose calendars share free/busy. Up to 50 calendars per call; a calendar it cannot read reports errors with an empty busy list, so check errors before treating anyone as free.",
		inputSchema = input({timeMin = INSTANT, timeMax = INSTANT, items = {type = "array", minItems = 1, items = {type = "object", properties = {id = ID}, required = {"id"}}, description = "Calendars or groups, by ID or email address."},
			timeZone = {type = "string", description = "IANA time zone of the answer; defaults to UTC."}, groupExpansionMax = {type = "integer", minimum = 1, maximum = 100},
			calendarExpansionMax = {type = "integer", minimum = 1, maximum = 50}}, {"timeMin", "timeMax", "items"},
			{timeMin = "2026-10-13T00:00:00Z", timeMax = "2026-10-14T00:00:00Z", items = {{id = "primary"}, {id = "ana@example.com"}}})},
	insertEvent = {method = "POST", path = "/calendars/{calendarId}/events", access = "data:write", body = true, defaults = PRIMARY, query = WRITE,
		help = "Creates an event and returns it. All-day events end on the following date (end is exclusive). With recurrence, start.timeZone and ['end'].timeZone are required. Pass sendUpdates to have Google email the invitations. For Google Meet, pass conferenceDataVersion=1 and conferenceData. A caller-chosen id (5 to 1024 characters of lowercase a-v and digits) makes a repeated insert usually fail with HTTP 409 [duplicate] instead of creating a second event.",
		inputSchema = input(with(with(EVENT, CHANGE), {id = {type = "string", minLength = 5, maxLength = 1024, pattern = "^[a-v0-9]+$"}}), {"start", "end"},
			{summary = "Planning", start = {dateTime = "2026-10-13T09:00:00+02:00"}, ["end"] = {dateTime = "2026-10-13T10:00:00+02:00"}, attendees = {{email = "ana@example.com"}}, sendUpdates = "all"},
			{summary = "Offsite", start = {date = "2026-10-13"}, ["end"] = {date = "2026-10-14"}})},
	patchEvent = {method = "PATCH", path = "/calendars/{calendarId}/events/{eventId}", access = "data:write", body = true, defaults = PRIMARY, query = WRITE,
		help = "Changes the given fields of an event and returns it. Arrays such as attendees are replaced whole, so read the event and send the full list; to answer an invitation use respondToEvent. A recurring event's id changes the whole series; an instance id from listEventInstances changes one occurrence.",
		inputSchema = input(with(with(EVENT, CHANGE), {eventId = EVENT_ID}), {"eventId"}, {eventId = "7kukuqrfedlm2f9t1qrmfpm0b8", summary = "Planning (moved)", location = "Room 2"})},
	deleteEvent = {method = "DELETE", path = "/calendars/{calendarId}/events/{eventId}", access = "data:write", defaults = PRIMARY, query = {"sendUpdates"}, destructive = true,
		help = "Deletes an event and returns {success=true}. If the user organizes it, attendees see it cancelled and sendUpdates='all' emails them; deleting an invitation only removes it from this calendar. A recurring event's id removes the whole series. HTTP 410 [deleted] means it was already deleted.",
		inputSchema = input({calendarId = CALENDAR, eventId = EVENT_ID, sendUpdates = UPDATES}, {"eventId"}, {eventId = "7kukuqrfedlm2f9t1qrmfpm0b8", sendUpdates = "all"})},
	moveEvent = {method = "POST", path = "/calendars/{calendarId}/events/{eventId}/move", access = "data:write", defaults = PRIMARY, query = {"destination", "sendUpdates"}, required = {destination = "string"},
		help = "Moves an event to the destination calendar, which becomes its organizer, and returns it. Only default events can move.",
		inputSchema = input({calendarId = CALENDAR, eventId = EVENT_ID, destination = {type = "string", minLength = 1, description = "The target calendar's ID."}, sendUpdates = UPDATES},
			{"eventId", "destination"}, {eventId = "7kukuqrfedlm2f9t1qrmfpm0b8", destination = "team@group.calendar.google.com"})},
	quickAddEvent = {method = "POST", path = "/calendars/{calendarId}/events/quickAdd", access = "data:write", defaults = PRIMARY, query = {"text", "sendUpdates"}, required = {text = "string"},
		help = "Creates an event from a sentence such as 'Lunch with Ana tomorrow 12pm' and returns it. Prefer insertEvent when the times are known.",
		inputSchema = input({calendarId = CALENDAR, text = ID, sendUpdates = UPDATES}, {"text"}, {text = "Lunch with Ana tomorrow 12pm"})},
}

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
		reference.functions[name] = {description = endpoint.help, inputSchema = endpoint.inputSchema,
			annotations = {readOnlyHint = endpoint.access == nil, destructiveHint = endpoint.destructive == true, openWorldHint = true}}
		exports[name] = function(args: Options?): any return invoke(name, endpoint, args) end
	end
end

if WRITES then
	reference.functions.respondToEvent = {
		description = "Answers an invitation: sets the user's own response to accepted, tentative or declined, with an optional comment the organizer can read, and returns the event. No other attendee and no other field changes. A new answer replaces the earlier comment: without comment, the earlier one is removed. An event with no attendee entry for this calendar has no invitation to answer and is refused; when the invitation went to a group, answer it in Google Calendar. On another person's calendar the user can edit, the answer is that person's. A recurring event's id answers the whole series; an instance id from listEventInstances answers one occurrence. Pass sendUpdates to have Google email the organizer.",
		inputSchema = input({calendarId = CALENDAR, eventId = EVENT_ID, responseStatus = RESPONSE, comment = STRING, sendUpdates = UPDATES}, {"eventId", "responseStatus"},
			{eventId = "7kukuqrfedlm2f9t1qrmfpm0b8", responseStatus = "accepted", comment = "See you there.", sendUpdates = "all"},
			{eventId = "7kukuqrfedlm2f9t1qrmfpm0b8", responseStatus = "declined"}),
		annotations = {readOnlyHint = false, destructiveHint = false, openWorldHint = true},
	}
	function exports.respondToEvent(given: any): any
		local args = options(given)
		local status, comment = args.responseStatus, args.comment
		assert(status == "accepted" or status == "tentative" or status == "declined", "respondToEvent requires responseStatus as accepted, tentative or declined")
		assert(comment == nil or type(comment) == "string", "comment must be a string")
		local href = target("respondToEvent", endpoints.getEvent, {calendarId = args.calendarId, eventId = args.eventId})
		local notify = query(args, {"sendUpdates"})
		args.calendarId, args.eventId, args.responseStatus, args.comment = nil, nil, nil, nil
		assert(next(args) == nil, "respondToEvent received an unknown option")
		local event = call("respondToEvent", "GET", href)
		-- A patch replaces the attendee list whole. The list therefore goes back as Google returned
		-- it, with one entry changed, and never when Google returned only part of it.
		assert(event.attendeesOmitted ~= true, "respondToEvent cannot answer this event: Google did not return its whole attendee list")
		local attendees: {any} = if type(event.attendees) == "table" then event.attendees else {}
		local mine: Options? = nil
		for _, attendee in attendees do
			if type(attendee) == "table" and attendee.self == true then mine = attendee end
		end
		assert(mine, "respondToEvent found no attendee entry for this calendar on the event, so there is no invitation to answer here; when the invitation went to a group, answer it in Google Calendar")
		mine.responseStatus, mine.comment = status, comment
		return call("respondToEvent", "PATCH", href .. notify, {attendees = attendees})
	end
end

exports.help = reference
return exports
