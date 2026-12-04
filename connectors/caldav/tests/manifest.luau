-- The proxy reaches only the configured server, with WebDAV writes gated by each access row.
return {
	contract = function(m)
		local password = {username = "alice@example.com", password = "abcd-efgh-ijkl"}
		for _, server in {"", "https://dav.example.com", "dav.example.com/dav", "*.example.com"} do
			local _, err = m.resolve(nil, {server = server}, password, "password")
			if err == nil then m.fail("accepted server %s", server) end
		end
		-- Each access row adds only its own operations.
		local reading = {"calendars.list", "calendars.freeBusy", "events.list", "events.get", "events.changes"}
		local eventWrites = {"events.create", "events.update", "events.delete", "events.respond"}
		local calendarWrites = {"calendars.create", "calendars.delete"}
		for _, case in {
			{{events = "read", calendars = "read"}, reading},
			{{events = "write", calendars = "read"}, m.concat(reading, eventWrites)},
			{{events = "read", calendars = "write"}, m.concat(reading, calendarWrites)},
			{{events = "write", calendars = "write"}, m.concat(reading, eventWrites, calendarWrites)},
		} do
			local result, err = m.exports({server = "dav.example.com"}, "password", nil, nil, case[1])
			assert(result and not err and result.type == "result", tostring(err or (result and result.error)))
			m.sortedEqual(case[2], result.exports)
		end
		local basic = "Basic " .. m.base64("alice@example.com:abcd-efgh-ijkl")
		for _, case in {
			{events = "read", calendars = "read"},
			{events = "write", calendars = "read"},
			{events = "read", calendars = "write"},
			{events = "write", calendars = "write"},
		} do
			local r, err = m.resolve(nil, {server = "DAV.example.com:8443", path = "/remote.php/dav"}, password, "password", case)
			assert(not err, tostring(err))
			local function route(method: string, url: string, allowed: boolean)
				local caller = {Authorization = {"forged"}}
				local recipe, refusal = m.recipe(r, method, url, caller)
				if not allowed then
					if refusal == nil then m.fail("events=%s calendars=%s allowed %s %s", case.events, case.calendars, method, url) end
					return
				end
				if refusal ~= nil then m.fail("events=%s calendars=%s denied %s %s: %s", case.events, case.calendars, method, url, refusal) end
				local headers, prepareErr = m.prepare(recipe, r.Context, caller)
				if prepareErr ~= nil or m.header(headers, "Authorization") ~= basic or m.header(caller, "Authorization") ~= "forged" then
					m.fail("incorrect credential injection: %s", prepareErr)
				end
				m.rejectPreparedOverrides(recipe, r.Context, method .. " " .. url)
			end
			local dav = "https://dav.example.com:8443/remote.php/dav/calendars/alice/"
			for _, method in {"GET", "PROPFIND", "REPORT"} do
				route(method, dav, true)
				route(method, "https://dav.example.com:8443/.well-known/caldav", true)
			end
			route("PUT", dav .. "work/event.ics", case.events == "write")
			route("DELETE", dav .. "work/event.ics", case.events == "write" or case.calendars == "write")
			route("MKCALENDAR", dav .. "trips/", case.calendars == "write")
			for _, denied in {
				{"POST", dav .. "outbox/"},
				{"PROPPATCH", dav .. "work/"},
				{"MOVE", dav .. "work/event.ics"},
				{"PATCH", dav .. "work/event.ics"},
				{"GET", "https://dav.example.com/remote.php/dav/calendars/alice/"},
				{"GET", "https://other.example.com:8443/remote.php/dav/"},
				{"PROPFIND", "https://dav.example.com.attacker.test:8443/remote.php/dav/"},
				{"GET", "http://dav.example.com:8443/remote.php/dav/"},
				{"GET", dav .. "%2e%2e/%2e%2e/files/alice/"},
			} do
				route(denied[1], denied[2], false)
			end
		end
	end,
}
