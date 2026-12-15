-- Generated from shared/filesystem/graph.luau; run go run ./tools/filesystemgen.
local C = require("lib/filesystem/common.luau")
return function(drive: string?)
local API = "https://graph.microsoft.com/v1.0/" .. (if drive and drive ~= "" then "drives/" .. url.segment(drive) else "me/drive")

local function entry(item)
	return {name = item.name, kind = if item.remoteItem then "symlink" elseif item.folder then "directory" else "file", size = item.size or 0, modifiedAt = C.modified(item.lastModifiedDateTime), version = item.eTag}
end

local function resolve(name)
	local item = C.json("GET", API .. "/root")
	if type(item.id) ~= "string" or item.id == "" or item.remoteItem then C.fail("unsupported") end
	local parts = C.components(name)
	if #parts == 0 then item.name = "."; return item end
	for _, part in parts do
		if not item.folder then C.fail("not_found") end
		item = C.json("GET", API .. "/items/" .. url.segment(item.id) .. ":/" .. url.segment(part) .. ":")
		if type(item.id) ~= "string" or item.id == "" or item.remoteItem then C.fail("unsupported") end
	end
	return item
end

local function signed(value: any): string
	if type(value) ~= "string" then return C.fail("permission_denied") end
	local host = string.match(value, "^https://([^/?#]+)[/?]")
	if not host or string.find(host, "[@:]", 1) then return C.fail("permission_denied") end
	host = string.lower(host)
	if host == "my.microsoftpersonalcontent.com" then return value end
	for _, suffix in {".sharepoint.com", ".files.1drv.com", ".livefilestore.com", ".svc.ms", ".up.1drv.com"} do
		if string.sub(host, -#suffix) == suffix then return value end
	end
	return C.fail("permission_denied")
end

local function guarded(method, item, body, verify)
	if type(item.eTag) ~= "string" or item.eTag == "" then C.fail("transfer_failed") end
	return {commit = function()
		verify()
		return C.commit(function()
			local result = C.json(method, API .. "/items/" .. url.segment(item.id), body, {["If-Match"] = item.eTag}, true, true)
			if method == "PATCH" and (not result or result.id ~= item.id or result.name ~= body.name) then C.fail("commit_unknown") end
			return true
		end)
	end}
end

return {
	capabilities = function() return {seek = true, atomicReplace = true, uploadSizeRequired = true} end,
	stat = function(name) return entry(resolve(name)) end,
	list = function(name)
		local item = resolve(name)
		if not item.folder then C.fail("invalid_argument") end
		local nextPage = API .. "/items/" .. url.segment(item.id) .. "/children?$top=1000"
		local result, seen, charge = {}, {}, C.budget()
		for _ = 1, 100 do
			if seen[nextPage] then C.fail("transfer_failed") end
			seen[nextPage] = true
			local page = C.json("GET", nextPage)
			if type(page.value) ~= "table" then C.fail("transfer_failed") end
			for _, child in page.value do local value = entry(child); charge(value); table.insert(result, value) end
			nextPage = page["@odata.nextLink"]
			if not nextPage or nextPage == "" then return result end
			if type(nextPage) ~= "string" or #nextPage > 4096 then C.fail("limit_exceeded") end
			if string.sub(nextPage, 1, #API + 1) ~= API .. "/" then C.fail("permission_denied") end
		end
		return C.fail("limit_exceeded")
	end,
	read = function(name, offset, output)
		local item = resolve(name)
		local source = signed(item["@microsoft.graph.downloadUrl"])
		local response = C.request("GET", source, nil, if offset > 0 then {Range = "bytes=" .. tostring(offset) .. "-"} else nil)
		if not C.range(response, offset) then return 0 end
		return C.copy(response, output)
	end,
	upload = function(name, inputPath, total, overwrite)
		if type(total) ~= "number" or total < 0 or total > C.maxBytes then C.fail("invalid_argument") end
		local parent = resolve(C.parent(name))
		if not parent.folder then C.fail("invalid_argument") end
		local existing = C.try(function() return resolve(name) end)
		if existing and not overwrite then C.fail("already_exists") end
		if existing and existing.folder then C.fail("invalid_argument") end
		local target = API .. "/items/" .. url.segment(parent.id) .. ":/" .. url.segment(C.base(name)) .. ":"
		local function checkDestination() C.changed(resolve, name, parent.id, if existing then existing.id else "") end
		local function receipt(response)
			if response.statusCode ~= 200 and response.statusCode ~= 201 then response.body:close(); C.fail("commit_unknown") end
			local item = C.decode(response)
			if type(item.id) ~= "string" or item.id == "" or item.name ~= C.base(name) or item.size ~= total then C.fail("commit_unknown") end
			return total
		end
		if total == 0 then
			return {bytes = 0, commit = function()
				checkDestination()
				return C.commit(function() return receipt(C.request("PUT", target .. "/content", "", {["Content-Type"] = "application/octet-stream"}, true)) end)
			end}
		end
		local session = C.json("POST", target .. "/createUploadSession", {item = {["@microsoft.graph.conflictBehavior"] = if overwrite then "replace" else "fail"}})
		local uploadURL = signed(session.uploadUrl)
		local function abort() pcall(function() local response = C.request("DELETE", uploadURL); response.body:close() end) end
		local function source(offset, length)
			local input = fs.open(inputPath, "r")
			await(input:seek(offset, "start"))
			return stream.reader(input):limit(length)
		end
		local ok, prepared = pcall(function(): any
			local offset = 0
			while offset < total do
				local wanted = math.min(10 * 320 * 1024, total - offset)
				local extra = {["Content-Type"] = "application/octet-stream", ["Content-Length"] = tostring(wanted), ["Content-Range"] = string.format("bytes %d-%d/%d", offset, offset + wanted - 1, total)}
				if offset + wanted == total then
					return {bytes = total, abort = abort, commit = function()
						checkDestination()
						return C.commit(function() return receipt(C.request("PUT", uploadURL, source(offset, wanted), extra, true)) end)
					end}
				end
				local response = C.request("PUT", uploadURL, source(offset, wanted), extra)
				if response.statusCode ~= 202 then response.body:close(); C.fail("transfer_failed") end
				local progress = C.decode(response)
				if type(progress.nextExpectedRanges) ~= "table" or #progress.nextExpectedRanges ~= 1 or progress.nextExpectedRanges[1] ~= tostring(offset + wanted) .. "-" then C.fail("transfer_failed") end
				offset += wanted
			end
			return C.fail("transfer_failed")
		end)
		if not ok then abort(); error(prepared, 0) end
		return prepared
	end,
	mkdir = function(name)
		local parent = resolve(C.parent(name))
		if not parent.folder then C.fail("invalid_argument") end
		return {commit = function()
			C.changed(resolve, name, parent.id, "")
			return C.commit(function()
				local item = C.json("POST", API .. "/items/" .. url.segment(parent.id) .. "/children", {name = C.base(name), folder = json.decode("{}"), ["@microsoft.graph.conflictBehavior"] = "fail"}, nil, true)
				if type(item.id) ~= "string" or item.id == "" or item.name ~= C.base(name) or not item.folder then C.fail("commit_unknown") end
				return true
			end)
		end}
	end,
	rename = function(from, to)
		local item = resolve(from)
		if C.try(function() return resolve(to) end) then C.fail("already_exists") end
		local parent = resolve(C.parent(to))
		if not parent.folder then C.fail("invalid_argument") end
		return guarded("PATCH", item, {name = C.base(to), parentReference = {id = parent.id}, ["@microsoft.graph.conflictBehavior"] = "fail"}, function()
			if resolve(from).id ~= item.id then C.fail("permission_denied") end
			C.changed(resolve, to, parent.id, "")
		end)
	end,
	remove = function(name)
		local item = resolve(name)
		if item.folder then C.fail("unsupported") end
		return guarded("DELETE", item, nil, function() if resolve(name).id ~= item.id then C.fail("permission_denied") end end)
	end,
}

end
