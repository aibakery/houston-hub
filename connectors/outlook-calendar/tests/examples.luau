-- Every documented example runs as a real call against a permissive Graph mock; read-write documents
-- every operation.
local function operations(node: any, prefix: string, names: {string}): {string}
	for _, name in node.functions do table.insert(names, prefix .. name) end
	for _, name in node.namespaces do operations(node[name], prefix .. name .. ".", names) end
	return names
end
local function run(c)
	local names = operations(c, "", {})
	for _, name in names do fixture.example(name) end
	for _, name in {"events.list", "events.listUnexpanded", "calendars.get", "events.create"} do fixture.example(name, 2) end
	-- One request per example, and a second one for the mailbox settings.
	assert(calls >= #names + 5, "an example made no request")
end
local function configure()
	calls = 0
	http = {request = function(req)
		calls += 1
		assert(string.find(req.url, "https://graph.microsoft.com/v1.0/me/", 1, true) == 1, req.url)
		local body = if string.find(req.url, "/mailboxSettings/timeZone", 1, true) then '{"value":"UTC"}' else '{"id":"x","value":[]}'
		return fixture.operation({statusCode = 200, headers = {}, body = fixture.reader(body)})
	end}
end
local scenario = {publisher = {client_id = "fixture-client", client_secret = "fixture-private-secret"}, config = {}, auth_method = "oauth", auth_config = {}}
return {scenario = scenario, access = {data = "write"}, configure = configure, run = run}
