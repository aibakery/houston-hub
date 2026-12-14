-- iCloud discovery across hosts: the principal on caldav.icloud.com, the calendars on a partition
-- host, replies that name either host, and the lists iCloud keeps beside event calendars.
local ROOT = "https://caldav.icloud.com/"
local HOME = "https://p49-caldav.icloud.com/123456789/calendars/"

local function response(href: string, props: string): string
	return "<d:response><d:href>" .. href .. "</d:href><d:propstat><d:prop>" .. props .. "</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>"
end

local function multistatus(...: string): string
	return [[<multistatus xmlns="DAV:" xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav" xmlns:cs="http://calendarserver.org/ns/">]] .. table.concat({...}) .. "</multistatus>"
end

-- Built when the fixture runs: the metadata pass has no table library.
local function build()
	local event = table.concat({"BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Apple Inc.//iPhone OS 18.0//EN",
		"BEGIN:VTIMEZONE", "TZID:Europe/Paris", "BEGIN:STANDARD", "DTSTART:19701025T030000", "TZOFFSETFROM:+0200", "TZOFFSETTO:+0100",
		"RRULE:FREQ=YEARLY;BYMONTH=10;BYDAY=-1SU", "END:STANDARD", "BEGIN:DAYLIGHT", "DTSTART:19700329T020000", "TZOFFSETFROM:+0100",
		"TZOFFSETTO:+0200", "RRULE:FREQ=YEARLY;BYMONTH=3;BYDAY=-1SU", "END:DAYLIGHT", "END:VTIMEZONE",
		"BEGIN:VEVENT", "UID:7A1C", "DTSTAMP:20261201T000000Z", "SUMMARY:Dîner", "DTSTART;TZID=Europe/Paris:20261208T200000",
		"DTEND;TZID=Europe/Paris:20261208T220000", "END:VEVENT", "END:VCALENDAR"}, "\r\n") .. "\r\n"
	return {
		["PROPFIND " .. ROOT] = {207, multistatus(response("/", "<current-user-principal><href>/123456789/principal/</href></current-user-principal>"))},
		["PROPFIND " .. ROOT .. "123456789/principal/"] = {207, multistatus(response("/123456789/principal/",
			"<c:calendar-home-set><d:href>https://p49-caldav.icloud.com:443/123456789/calendars/</d:href></c:calendar-home-set>"
			.. "<c:calendar-user-address-set><d:href>mailto:alice@icloud.com</d:href><d:href>/123456789/principal/</d:href></c:calendar-user-address-set>"))},
		["PROPFIND " .. HOME] = {207, multistatus(
			response("/123456789/calendars/", "<d:resourcetype><d:collection/></d:resourcetype>"),
			-- iCloud may name the generic host here too.
			response("https://caldav.icloud.com/123456789/calendars/home/", "<d:resourcetype><d:collection/><c:calendar/></d:resourcetype><d:displayname>Home</d:displayname>"
				.. "<c:supported-calendar-component-set><c:comp name=\"VEVENT\"/></c:supported-calendar-component-set>"),
			response("/123456789/calendars/tasks/", "<d:resourcetype><d:collection/><c:calendar/></d:resourcetype><c:supported-calendar-component-set><c:comp name=\"VTODO\"/></c:supported-calendar-component-set>"),
			response("/123456789/calendars/inbox/", "<d:resourcetype><d:collection/><c:schedule-inbox/></d:resourcetype>"),
			response("/123456789/calendars/notification/", "<d:resourcetype><d:collection/><cs:notification/></d:resourcetype>"),
			response("/123456789/calendars/holidays/", "<d:resourcetype><d:collection/><cs:subscribed/></d:resourcetype>"))},
		-- iCloud may name the generic host in a partition host's reply.
		["REPORT " .. HOME .. "home/"] = {207, multistatus(response("https://caldav.icloud.com/123456789/calendars/home/7A1C.ics",
			"<d:getetag>&quot;C=1@U=2&quot;</d:getetag><c:calendar-data>" .. event .. "</c:calendar-data>"))},
		["GET " .. HOME .. "home/7A1C.ics"] = {200, event, {etag = {"\"C=1@U=2\""}}},
	}
end

return {
	scenario = {publisher = {}, config = {}, auth_method = "app_password",
		auth_config = {username = "alice@icloud.com", password = "abcd-efgh-ijkl-mnop"}},
	access = {mail = "none"},
	configure = function()
		requests = {}
		routes = build()
		http = {request = function(req)
			table.insert(requests, req)
			local route = routes[req.method .. " " .. req.url]
			assert(route, "unexpected request " .. req.method .. " " .. req.url)
			return fixture.operation({statusCode = route[1], headers = route[3] or {}, body = fixture.reader(route[2])})
		end}
	end,
	run = function(c)
		local list = c.calendars.list()
		assert(list["calendar-home-set"] == HOME and #list.calendars == 1 and list.calendars[1].href == HOME .. "home/", json.encode(list))
		assert(json.encode(list["calendar-user-address-set"]) == '["mailto:alice@icloud.com"]')
		for _, req in requests do assert(req.headers.Authorization == nil, "connector set credentials") end

		local items = c.events.list({start = "2026-12-07T00:00:00Z", ["end"] = "2026-12-14T00:00:00Z"})
		assert(#items == 1 and items[1].href == HOME .. "home/7A1C.ics" and items[1].summary == "Dîner" and items[1].dtstart.value == "2026-12-08T20:00:00", json.encode(items))
		assert(c.events.get({href = items[1].href}).etag == "\"C=1@U=2\"")
		-- The generic host names the same event.
		assert(c.events.get({href = "https://caldav.icloud.com/123456789/calendars/home/7A1C.ics"}).uid == "7A1C")
		requests = {}
		assert(not pcall(c.events.get, {href = "https://p49-contacts.icloud.com/123456789/carddavhome/card/a.vcf"}), "read a contacts host")
		for _, req in requests do assert(req.method == "PROPFIND", "sent " .. req.method .. " " .. req.url) end

		-- Discovery never follows a reply to a host other than caldav.icloud.com or a pNN-caldav host.
		for _, reply in {
			{"PROPFIND " .. ROOT .. "123456789/principal/", {207, multistatus(response("/123456789/principal/", "<c:calendar-home-set><d:href>https://p49-contacts.icloud.com/123456789/calendars/</d:href></c:calendar-home-set>"))}, "p49-contacts.icloud.com"},
			{"PROPFIND " .. ROOT .. "123456789/principal/", {207, multistatus(response("/123456789/principal/", "<c:calendar-home-set><d:href>https://p49-caldav.icloud.com.evil.test/123456789/calendars/</d:href></c:calendar-home-set>"))}, "p49-caldav.icloud.com.evil.test"},
			{"PROPFIND " .. ROOT, {301, "", {location = {"https://evil.test/caldav/"}}}, "evil.test"},
		} do
			routes = build()
			routes[reply[1]] = reply[2]
			requests = {}
			local ok, err = pcall(c.calendars.list)
			assert(not ok and string.find(tostring(err), "pointed to " .. reply[3], 1, true), tostring(err))
			for _, req in requests do assert(not string.find(req.url, reply[3], 1, true), "reached " .. req.url) end
		end
		routes = build()

		-- A wrong or revoked app-specific password: 401 first, 403 afterwards.
		for _, status in {401, 403} do
			routes["PROPFIND " .. ROOT] = {status, ""}
			local ok, err = pcall(c.calendars.list)
			assert(not ok and string.find(tostring(err), "iCloud HTTP " .. status, 1, true) and string.find(tostring(err), "new app-specific password", 1, true), tostring(err))
		end
	end,
}
