-- Generated from shared/filesystem/gdrive.luau; run go run ./tools/filesystemgen.
local C = require("lib/filesystem/common.luau")
local API = "https://www.googleapis.com/drive/v3"
local FOLDER = "application/vnd.google-apps.folder"
local SHORTCUT = "application/vnd.google-apps.shortcut"

local function literal(value)
	return "'" .. string.gsub(string.gsub(value, "\\", "\\\\"), "'", "\\'") .. "'"
end

local function entry(item)
	return {name = item.name, kind = if item.mimeType == FOLDER then "directory" elseif item.mimeType == SHORTCUT then "symlink" else "file", size = tonumber(item.size) or 0, modifiedAt = C.modified(item.modifiedTime), version = item.version}
end

local function children(id: string, name: string?)
	local query = literal(id) .. " in parents and trashed = false"
	if name then query ..= " and name = " .. literal(name) end
	local endpoint = API .. "/files?q=" .. url.encode(query) .. "&pageSize=1000&fields=" .. url.encode("nextPageToken,incompleteSearch,files(id,name,mimeType,size,modifiedTime,version,parents)") .. "&supportsAllDrives=true&includeItemsFromAllDrives=true"
	local nextPage, result, seen, charge = endpoint, {}, {}, C.budget()
	for _ = 1, 100 do
		local page = C.json("GET", nextPage)
		if type(page.files) ~= "table" or page.incompleteSearch == true then C.fail("transfer_failed") end
		for _, item in page.files do charge(entry(item)); table.insert(result, item) end
		local token = page.nextPageToken
		if not token or token == "" then return result end
		if type(token) ~= "string" or #token > 4096 then C.fail("limit_exceeded") end
		if seen[token] then C.fail("transfer_failed") end
		seen[token] = true; nextPage = endpoint .. "&pageToken=" .. url.encode(token)
	end
	return C.fail("limit_exceeded")
end

local function resolve(name)
	local current: any = {id = "root", name = ".", mimeType = FOLDER}
	for _, component in C.components(name) do
		if current.mimeType ~= FOLDER then C.fail("not_found") end
		local found = nil
		for _, item in children(current.id, component) do
			if item.name == component then
				if found then C.fail("already_exists") end
				found = item
			end
		end
		if not found then C.fail("not_found") end
		if type(found.id) ~= "string" or found.id == "" or found.mimeType == SHORTCUT then C.fail("unsupported") end
		current = found
	end
	return current
end

