local mode = "json"
local initialized, listed, deleted, replied = 0, 0, 0, 0
local called = 0
local bodies: {any} = {}
local selectedVersion = "2025-06-18"
local session = "fixture-session"
local function response(status: number, body: string, headers: {[string]: {string}}?): any
    local reader = fixture.reader(body)
    table.insert(bodies, reader)
    return fixture.operation({statusCode = status, headers = headers or {["Content-Type"] = {"application/json"}}, body = reader})
end
local function encoded(id: number, result: any): string
    return json.encode({jsonrpc = "2.0", id = id, result = result})
end

return {
    scenario = {publisher = {client_id = "fixture-public-client"}, config = {}, auth_method = "oauth", auth_config = {}},
    configure = function()
        http = {request = function(req)
            assert(req.url == "https://mcp-beta.amo.co/mcp")
            assert(req.headers.authorization == nil and req.headers.Authorization == nil, "Credentials must stay outside Luau")
            if req.method == "DELETE" then
                deleted += 1
                assert(req.headers["mcp-session-id"][1] == session)
                if mode == "cleanup_failed" then error("Synthetic termination timeout") end
                return response(405, "")
            end
            assert(req.method == "POST")
            local message = json.decode(req.body)
            if message.method == "initialize" then
                initialized += 1
                assert(req.headers["mcp-session-id"] == nil and req.headers["mcp-protocol-version"] == nil)
                assert(message.params.protocolVersion == "2025-11-25" and next(message.params.capabilities) == nil)
                local result = {protocolVersion = if mode == "version" then "2099-01-01" else selectedVersion, capabilities = if mode == "no_tools" then {} else {tools = {}}, serverInfo = {name = "fixture", version = "1"}}
                if mode == "initialize_sse" then
                    return response(200, "data: " .. encoded(message.id, result) .. "\n\n", {["content-type"] = {"text/event-stream"}, ["MCP-Session-Id"] = {session}})
                end
                local headers = {["Content-Type"] = {"application/json"}}
                if mode ~= "stateless" then headers["MCP-Session-Id"] = {session} end
                return response(200, encoded(message.id, result), headers)
            end
            if mode == "stateless" then assert(req.headers["mcp-session-id"] == nil)
            else assert(req.headers["mcp-session-id"][1] == session) end
            assert(req.headers["mcp-protocol-version"][1] == selectedVersion)
            if message.method == "notifications/initialized" then
                assert(message.id == nil)
                return response(202, "")
            end
            if message.id == "ping-1" then
                replied += 1
                assert(message.result ~= nil)
                return response(202, "")
            end
            if message.id == "unsupported-1" then
                replied += 1
                assert(message.error.code == -32601)
                return response(202, "")
            end
            if mode == "ambiguous_call" then
                assert(message.method == "tools/call" and message.params.name == "bump_friends_friend_info")
                called += 1
                return response(200, ": connection dropped after accepting tool call\n\n", {["content-type"] = {"text/event-stream"}})
            end
            assert(message.method == "tools/call" and message.params.name == "bump_friends_friends" and message.id == 2)
            listed += 1
            local result = {content = json.decode("[]"), structuredContent = {friends = json.decode("[]"), returned_count = 0, total_friend_count = 0}}
            local payload = encoded(message.id, result)
            if mode == "http_error" then return response(503, "unavailable") end
            if mode == "wrong_id" then return response(200, encoded(999, result)) end
            if mode == "rpc_error" then return response(200, json.encode({jsonrpc = "2.0", id = message.id, error = {code = -32602, message = "Invalid cursor"}})) end
            if mode == "bad_envelope" then return response(200, '{"jsonrpc":"2.0","id":2,"result":{},"error":{}}') end
            if mode == "content_type" then return response(200, payload, {["content-type"] = {"text/html"}}) end
            if mode == "malformed" then return response(200, "{") end
            if mode == "dropped" then return response(200, ": keepalive\n\n", {["content-type"] = {"text/event-stream"}}) end
            if mode == "sse" or mode == "split" then
                local prefix = "\239\187\191: comment\r\nid: first\r\ndata:\r\n\r\n"
                if mode == "split" then prefix = ":" .. string.rep("x", 65534) .. "\r\n" end
                local notification = 'data: {"jsonrpc":"2.0","method":"notifications/progress","params":{}}\r\r'
                local ping = 'data: {"jsonrpc":"2.0","id":"ping-1","method":"ping"}\n\n'
                local unsupported = 'data: {"jsonrpc":"2.0","id":"unsupported-1","method":"sampling/createMessage"}\n\n'
                -- Multiline data joins with LF; CR, LF and CRLF all delimit lines.
                local body = prefix .. notification .. ping .. unsupported .. 'event: message\ndata: {"jsonrpc":"2.0",\ndata: "id":2,"result":' .. json.encode(result) .. '}\n\n'
                return response(200, body, {["content-type"] = {"text/event-stream; charset=utf-8"}})
            end
            if mode == "too_many" then
                local event = 'data: {"jsonrpc":"2.0","method":"notifications/progress"}\n\n'
                return response(200, string.rep(event, 65) .. "data: " .. payload .. "\n\n", {["content-type"] = {"text/event-stream"}})
            end
            if mode == "too_large" then
                return response(200, ":" .. string.rep("x", 2 * 1024 * 1024) .. "\n\n", {["content-type"] = {"text/event-stream"}})
            end
            return response(200, payload)
        end}
    end,
    run = function(exports)
        local function closed()
            for _, body in bodies do
                local open = pcall(function() return await(body:read(1)) end)
                assert(not open, "Every response body must be closed, including failures and server-request replies")
            end
            bodies = {}
        end
        for _, variant in {"json", "sse", "split", "initialize_sse", "cleanup_failed"} do
            mode = variant
            local result = exports.listFriends({limit = 25})
            assert(#result.friends == 0 and json.encode(result.friends) == "[]" and result.returned_count == 0)
            assert(initialized == listed and deleted == listed, "Every operation needs its own initialized and closed session")
            closed()
        end
        assert(replied == 4, "SSE server requests must receive protocol responses")
        for _, variant in {"version", "no_tools", "http_error", "wrong_id", "rpc_error", "bad_envelope", "content_type", "malformed", "dropped", "too_many", "too_large"} do
            mode = variant
            local before = listed
            local ok, err = pcall(function() return exports.listFriends() end)
            assert(not ok, "Invalid transport response must fail: " .. variant)
            if variant == "rpc_error" then assert(string.find(tostring(err), "-32602", 1, true)) end
            assert(listed - before == (if variant == "version" or variant == "no_tools" then 0 else 1), "Failed MCP requests must not be replayed")
            assert(initialized == deleted, "Failed operations must release their sessions")
            closed()
        end
        mode = "ambiguous_call"
        local accepted = pcall(function() return exports.getProfile() end)
        assert(not accepted and called == 1, "A tool call with an unknown outcome must fail without replay")
        assert(initialized == deleted)
        closed()
        mode = "stateless"
        local before = deleted
        assert(#exports.listFriends().friends == 0)
        assert(deleted == before, "Servers without sessions must not receive DELETE")
        closed()
    end,
}
