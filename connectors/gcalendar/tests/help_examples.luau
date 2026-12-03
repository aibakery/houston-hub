-- Every documented example runs as a real call against a permissive Google mock; Write documents
-- every operation.
return {
	scenario = {publisher = {client_id = "fixture-client", client_secret = "fixture-private-secret"}, config = {}, auth_method = "oauth", auth_config = {}},
	access = {data = "write"},
	configure = function()
		calls = 0
		http = {request = function(req)
			calls += 1
			assert(string.find(req.url, "https://www.googleapis.com/calendar/v3/", 1, true) == 1, req.url)
			return fixture.operation({statusCode = 200, headers = {}, body = fixture.reader('{"id":"x","items":[],"attendees":[{"email":"me@example.com","self":true}]}')})
		end}
	end,
	run = function(c)
		local names = {}
		for name in c do table.insert(names, name) end
		for _, name in names do fixture.example(name) end
		local second = {"listCalendars", "getCalendar", "listEvents", "insertEvent", "respondToEvent"}
		for _, name in second do fixture.example(name, 2) end
		-- One request per example, and one more each time an invitation is answered: the event is read first.
		assert(#names == 13 and calls == #names + #second + 2, "an example made no request: " .. tostring(calls))
	end,
}
