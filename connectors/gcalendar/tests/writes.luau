return {
	scenario = {publisher = {client_id = "fixture-client", client_secret = "fixture-private-secret"}, config = {}, auth_method = "oauth", auth_config = {}},
	access = {data = "write"},
	configure = function()
		requests, responses = {}, {}
		http = {request = function(req)
			table.insert(requests, req)
			assert(#responses > 0, "unexpected request: " .. req.url)
			local response = table.remove(responses, 1)
			return fixture.operation({statusCode = response.status or 200, headers = {}, body = fixture.reader(response.body or "")})
		end}
	end,
	run = function(c)
		local API = "https://www.googleapis.com/calendar/v3/calendars/"
		local names = {}
		for name in c do table.insert(names, name) end
		table.sort(names)
		assert(table.concat(names, ",") == "deleteEvent,getCalendar,getColors,getEvent,insertEvent,listCalendars,listEventInstances,listEvents,moveEvent,patchEvent,queryFreeBusy,quickAddEvent,respondToEvent", table.concat(names, ","))
		local function sent(method, href, body)
			local req = requests[#requests]
			assert(req.method == method and req.url == href, req.method .. " " .. req.url)
			assert(req.headers == nil or req.headers.Authorization == nil, "connector set credentials")
			if body then
				assert(req.headers["Content-Type"][1] == "application/json")
				assert(req.body == body, req.body)
			else
				assert(req.body == nil and req.headers == nil, "unexpected body")
			end
		end

		responses = {{body = '{"id":"new"}'}}
		local event = c.insertEvent({summary = "Planning", start = {dateTime = "2026-10-13T09:00:00Z"}, ["end"] = {dateTime = "2026-10-13T10:00:00Z"}, attendees = {{email = "ana@example.com"}}, sendUpdates = "all", conferenceDataVersion = 1})
		assert(event.id == "new")
		sent("POST", API .. "primary/events?sendUpdates=all&conferenceDataVersion=1",
			'{"attendees":[{"email":"ana@example.com"}],"end":{"dateTime":"2026-10-13T10:00:00Z"},"start":{"dateTime":"2026-10-13T09:00:00Z"},"summary":"Planning"}')

		-- A caller-chosen id makes a repeated insert fail with 409 rather than duplicate the event.
		responses = {{body = '{"id":"planning20261013"}'}}
		c.insertEvent({calendarId = "team@group.calendar.google.com", id = "planning20261013", summary = "Planning", start = {date = "2026-10-13"}, ["end"] = {date = "2026-10-14"}})
		sent("POST", API .. "team%40group.calendar.google.com/events", '{"end":{"date":"2026-10-14"},"id":"planning20261013","start":{"date":"2026-10-13"},"summary":"Planning"}')

		responses = {{body = '{"id":"new","summary":"Moved"}'}, {body = '{"id":"new"}'}, {body = '{"id":"q1"}'}, {status = 204}}
		assert(c.patchEvent({eventId = "new", summary = "Moved", sendUpdates = "none"}).summary == "Moved")
		sent("PATCH", API .. "primary/events/new?sendUpdates=none", '{"summary":"Moved"}')
		c.moveEvent({eventId = "new", destination = "team@group.calendar.google.com"})
		sent("POST", API .. "primary/events/new/move?destination=team%40group.calendar.google.com")
		c.quickAddEvent({text = "Lunch with Ana tomorrow 12pm", sendUpdates = "all"})
		sent("POST", API .. "primary/events/quickAdd?text=Lunch%20with%20Ana%20tomorrow%2012pm&sendUpdates=all")
		assert(c.deleteEvent({calendarId = "team@group.calendar.google.com", eventId = "new", sendUpdates = "all"}).success == true)
		sent("DELETE", API .. "team%40group.calendar.google.com/events/new?sendUpdates=all")

		-- Answering an invitation changes the user's own attendee entry and nothing else. A patch
		-- replaces the attendee list whole, so the list goes back exactly as Google returned it.
		local guests = '{"email":"ana@example.com","organizer":true,"responseStatus":"accepted"},{"comment":"Travelling","email":"bo@example.com","responseStatus":"tentative"}'
		responses = {
			{body = '{"id":"inv1","attendees":[' .. guests .. ',{"email":"me@example.com","self":true,"responseStatus":"needsAction","additionalGuests":1}]}'},
			{body = '{"id":"inv1","attendees":[{"email":"me@example.com","self":true,"responseStatus":"accepted"}]}'},
		}
		local answered = c.respondToEvent({eventId = "inv1", responseStatus = "accepted", comment = "See you there.", sendUpdates = "all"})
		assert(answered.attendees[1].responseStatus == "accepted")
		assert(requests[#requests - 1].method == "GET" and requests[#requests - 1].url == API .. "primary/events/inv1", requests[#requests - 1].url)
		sent("PATCH", API .. "primary/events/inv1?sendUpdates=all",
			'{"attendees":[' .. guests .. ',{"additionalGuests":1,"comment":"See you there.","email":"me@example.com","responseStatus":"accepted","self":true}]}')
		-- A new answer replaces the earlier comment. On another calendar the entry is that calendar's.
		responses = {{body = '{"id":"inv2","attendees":[{"email":"lead@example.com","self":true,"responseStatus":"accepted","comment":"Maybe late"}]}'}, {body = '{"id":"inv2"}'}}
		c.respondToEvent({calendarId = "team@group.calendar.google.com", eventId = "inv2", responseStatus = "declined"})
		sent("PATCH", API .. "team%40group.calendar.google.com/events/inv2", '{"attendees":[{"email":"lead@example.com","responseStatus":"declined","self":true}]}')
		-- An event is left alone when it has no entry for this calendar, as when a group was invited,
		-- and when Google returned only part of its attendee list.
		for _, case in {
			{body = '{"id":"inv3"}', refusal = "no invitation to answer"},
			{body = '{"id":"inv3","attendees":[{"email":"staff@example.com","responseStatus":"needsAction"}]}', refusal = "no invitation to answer"},
			{body = '{"id":"inv3","attendeesOmitted":true,"attendees":[{"email":"me@example.com","self":true}]}', refusal = "whole attendee list"},
		} do
			responses = {{body = case.body}}
			local before = #requests
			local ok, err = pcall(c.respondToEvent, {eventId = "inv3", responseStatus = "accepted"})
			assert(not ok and string.find(tostring(err), case.refusal, 1, true), tostring(err))
			assert(#requests == before + 1 and requests[#requests].method == "GET" and #responses == 0, "an event that could not be answered was changed")
		end

		local count = #requests
		assert(not pcall(c.patchEvent, {summary = "No ID"}), "patchEvent requires eventId")
		assert(not pcall(c.deleteEvent, {eventId = "e", summary = "x"}), "deleteEvent takes no body")
		assert(not pcall(c.moveEvent, {eventId = "e/../x", destination = "primary"}))
		assert(not pcall(c.quickAddEvent, {text = "Lunch", start = {}}), "quickAddEvent takes no body")
		assert(not pcall(c.insertEvent, {calendarId = "..", summary = "x"}))
		assert(not pcall(c.insertEvent, "Planning"))
		for _, args in {{eventId = "e"}, {eventId = "e", destination = ""}, {eventId = "e", destination = {}}} do
			assert(not pcall(c.moveEvent, args), "moveEvent requires destination")
		end
		assert(not pcall(c.quickAddEvent, {}), "quickAddEvent requires text")
		assert(not pcall(c.quickAddEvent, {text = ""}))
		for _, args in {{eventId = "inv1"}, {eventId = "inv1", responseStatus = "needsAction"}, {eventId = "inv1", responseStatus = "maybe"}, {responseStatus = "accepted"},
			{eventId = "inv1", responseStatus = "accepted", comment = 5}, {eventId = "inv1", responseStatus = "accepted", attendees = {}}, {eventId = "a/b", responseStatus = "accepted"}} do
			assert(not pcall(c.respondToEvent, args), "respondToEvent accepted " .. json.encode(args))
		end
		assert(#requests == count, "invalid input reached Google")
		assert(#responses == 0)
	end,
}
