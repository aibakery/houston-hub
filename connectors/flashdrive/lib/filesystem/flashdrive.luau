-- Generated from shared/filesystem/flashdrive.luau; run go run ./tools/filesystemgen.
local C = require("lib/filesystem/common.luau")
local API = "https://api.flashdrive.space/v1/drives/" .. url.segment(config.drive_id)
local sequence = 0
local function identity() sequence += 1; return volume.requestId() .. "-" .. tostring(sequence) end
local function headers(revision: string?)
	local result = {["Flashdrive-Client"] = "houston/1.0.0", ["Flashdrive-Write-Protocol"] = "server-v1", ["Idempotency-Key"] = identity(), ["Content-Type"] = "application/json"}
	if revision then result["If-Match"] = '"' .. revision .. '"' end
	return result
end
local function get(route) return C.json("GET", API .. route, nil, {["Flashdrive-Client"] = "houston/1.0.0"}) end
local function mutate(method: string, route: string, body: any?, revision: string?, publish: boolean?): any
	local response = C.request(method, API .. route, if body then json.encode(body) else nil, headers(revision), publish)
	if method == "DELETE" and string.sub(route, 1, 9) == "/folders/" and response.statusCode == 204 then response.body:close(); return {success = true} end
	return C.decode(response)
end
local function entry(item: any)
	return {name = if item.directory then item.name else item.filename, kind = if item.directory then "directory" else "file", size = item.size_bytes or 0, modifiedAt = C.modified(item.updated_at), version = if item.directory then item.version else item.latest_revision}
end
local function children(id)
	local result, charge = {}, C.budget()
	for _, kind in {"folders", "files"} do
		local base = "/" .. kind .. "?limit=50"
		if kind == "files" then base ..= "&folder_id=" .. url.encode(id) elseif id ~= "root" then base ..= "&parent_folder_id=" .. url.encode(id) end
		local cursor, seen, complete = "", {}, false
		for _ = 1, 100 do
			local page = get(base .. (if cursor == "" then "" else "&cursor=" .. url.encode(cursor)))
			if type(page.data) ~= "table" then C.fail("transfer_failed") end
			for _, item in page.data do
				item.directory = kind == "folders"; item.id = item.id or item.document_id; item.latest_revision = item.latest_revision or item.revision
				if type(item.id) ~= "string" or item.id == "" then C.fail("transfer_failed") end
				charge(entry(item)); table.insert(result, item)
			end
			cursor = page.next_cursor or ""
			if cursor == "" then if page.complete == false then C.fail("transfer_failed") end; complete = true; break end
			if type(cursor) ~= "string" or #cursor > 4096 then C.fail("limit_exceeded") end
			if seen[cursor] then C.fail("transfer_failed") end; seen[cursor] = true
		end
		if not complete then C.fail("limit_exceeded") end
	end
	return result
end
local function resolve(name)
	local current: any = {id = "root", name = ".", directory = true}
	for _, part in C.components(name) do
		if not current.directory then C.fail("not_found") end
		local found = nil
		for _, child in children(current.id) do
			if entry(child).name == part then if found then C.fail("already_exists") end; found = child end
		end
		if not found then C.fail("not_found") end; current = found
	end
	return current
