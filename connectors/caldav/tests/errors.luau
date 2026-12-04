-- Refusals and broken replies map to clear, bounded errors; only throttling and transient server
-- errors on reads are retryable, and nothing is retried by the connector.
local BASE = "https://dav.example.com"
local PRINCIPAL = [[<d:multistatus xmlns:d="DAV:"><d:response><d:href>/</d:href><d:propstat><d:prop><d:current-user-principal><d:href>/p/</d:href></d:current-user-principal></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>]]
local HOME = [[<d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav"><d:response><d:href>/p/</d:href><d:propstat><d:prop><c:calendar-home-set><d:href>/cal/</d:href></c:calendar-home-set></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>]]
local CALENDARS = [[<d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav"><d:response><d:href>/cal/work/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/><c:calendar/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>]]

return {
	scenario = {publisher = {}, config = {server = "dav.example.com"}, auth_method = "password",
		auth_config = {username = "alice@example.com", password = "fixture-app-password"}},
	configure = function()
		calls = 0
		replies = {}
		http = {request = function(req)
			calls += 1
			local reply = replies[req.method .. " " .. req.url]
			if reply == nil then reply = {404, ""} end
			return fixture.operation({statusCode = reply[1], headers = reply[3] or {}, body = fixture.reader(reply[2])})
		end}
	end,
	run = function(c)
		local range = {start = "2026-12-07T00:00:00Z", ["end"] = "2026-12-08T00:00:00Z"}
		local function expect(texts: {string}, retryable: boolean, requests: number?)
			calls = 0
			local ok, err = pcall(c.events.list, range)
			local message = tostring(err)
			assert(not ok, "the call succeeded")
			for _, text in texts do assert(string.find(message, text, 1, true), "missing " .. text .. " in " .. message) end
			assert(string.find(message, '"retryable":' .. tostring(retryable), 1, true), "retryable should be " .. tostring(retryable) .. ": " .. message)
			assert(#message < 2000, "unbounded error message")
			if requests then assert(calls == requests, "made " .. calls .. " requests, expected " .. requests) end
		end
		local function discovery()
			replies = {
				["PROPFIND " .. BASE .. "/.well-known/caldav"] = {207, PRINCIPAL},
				["PROPFIND " .. BASE .. "/p/"] = {207, HOME},
				["PROPFIND " .. BASE .. "/cal/"] = {207, CALENDARS},
			}
		end

		replies = {["PROPFIND " .. BASE .. "/.well-known/caldav"] = {401, "Unauthorized", {["www-authenticate"] = {"Basic realm=\"x\""}}}}
		expect({"HTTP 401", "refused the username or password", "app password", '"upstream_status":401'}, false, 1)
		replies = {["PROPFIND " .. BASE .. "/.well-known/caldav"] = {403, ""}}
		expect({"HTTP 403", "refused the username or password"}, false, 1)
		replies = {}
		expect({"has no CalDAV service at https://dav.example.com/.well-known/caldav, https://dav.example.com/"}, false, 2)
		replies = {["PROPFIND " .. BASE .. "/.well-known/caldav"] = {301, "", {location = {"https://other.example.com/dav/"}}}}
		expect({"pointed to other.example.com"}, false, 1)
		replies = {["PROPFIND " .. BASE .. "/.well-known/caldav"] = {301, "", {location = {"/.well-known/caldav"}}}}
		expect({"redirected too many times"}, false, 4)
		replies = {["PROPFIND " .. BASE .. "/.well-known/caldav"] = {207, [[<!DOCTYPE x [<!ENTITY a "b">]><d:multistatus xmlns:d="DAV:"/>]]}}
		expect({"returned invalid XML", "DOCTYPE"}, false)
		replies = {["PROPFIND " .. BASE .. "/.well-known/caldav"] = {207, [[<d:multistatus xmlns:d="DAV:"><d:response><d:href>&ext;</d:href></d:response></d:multistatus>]]}}
		expect({"returned invalid XML", "unknown XML entity"}, false)

		discovery()
		replies["REPORT " .. BASE .. "/cal/work/"] = {429, "Too many requests", {["retry-after"] = {"30"}}}
		expect({"HTTP 429", "Retry-After: 30"}, true, 4)
		replies["REPORT " .. BASE .. "/cal/work/"] = {503, string.rep("<p>Service Unavailable</p>", 200)}
		expect({"HTTP 503", "Service Unavailable"}, true)
		-- A calendar that refuses the query (shared for free/busy only) is flagged; the others still count.
		replies["REPORT " .. BASE .. "/cal/work/"] = {403, [[<d:error xmlns:d="DAV:"><d:need-privileges/></d:error>]]}
		local refused = c.events.list(range)
		assert(#refused == 1 and refused[1].calendar == BASE .. "/cal/work/" and refused[1].href == nil and string.find(refused[1].error, "need-privileges", 1, true), json.encode(refused))
		replies["REPORT " .. BASE .. "/cal/work/"] = {207, [[<d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav"><d:response><d:href>/cal/work/a.ics</d:href><d:propstat><d:prop><c:calendar-data>BEGIN:VCALENDAR
BEGIN:VEVENT
END:VCALENDAR</c:calendar-data></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>]]}
		-- One unreadable event is flagged, not fatal to the list.
		local flagged = c.events.list(range)
		assert(#flagged == 1 and flagged[1].href == BASE .. "/cal/work/a.ics" and string.find(flagged[1].error, "invalid iCalendar data", 1, true) and #flagged[1].error < 300, json.encode(flagged))
		replies["REPORT " .. BASE .. "/cal/work/"] = {207, [[<d:multistatus xmlns:d="DAV:"><d:response><d:href>https://other.example.com/cal/work/a.ics</d:href><d:propstat><d:prop><c:calendar-data xmlns:c="urn:ietf:params:xml:ns:caldav">x</c:calendar-data></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>]]}
		expect({"pointed to other.example.com"}, false)

		-- A WebDAV root that names no principal is passed over for the next address, and a calendar on a
		-- host this connection may not reach is left out.
		discovery()
		replies["PROPFIND " .. BASE .. "/.well-known/caldav"] = {207, [[<d:multistatus xmlns:d="DAV:"><d:response><d:href>/</d:href><d:propstat><d:prop><d:current-user-principal/></d:prop><d:status>HTTP/1.1 404 Not Found</d:status></d:propstat></d:response></d:multistatus>]]}
		replies["PROPFIND " .. BASE .. "/"] = {207, PRINCIPAL}
		replies["PROPFIND " .. BASE .. "/cal/"] = {207, (string.gsub(CALENDARS, "</d:multistatus>", [[<d:response><d:href>https://other.example.com/cal/x/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/><c:calendar/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>]]))}
		local fallback = c.calendars.list()
		assert(#fallback.calendars == 1 and fallback.calendars[1].href == BASE .. "/cal/work/", json.encode(fallback))

		-- A server that names no address for the account, and then one with no calendar at all.
		local list = c.calendars.list()
		assert(json.encode(list["calendar-user-address-set"]) == "[]" and #list.calendars == 1, json.encode(list))
		replies["PROPFIND " .. BASE .. "/cal/"] = {207, [[<d:multistatus xmlns:d="DAV:"/>]]}
		assert(json.encode(c.calendars.list().calendars) == "[]")
		assert(json.encode(c.events.list(range)) == "[]")
	end,
}
