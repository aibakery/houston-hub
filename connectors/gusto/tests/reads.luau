local calls: {any} = {}
local function reply(status: number, value: any?): any
	return fixture.operation({statusCode = status, headers = {["Content-Type"] = {"application/json"}}, body = fixture.reader(if value == nil then "" else json.encode(value))})
end
return {
	scenario = {publisher = {client_id = "fixture-client", client_secret = "fixture-secret"}, config = {}, auth_method = "gusto", auth_config = {}},
	configure = function()
		http = {request = function(req)
			assert(req.method == "POST" and req.url == "https://mcp.api.gusto.com/")
			assert(req.headers.authorization == nil and req.headers.Authorization == nil, "Credentials must stay outside Luau")
			local message = json.decode(req.body)
			if message.method == "initialize" then
				return reply(200, {jsonrpc = "2.0", id = message.id, result = {protocolVersion = "2025-06-18", capabilities = {tools = {}}, serverInfo = {name = "fixture", version = "1"}}})
			end
			if message.method == "notifications/initialized" then return reply(202) end
			if message.method == "tools/list" then
				return reply(200, {jsonrpc = "2.0", id = message.id, result = {tools = {{name = "get_company", inputSchema = {type = "object"}}, {name = "run_payroll", inputSchema = {type = "object"}}}}})
			end
			table.insert(calls, message.params)
			return reply(200, {jsonrpc = "2.0", id = message.id, result = {structuredContent = {ok = true}}})
		end}
	end,
	run = function(gusto)
		assert(gusto.probeTransport().status == 200)
		assert(gusto.listToolSchemas().tools[2] == "run_payroll")
		assert(#gusto.listToolSchemas({names = {"get_company"}}).tools == 1)
		assert(gusto.getTokenInfo().structuredContent.ok and gusto.getCompany().structuredContent.ok)
		assert(gusto.listEmployees({per = 1}).structuredContent.ok)
		assert(#calls == 3 and calls[1].name == "get_token_info" and calls[2].name == "get_company")
		assert(calls[3].name == "list_employees" and calls[3].arguments.per == 1)
	end,
}
