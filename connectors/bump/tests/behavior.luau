-- All tool names and data here are synthetic protocol fixtures, not Bump's inventory.
return {
	scenario = {publisher = {client_id = "fixture-client"}, config = {}, auth_method = "oauth", auth_config = {}},
	access = {tools = "execute"},
	configure = function()
		requests = {}
		payload = '{"tools":[]}'
		http = {request = function(req)
			assert(req.url == "https://mcp-beta.amo.co/mcp")
			for key in req.headers do assert(string.lower(key) ~= "authorization", "bearer token belongs in native injection") end
			if req.method == "DELETE" then
				return fixture.operation({statusCode = 204, headers = {}, body = fixture.reader("")})
			end
			local message = json.decode(req.body)
			if message.method == "initialize" then
				return fixture.operation({statusCode = 200, headers = {["content-type"] = {"application/json"}, ["mcp-session-id"] = {"fixture-session"}}, body = fixture.reader(json.encode({jsonrpc = "2.0", id = message.id, result = {protocolVersion = "2025-06-18", capabilities = {tools = {}}, serverInfo = {name = "synthetic", version = "1"}}}))})
			elseif message.method == "notifications/initialized" then
				return fixture.operation({statusCode = 202, headers = {}, body = fixture.reader("")})
			end
			table.insert(requests, message)
			return fixture.operation({statusCode = 200, headers = {["content-type"] = {"application/json"}}, body = fixture.reader(json.encode({jsonrpc = "2.0", id = message.id, result = json.decode(payload)}))})
		end}
	end,
	run = function(bump)
		assert(#requests == 0, "loading and discovering exports must not contact Bump")
		payload = '{"tools":[{"name":"fixture_echo","description":"Synthetic fixture","inputSchema":{"type":"object","properties":{"value":{"type":"string"}}},"annotations":{"readOnlyHint":true},"extension":{"enabled":true}}],"nextCursor":"next+/=","_meta":{"trace":"fixture"}}'
		local page = fixture.example("listTools")
		assert(page.tools[1].name == "fixture_echo" and page.tools[1].inputSchema.properties.value.type == "string")
		assert(page.tools[1].extension.enabled and page._meta.trace == "fixture")
		assert(requests[1].method == "tools/list" and json.encode(requests[1].params) == "{}")
		local options = {cursor = page.nextCursor}
		payload = '{"tools":[]}'
		local empty = bump.listTools(options)
		assert(json.encode(empty.tools) == "[]" and empty.nextCursor == nil)
		assert(requests[2].params.cursor == "next+/=" and options.cursor == "next+/=", "cursor must remain opaque and caller inputs unchanged")

		payload = '{"content":[{"type":"text","text":"fixture"},{"type":"image","data":"AQID","mimeType":"image/png"}],"structuredContent":{"value":null,"items":[]},"isError":false,"_meta":{"trace":"call"}}'
		local args = {value = "input", nested = {values = json.decode("[]")}}
		local result = bump.callTool("fixture_echo", args)
		assert(requests[3].method == "tools/call" and requests[3].params.name == "fixture_echo" and requests[3].params.arguments.value == "input")
		assert(json.encode(requests[3].params.arguments.nested.values) == "[]" and args.value == "input")
		assert(result.isError == false and result.content[2].data == "AQID" and result._meta.trace == "call")
		assert(result.structuredContent.value == json.decode("null") and json.encode(result.structuredContent.items) == "[]")
		payload = '{"content":[{"type":"text","text":"Synthetic provider failure"}],"isError":true}'
		local failed = bump.callTool("fixture_echo")
		assert(failed.isError == true and failed.content[1].text == "Synthetic provider failure", "tool errors must remain explicit")
		assert(json.encode(requests[4].params.arguments) == "{}")
		assert(#requests == 4, "tool-reported failures must not be retried")

		local function rejects(fn)
			local before = #requests
			local ok = pcall(fn)
			assert(not ok and #requests == before, "invalid input reached tools API")
		end
		rejects(function() bump.listTools({method = "tools/call"}) end)
		rejects(function() bump.listTools({cursor = ""}) end)
		rejects(function() bump.listTools("cursor") end)
		rejects(function() bump.listTools(json.decode("[]")) end)
		rejects(function() bump.callTool("") end)
		rejects(function() bump.callTool("fixture_echo", {"positional"}) end)
		rejects(function() bump.callTool("fixture_echo", false) end)
		rejects(function() bump.callTool("fixture_echo", json.decode("[]")) end)

		for _, invalid in {'{}', '{"tools":{}}', '{"tools":[{"name":"fixture_echo"}]}', '{"tools":[],"nextCursor":42}', '{"tools":[{"name":"fixture_echo","inputSchema":{"type":"array"}}]}'} do
			payload = invalid
			assert(not pcall(bump.listTools), "invalid tool discovery response accepted")
		end
		for _, invalid in {'{}', '{"content":{}}', '{"content":[{}]}', '{"content":[],"structuredContent":[]}', '{"content":[],"isError":"false"}'} do
			payload = invalid
			assert(not pcall(bump.callTool, "fixture_echo"), "invalid tool result accepted")
		end
	end,
}
