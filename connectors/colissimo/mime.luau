-- SLS returns small printable documents as multipart/mixed. Limit the whole
-- response to 8 MiB and parts to 8; preserve attachment bytes exactly.
local function header(headers: {[string]: {string}}, name: string): string
	for key, values in headers do
		if string.lower(key) == name then return values[1] or "" end
	end
	return ""
end

local function parse(contentType: string, body: string): {any}
	local boundary = string.match(contentType, '[Bb][Oo][Uu][Nn][Dd][Aa][Rr][Yy]%s*=%s*"([^"]+)"')
		or string.match(contentType, "[Bb][Oo][Uu][Nn][Dd][Aa][Rr][Yy]%s*=%s*([^;%s]+)")
	assert(boundary and #boundary <= 200 and not string.find(boundary, "[\r\n]"), "Colissimo returned an invalid MIME boundary")
	local marker = "--" .. boundary
	local position = string.find(body, marker, 1, true)
	assert(position and (position == 1 or string.sub(body, position - 2, position - 1) == "\r\n"), "Colissimo returned malformed multipart data")
	local parts = {}
	while position do
		local start = position + #marker
		if string.sub(body, start, start + 1) == "--" then return parts end
		assert(string.sub(body, start, start + 1) == "\r\n", "Colissimo returned malformed MIME delimiter")
		local split = string.find(body, "\r\n\r\n", start + 2, true)
		assert(split and split - start <= 16384, "Colissimo returned malformed MIME headers")
		local headers = {}
		for line in string.gmatch(string.sub(body, start + 2, split - 1), "[^\r\n]+") do
			local name, value = string.match(line, "^([^:]+):%s*(.-)%s*$")
			assert(name and value, "Colissimo returned malformed MIME header")
			headers[string.lower(name)] = {value}
		end
		local nextPosition = string.find(body, "\r\n" .. marker, split + 4, true)
		while nextPosition do
			local suffix = string.sub(body, nextPosition + 2 + #marker, nextPosition + 3 + #marker)
			if suffix == "\r\n" or suffix == "--" then break end
			nextPosition = string.find(body, "\r\n" .. marker, nextPosition + 2 + #marker, true)
		end
		assert(nextPosition, "Colissimo returned truncated MIME data")
		local bytes = string.sub(body, split + 4, nextPosition - 1)
		local encoding = string.lower(header(headers, "content-transfer-encoding"))
		assert(encoding == "" or encoding == "binary" or encoding == "8bit" or encoding == "base64", "Unsupported Colissimo attachment encoding")
		if encoding == "base64" then bytes = base64.decode((string.gsub(bytes, "%s", ""))) end
		local id = header(headers, "content-id")
		id = string.gsub(id, "^<", "")
		id = string.gsub(id, ">$", "")
		if id == "" then id = string.match(header(headers, "content-disposition"), 'name="([^"]+)"') or "" end
		table.insert(parts, {id = id, contentType = header(headers, "content-type"), body = bytes})
		assert(#parts <= 8, "Colissimo returned too many attachments")
		position = nextPosition + 2
	end
	error("Colissimo returned incomplete multipart data")
end
return {parse = parse, header = header}
