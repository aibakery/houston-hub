-- Generated from shared/filesystem/common.luau; run go run ./tools/filesystemgen.
local M = {}
M.maxBytes = 256 * 1024 * 1024
M.maxMetadata = 4 * 1024 * 1024

function M.fail(code: string): never
	return volume.fail(code)
end

function M.status(status, body)
	if status >= 200 and status < 300 then return end
	if status == 401 then M.fail("authentication_failed") end
	if status == 403 then M.fail("permission_denied") end
	if status == 404 then M.fail("not_found") end
	if status == 409 then
		local ok, decoded = pcall(json.decode, body or "")
		local summary = ok and type(decoded) == "table" and decoded.error_summary
		if type(summary) == "string" and (string.sub(summary, 1, 15) == "path/not_found/" or string.sub(summary, 1, 22) == "path_lookup/not_found/") then M.fail("not_found") end
	end
	if status == 409 or status == 412 then M.fail("already_exists") end
	if status == 413 or status == 429 then M.fail("limit_exceeded") end
	M.fail("transfer_failed")
end

function M.readBody(response)
	local body = await(response.body:readAll(M.maxMetadata + 1))
	if #body > M.maxMetadata then M.fail("limit_exceeded") end
	return body
end

function M.decode(response, optional)
	local body = M.readBody(response)
	M.status(response.statusCode, body)
	if optional and (body == "" or body == "null") then return nil end
	local ok, decoded = pcall(json.decode, body)
	if not ok or type(decoded) ~= "table" then M.fail("transfer_failed") end
	return decoded
end

function M.headers(values: {[string]: any}?): {[string]: {string}}
	local result: {[string]: {string}} = {}
	for name, value in pairs(values or {}) do result[name] = {tostring(value)} end
	return result
end

function M.request(method, url, body, headers, publish)
	local request = {method = method, url = url, headers = M.headers(headers)}
	if body ~= nil then request.body = body end
	return await(if publish then volume.publish(request) else http.request(request))
end

function M.json(method, url, body, headers, publish, optional)
	headers = table.clone(headers or {})
	if body ~= nil then headers["Content-Type"] = "application/json"; body = json.encode(body) end
	return M.decode(M.request(method, url, body, headers, publish), optional)
end

function M.commit(callback: () -> any): any
	local ok, value = pcall(callback)
	if ok then return value end
	local code = type(value) == "table" and value.code
	if code and code ~= "connection_failed" and code ~= "transfer_failed" and code ~= "io_error" and code ~= "cancelled" and code ~= "deadline_exceeded" and code ~= "timeout" then error(value, 0) end
	return M.fail("commit_unknown")
end

function M.try(callback: () -> any): any
	local ok, value = pcall(callback)
	if ok then return value end
	if type(value) == "table" and value.code == "not_found" then return nil end
	error(value, 0)
end

function M.path(name)
	local root = volume.root()
	if type(root) ~= "string" then M.fail("invalid_argument") end
	if name == "." or name == "" then return root end
	return (if root == "/" then "" else root) .. "/" .. name
end

function M.base(name)
	return string.match(name, "([^/]+)$") or "."
end

function M.parent(name)
	return string.match(name, "^(.*)/[^/]+$") or "."
end

function M.components(name)
	local result = {}
	for value in string.gmatch(M.path(name), "[^/]+") do table.insert(result, value) end
	return result
end

function M.headerJSON(value)
	local encoded = json.encode(value)
	local parts = {}
	for _, rune in utf8.codes(encoded) do
		if rune < 127 then table.insert(parts, string.char(rune))
		elseif rune <= 65535 then table.insert(parts, string.format("\\u%04x", rune))
		else
			local high = math.floor((rune - 65536) / 1024) + 55296
			local low = (rune - 65536) % 1024 + 56320
			table.insert(parts, string.format("\\u%04x\\u%04x", high, low))
		end
	end
	return table.concat(parts)
end

function M.budget()
	local entries, bytes = 0, 0
	return function(entry)
		entries += 1; bytes += #json.encode(entry) + 1
		if entries > 10000 or bytes > M.maxMetadata then M.fail("limit_exceeded") end
	end
end

function M.modified(value)
	if type(value) ~= "string" then return 0 end
	local ys, ms, ds, hs, mins, secs = string.match(value, "^(%d%d%d%d)%-(%d%d)%-(%d%d)T(%d%d):(%d%d):(%d%d)")
	local y, m, d, h, minute, second = tonumber(ys), tonumber(ms), tonumber(ds), tonumber(hs), tonumber(mins), tonumber(secs)
	if not y or not m or not d or not h or not minute or not second or m < 1 or m > 12 or d < 1 or d > 31 or h > 23 or minute > 59 or second > 59 then return 0 end
	local sign, zoneH, zoneM = string.match(value, "([+-])(%d%d):(%d%d)$")
	local offset = 0
	if sign then offset = ((tonumber(zoneH) or 0) * 3600 + (tonumber(zoneM) or 0) * 60) * (if sign == "+" then 1 else -1)
	elseif string.sub(value, -1) ~= "Z" then return 0 end
	y -= if m <= 2 then 1 else 0
	local era = math.floor(y / 400)
	local yo = y - era * 400
	local shifted = m + (if m > 2 then -3 else 9)
	local day = era * 146097 + yo * 365 + math.floor(yo / 4) - math.floor(yo / 100) + math.floor((153 * shifted + 2) / 5) + d - 1 - 719468
	return math.max(0, day * 86400 + h * 3600 + minute * 60 + second - offset)
end

function M.copy(response, outputPath)
	local output = fs.open(outputPath, "w")
	local bytes = await(output:write(response.body))
	await(output:close())
	return bytes
end

function M.range(response, offset: number): boolean
	if offset > 0 and response.statusCode == 416 then response.body:close(); return false end
	if response.statusCode == 200 and offset == 0 then return true end
	if response.statusCode ~= 206 then
		if response.statusCode < 200 or response.statusCode >= 300 then M.decode(response, true) else response.body:close() end
		return M.fail("transfer_failed")
	end
	local values = response.headers["content-range"]
	local first: string?, last: string?, total: string? = nil, nil, nil
	if values and #values == 1 then first, last, total = string.match(values[1], "^bytes (%d+)%-(%d+)/(%d+)$") end
	local start, finish, length = tonumber(first), tonumber(last), tonumber(total)
	if start ~= offset or not finish or not length or finish < offset or finish >= length or length > 9007199254740991 then
		response.body:close(); return M.fail("transfer_failed")
	end
	return true
end

function M.chunk(input, maximum)
	local parts, size = {}, 0
	while size < maximum do
		local value = await(input:read(maximum - size))
		if value.done then return table.concat(parts), true end
		if type(value.data) ~= "string" or #value.data == 0 then M.fail("transfer_failed") end
		table.insert(parts, value.data); size += #value.data
	end
	return table.concat(parts), false
end

function M.changed(resolve, name, parentId, fileId)
	if resolve(M.parent(name)).id ~= parentId then M.fail("permission_denied") end
	local current = M.try(function() return resolve(name) end)
	if (current and current.id or "") ~= fileId then M.fail("permission_denied") end
end

return M