end
local function signed(value)
	if type(value) ~= "string" or string.sub(value, 1, #"https://storage.flashdrive.space/") ~= "https://storage.flashdrive.space/" then C.fail("permission_denied") end
	return value
end
local function transferHeaders(values: {[string]: string}?, size: number, digest: string?)
	local result = {["content-type"] = "application/octet-stream"}
	for key, value in pairs(values or {}) do
		local lower = string.lower(key)
		if lower ~= "content-type" and lower ~= "content-length" and not (digest and lower == "content-md5") then C.fail("permission_denied") end
		result[lower] = value
	end
	result["content-length"] = tostring(size)
	if digest then result["content-md5"] = digest end
	return result
end
local function source(path, offset, size)
	local input = fs.open(path, "r")
	await(input:seek(offset, "start"))
	return stream.reader(input):limit(size)
end
local function multipart(route: string, input: string, total: number)
	local endpoint = route .. "/multipart"
	local state = mutate("POST", endpoint, {action = "begin"})
	local size, count = state.part_size, state.part_count
	if type(size) ~= "number" or size <= 0 or size > C.maxBytes or type(count) ~= "number" or count < 1 or count > 10000 or count ~= math.ceil(total / size) then C.fail("transfer_failed") end
	for number = 1, count do
		local offset = (number - 1) * size
		local length = math.min(size, total - offset)
		local digest = await(sha.md5(source(input, offset, length), {encoding = "base64"}))
		local targets = mutate("POST", endpoint, {action = "parts", parts = {{part_number = number, md5 = digest}}})
		if type(targets.parts) ~= "table" or #targets.parts ~= 1 then C.fail("transfer_failed") end
		local target = targets.parts[1]
		if target.part_number ~= number or target.size_bytes ~= length then C.fail("transfer_failed") end
		C.decode(C.request("PUT", signed(target.url), source(input, offset, length), transferHeaders(target.headers, length, digest)), true)
	end
	state = mutate("POST", endpoint, {action = "complete"})
	for _ = 1, 200 do
		if state.state == "verified" then if state.verified_bytes ~= total then C.fail("transfer_failed") end; return end
		state = mutate("POST", endpoint, {action = "verify"})
		if state.state ~= "verified" then await(volume.sleep(250)) end
	end
	C.fail("transfer_failed")
end
local function confirms(receipt: any, id: string)
	if type(receipt.operation_id) ~= "string" or receipt.operation_id == "" then return false end
	for _, item in receipt.documents or {} do if item.id == id and type(item.revision) == "string" and item.revision ~= "" then return true end end
	return false
end
local function waitDocument(id: string, ready: ((any) -> boolean)?, deleted: boolean)
	for _ = 1, 200 do
		local ok, item = pcall(function() return get("/documents/" .. url.segment(id)) end)
		if not ok then if deleted and type(item) == "table" and item.code == "not_found" then return true end; C.fail("commit_unknown") end
		if not deleted and item.id == id and ready and ready(item) then return true end
		await(volume.sleep(250))
	end
	return C.fail("commit_unknown")
end
return {
	capabilities = function() return {seek = true, atomicReplace = true, uploadSizeRequired = true} end,
	stat = function(name) return entry(resolve(name)) end,
	list = function(name) local item = resolve(name); if not item.directory then C.fail("invalid_argument") end; local result = {}; for _, child in children(item.id) do table.insert(result, entry(child)) end; return result end,
	read = function(name, offset, output)
		local item = resolve(name)
		if item.directory then C.fail("invalid_argument") end
		if type(item.latest_revision) ~= "string" or item.latest_revision == "" then C.fail("transfer_failed") end
		local h = {["If-Match"] = '"' .. item.latest_revision .. '"', ["Flashdrive-Client"] = "houston/1.0.0"}
		if offset > 0 then h.Range = "bytes=" .. tostring(offset) .. "-" end
		local response = C.request("GET", API .. "/documents/" .. url.segment(item.id) .. "/source", nil, h)
		if not C.range(response, offset) then return 0 end
		return C.copy(response, output)
	end,
	upload = function(name, input, total, overwrite)
		if type(total) ~= "number" or total < 0 or total > C.maxBytes then C.fail("invalid_argument") end
		local hash = await(sha.sha256(fs.open(input, "r")))
		local parent = resolve(C.parent(name)); if not parent.directory then C.fail("invalid_argument") end
		local existing = C.try(function() return resolve(name) end)
		if existing and not overwrite then C.fail("already_exists") end
		local body = {filename = C.base(name), external_id = identity(), format = "file", size_bytes = total, sha256 = hash}
		if parent.id ~= "root" then body.folder_id = parent.id end
		if existing then
			if existing.directory then C.fail("invalid_argument") end
			local details = get("/documents/" .. url.segment(existing.id))
			if details.id ~= existing.id or type(details.latest_revision) ~= "string" or details.latest_revision == "" or type(details.external_id) ~= "string" or details.external_id == "" then C.fail("transfer_failed") end
			body.external_id = details.external_id; body.document_id = details.id; body.expected_revision = details.latest_revision
			body.base_content_revision = if details.content_revision and details.content_revision ~= "" then details.content_revision else details.latest_revision
			local metadata = json.decode("{}")
			for key, value in details.metadata or {} do if string.sub(key, 1, 6) ~= "media." and string.sub(key, 1, 6) ~= "index." then metadata[key] = value end end
			if details.metadata and details.metadata["media.kind"] and type(metadata.tags) == "string" then local tags = {}; for tag in string.gmatch(metadata.tags, "[^,]+") do local value = string.match(tag, "^%s*(.-)%s*$"); if value ~= "" then table.insert(tags, value) end end; metadata.tags = tags end
			body.metadata = metadata
		end
		local prepared = mutate("POST", "/uploads", body)
		if type(prepared.id) ~= "string" or prepared.id == "" then C.fail("transfer_failed") end
		local route = "/uploads/" .. url.segment(prepared.id)
		local transfer = mutate("POST", route .. "/transfer", json.decode("{}"))
		if transfer.transport == "multipart" then multipart(route, input, total)
		elseif transfer.transport == "direct" then C.decode(C.request("PUT", signed(transfer.url), source(input, 0, total), transferHeaders(transfer.headers, total)), true)
		elseif transfer.transport == "proxy" then local h = headers(); h["Content-Type"] = "application/octet-stream"; h["Content-Length"] = tostring(total); C.decode(C.request("PUT", API .. route .. "/content", source(input, 0, total), h), true)
		else C.fail("unsupported") end
		return {bytes = total, commit = function()
			C.changed(resolve, name, parent.id, if existing then existing.id else "")
			return C.commit(function()
				local completion = json.decode("{}"); if transfer.transport ~= "proxy" then completion.transport = "direct" end
				local status = mutate("POST", route .. "/complete", completion, nil, true)
				for _ = 1, 200 do
					if status.state == "accepted" then
						local final = status.finalization or {}
						if (final.outcome == "committed" and type(final.committed_revision) == "string" and final.committed_revision ~= "") or ((not final.outcome or final.outcome == "") and type(status.committed_revision) == "string" and status.committed_revision ~= "") then return total end
						C.fail("commit_unknown")
					end
					if status.state == "failed" or status.state == "rejected" then C.fail("commit_unknown") end
					await(volume.sleep(250)); status = get(route)
				end
				return C.fail("commit_unknown")
			end)
		end}
	end,
	mkdir = function(name)
		local parent = resolve(C.parent(name)); if not parent.directory then C.fail("invalid_argument") end
		local body = {name = C.base(name)}; if parent.id ~= "root" then body.parent_folder_id = parent.id end
		return {commit = function()
			C.changed(resolve, name, parent.id, "")
			return C.commit(function() local receipt = mutate("POST", "/folders", body, nil, true); if type(receipt.id) ~= "string" or receipt.id == "" or receipt.name ~= C.base(name) then C.fail("commit_unknown") end; return true end)
		end}
	end,
	rename = function(from, to)
		local item = resolve(from); if C.try(function() return resolve(to) end) then C.fail("already_exists") end
		local parent = resolve(C.parent(to)); if not parent.directory then C.fail("invalid_argument") end
		local revision = if item.directory then item.version else item.latest_revision
		if type(revision) ~= "string" or revision == "" then C.fail("transfer_failed") end
		local body = {}; body[if item.directory then "name" else "filename"] = C.base(to); body[if item.directory then "parent_folder_id" else "folder_id"] = if parent.id == "root" then json.decode("null") else parent.id
		return {commit = function()
			local current = resolve(from)
			if current.id ~= item.id or current.directory ~= item.directory then C.fail("permission_denied") end
			C.changed(resolve, to, parent.id, "")
			return C.commit(function()
			local receipt = mutate("PATCH", (if item.directory then "/folders/" else "/documents/") .. url.segment(item.id), body, revision, true)
			if item.directory then if receipt.id ~= item.id or type(receipt.version) ~= "string" or receipt.version == "" then C.fail("commit_unknown") end; return true end
			if not confirms(receipt, item.id) then C.fail("commit_unknown") end
			return waitDocument(item.id, function(current) return current.filename == C.base(to) and (if type(current.folder_id) == "string" and current.folder_id ~= "" then current.folder_id else "root") == parent.id end, false)
		end) end}
	end,
	remove = function(name)
		local item = resolve(name); local revision = if item.directory then item.version else item.latest_revision
		if type(revision) ~= "string" or revision == "" then C.fail("transfer_failed") end
		if item.directory and #children(item.id) > 0 then C.fail("permission_denied") end
		return {commit = function()
			local current = resolve(name)
			if current.id ~= item.id or current.directory ~= item.directory then C.fail("permission_denied") end
			if item.directory and #children(item.id) > 0 then C.fail("permission_denied") end
			return C.commit(function()
			local receipt = mutate("DELETE", (if item.directory then "/folders/" else "/documents/") .. url.segment(item.id), nil, revision, true)
			if item.directory then if receipt.success ~= true then C.fail("commit_unknown") end; return true end
			if not confirms(receipt, item.id) then C.fail("commit_unknown") end
			return waitDocument(item.id, nil, true)
		end) end}
	end,
}
