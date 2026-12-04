-- Read operations against a mock CalDAV server: discovery through a redirect, calendar filtering,
-- recurring events with exceptions, Windows time zones, all-day events, get, changes and free/busy.
local BASE = "https://dav.example.com"
local WORK = BASE .. "/dav/calendars/alice/work/"
local SHARED = BASE .. "/dav/calendars/alice/shared/"

local function response(href: string, props: string, status: string?): string
	return "<d:response><d:href>" .. href .. "</d:href><d:propstat><d:prop>" .. props .. "</d:prop><d:status>HTTP/1.1 "
		.. (status or "200 OK") .. "</d:status></d:propstat></d:response>"
end

local function multistatus(...: string): string
	return [[<?xml version="1.0"?><d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav" xmlns:cs="http://calendarserver.org/ns/" xmlns:x="http://apple.com/ns/ical/">]]
		.. table.concat({...}) .. "</d:multistatus>"
end

local function data(lines: {string}): string
	local text = table.concat(lines, "\r\n") .. "\r\n"
	return "<d:getetag>&quot;e1&quot;</d:getetag><c:calendar-data><![CDATA[" .. text .. "]]></c:calendar-data>"
end

-- Built when the fixture runs: the metadata pass has no table library.
local function build()
	local STANDUP = data({
		"BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Fixture//EN",
		"BEGIN:VEVENT", "UID:standup", "DTSTAMP:20261201T000000Z", "SUMMARY:Standup",
		"DESCRIPTION:Agenda:\\n- blockers\\, then plans", "CATEGORIES:Work,Daily\\, short",
		"DTSTART;TZID=Europe/Paris:20261207T090000", "DTEND;TZID=Europe/Paris:20261207T091500",
		"RRULE:FREQ=DAILY;COUNT=5", "EXDATE;TZID=Europe/Paris:20261209T090000",
		"ORGANIZER;CN=Bob:mailto:bob@example.com",
		"ATTENDEE;CN=Alice;PARTSTAT=ACCEPTED:MAILTO:Alice@Example.com",
		"ATTENDEE;CN=Bob;PARTSTAT=ACCEPTED:mailto:bob@example.com",
		"X-FIXTURE-NOTE:kept", "BEGIN:VALARM", "ACTION:DISPLAY", "TRIGGER:-PT10M", "DESCRIPTION:Reminder", "END:VALARM",
		"END:VEVENT",
		"BEGIN:VEVENT", "UID:standup", "DTSTAMP:20261201T000000Z", "SUMMARY:Standup (moved)",
		"RECURRENCE-ID;TZID=Europe/Paris:20261210T090000",
		"DTSTART;TZID=Europe/Paris:20261210T100000", "DTEND;TZID=Europe/Paris:20261210T101500",
		"ATTENDEE;PARTSTAT=ACCEPTED:mailto:alice@example.com",
		"END:VEVENT", "END:VCALENDAR",
	})
	local OFFSITE = data({"BEGIN:VCALENDAR", "VERSION:2.0", "BEGIN:VEVENT", "UID:offsite", "SUMMARY:Offsite",
		"DTSTART;VALUE=DATE:20261208", "DTEND;VALUE=DATE:20261210", "TRANSP:TRANSPARENT", "END:VEVENT", "END:VCALENDAR"})
	-- Outlook writes Windows zone names with their VTIMEZONE.
	local EXCHANGE = data({"BEGIN:VCALENDAR", "VERSION:2.0",
		"BEGIN:VTIMEZONE", "TZID:Romance Standard Time",
		"BEGIN:STANDARD", "DTSTART:16010101T030000", "TZOFFSETFROM:+0200", "TZOFFSETTO:+0100", "RRULE:FREQ=YEARLY;BYDAY=-1SU;BYMONTH=10", "END:STANDARD",
		"BEGIN:DAYLIGHT", "DTSTART:16010101T020000", "TZOFFSETFROM:+0100", "TZOFFSETTO:+0200", "RRULE:FREQ=YEARLY;BYDAY=-1SU;BYMONTH=3", "END:DAYLIGHT",
		"END:VTIMEZONE",
		"BEGIN:VEVENT", "UID:exchange", "SUMMARY:Exchange meeting",
		"DTSTART;TZID=Romance Standard Time:20261209T140000", "DTEND;TZID=Romance Standard Time:20261209T150000",
		"ORGANIZER:mailto:carol@example.com", "ATTENDEE;PARTSTAT=TENTATIVE:mailto:alice@example.com",
		"END:VEVENT", "END:VCALENDAR"})
	local DENTIST = data({"BEGIN:VCALENDAR", "VERSION:2.0", "BEGIN:VEVENT", "UID:dentist", "SUMMARY:Dentist",
		"DTSTART:20261211T080000Z", "DTEND:20261211T090000Z", "STATUS:CONFIRMED", "END:VEVENT", "END:VCALENDAR"})
	local DECLINED = data({"BEGIN:VCALENDAR", "VERSION:2.0", "BEGIN:VEVENT", "UID:declined", "SUMMARY:Declined",
		"DTSTART:20261211T120000Z", "DTEND:20261211T130000Z", "ATTENDEE;PARTSTAT=DECLINED:mailto:alice@example.com",
		"END:VEVENT", "END:VCALENDAR"})
	
	local ROUTES = {
		["PROPFIND " .. BASE .. "/.well-known/caldav"] = {301, "", {location = {"/dav/"}}},
		["PROPFIND " .. BASE .. "/dav/"] = {207, multistatus(response("/dav/", "<d:current-user-principal><d:href>/dav/principals/alice/</d:href></d:current-user-principal>"))},
		["PROPFIND " .. BASE .. "/dav/principals/alice/"] = {207, multistatus(response("/dav/principals/alice/",
			"<c:calendar-home-set><d:href>https://DAV.example.com:443/dav/calendars/alice/</d:href></c:calendar-home-set>"
			.. "<c:calendar-user-address-set><d:href>mailto:alice@example.com</d:href><d:href>/dav/principals/alice/</d:href></c:calendar-user-address-set>"))},
		["PROPFIND " .. BASE .. "/dav/calendars/alice/"] = {207, multistatus(
			response("/dav/calendars/alice/", "<d:resourcetype><d:collection/></d:resourcetype>"),
			response("/dav/calendars/alice/work/", "<d:resourcetype><d:collection/><c:calendar/></d:resourcetype><d:displayname>Work &amp; more</d:displayname>"
				.. "<c:supported-calendar-component-set><c:comp name=\"VEVENT\"/></c:supported-calendar-component-set><cs:getctag>c1</cs:getctag>"
				.. "<d:sync-token>token-1</d:sync-token><x:calendar-color>#FF0000FF</x:calendar-color><c:calendar-timezone-id>Europe/Paris</c:calendar-timezone-id>"
				.. "<d:current-user-privilege-set><d:privilege><d:read/></d:privilege><d:privilege><d:write/></d:privilege></d:current-user-privilege-set>")
				.. "<d:propstat><d:prop><c:calendar-description/></d:prop><d:status>HTTP/1.1 404 Not Found</d:status></d:propstat>",
			response("/dav/calendars/alice/tasks/", "<d:resourcetype><d:collection/><c:calendar/></d:resourcetype><c:supported-calendar-component-set><c:comp name=\"VTODO\"/></c:supported-calendar-component-set>"),
			response("/dav/calendars/alice/inbox/", "<d:resourcetype><d:collection/><c:schedule-inbox/></d:resourcetype>"),
			response("/dav/calendars/alice/holidays/", "<d:resourcetype><d:collection/><cs:subscribed/></d:resourcetype>"),
			-- A server may name a collection without its trailing slash.
			response("/dav/calendars/alice/shared", "<d:resourcetype><d:collection/><c:calendar/><cs:shared/></d:resourcetype><d:displayname>Team</d:displayname>"
				.. "<d:current-user-privilege-set><d:privilege><d:read/></d:privilege></d:current-user-privilege-set>"))},
		["REPORT " .. WORK] = {207, multistatus(response("/dav/calendars/alice/work/standup.ics", STANDUP),
			response("offsite.ics", OFFSITE), response(WORK .. "exchange.ics", EXCHANGE))},
		["REPORT " .. SHARED] = {207, multistatus(response("/dav/calendars/alice/shared/dentist.ics", DENTIST), response("/dav/calendars/alice/shared/declined.ics", DECLINED))},
		["GET " .. WORK .. "standup.ics"] = {200, string.match(STANDUP, "CDATA%[(.*)%]%]>"), {etag = {"\"e7\""}}},
	}
	return ROUTES, STANDUP
end


return {
	scenario = {publisher = {}, config = {server = "DAV.example.com"}, auth_method = "password",
		auth_config = {username = "alice@example.com", password = "fixture-app-password"}},
	configure = function()
		requests = {}
		routes, STANDUP = build()
		http = {request = function(req)
			table.insert(requests, req)
			local key = req.method .. " " .. req.url
			local route = routes[key]
			if type(route) == "function" then route = route(req) end
			assert(route, "unexpected request " .. key)
			return fixture.operation({statusCode = route[1], headers = route[3] or {}, body = fixture.reader(route[2])})
		end}
	end,
	run = function(c)
		local function sorted(namespace): string
			local names = {}
			for name, value in namespace do if type(value) == "function" and name ~= "help" then table.insert(names, name) end end
			table.sort(names)
			return table.concat(names, ",")
		end
		assert(sorted(c.calendars) == "freeBusy,list" and sorted(c.events) == "changes,get,list", "read surface: " .. sorted(c.calendars) .. " " .. sorted(c.events))
		assert(#requests == 0, "initialization reached the server")

		-- Invalid input never reaches the network.
		for _, call in {
			function() c.events.list({start = "tomorrow", ["end"] = "2026-12-12T00:00:00Z"}) end,
			function() c.events.list({start = "2026-12-12T00:00:00Z", ["end"] = "2026-12-07T00:00:00Z"}) end,
			function() c.events.list({start = "2026-12-07T00:00:00Z", ["end"] = "2026-12-12T00:00:00Z", timeZone = "Romance Standard Time"}) end,
			function() c.events.list({start = "2026-12-07T00:00:00Z", ["end"] = "2026-12-12T00:00:00Z", maxResults = 5}) end,
			function() c.events.changes({calendar = WORK}) end,
		} do
			assert(not pcall(call), "invalid input was accepted")
		end
		assert(#requests == 0, "invalid input reached the server")

		local list = c.calendars.list()
		assert(requests[1].method == "PROPFIND" and requests[1].url == BASE .. "/.well-known/caldav" and requests[1].headers.Depth[1] == "0")
		assert(requests[1].headers["Content-Type"][1] == "application/xml; charset=utf-8" and string.find(requests[1].body, "current-user-principal", 1, true))
		for _, req in requests do assert(req.headers.Authorization == nil, "connector set credentials") end
		assert(requests[4].url == BASE .. "/dav/calendars/alice/" and requests[4].headers.Depth[1] == "1")
		assert(list["calendar-home-set"] == BASE .. "/dav/calendars/alice/", list["calendar-home-set"])
		assert(json.encode(list["calendar-user-address-set"]) == '["mailto:alice@example.com"]', json.encode(list["calendar-user-address-set"]))
		assert(#list.calendars == 2, "kept task lists, the inbox or subscriptions")
		local work, shared = list.calendars[1], list.calendars[2]
		assert(work.href == WORK and work.displayname == "Work & more" and work["calendar-color"] == "#FF0000FF" and work.getctag == "c1" and work["sync-token"] == "token-1")
		assert(work["calendar-timezone-id"] == "Europe/Paris" and work["calendar-description"] == nil)
		assert(json.encode(work["current-user-privilege-set"]) == '["read","write"]' and json.encode(work["supported-calendar-component-set"]) == '["VEVENT"]')
		assert(shared.href == SHARED and json.encode(shared.resourcetype) == '["collection","calendar","shared"]' and json.encode(shared["current-user-privilege-set"]) == '["read"]')

		requests = {}
		local items = c.events.list({start = "2026-12-07T00:00:00", ["end"] = "2026-12-12T00:00:00", timeZone = "Europe/Paris"})
		local reports = {}
		for _, req in requests do if req.method == "REPORT" then table.insert(reports, req) end end
		assert(#reports == 2 and reports[1].headers.Depth[1] == "1", "expected one REPORT per calendar")
		assert(string.find(reports[1].body, '<C:comp-filter name="VEVENT"><C:time-range start="20261205T230000Z" end="20261212T230000Z"/>', 1, true), reports[1].body)
		local order = {}
		for _, item in items do table.insert(order, item.summary .. "@" .. (if type(item.dtstart) == "table" then item.dtstart.value else item.dtstart)) end
		assert(table.concat(order, " ") == "Standup@2026-12-07T09:00:00 Offsite@2026-12-08 Standup@2026-12-08T09:00:00 Exchange meeting@2026-12-09T14:00:00 "
			.. "Standup (moved)@2026-12-10T10:00:00 Dentist@2026-12-11T08:00:00Z Standup@2026-12-11T09:00:00 Declined@2026-12-11T12:00:00Z", table.concat(order, " "))
		local first, moved = items[1], items[5]
		assert(first.href == WORK .. "standup.ics" and first.etag == "\"e1\"" and first.calendar == WORK and first.uid == "standup")
		assert(first.dtstart.tzid == "Europe/Paris" and first.dtend.value == "2026-12-07T09:15:00" and first.dtend.tzid == "Europe/Paris")
		assert(first["recurrence-id"].value == "2026-12-07T09:00:00" and first.partstat == "ACCEPTED" and first.rrule == "FREQ=DAILY;COUNT=5")
		assert(first.organizer.value == "mailto:bob@example.com" and first.organizer.cn == "Bob" and first.description == nil and first.attendee == nil)
		assert(moved["recurrence-id"].value == "2026-12-10T09:00:00" and moved.dtend.value == "2026-12-10T10:15:00")
		assert(items[2].href == WORK .. "offsite.ics" and items[2].dtend == "2026-12-10" and items[2].transp == "TRANSPARENT" and items[2]["recurrence-id"] == nil)
		assert(items[4].dtstart.tzid == "Romance Standard Time" and items[4].partstat == "TENTATIVE")
		assert(items[6].calendar == SHARED and items[6].partstat == nil and items[8].partstat == "DECLINED")

		local stored = c.events.list({start = "2026-12-07T00:00:00Z", ["end"] = "2026-12-12T00:00:00Z", calendar = WORK, expand = false})
		assert(#stored == 3 and stored[1].summary == "Standup" and stored[1]["recurrence-id"] == nil and stored[1].dtstart.value == "2026-12-07T09:00:00", "expand=false")
		local sharedReport = routes["REPORT " .. SHARED]
		routes["REPORT " .. SHARED] = {207, multistatus()}
		local empty = {start = "2030-01-01T00:00:00Z", ["end"] = "2030-01-02T00:00:00Z", calendar = BASE .. "/dav/calendars/alice/shared"}
		assert(json.encode(c.events.list(empty)) == "[]", "an empty range or a calendar named without its slash")
		assert(json.encode(c.calendars.freeBusy({start = empty.start, ["end"] = empty["end"], calendars = {SHARED, SHARED}}).freebusy) == "[]")
		routes["REPORT " .. SHARED] = sharedReport
		-- Only discovery runs before an href outside the account's calendars is refused.
		local function outside(call: () -> (), what: string)
			requests = {}
			local ok, err = pcall(call)
			assert(not ok and string.find(tostring(err), "use ", 1, true), what .. ": " .. tostring(err))
			for _, req in requests do assert(req.method == "PROPFIND", what .. " sent " .. req.method .. " " .. req.url) end
		end
		outside(function() c.events.list({start = "2026-12-07T00:00:00Z", ["end"] = "2026-12-12T00:00:00Z", calendar = BASE .. "/dav/files/alice/"}) end, "listed a path outside the calendars")

		local busy = c.calendars.freeBusy({start = "2026-12-07T00:00:00Z", ["end"] = "2026-12-12T00:00:00Z"})
		local periods = {}
		for _, period in busy.freebusy do table.insert(periods, period.start .. "/" .. period["end"] .. "/" .. period.fbtype) end
		assert(table.concat(periods, " ") == "2026-12-07T08:00:00Z/2026-12-07T08:15:00Z/BUSY 2026-12-08T08:00:00Z/2026-12-08T08:15:00Z/BUSY "
			.. "2026-12-09T13:00:00Z/2026-12-09T14:00:00Z/BUSY-TENTATIVE 2026-12-10T09:00:00Z/2026-12-10T09:15:00Z/BUSY "
			.. "2026-12-11T08:00:00Z/2026-12-11T09:00:00Z/BUSY", table.concat(periods, " "))

		local event = c.events.get({href = WORK .. "standup.ics"})
		assert(requests[#requests].method == "GET" and requests[#requests].url == WORK .. "standup.ics")
		assert(event.href == WORK .. "standup.ics" and event.etag == "\"e7\"" and event.calendar == WORK and event.summary == "Standup")
		assert(event.description == "Agenda:\n- blockers, then plans" and json.encode(event.categories) == '["Work","Daily, short"]', json.encode(event.categories))
		assert(event.rrule == "FREQ=DAILY;COUNT=5" and event.exdate[1].value == "2026-12-09T09:00:00" and event.exdate[1].tzid == "Europe/Paris")
		assert(#event.attendee == 2 and event.attendee[1].value == "MAILTO:Alice@Example.com" and event.attendee[1].partstat == "ACCEPTED" and event.attendee[1].cn == "Alice")
		assert(event["x-fixture-note"] == "kept" and event.valarm[1].trigger == "-PT10M" and event.valarm[1].action == "DISPLAY")
		assert(#event.overrides == 1 and event.overrides[1]["recurrence-id"].value == "2026-12-10T09:00:00" and event.overrides[1].summary == "Standup (moved)")
		outside(function() c.events.get({href = BASE .. "/dav/files/alice/notes.ics"}) end, "read outside the calendars")
		outside(function() c.events.get({href = WORK .. "nested/standup.ics"}) end, "read below a calendar's events")
		outside(function() c.events.get({href = WORK .. ".."}) end, "read a dot segment")
		outside(function() c.events.get({href = WORK .. "%2e%2e"}) end, "read an escaped dot segment")
		outside(function() c.events.get({href = WORK .. "a%2Fb.ics"}) end, "read an escaped slash")
		-- Other escapes name ordinary events, such as those Google names after an address.
		routes["GET " .. WORK .. "abc%40google.com.ics"] = routes["GET " .. WORK .. "standup.ics"]
		assert(c.events.get({href = WORK .. "abc%40google.com.ics"}).uid == "standup")
		requests = {}
		assert(not pcall(c.events.get, {href = "https://evil.example.com/dav/calendars/alice/work/standup.ics"}), "read another host")
		for _, req in requests do assert(req.method == "PROPFIND", "read another host") end

		local syncs = {}
		routes["REPORT " .. WORK] = function(req)
			table.insert(syncs, req)
			if req.headers.Depth[1] == "0" then
				return {207, multistatus(response("/dav/calendars/alice/work/", "<d:getetag>&quot;c&quot;</d:getetag>"),
					response("/dav/calendars/alice/work/standup.ics", "<d:getetag>&quot;e2&quot;</d:getetag>"),
					"<d:response><d:href>/dav/calendars/alice/work/old.ics</d:href><d:status>HTTP/1.1 404 Not Found</d:status></d:response>",
					"<d:sync-token>token-2</d:sync-token>")}
			end
			return {207, multistatus(response("/dav/calendars/alice/work/standup.ics", STANDUP))}
		end
		local changes = c.events.changes({calendar = WORK, ["sync-token"] = "token-1&<"})
		assert(string.find(syncs[1].body, "<D:sync-token>token-1&amp;&lt;</D:sync-token>", 1, true) and string.find(syncs[1].body, "<D:sync-level>1</D:sync-level>", 1, true))
		assert(string.find(syncs[2].body, "calendar-multiget", 1, true) and string.find(syncs[2].body, "<D:href>/dav/calendars/alice/work/standup.ics</D:href>", 1, true))
		assert(changes["sync-token"] == "token-2" and #changes.changed == 1 and changes.changed[1].summary == "Standup" and changes.changed[1].etag == "\"e1\"")
		assert(json.encode(changes.removed) == '["' .. WORK .. 'old.ics"]', json.encode(changes.removed))

		routes["REPORT " .. WORK] = {207, multistatus("<d:sync-token>token-3</d:sync-token>")}
		local quiet = c.events.changes({calendar = WORK, ["sync-token"] = "token-2"})
		assert(json.encode(quiet.changed) == "[]" and json.encode(quiet.removed) == "[]" and quiet["sync-token"] == "token-3")
		routes["REPORT " .. WORK] = {403, [[<d:error xmlns:d="DAV:"><d:valid-sync-token/></d:error>]]}
		local ok, err = pcall(c.events.changes, {calendar = WORK, ["sync-token"] = "token-0"})
		assert(not ok and string.find(tostring(err), "no longer knows that sync-token", 1, true), tostring(err))
		routes["REPORT " .. WORK] = {403, [[<d:error xmlns:d="DAV:"><d:need-privileges/></d:error>]]}
		ok, err = pcall(c.events.changes, {calendar = WORK, ["sync-token"] = "token-0"})
		assert(not ok and string.find(tostring(err), "HTTP 403 (need-privileges)", 1, true), tostring(err))

		-- A 507 entry means more changes follow from the new token; a changed event the multiget no
		-- longer returns was deleted in between.
		syncs = {}
		routes["REPORT " .. WORK] = function(req)
			table.insert(syncs, req)
			if req.headers.Depth[1] == "1" then return {207, multistatus()} end
			if #syncs == 1 then
				return {207, multistatus(response("/dav/calendars/alice/work/a.ics", "<d:getetag>&quot;a&quot;</d:getetag>"),
					"<d:response><d:href>/dav/calendars/alice/work/</d:href><d:status>HTTP/1.1 507 Insufficient Storage</d:status></d:response>",
					"<d:sync-token>token-5</d:sync-token>")}
			end
			assert(string.find(req.body, "token-5", 1, true), "did not continue from the returned token")
			return {207, multistatus(response("/dav/calendars/alice/work/b.ics", "<d:getetag>&quot;b&quot;</d:getetag>"), "<d:sync-token>token-6</d:sync-token>")}
		end
		local resumed = c.events.changes({calendar = WORK, ["sync-token"] = "token-4"})
		assert(resumed["sync-token"] == "token-6" and json.encode(resumed.changed) == "[]", json.encode(resumed))
		assert(json.encode(resumed.removed) == '["' .. WORK .. 'a.ics","' .. WORK .. 'b.ics"]', json.encode(resumed.removed))
	end,
}
