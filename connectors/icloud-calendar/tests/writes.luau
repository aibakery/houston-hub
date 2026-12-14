-- Writes go to the partition host that serves the calendars, with the write rules each access row
-- enables.
local ROOT = "https://caldav.icloud.com/"
local HOME = "https://p49-caldav.icloud.com/123456789/calendars/"

local function response(href: string, props: string): string
	return "<d:response><d:href>" .. href .. "</d:href><d:propstat><d:prop>" .. props .. "</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>"
end

local function multistatus(...: string): string
	return [[<d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">]] .. table.concat({...}) .. "</d:multistatus>"
end

local function build()
	return {
		["PROPFIND " .. ROOT] = {207, multistatus(response("/", "<d:current-user-principal><d:href>/123456789/principal/</d:href></d:current-user-principal>"))},
		["PROPFIND " .. ROOT .. "123456789/principal/"] = {207, multistatus(response("/123456789/principal/",
			"<c:calendar-home-set><d:href>" .. HOME .. "</d:href></c:calendar-home-set><c:calendar-user-address-set><d:href>mailto:alice@icloud.com</d:href></c:calendar-user-address-set>"
			.. "<c:schedule-inbox-URL><d:href>/123456789/calendars/inbox/</d:href></c:schedule-inbox-URL>"))},
		["PROPFIND " .. HOME] = {207, multistatus(
			response("/123456789/calendars/home/", "<d:resourcetype><d:collection/><c:calendar/></d:resourcetype>"),
			response("/123456789/calendars/trips/", "<d:resourcetype><d:collection/><c:calendar/></d:resourcetype>"))},
		["PROPFIND " .. ROOT .. "123456789/calendars/inbox/"] = {207, multistatus(response("/123456789/calendars/inbox/",
			"<c:schedule-default-calendar-URL><d:href>https://caldav.icloud.com/123456789/calendars/home/</d:href></c:schedule-default-calendar-URL>"))},
		["GET " .. HOME .. "home/7A1C.ics"] = {200, table.concat({"BEGIN:VCALENDAR", "VERSION:2.0", "BEGIN:VEVENT", "UID:7A1C", "DTSTAMP:20261201T000000Z",
			"SUMMARY:Dîner", "DTSTART:20261208T190000Z", "DTEND:20261208T210000Z", "END:VEVENT", "END:VCALENDAR"}, "\r\n") .. "\r\n", {etag = {"\"C=1@U=2\""}}},
	}
end

return {
	scenario = {publisher = {}, config = {}, auth_method = "app_password",
		auth_config = {username = "alice@icloud.com", password = "abcd-efgh-ijkl-mnop"}},
	access = {events = "write", calendars = "write", mail = "none"},
	configure = function()
		writes = {}
		routes = build()
		http = {request = function(req)
			if req.method == "PUT" or req.method == "DELETE" or req.method == "MKCALENDAR" then
				table.insert(writes, req)
				return fixture.operation({statusCode = if req.method == "MKCALENDAR" then 201 else 204, headers = {etag = {"\"C=2@U=2\""}}, body = fixture.reader("")})
			end
			local route = routes[req.method .. " " .. req.url]
			assert(route, "unexpected request " .. req.method .. " " .. req.url)
			return fixture.operation({statusCode = route[1], headers = route[3] or {date = {"Fri, 04 Dec 2026 10:00:00 GMT"}}, body = fixture.reader(route[2])})
		end}
	end,
	run = function(c)
		local created = c.events.create({calendar = HOME .. "home/", event = {summary = "Dentist", dtstart = {value = "2026-12-07T09:00:00", tzid = "Europe/Paris"}, duration = "PT1H"}})
		local put = writes[#writes]
		assert(put.method == "PUT" and string.sub(put.url, 1, #HOME + 5) == HOME .. "home/" and put.url == created.href and put.headers["If-None-Match"][1] == "*", put.url)
		assert(string.find(put.body, "DTSTART;TZID=Europe/Paris:20261207T090000\r\n", 1, true) and string.find(put.body, "BEGIN:VTIMEZONE\r\nTZID:Europe/Paris", 1, true))

		c.events.update({href = HOME .. "home/7A1C.ics", set = {location = "Chez nous"}})
		assert(writes[#writes].method == "PUT" and writes[#writes].url == HOME .. "home/7A1C.ics" and writes[#writes].headers["If-Match"][1] == "\"C=1@U=2\"")
		c.events.delete({href = HOME .. "home/7A1C.ics"})
		assert(writes[#writes].method == "DELETE" and writes[#writes].url == HOME .. "home/7A1C.ics")

		local made = c.calendars.create({displayname = "Voyages"})
		assert(writes[#writes].method == "MKCALENDAR" and writes[#writes].url == made.href and string.sub(made.href, 1, #HOME) == HOME)
		assert(not pcall(c.calendars.delete, {href = HOME .. "home/"}), "deleted the default calendar")
		assert(c.calendars.delete({href = HOME .. "trips/"}).success and writes[#writes].method == "DELETE" and writes[#writes].url == HOME .. "trips/")
	end,
}