return {
	capabilities = function() return {seek = true, atomicReplace = true, uploadSizeRequired = false} end,
	stat = function(name) return entry(resolve(name)) end,
	list = function(name)
		local current = resolve(name)
		if current.mimeType ~= FOLDER then C.fail("invalid_argument") end
		local result = {}
		for _, item in children(current.id) do table.insert(result, entry(item)) end
		return result
	end,
	read = function(name, offset, output)
		local item = resolve(name)
		if string.sub(item.mimeType or "", 1, 28) == "application/vnd.google-apps." then C.fail("unsupported") end
		local response = C.request("GET", API .. "/files/" .. url.segment(item.id) .. "?alt=media", nil, if offset > 0 then {Range = "bytes=" .. tostring(offset) .. "-"} else nil)
		if not C.range(response, offset) then return 0 end
		return C.copy(response, output)
	end,
	upload = function(name, inputPath, _, overwrite)
		local parent = resolve(C.parent(name))
		if parent.mimeType ~= FOLDER then C.fail("invalid_argument") end
		local existing = C.try(function() return resolve(name) end)
		if existing and not overwrite then C.fail("already_exists") end
		if existing and string.sub(existing.mimeType or "", 1, 28) == "application/vnd.google-apps." then C.fail("unsupported") end
		local method, suffix = "POST", ""
		local metadata = {name = C.base(name)}
		if existing then method, suffix = "PATCH", "/" .. url.segment(existing.id) else metadata.parents = {parent.id} end
		local response = C.request(method, "https://www.googleapis.com/upload/drive/v3/files" .. suffix .. "?uploadType=resumable&supportsAllDrives=true&fields=id,name,size", json.encode(metadata), {["Content-Type"] = "application/json", ["X-Upload-Content-Type"] = "application/octet-stream"})
		local location = response.headers.location
		C.decode(response, true)
		local session = location and location[1]
		if type(session) ~= "string" or string.sub(session, 1, 27) ~= "https://www.googleapis.com/" then C.fail("permission_denied") end
		local input = stream.reader(fs.open(inputPath, "r"))
		local part = await(input:chunk(1024 * 1024))
		local bytes = 0
		while true do
			local nextPart = nil
			local done = part.done
			if not done then
				nextPart = await(input:chunk(1024 * 1024))
				done = nextPart.size == 0 and nextPart.done
				if done then nextPart.reader:close() end
			end
			if done then
				input:close()
				local total = bytes + part.size
				local range = if part.size == 0 then "bytes */0" else string.format("bytes %d-%d/%d", bytes, total - 1, total)
				return {bytes = total, commit = function()
					C.changed(resolve, name, parent.id, if existing then existing.id else "")
					return C.commit(function()
						local final = C.request("PUT", session, part.reader, {["Content-Type"] = "application/octet-stream", ["Content-Length"] = tostring(part.size), ["Content-Range"] = range}, true)
						if final.statusCode ~= 200 and final.statusCode ~= 201 then final.body:close(); C.fail("commit_unknown") end
						local receipt = C.decode(final)
						if type(receipt.id) ~= "string" or receipt.id == "" or receipt.name ~= C.base(name) or tonumber(receipt.size) ~= total or existing and receipt.id ~= existing.id then C.fail("commit_unknown") end
						return total
					end)
				end}
			end
			local progress = C.request("PUT", session, part.reader, {["Content-Type"] = "application/octet-stream", ["Content-Length"] = tostring(part.size), ["Content-Range"] = string.format("bytes %d-%d/*", bytes, bytes + part.size - 1)})
			local acknowledged = progress.headers.range
			if progress.statusCode ~= 308 or not acknowledged or acknowledged[1] ~= string.format("bytes=0-%d", bytes + part.size - 1) then progress.body:close(); C.fail("transfer_failed") end
			progress.body:close()
			bytes += part.size; part = nextPart
		end
	end,
	mkdir = function(name)
		if C.try(function() return resolve(name) end) then C.fail("already_exists") end
		local parent = resolve(C.parent(name))
		if parent.mimeType ~= FOLDER then C.fail("invalid_argument") end
		return {commit = function()
			C.changed(resolve, name, parent.id, "")
			return C.commit(function()
				local result = C.json("POST", API .. "/files?supportsAllDrives=true", {name = C.base(name), mimeType = FOLDER, parents = {parent.id}}, nil, true)
				if type(result.id) ~= "string" or result.id == "" or result.name ~= C.base(name) or result.mimeType ~= FOLDER then C.fail("commit_unknown") end
				return true
			end)
		end}
	end,
	rename = function(from, to)
		local item = resolve(from)
		if C.try(function() return resolve(to) end) then C.fail("already_exists") end
		local parent = resolve(C.parent(to))
		if parent.mimeType ~= FOLDER then C.fail("invalid_argument") end
		local target = API .. "/files/" .. url.segment(item.id) .. "?supportsAllDrives=true&addParents=" .. url.encode(parent.id)
		if item.parents and #item.parents > 0 then target ..= "&removeParents=" .. url.encode(table.concat(item.parents, ",")) end
		return {commit = function()
			local current = resolve(from)
			if current.id ~= item.id or current.mimeType ~= item.mimeType then C.fail("permission_denied") end
			C.changed(resolve, to, parent.id, "")
			return C.commit(function()
				local result = C.json("PATCH", target, {name = C.base(to)}, nil, true)
				if result.id ~= item.id or result.name ~= C.base(to) then C.fail("commit_unknown") end
				return true
			end)
		end}
	end,
	remove = function(name)
		local item = resolve(name)
		if item.mimeType == FOLDER then C.fail("unsupported") end
		return {commit = function()
			local current = resolve(name)
			if current.id ~= item.id or current.mimeType ~= item.mimeType then C.fail("permission_denied") end
			return C.commit(function()
				local response = C.request("DELETE", API .. "/files/" .. url.segment(item.id) .. "?supportsAllDrives=true", nil, nil, true)
				if response.statusCode >= 200 and response.statusCode < 300 and response.statusCode ~= 204 then response.body:close(); C.fail("commit_unknown") end
				C.decode(response, true); return true
			end)
		end}
	end,
}
