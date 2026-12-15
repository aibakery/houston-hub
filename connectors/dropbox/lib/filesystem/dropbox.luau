-- Generated from shared/filesystem/dropbox.luau; run go run ./tools/filesystemgen.
local C = require("lib/filesystem/common.luau")
local API = "https://api.dropboxapi.com/2/files/"
local CONTENT = "https://content.dropboxapi.com/2/files/"
local root, changed = nil, false

local function check(response)
	if changed then C.fail("root_changed") end
	if response.statusCode == 422 then
		local body = C.readBody(response)
		local ok, failure = pcall(json.decode, body)
		local tag = ok and type(failure) == "table" and type(failure.error) == "table" and failure.error[".tag"]
		if tag == "invalid_root" then changed = true; C.fail("root_changed") end
		if tag == "no_permission" then C.fail("permission_denied") end
		C.fail("transfer_failed")
	end
	return response
end

local function headers(values: {[string]: string}?): {[string]: string}
	if changed or not root then C.fail("root_changed") end
	local result: {[string]: string} = values or {}
	result["Dropbox-API-Path-Root"] = root
	return result
end

local function path(name)
	local value = C.path(name)
	return if value == "/" then "" else value
end

local function rpc(operation, value, publish, optional)
	return C.decode(check(C.request("POST", API .. operation, json.encode(value), headers({["Content-Type"] = "application/json"}), publish)), optional)
end

local function content(operation, argument, body, publish, optional, length: number?)
	local extra = headers({["Content-Type"] = "application/octet-stream", ["Dropbox-API-Arg"] = C.headerJSON(argument)})
	if type(body) == "string" then extra["Content-Length"] = tostring(#body)
	elseif length ~= nil then extra["Content-Length"] = tostring(length) end
	return C.decode(check(C.request("POST", CONTENT .. operation, body, extra, publish)), optional)
end

local function entry(item)
	if type(item) ~= "table" or item[".tag"] ~= "file" and item[".tag"] ~= "folder" then C.fail("transfer_failed") end
	return {name = item.name, kind = if item[".tag"] == "folder" then "directory" else "file", size = item.size or 0, modifiedAt = C.modified(item.server_modified), version = item.rev}
end

local function stat(name)
	if changed then C.fail("root_changed") end
	if path(name) == "" then return {name = ".", kind = "directory", size = 0} end
	return entry(rpc("get_metadata", {path = path(name)}))
end

local function mutation(operation, value, expected)
	return {commit = function()
		return C.commit(function()
			local result = rpc(operation, value, true)
			if type(result.metadata) ~= "table" or result.metadata.name ~= expected then C.fail("commit_unknown") end
			entry(result.metadata)
			return true
		end)
	end}
end

return {
	capabilities = function()
		local facts: {[string]: string} = auth.facts or {}
		if type(facts.account_id) ~= "string" or facts.account_id == "" or type(facts.root_namespace_id) ~= "string" or not string.match(facts.root_namespace_id, "^[-_0-9a-zA-Z:]+$") then C.fail("root_changed") end
		local account = C.json("POST", "https://api.dropboxapi.com/2/users/get_current_account")
		if type(account.root_info) ~= "table" or type(account.root_info.root_namespace_id) ~= "string" or not string.match(account.root_info.root_namespace_id, "^[-_0-9a-zA-Z:]+$") then C.fail("transfer_failed") end
		if account.account_id ~= facts.account_id or account.root_info.root_namespace_id ~= facts.root_namespace_id then C.fail("root_changed") end
		root = C.headerJSON({[".tag"] = "root", root = facts.root_namespace_id})
		return {seek = true, atomicReplace = true, uploadSizeRequired = false}
	end,
	stat = stat,
	list = function(name)
		local operation, argument: any = "list_folder", {path = path(name), recursive = false, limit = 1000}
		local result, seen, charge = {}, {}, C.budget()
		for _ = 1, 100 do
			local page = rpc(operation, argument)
			if type(page.entries) ~= "table" or type(page.has_more) ~= "boolean" then C.fail("transfer_failed") end
			for _, item in page.entries do
				local value = entry(item); charge(value); table.insert(result, value)
			end
			if not page.has_more then return result end
			if type(page.cursor) ~= "string" or page.cursor == "" or seen[page.cursor] then C.fail("transfer_failed") end
			if #page.cursor > 4096 then C.fail("limit_exceeded") end
			seen[page.cursor] = true
			operation, argument = "list_folder/continue", {cursor = page.cursor}
		end
		return C.fail("limit_exceeded")
	end,
	read = function(name, offset, output)
		local extra = headers({["Dropbox-API-Arg"] = C.headerJSON({path = path(name)})})
		if offset > 0 then extra.Range = "bytes=" .. tostring(offset) .. "-" end
		local response = check(C.request("POST", CONTENT .. "download", nil, extra))
		if not C.range(response, offset) then return 0 end
		return C.copy(response, output)
	end,
	upload = function(name, inputPath, _, overwrite)
		local session = content("upload_session/start", {close = false}, "")
		if type(session.session_id) ~= "string" or session.session_id == "" then C.fail("transfer_failed") end
		local input, bytes = stream.reader(fs.open(inputPath, "r")), 0
		while true do
			local part = await(input:chunk(1024 * 1024))
			if part.size > 0 then
				content("upload_session/append_v2", {cursor = {session_id = session.session_id, offset = bytes}, close = false}, part.reader, false, true, part.size)
				bytes += part.size
			else
				part.reader:close()
			end
			if part.done then break end
		end
		input:close()
		return {bytes = bytes, commit = function()
			return C.commit(function()
				local result = content("upload_session/finish", {cursor = {session_id = session.session_id, offset = bytes}, commit = {path = path(name), mode = if overwrite then "overwrite" else "add", autorename = false, mute = true, strict_conflict = true}}, "", true)
				if result.size ~= bytes or result.name ~= C.base(name) then C.fail("commit_unknown") end
				return bytes
			end)
		end}
	end,
	mkdir = function(name) return mutation("create_folder_v2", {path = path(name), autorename = false}, C.base(name)) end,
	rename = function(from, to) return mutation("move_v2", {from_path = path(from), to_path = path(to), autorename = false}, C.base(to)) end,
	remove = function(name)
		local item = stat(name)
		if item.kind == "directory" then C.fail("unsupported") end
		if type(item.version) ~= "string" or item.version == "" then C.fail("transfer_failed") end
		return {commit = function()
			return C.commit(function() rpc("delete_v2", {path = path(name), parent_rev = item.version}, true, true); return true end)
		end}
	end,
}
