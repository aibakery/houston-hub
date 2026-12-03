-- Every documented example runs as a real call and sends the request it documents. Write
-- documents every operation.
local API = "https://www.googleapis.com/calendar/v3"
local EVENT = "/calendars/primary/events/7kukuqrfedlm2f9t1qrmfpm0b8"
local TEAM = "team%40group.calendar.google.com"
-- For each operation, the request of each example: method, URL after the API base, and body.
local expected = {
	listCalendars = {{"GET", "/users/me/calendarList?minAccessRole=writer"}, {"GET", "/users/me/calendarList"}},
	getCalendar = {{"GET", "/calendars/primary"}, {"GET", "/calendars/" .. TEAM}},
	getColors = {{"GET", "/colors"}},
	listEvents = {
		{"GET", "/calendars/primary/events?timeMin=2026-10-12T00%3A00%3A00Z&timeMax=2026-10-19T00%3A00%3A00Z&singleEvents=true&orderBy=startTime"},
		{"GET", "/calendars/" .. TEAM .. "/events?q=standup&maxResults=50"},
	},
	getEvent = {{"GET", EVENT .. "?timeZone=Europe%2FParis"}},
	listEventInstances = {{"GET", EVENT .. "/instances?timeMin=2026-10-12T00%3A00%3A00Z&timeMax=2026-11-12T00%3A00%3A00Z"}},
	queryFreeBusy = {{"POST", "/freeBusy", '{"items":[{"id":"primary"},{"id":"ana@example.com"}],"timeMax":"2026-10-14T00:00:00Z","timeMin":"2026-10-13T00:00:00Z"}'}},
	insertEvent = {
		{"POST", "/calendars/primary/events?sendUpdates=all",
			'{"attendees":[{"email":"ana@example.com"}],"end":{"dateTime":"2026-10-13T10:00:00+02:00"},"start":{"dateTime":"2026-10-13T09:00:00+02:00"},"summary":"Planning"}'},
		{"POST", "/calendars/primary/events", '{"end":{"date":"2026-10-14"},"start":{"date":"2026-10-13"},"summary":"Offsite"}'},
	},
	patchEvent = {{"PATCH", EVENT, '{"location":"Room 2","summary":"Planning (moved)"}'}},
	deleteEvent = {{"DELETE", EVENT .. "?sendUpdates=all"}},
	moveEvent = {{"POST", EVENT .. "/move?destination=" .. TEAM}},
	quickAddEvent = {{"POST", "/calendars/primary/events/quickAdd?text=Lunch%20with%20Ana%20tomorrow%2012pm"}},
	-- An answer reads the event first; its last request sends the attendees back with the user's entry changed.
	respondToEvent = {
		{"PATCH", EVENT .. "?sendUpdates=all", '{"attendees":[{"comment":"See you there.","email":"me@example.com","responseStatus":"accepted","self":true}]}'},
		{"PATCH", EVENT, '{"attendees":[{"email":"me@example.com","responseStatus":"declined","self":true}]}'},
	},
}
return {
	scenario = {publisher = {client_id = "fixture-client", client_secret = "fixture-private-secret"}, config = {}, auth_method = "oauth", auth_config = {}},
	access = {data = "write"},
	configure = function()
		requests = {}
		http = {request = function(req)
			table.insert(requests, req)
			return fixture.operation({statusCode = 200, headers = {}, body = fixture.reader('{"id":"x","items":[],"attendees":[{"email":"me@example.com","self":true}]}')})
		end}
	end,
	run = function(c)
		for name in c do
			local calls = assert(expected[name], name .. " has no expected example")
			local index = 1
			while true do
				local before = #requests
				local ok, err = pcall(fixture.example, name, index)
				if not ok and string.find(tostring(err), "example index out of range", 1, true) then break end
				assert(ok, name .. ": " .. tostring(err))
				local want = assert(calls[index], name .. " example " .. tostring(index) .. " has no expected request")
				local sent = requests[#requests]
				assert(#requests > before and sent.method == want[1] and sent.url == API .. want[2], name .. " sent " .. sent.method .. " " .. sent.url)
				assert(sent.body == want[3], name .. " sent " .. tostring(sent.body))
				index += 1
			end
			assert(index - 1 == #calls, name .. " lost a documented example")
		end
	end,
}
