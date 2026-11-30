-- Rules name the current folder hierarchy, never the stable external_id.
local NULL = json.decode("null")
type Object = {[string]: any}
type Grant = {path: string, access: "read-only" | "read-write"}
local function path(value: any): string
	assert(type(value) == "string" and #value <= 1025 and string.sub(value, 1, 1) == "/", "An absolute Flashdrive path is required")
	assert(utf8.len(value) ~= nil and not string.find(value, "[%z\1-\31\127\\]"), "Invalid Flashdrive path")
	assert(value == "/" or string.sub(value, -1) ~= "/", "Path must not end with a slash")
	assert(not string.find(value, "//", 1, true), "Path contains an empty component")
	for part in string.gmatch(value, "[^/]+") do assert(part ~= "." and part ~= "..", "Path contains a noncanonical component") end
	return value
end
local function within(value: string, root: string): boolean
	return root == "/" or value == root or string.sub(value, 1, #root + 1) == root .. "/"
end
local function name(value: any): string
	assert(type(value) == "string" and #value > 0 and #value <= 255 and not string.find(value, "/", 1, true), "A single filename is required")
	path("/" .. value)
	return value
end
return function(raw: string, folder: (string) -> Object): any
	local parsed = json.decode(raw)
	assert(type(parsed) == "table" and next(parsed) ~= nil, "Path access must be a nonempty JSON object")
	local grants: {Grant} = {}
	local writable = false
	for root, access in parsed do
		assert(access == "read-only" or access == "read-write", "Path access values must be read-only or read-write")
		table.insert(grants, {path = path(root), access = access})
		writable = writable or access == "read-write"
	end
	assert(#grants <= 64, "At most 64 path rules are supported")
	table.sort(grants, function(a: Grant, b: Grant): boolean return a.path < b.path end)
	local descriptions = {"Rules use case-sensitive current folder paths and filenames, not external IDs. The longest matching rule wins; unlisted paths are denied. Reads and writes intersect the connection's Files access. Concurrent location changes by other clients cannot be atomically locked by Flashdrive's file revision preconditions."}
	for _, grant in grants do table.insert(descriptions, grant.path .. ": " .. grant.access) end
	local unrestricted = #grants == 1 and grants[1].path == "/"
	local function permits(value: string, write: boolean?): boolean
		local selected: Grant? = nil
		for _, grant in grants do
			if within(value, grant.path) and (selected == nil or #grant.path > #selected.path) then selected = grant end
		end
		return selected ~= nil and (not write or selected.access == "read-write")
	end
	local function authorize(value: string, write: boolean?, subtree: boolean?)
		assert(permits(value, write), "Flashdrive path is outside the permitted access")
		if write and subtree then
			for _, grant in grants do assert(not (grant.access == "read-only" and within(grant.path, value)), "Operation would change a read-only subtree") end
		end
	end
	local function folderPath(id: any): string
		if id == nil or id == NULL or id == "root" then return "/" end
		assert(type(id) == "string", "folder_id must be a string")
		local info = folder(id)
		assert(type(info.path) == "string" and #info.path > 0 and string.sub(info.path, 1, 1) ~= "/", "Flashdrive returned an invalid folder path")
		return path("/" .. info.path)
	end
	local function destination(id: any, filename: any): string
		local root = folderPath(id)
		return path((if root == "/" then "" else root) .. "/" .. name(filename))
	end
	return {writable = writable, unrestricted = unrestricted, permits = permits, authorize = authorize,
		traversable = function(value: string): boolean
			if permits(value, false) then return true end
			for _, grant in grants do if within(grant.path, value) then return true end end
			return false
		end,
		folderPath = folderPath, destination = destination, name = name,
		filePath = function(info: Object): string return destination(info.folder_id, info.filename) end,
		description = table.concat(descriptions, "\n"),
	}
end
