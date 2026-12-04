-- Writes against a mock CalDAV server: the exact iCalendar sent, scheduling flags, ETag conditions,
-- occurrence edits, invitation replies, and calendar creation and deletion.
local BASE = "https://dav.example.com"
local HOME = BASE .. "/dav/calendars/alice/"
local WORK = HOME .. "work/"
local SHARED = HOME .. "shared/"
local DATE = "Fri, 04 Dec 2026 10:00:00 GMT"
local NOW = "20261204T100000Z"

local function response(href: string, props: string): string
	return "<d:response><d:href>" .. href .. "</d:href><d:propstat><d:prop>" .. props .. "</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>"
end

local function multistatus(...: string): string
	return [[<d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">]] .. table.concat({...}) .. "</d:multistatus>"
end

local function ics(lines: {string}): string
	return table.concat(lines, "\r\n") .. "\r\n"
end

-- Built when the fixture runs: the metadata pass has no table library.
local function build()
	local series = ics({"BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Other//EN",
		"BEGIN:VEVENT", "UID:standup", "DTSTAMP:20261101T000000Z", "SEQUENCE:2", "SUMMARY:Standup",
		"DTSTART;TZID=Europe/Paris:20261207T090000", "DTEND;TZID=Europe/Paris:20261207T091500",
		"RRULE:FREQ=DAILY;COUNT=5", "EXDATE;TZID=Europe/Paris:20261209T090000",
		"ORGANIZER;CN=Alice:mailto:alice@example.com",
		"ATTENDEE;SCHEDULE-AGENT=CLIENT;PARTSTAT=ACCEPTED:mailto:bob@example.com",
		"X-OTHER-CLIENT;X-PARAM=\"a,b\":kept as written",
		"BEGIN:VALARM", "ACTION:DISPLAY", "TRIGGER:-PT10M", "END:VALARM", "END:VEVENT",
		"BEGIN:VEVENT", "UID:standup", "DTSTAMP:20261101T000000Z", "SUMMARY:Standup (moved)",
		"RECURRENCE-ID;TZID=Europe/Paris:20261210T090000", "DTSTART;TZID=Europe/Paris:20261210T100000",
		"DTEND;TZID=Europe/Paris:20261210T101500", "ORGANIZER:mailto:alice@example.com", "END:VEVENT",
		"END:VCALENDAR"})
	local invitation = ics({"BEGIN:VCALENDAR", "VERSION:2.0",
		"BEGIN:VEVENT", "UID:review", "DTSTAMP:20261101T000000Z", "SUMMARY:Review",
		"DTSTART:20261208T130000Z", "DTEND:20261208T140000Z", "RRULE:FREQ=WEEKLY;COUNT=3",
		"ORGANIZER;CN=Carol:mailto:carol@example.com",
		"ATTENDEE;MEMBER=\"mailto:g1@example.com\",\"mailto:g2@example.com\";PARTSTAT=NEEDS-ACTION;RSVP=TRUE;SCHEDULE-STATUS=1.2:MAILTO:Alice@Example.com",
		"ATTENDEE;PARTSTAT=ACCEPTED:mailto:carol@example.com", "END:VEVENT",
		"BEGIN:VEVENT", "UID:review", "DTSTAMP:20261101T000000Z", "SUMMARY:Review (longer)",
		"RECURRENCE-ID:20261215T130000Z", "DTSTART:20261215T130000Z", "DTEND:20261215T150000Z",
		"ORGANIZER:mailto:carol@example.com", "ATTENDEE;PARTSTAT=NEEDS-ACTION:mailto:alice@example.com", "END:VEVENT",
		"END:VCALENDAR"})
	return {
		["PROPFIND " .. BASE .. "/.well-known/caldav"] = {207, multistatus(response("/.well-known/caldav", "<d:current-user-principal><d:href>/dav/principals/alice/</d:href></d:current-user-principal>"))},
		["PROPFIND " .. BASE .. "/dav/principals/alice/"] = {207, multistatus(response("/dav/principals/alice/",
			"<c:calendar-home-set><d:href>/dav/calendars/alice/</d:href></c:calendar-home-set><c:calendar-user-address-set><d:href>mailto:alice@example.com</d:href></c:calendar-user-address-set>"
			.. "<c:schedule-inbox-URL><d:href>/dav/calendars/alice/inbox/</d:href></c:schedule-inbox-URL>"))},
		["PROPFIND " .. HOME] = {207, multistatus(
			response("/dav/calendars/alice/work/", "<d:resourcetype><d:collection/><c:calendar/></d:resourcetype><d:displayname>Work</d:displayname>"),
			response("/dav/calendars/alice/shared/", "<d:resourcetype><d:collection/><c:calendar/></d:resourcetype><d:displayname>Team</d:displayname>"))},
		["PROPFIND " .. HOME .. "inbox/"] = {207, multistatus(response("/dav/calendars/alice/inbox/",
			"<c:schedule-default-calendar-URL><d:href>/dav/calendars/alice/work</d:href></c:schedule-default-calendar-URL>"))},
		["GET " .. WORK .. "standup.ics"] = {200, series, {etag = {"\"s1\""}}},
		["GET " .. WORK .. "review.ics"] = {200, invitation, {etag = {"\"r1\""}}},
		["GET " .. WORK .. "outlook.ics"] = {200, ics({"BEGIN:VCALENDAR", "VERSION:2.0", "BEGIN:VTIMEZONE", "TZID:Romance Standard Time",
			"BEGIN:STANDARD", "DTSTART:16010101T030000", "TZOFFSETFROM:+0200", "TZOFFSETTO:+0100", "RRULE:FREQ=YEARLY;BYDAY=-1SU;BYMONTH=10", "END:STANDARD",
			"BEGIN:DAYLIGHT", "DTSTART:16010101T020000", "TZOFFSETFROM:+0100", "TZOFFSETTO:+0200", "RRULE:FREQ=YEARLY;BYDAY=-1SU;BYMONTH=3", "END:DAYLIGHT", "END:VTIMEZONE",
			"BEGIN:VEVENT", "UID:outlook", "DTSTAMP:20261101T000000Z", "SUMMARY:Weekly", "DTSTART;TZID=Romance Standard Time:20261208T140000", "DURATION:PT1H",
			"RRULE:FREQ=WEEKLY", "ORGANIZER:mailto:carol@example.com", "ATTENDEE;PARTSTAT=NEEDS-ACTION:mailto:alice@example.com", "END:VEVENT", "END:VCALENDAR"}), {etag = {"W/\"w1\""}}},
		["GET " .. WORK .. "planning.ics"] = {200, ics({"BEGIN:VCALENDAR", "VERSION:2.0", "BEGIN:VEVENT", "UID:planning", "DTSTAMP:20261101T000000Z", "SUMMARY:Planning",
			"DTSTART:20261209T090000Z", "DURATION:PT1H", "ORGANIZER:mailto:alice@example.com", "ATTENDEE;PARTSTAT=ACCEPTED:mailto:dave@example.com", "END:VEVENT", "END:VCALENDAR"})},
	}
end

return {
	scenario = {publisher = {}, config = {server = "dav.example.com"}, auth_method = "password",
		auth_config = {username = "alice@example.com", password = "fixture-app-password"}},
	access = {events = "write", calendars = "write"},
	configure = function()
		requests = {}
		writes = {}
		routes = build()
		writeStatus = 201
		writeHeaders = {etag = {"\"new1\""}}
		http = {request = function(req)
			table.insert(requests, req)
			local key = req.method .. " " .. req.url
			if req.method == "PUT" or req.method == "DELETE" or req.method == "MKCALENDAR" then
				table.insert(writes, req)
				return fixture.operation({statusCode = writeStatus, headers = writeHeaders, body = fixture.reader(writeBody or "")})
			end
			local route = routes[key]
			assert(route, "unexpected request " .. key)
			local headers = table.clone(route[3] or {})
			headers.date = {DATE}
			return fixture.operation({statusCode = route[1], headers = headers, body = fixture.reader(route[2])})
		end}
	end,
	run = function(c)
		local function sorted(namespace): string
			local names = {}
			for name, value in namespace do if type(value) == "function" and name ~= "help" then table.insert(names, name) end end
			table.sort(names)
			return table.concat(names, ",")
		end
		assert(sorted(c.calendars) == "create,delete,freeBusy,list" and sorted(c.events) == "changes,create,delete,get,list,respond,update",
			"write surface: " .. sorted(c.calendars) .. " " .. sorted(c.events))
		local function lines(body: string): {string}
			local found = {}
			for line in string.gmatch(string.gsub(body, "\r\n ", ""), "([^\r\n]+)") do table.insert(found, line) end
			return found
		end
		local function has(body: string, expected: string)
			assert(table.find(lines(body), expected), "missing line " .. expected .. " in\n" .. body)
		end
		local function lacks(body: string, unexpected: string)
			assert(not string.find(body, unexpected, 1, true), "unexpected " .. unexpected .. " in\n" .. body)
		end
		local function refused(call: () -> (), text: string)
			local before = #writes
			local ok, err = pcall(call)
			assert(not ok and string.find(tostring(err), text, 1, true), "expected refusal '" .. text .. "', got " .. tostring(err))
			assert(#writes == before, "a refused call wrote")
		end

		-- Create, with a VTIMEZONE, the account as organizer and no invitations.
		local event = {summary = "Dentist, then lunch", description = "Bring:\n- card", location = "12 rue X",
			dtstart = {value = "2026-12-07T09:00:00", tzid = "Europe/Paris"}, dtend = {value = "2026-12-07T10:00:00", tzid = "Europe/Paris"},
			attendee = {{value = "mailto:bob@example.com", cn = "Bob"}}, categories = {"Health", "a,b"},
			valarm = {{action = "DISPLAY", trigger = "-PT30M", description = "Go"}}}
		local created = c.events.create({calendar = WORK, event = event, sendInvitations = false})
		local put = writes[#writes]
		local uid = created.uid
		assert(created.etag == "\"new1\"" and string.sub(created.href, 1, #WORK) == WORK)
		assert(put.method == "PUT" and put.url == created.href and put.headers["If-None-Match"][1] == "*" and put.headers["Content-Type"][1] == "text/calendar; charset=utf-8")
		assert(put.headers.Authorization == nil, "connector set credentials")
		has(put.body, "BEGIN:VCALENDAR")
		has(put.body, "TZID:Europe/Paris")
		has(put.body, "UID:" .. uid)
		has(put.body, "DTSTAMP:" .. NOW)
		has(put.body, "DTSTART;TZID=Europe/Paris:20261207T090000")
		has(put.body, "SUMMARY:Dentist\\, then lunch")
		has(put.body, "DESCRIPTION:Bring:\\n- card")
		has(put.body, "CATEGORIES:Health")
		has(put.body, "CATEGORIES:a\\,b")
		has(put.body, "ATTENDEE;CN=Bob;SCHEDULE-AGENT=CLIENT:mailto:bob@example.com")
		has(put.body, "ORGANIZER:mailto:alice@example.com")
		has(put.body, "TRIGGER:-PT30M")
		assert(string.find(put.body, "BEGIN:VTIMEZONE", 1, true) < string.find(put.body, "BEGIN:VEVENT", 1, true), "VTIMEZONE after VEVENT")
		assert(c.events.create({calendar = WORK, event = event, sendInvitations = false}).href == created.href, "a repeated create chose another resource")
		writeHeaders = {etag = {"W/\"weak\""}}
		local allDay = c.events.create({calendar = WORK, event = {summary = "Offsite", dtstart = "2026-12-14", dtend = "2026-12-16", uid = "offsite-1"}})
		assert(allDay.etag == nil and allDay.uid == "offsite-1")
		has(writes[#writes].body, "DTSTART;VALUE=DATE:20261214")
		lacks(writes[#writes].body, "VTIMEZONE")
		local utc = c.events.create({calendar = WORK, event = {summary = "Call", dtstart = "2026-12-07T09:00:00+01:00", duration = "PT30M"}})
		has(writes[#writes].body, "DTSTART:20261207T080000Z")
		assert(utc.href ~= created.href)
		writeHeaders = {etag = {"\"new2\""}}

		-- Invalid or hostile input never writes.
		local before = #requests
		refused(function() c.events.create({calendar = WORK, event = {summary = "No end", dtstart = "2026-12-07"}}) end, "dtend or duration")
		assert(#requests == before, "invalid input reached the server")
		refused(function() c.events.create({calendar = WORK, event = {summary = "x\r\nATTENDEE:mailto:eve@example.com", dtstart = "2026-12-07", duration = "P1D"}}) end, "control characters")
		refused(function() c.events.create({calendar = WORK, event = {summary = "x", dtstart = "2026-12-07", duration = "P1D", ["x-a\nb"] = "1"}}) end, "property names")
		refused(function() c.events.create({calendar = WORK, event = {summary = "x", dtstart = "2026-12-07", duration = "P1D", attendee = {{value = "mailto:eve@example.com", cn = "Eve\";ROLE=CHAIR"}}}}) end, "quotes or control")
		refused(function() c.events.create({calendar = WORK, event = {dtstart = {value = "2026-12-07T09:00:00", tzid = "Romance Standard Time"}, duration = "PT1H"}}) end, "IANA")
		before = #requests
		refused(function() c.events.create({calendar = WORK, event = {summary = "x", dtstart = "2026-12-07", duration = "P1D", begin = "VALARM", ["end"] = "VALARM"}}) end, "not an iCalendar property")
		refused(function() c.events.create({calendar = WORK, event = {summary = "x", dtstart = "2026-12-07", duration = "P1D", ["recurrence-id"] = "2026-12-07"}}) end, "no recurrence-id")
		assert(#requests == before, "invalid properties reached the server")

		-- Zone names are written canonically, and an absolute alarm says it is a date-time.
		c.events.create({calendar = WORK, event = {summary = "Call", dtstart = {value = "2026-12-07T09:00:00", tzid = "europe/paris"}, duration = "PT1H",
			valarm = {{action = "DISPLAY", trigger = "2026-12-07T07:00:00Z", description = "Call"}}}})
		has(writes[#writes].body, "DTSTART;TZID=Europe/Paris:20261207T090000")
		has(writes[#writes].body, "TZID:Europe/Paris")
		has(writes[#writes].body, "TRIGGER;VALUE=DATE-TIME:20261207T070000Z")
		refused(function() c.events.create({calendar = BASE .. "/dav/files/alice/", event = {dtstart = "2026-12-07", duration = "P1D"}}) end, "not one of the account's event calendars")

		-- Update the whole series: moving dtstart moves the exceptions, raises SEQUENCE and clears CLIENT.
		local updated = c.events.update({href = WORK .. "standup.ics", set = {dtstart = {value = "2026-12-07T10:00:00", tzid = "Europe/Paris"},
			dtend = {value = "2026-12-07T10:15:00", tzid = "Europe/Paris"}}, remove = {"x-missing"}})
		put = writes[#writes]
		assert(put.headers["If-Match"][1] == "\"s1\"" and updated.etag == "\"new2\"" and updated.href == WORK .. "standup.ics")
		has(put.body, "DTSTART;TZID=Europe/Paris:20261207T100000")
		has(put.body, "EXDATE;TZID=Europe/Paris:20261209T100000")
		has(put.body, "RECURRENCE-ID;TZID=Europe/Paris:20261210T100000")
		has(put.body, "SEQUENCE:3")
		has(put.body, "DTSTAMP:" .. NOW)
		has(put.body, "LAST-MODIFIED:" .. NOW)
		-- Writes never change an attendee's scheduling: switching it would itself email them.
		has(put.body, "ATTENDEE;SCHEDULE-AGENT=CLIENT;PARTSTAT=ACCEPTED:mailto:bob@example.com")
		has(put.body, "X-OTHER-CLIENT;X-PARAM=\"a,b\":kept as written")
		has(put.body, "TRIGGER:-PT10M")
		has(put.body, "PRODID:-//Other//EN")
		refused(function() c.events.update({href = WORK .. "standup.ics", etag = "\"old\"", set = {summary = "x"}}) end, "changed since")
		refused(function() c.events.update({href = WORK .. "standup.ics", set = {uid = "other"}}) end, "uid cannot change")

		-- One occurrence becomes an override with the series' length.
		c.events.update({href = WORK .. "standup.ics", ["recurrence-id"] = {value = "2026-12-08T09:00:00", tzid = "Europe/Paris"}, set = {location = "Room 2"}})
		put = writes[#writes]
		has(put.body, "RECURRENCE-ID;TZID=Europe/Paris:20261208T090000")
		has(put.body, "LOCATION:Room 2")
		has(put.body, "DURATION:PT900S")
		has(put.body, "ATTENDEE;SCHEDULE-AGENT=CLIENT;PARTSTAT=ACCEPTED:mailto:bob@example.com")
		local _, count = string.gsub(put.body, "BEGIN:VEVENT", "")
		assert(count == 3, "expected the master, the existing and the new override")
		refused(function() c.events.update({href = WORK .. "standup.ics", ["recurrence-id"] = {value = "2026-12-08T09:30:00", tzid = "Europe/Paris"}, set = {location = "x"}}) end, "no occurrence")

		-- Delete one occurrence, the whole event, and the whole event silently.
		c.events.delete({href = WORK .. "standup.ics", ["recurrence-id"] = {value = "2026-12-10T09:00:00", tzid = "Europe/Paris"}})
		put = writes[#writes]
		assert(put.method == "PUT" and put.headers["If-Match"][1] == "\"s1\"")
		has(put.body, "EXDATE;TZID=Europe/Paris:20261210T090000")
		lacks(put.body, "Standup (moved)")
		c.events.delete({href = WORK .. "standup.ics"})
		assert(writes[#writes].method == "DELETE" and writes[#writes].headers["If-Match"][1] == "\"s1\"" and writes[#writes].headers["Schedule-Reply"] == nil)
		-- Bob is not scheduled by the server, so the organizer may delete silently; Dave is, so that is refused.
		local count0 = #writes
		c.events.delete({href = WORK .. "standup.ics", sendInvitations = false})
		assert(#writes == count0 + 1 and writes[#writes].method == "DELETE" and writes[#writes].headers["If-Match"][1] == "\"s1\"")
		refused(function() c.events.delete({href = WORK .. "planning.ics", sendInvitations = false}) end, "no way to delete it silently")
		c.events.update({href = WORK .. "planning.ics", set = {duration = "PT2H"}})
		has(writes[#writes].body, "ATTENDEE;PARTSTAT=ACCEPTED:mailto:dave@example.com")
		has(writes[#writes].body, "DURATION:PT2H")
		c.events.update({href = WORK .. "planning.ics", set = {dtend = "2026-12-09T10:30:00Z"}})
		has(writes[#writes].body, "DTEND:20261209T103000Z")
		lacks(writes[#writes].body, "DURATION")

		-- Answer an invitation for the series and its override; other parameters, including the
		-- multi-valued MEMBER, stay as they were.
		local answered = c.events.respond({href = WORK .. "review.ics", partstat = "ACCEPTED"})
		put = writes[#writes]
		assert(answered.href == WORK .. "review.ics" and put.headers["If-Match"][1] == "\"r1\"")
		has(put.body, "ATTENDEE;MEMBER=\"mailto:g1@example.com\",\"mailto:g2@example.com\";PARTSTAT=ACCEPTED;RSVP=TRUE;SCHEDULE-STATUS=1.2:MAILTO:Alice@Example.com")
		has(put.body, "ATTENDEE;PARTSTAT=ACCEPTED:mailto:alice@example.com")
		has(put.body, "ORGANIZER;CN=Carol:mailto:carol@example.com")
		has(put.body, "ATTENDEE;PARTSTAT=ACCEPTED:mailto:carol@example.com")
		c.events.respond({href = WORK .. "review.ics", partstat = "DECLINED", ["recurrence-id"] = "2026-12-22T13:00:00Z"})
		put = writes[#writes]
		has(put.body, "RECURRENCE-ID:20261222T130000Z")
		local declined = 0
		for _, line in lines(put.body) do if string.find(line, "PARTSTAT=DECLINED", 1, true) then declined += 1 end end
		assert(declined == 1, "declined more than the occurrence")
		refused(function() c.events.respond({href = WORK .. "standup.ics", partstat = "ACCEPTED"}) end, "organizes")
		refused(function() c.events.update({href = WORK .. "review.ics", set = {summary = "Mine"}}) end, "only the organizer")
		c.events.update({href = WORK .. "review.ics", set = {transp = "TRANSPARENT"}})
		has(writes[#writes].body, "TRANSP:TRANSPARENT")
		-- Deleting an invitation can leave its organizer uninformed (RFC 6638 Schedule-Reply).
		c.events.delete({href = WORK .. "review.ics", sendInvitations = false})
		assert(writes[#writes].method == "DELETE" and writes[#writes].headers["Schedule-Reply"][1] == "F")
		refused(function() c.events.delete({href = WORK .. "review.ics", ["recurrence-id"] = "2026-12-22T13:00:00Z", sendInvitations = false}) end, "without telling its organizer")

		-- An Outlook occurrence is named with its own zone, as events.list returns it; a proxy-weakened
		-- ETag goes back strong.
		c.events.respond({href = WORK .. "outlook.ics", partstat = "DECLINED", ["recurrence-id"] = {value = "2026-12-15T14:00:00", tzid = "Romance Standard Time"}})
		has(writes[#writes].body, "RECURRENCE-ID;TZID=Romance Standard Time:20261215T140000")
		assert(writes[#writes].headers["If-Match"][1] == "\"w1\"", writes[#writes].headers["If-Match"][1])

		-- New attendees of an event created without invitations stay without them.
		c.events.update({href = WORK .. "standup.ics", set = {attendee = {{value = "mailto:bob@example.com"}, {value = "mailto:carol@example.com"}}}})
		has(writes[#writes].body, "ATTENDEE;SCHEDULE-AGENT=CLIENT:mailto:bob@example.com")
		has(writes[#writes].body, "ATTENDEE;SCHEDULE-AGENT=CLIENT:mailto:carol@example.com")

		-- Calendars.
		writeStatus = 201
		local trips = c.calendars.create({displayname = "Trips & Travel", ["calendar-color"] = "#2e7d32"})
		local mk = writes[#writes]
		assert(mk.method == "MKCALENDAR" and trips.href == HOME .. "trips-travel-" .. string.sub(sha.sha256("Trips & Travel"), 1, 8) .. "/" and mk.url == trips.href)
		assert(string.find(mk.body, "<D:displayname>Trips &amp; Travel</D:displayname>", 1, true) and string.find(mk.body, "<A:calendar-color>#2E7D32FF</A:calendar-color>", 1, true))
		assert(string.find(mk.body, '<C:comp name="VEVENT"/>', 1, true))
		writeStatus = 405
		local exists, existsErr = pcall(c.calendars.create, {displayname = "Trips & Travel"})
		assert(not exists and string.find(tostring(existsErr), "already exists", 1, true), tostring(existsErr))
		writeStatus = 204
		refused(function() c.calendars.delete({href = WORK}) end, "default calendar")
		assert(c.calendars.delete({href = SHARED}).success and writes[#writes].method == "DELETE" and writes[#writes].url == SHARED)
		-- An inbox that will not name the default calendar keeps every calendar.
		local inbox = routes["PROPFIND " .. HOME .. "inbox/"]
		routes["PROPFIND " .. HOME .. "inbox/"] = {404, ""}
		refused(function() c.calendars.delete({href = SHARED}) end, "would not say which calendar is the default")
		routes["PROPFIND " .. HOME .. "inbox/"] = inbox
		refused(function() c.calendars.delete({href = HOME}) end, "not one of the account's event calendars")

		-- A refused write reports why and is not retryable.
		writeStatus = 403
		writeBody = [[<d:error xmlns:d="DAV:"><d:need-privileges/></d:error>]]
		local ok, err = pcall(c.events.update, {href = WORK .. "review.ics", set = {transp = "OPAQUE"}})
		assert(not ok and string.find(tostring(err), "need-privileges", 1, true) and string.find(tostring(err), '"retryable":false', 1, true), tostring(err))
		writeStatus, writeBody = 503, ""
		ok, err = pcall(c.events.create, {calendar = WORK, event = {summary = "x", dtstart = "2026-12-07", duration = "P1D"}})
		assert(not ok and string.find(tostring(err), '"retryable":false', 1, true), tostring(err))
	end,
}
