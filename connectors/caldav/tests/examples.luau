-- Every documented example runs as a real call against a permissive mock server, with write access
-- to events and calendars so that every operation is documented.
local BASE = "https://dav.example.com"
local WORK = BASE .. "/dav/calendars/alice/work/"

local function multistatus(body: string): string
	return [[<d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">]] .. body .. "</d:multistatus>"
end

local function response(href: string, props: string): string
	return "<d:response><d:href>" .. href .. "</d:href><d:propstat><d:prop>" .. props .. "</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>"
end

local function event(organizer: string): string
	return table.concat({"BEGIN:VCALENDAR", "VERSION:2.0", "BEGIN:VEVENT", "UID:sync", "DTSTAMP:20261101T000000Z", "SUMMARY:Team sync",
		"DTSTART;TZID=America/New_York:20261208T100000", "DURATION:PT30M", "RRULE:FREQ=WEEKLY;BYDAY=TU",
		"ORGANIZER:mailto:" .. organizer, "ATTENDEE;PARTSTAT=NEEDS-ACTION:mailto:alice@example.com", "END:VEVENT", "END:VCALENDAR"}, "\r\n") .. "\r\n"
end

return {
	scenario = {publisher = {}, config = {server = "dav.example.com"}, auth_method = "password",
		auth_config = {username = "alice@example.com", password = "fixture-app-password"}},
	access = {events = "write", calendars = "write"},
	configure = function()
		calls = 0
		organizer = "alice@example.com"
		http = {request = function(req)
			calls += 1
			assert(string.sub(req.url, 1, #BASE + 1) == BASE .. "/", req.url)
			local status, body = 207, multistatus("")
			if req.method == "PROPFIND" and req.url == BASE .. "/.well-known/caldav" then
				body = multistatus(response("/", "<d:current-user-principal><d:href>/dav/principals/alice/</d:href></d:current-user-principal>"))
			elseif req.method == "PROPFIND" and req.url == BASE .. "/dav/principals/alice/" then
				body = multistatus(response("/dav/principals/alice/", "<c:calendar-home-set><d:href>/dav/calendars/alice/</d:href></c:calendar-home-set>"
					.. "<c:calendar-user-address-set><d:href>mailto:alice@example.com</d:href></c:calendar-user-address-set>"
					.. "<c:schedule-inbox-URL><d:href>/dav/calendars/alice/inbox/</d:href></c:schedule-inbox-URL>"))
			elseif req.method == "PROPFIND" and req.url == BASE .. "/dav/calendars/alice/" then
				body = multistatus(response("/dav/calendars/alice/work/", "<d:resourcetype><d:collection/><c:calendar/></d:resourcetype>"))
			elseif req.method == "GET" then
				status, body = 200, event(organizer)
			elseif req.method == "PUT" or req.method == "DELETE" then
				status, body = 204, ""
			elseif req.method == "MKCALENDAR" then
				status, body = 201, ""
			end
			return fixture.operation({statusCode = status, headers = {etag = {"\"e\""}}, body = fixture.reader(body)})
		end}
	end,
	run = function(c)
		local names = {}
		for _, namespace in {"calendars", "events"} do
			for name, value in c[namespace] do
				if type(value) == "function" and name ~= "help" then table.insert(names, namespace .. "." .. name) end
			end
		end
		table.sort(names)
		local function run(name: string, index: number?)
			organizer = if name == "events.respond" then "bob@example.com" else "alice@example.com"
			local before = calls
			fixture.example(name, index)
			assert(calls > before, name .. " example made no request")
		end
		for _, name in names do run(name) end
		for _, extra in {{"calendars.freeBusy", 2}, {"events.list", 2}, {"events.create", 2}, {"events.create", 3},
			{"events.update", 2}, {"events.delete", 2}, {"calendars.create", 2}, {"events.respond", 2}} do
			run(extra[1], extra[2])
		end
		assert(#names == 11, "documented " .. #names .. " operations")
	end,
}
