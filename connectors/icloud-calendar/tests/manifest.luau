-- The app-specific password reaches only CalDAV paths on iCloud hosts (/, /<id>/principal/ and /<id>/calendars/…;
-- the proxy cannot name only the pNN-caldav hosts, so reach() in Luau keeps to them), never POSTs or
-- property changes, and writes follow each access row.
return {
	contract = function(m)
		local password = {username = "alice@icloud.com", password = "abcd-efgh-ijkl-mnop"}
		local reading = {"calendars.list", "calendars.freeBusy", "events.list", "events.get", "events.changes"}
		local eventWrites = {"events.create", "events.update", "events.delete", "events.respond"}
		local calendarWrites = {"calendars.create", "calendars.delete"}
		for _, case in {
			{{events = "read", calendars = "read"}, reading},
			{{events = "write", calendars = "read"}, m.concat(reading, eventWrites)},
			{{events = "read", calendars = "write"}, m.concat(reading, calendarWrites)},
			{{events = "write", calendars = "write"}, m.concat(reading, eventWrites, calendarWrites)},
		} do
			local result, err = m.exports({}, "app_password", nil, nil, case[1])
			assert(result and not err and result.type == "result", tostring(err or (result and result.error)))
			m.sortedEqual(case[2], result.exports)
		end
		local basic = "Basic " .. m.base64("alice@icloud.com:abcd-efgh-ijkl-mnop")
		for _, case in {
			{events = "read", calendars = "read"},
			{events = "write", calendars = "read"},
			{events = "read", calendars = "write"},
			{events = "write", calendars = "write"},
		} do
			local r, err = m.resolve(nil, {}, password, "app_password", case)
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
			local p49 = "https://p49-caldav.icloud.com/123456789/calendars/"
			route("PROPFIND", "https://caldav.icloud.com/", true)
			route("PROPFIND", "https://caldav.icloud.com/123456789/principal/", true)
			route("PROPFIND", "https://p49-caldav.icloud.com/123456789/principal/", true)
			route("PROPFIND", p49, true)
			route("PROPFIND", "https://caldav.icloud.com/123456789/calendars/", true)
			for _, method in {"GET", "PROPFIND", "REPORT"} do
				route(method, p49 .. "home/", true)
				route(method, p49 .. "home/4f1c2a.ics", true)
			end
			route("PUT", p49 .. "home/4f1c2a.ics", case.events == "write")
			route("DELETE", p49 .. "home/4f1c2a.ics", case.events == "write")
			route("MKCALENDAR", p49 .. "trips/", case.calendars == "write")
			route("DELETE", p49 .. "trips/", case.calendars == "write")
			for _, denied in {
				{"DELETE", p49},
				{"MKCALENDAR", p49 .. "home/4f1c2a.ics"},
				{"PUT", p49 .. "home/"},
				{"POST", p49 .. "outbox/"},
				{"PROPPATCH", p49 .. "home/"},
				{"GET", p49 .. "home/sub/4f1c2a.ics"},
				{"PROPFIND", "https://p49-caldav.icloud.com/"},
				{"PROPFIND", "https://p49-contacts.icloud.com/123456789/carddavhome/card/"},
				{"REPORT", "https://contacts.icloud.com/123456789/carddavhome/card/"},
				{"GET", "https://setup.icloud.com/setup/ws/1/accountLogin"},
				{"GET", "https://p49-caldav.icloud.com/123456789/dropbox/attachment"},
				{"PROPFIND", "https://icloud.com/123456789/calendars/"},
				{"PROPFIND", "https://xicloud.com/123456789/calendars/"},
				{"PROPFIND", "https://caldav.icloud.com/123456789/carddavhome/"},
				{"PROPFIND", "https://caldav.icloud.com.attacker.test/123456789/calendars/"},
				{"PROPFIND", "https://p49-caldav.icloud.com:8443/123456789/calendars/"},
				{"GET", "http://p49-caldav.icloud.com/123456789/calendars/home/"},
				{"GET", p49 .. "home/%2e%2e/%2e%2e/carddavhome/"},
			} do
				route(denied[1], denied[2], false)
			end
		end
	end,
}
