-- Temporary live check of Gusto's MCP server (aibakery/houston#1228, step 0). Reads only; never merge.
local mcp = require("lib/mcp.luau")
type Object = {[string]: any}

local ENDPOINT = "https://mcp.api.gusto.com/"
local readOnly = {readOnlyHint = true}

local function call(name: string, arguments: Object): any
	return mcp.withSession(ENDPOINT, function(client)
		local result = client.request("tools/call", {name = name, arguments = arguments})
		if result.isError then
			local block = if type(result.content) == "table" then result.content[1] else nil
			error("Gusto: " .. string.sub(if type(block) == "table" then tostring(block.text) else "request rejected", 1, 1024))
		end
		return result
	end)
end

local help = {text = "Temporary live check of Gusto sign-in. Every function only reads.", functions = {} :: {[string]: any}}
local exports: {[string]: any} = {help = help}

help.functions.probeTransport = {
	description = "Opens a session and returns the reply's status, content type, session use and server details.",
	args = {}, inputSchema = {type = "object", properties = json.decode("{}"), additionalProperties = false, examples = {json.decode("{}")}}, annotations = readOnly,
}
function exports.probeTransport(): Object
	local response = await(http.request({
		method = "POST", url = ENDPOINT,
		headers = {accept = {"application/json, text/event-stream"}, ["content-type"] = {"application/json"}},
		body = json.encode({jsonrpc = "2.0", id = 1, method = "initialize", params = {
			protocolVersion = "2025-11-25", capabilities = json.decode("{}"), clientInfo = {name = "Houston", version = "1.0"},
		}}),
	}))
	local names, contentType, session = {} :: {string}, "", false
	for name, values in response.headers do
		local lower = string.lower(name)
		table.insert(names, lower)
		if lower == "content-type" then contentType = values[1] end
		if lower == "mcp-session-id" then session = true end
	end
	table.sort(names)
	local body = await(response.body:readAll(65536))
	response.body:close()
	return {status = response.statusCode, content_type = contentType, session = session, header_names = names, body = body}
end

help.functions.listToolSchemas = {
	description = "Lists Gusto's tool definitions for this sign-in, one page at a time. Pass names to limit the result; without names only tool names are returned.",
	inputSchema = {type = "object", properties = {names = {type = "array", items = {type = "string"}}, cursor = {type = "string"}}, additionalProperties = false, examples = {{names = {"get_company"}}}},
	annotations = readOnly,
}
function exports.listToolSchemas(options: Object?): Object
	local input: Object = options or {}
	return mcp.withSession(ENDPOINT, function(client)
		local page = client.request("tools/list", if input.cursor then {cursor = input.cursor} else nil)
		local tools: {any} = {}
		for _, tool in page.tools do
			if input.names == nil then
				table.insert(tools, tool.name)
			elseif table.find(input.names, tool.name) then
				table.insert(tools, tool)
			end
		end
		return {tools = tools, next_cursor = page.nextCursor}
	end)
end

help.functions.getTokenInfo = {
	description = "Reads the permissions and company this sign-in covers.",
	args = {}, inputSchema = {type = "object", properties = json.decode("{}"), additionalProperties = false, examples = {json.decode("{}")}}, annotations = readOnly,
}
function exports.getTokenInfo(): any
	return call("get_token_info", json.decode("{}"))
end

help.functions.getCompany = {
	description = "Reads the connected company's profile.",
	args = {}, inputSchema = {type = "object", properties = json.decode("{}"), additionalProperties = false, examples = {json.decode("{}")}}, annotations = readOnly,
}
function exports.getCompany(): any
	return call("get_company", json.decode("{}"))
end

help.functions.listEmployees = {
	description = "Reads one page of employees.",
	inputSchema = {type = "object", properties = {page = {type = "integer", minimum = 1}, per = {type = "integer", minimum = 1, maximum = 100}}, additionalProperties = false, examples = {{per = 1}}},
	annotations = readOnly,
}
function exports.listEmployees(options: Object?): any
	return call("list_employees", options or json.decode("{}"))
end

return exports
