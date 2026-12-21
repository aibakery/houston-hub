-- Request layer shared verbatim by the MCP connectors.
-- Streamable HTTP MCP over Houston's authenticated HTTP transport. A session
-- belongs to one connector operation; no credential or session escapes to callers.
local MAX_BYTES = 2 * 1024 * 1024
local MAX_MESSAGES = 64
local SUPPORTED = table.freeze({["2025-11-25"] = true, ["2025-06-18"] = true, ["2025-03-26"] = true})
type Object = {[string]: any}
type Client = {request: (string, Object?) -> Object}

local function header(headers: {[string]: {string}}, name: string): string?
    for key, values in headers do
        if string.lower(key) == name then
            assert(#values == 1, "MCP returned duplicate " .. name .. " headers")
            return values[1]
        end
    end
    return nil
end

local function withSession(endpoint: string, run: (Client) -> any): any
    assert(string.sub(endpoint, 1, 8) == "https://", "MCP requires HTTPS")
    local session: string? = nil
    local version: string? = nil
    local nextID = 0
    local serverMessages = 0
    local serverCapabilities: Object = {}

    local function headers(): {[string]: {string}}
        local values = {accept = {"application/json, text/event-stream"}, ["content-type"] = {"application/json"}}
        if session then values["mcp-session-id"] = {session} end
        if version then values["mcp-protocol-version"] = {version} end
        return values
    end

    local function post(message: Object): any
        return await(http.request({method = "POST", url = endpoint, headers = headers(), body = json.encode(message)}))
    end

    local function send(message: Object)
        local response = post(message)
        response.body:close()
        assert(response.statusCode == 202, "MCP notification or response rejected (HTTP " .. tostring(response.statusCode) .. ")")
    end

    local function received(message: any, id: number): Object?
        assert(type(message) == "table" and message.jsonrpc == "2.0", "Invalid MCP JSON-RPC message")
        if message.method ~= nil then
            assert(type(message.method) == "string" and message.result == nil and message.error == nil, "Invalid MCP server request")
            serverMessages += 1
            assert(serverMessages <= MAX_MESSAGES, "MCP server message limit exceeded")
            if message.id ~= nil then
                assert(type(message.id) == "string" or type(message.id) == "number", "Invalid MCP server request ID")
                if message.method == "ping" then
                    send({jsonrpc = "2.0", id = message.id, result = {}})
                else
                    -- No sampling, elicitation, roots, or background capabilities
                    -- are advertised. Refuse unsupported requests explicitly.
                    send({jsonrpc = "2.0", id = message.id, error = {code = -32601, message = "Client method not supported"}})
                end
            end
            return nil
        end
        assert(message.id == id, "MCP response ID does not match the request")
        assert((message.result ~= nil) ~= (message.error ~= nil), "Invalid MCP response envelope")
        if message.error ~= nil then
            local failure = message.error
            assert(type(failure) == "table" and type(failure.code) == "number" and type(failure.message) == "string", "Invalid MCP error response")
            error("MCP error " .. tostring(failure.code) .. ": " .. string.sub(failure.message, 1, 1024))
        end
        assert(type(message.result) == "table", "MCP result must be an object")
        return message.result
    end

    local function readSSE(body: any, id: number): Object
        local bytes, messages, lines = 0, 0, 0
        local parts: {string} = {}
        local data: {string} = {}
        local skipLF = false
        local firstLine = true
        local function line(value: string): Object?
            lines += 1
            assert(lines <= 16384, "MCP event line limit exceeded")
            if firstLine then
                firstLine = false
                if string.sub(value, 1, 3) == "\239\187\191" then value = string.sub(value, 4) end
            end
            if value == "" then
                if #data == 0 then return nil end
                local payload = table.concat(data, "\n")
                data = {}
                if payload == "" then return nil end -- SSE reconnection priming.
                messages += 1
                assert(messages <= MAX_MESSAGES, "MCP event message limit exceeded")
                return received(json.decode(payload), id)
            end
            local colon = string.find(value, ":", 1, true)
            local field = if colon then string.sub(value, 1, colon - 1) else value
            if field == "data" then
                local content = if colon then string.sub(value, colon + 1) else ""
                if string.sub(content, 1, 1) == " " then content = string.sub(content, 2) end
                table.insert(data, content)
            end
            return nil
        end
        while true do
            local chunk = await(body:read(64 * 1024))
            if chunk.done then break end
            local value: string = chunk.data
            bytes += #value
            assert(bytes <= MAX_BYTES, "MCP response exceeds 2 MiB")
            local start = 1
            if skipLF and string.sub(value, 1, 1) == "\n" then start = 2 end
            if #value > 0 then skipLF = false end
            while start <= #value do
                local stop = string.find(value, "[\r\n]", start)
                if not stop then table.insert(parts, string.sub(value, start)); break end
                table.insert(parts, string.sub(value, start, stop - 1))
                local result = line(table.concat(parts))
                parts = {}
                if result then return result end
                start = stop + 1
                if string.sub(value, stop, stop) == "\r" then
                    if string.sub(value, start, start) == "\n" then start += 1
                    elseif start > #value then skipLF = true end
                end
            end
        end
        error("MCP stream ended before a response; the MCP client did not replay the request")
    end

    local function request(method: string, params: Object?): Object
        if string.sub(method, 1, 6) == "tools/" then
            assert(type(serverCapabilities.tools) == "table", "MCP server did not advertise tools support")
        end
        nextID += 1
        local id = nextID
        local response = post({jsonrpc = "2.0", id = id, method = method, params = params})
        local ok, result = pcall(function(): Object
            assert(response.statusCode == 200, "MCP " .. method .. " failed (HTTP " .. tostring(response.statusCode) .. ")")
            if method == "initialize" then
                local assigned = header(response.headers, "mcp-session-id")
                assert(assigned == nil or (#assigned > 0 and #assigned <= 4096 and not string.find(assigned, "[^\33-\126]")), "Invalid MCP session ID")
                session = assigned
            end
            local contentType = header(response.headers, "content-type") or ""
            local mediaType = string.lower(string.match(contentType, "^%s*([^;%s]+)") or "")
            if mediaType == "text/event-stream" then return readSSE(response.body, id) end
            assert(mediaType == "application/json", "MCP returned an unsupported content type")
            local value = received(json.decode(await(response.body:readAll(MAX_BYTES))), id)
            assert(value ~= nil, "MCP returned a notification instead of the response")
            return value
        end)
        response.body:close()
        if not ok then error(result, 0) end
        return result
    end

    local ok, result = pcall(function()
        local initialized = request("initialize", {
            protocolVersion = "2025-11-25", capabilities = {},
            clientInfo = {name = "Houston", version = "1.0"},
        })
        assert(type(initialized.protocolVersion) == "string" and SUPPORTED[initialized.protocolVersion], "MCP server selected an unsupported protocol version")
        assert(type(initialized.capabilities) == "table" and type(initialized.serverInfo) == "table", "Invalid MCP initialization result")
        serverCapabilities = initialized.capabilities
        version = initialized.protocolVersion
        send({jsonrpc = "2.0", method = "notifications/initialized"})
        return run({request = request})
    end)
    if session then
        -- Cleanup must never turn a confirmed mutation into an apparent failure.
        -- A server may decline explicit session termination with HTTP 405.
        pcall(function()
            local response = await(http.request({method = "DELETE", url = endpoint, headers = headers(), timeoutMs = 3000}))
            response.body:close()
        end)
    end
    if not ok then error(result, 0) end
    return result
end
-- End of the shared request layer.

return {withSession = withSession}
