-- Generated from shared/filesystem/graph.fixture.luau; run go run ./tools/filesystemgen.
local scenario = {publisher = {client_id = "fixture-client", client_secret = "fixture-secret"}, config = {access_mode = "write", root = "/", drive_id = "library"}, auth_method = "oauth"}
return {
	scenario = scenario,
	configure = function()
		fs = fixture.files()
		requests, published, items, nextPage, uploadMode, rangeMode = {}, 0, {}, nil, "normal", "normal"
		local function response(status, value, headers) return fixture.operation({statusCode = status, headers = headers or {}, body = fixture.reader(if type(value) == "string" then value else json.encode(value))}) end
		http = {request = function(req)
			table.insert(requests, req); assert(not req.headers.Authorization)
			local api = "https://graph.microsoft.com/v1.0/" .. (if config.drive_id then "drives/" .. config.drive_id else "me/drive")
			if req.url == api .. "/root" then return response(200, {id = "root", name = "Root", folder = {}}) end
			local parent, name = string.match(req.url, "/items/([^/]+):/([^/]+):$")
			if name then local item = items[name]; return response(if item then 200 else 404, item or {}) end
			if string.find(req.url, "/children?", 1, true) then return response(200, {value = {{id = "file", name = "binary", size = 5}}, ["@odata.nextLink"] = nextPage}) end
			if string.find(req.url, "/createUploadSession", 1, true) then
				assert(json.decode(req.body).item["@microsoft.graph.conflictBehavior"] == "fail")
				return response(200, {uploadUrl = "https://tenant.up.1drv.com/session"})
			end
			if req.url == "https://tenant.up.1drv.com/session" then
				if req.method == "DELETE" then return response(204, "") end
				assert(req.method == "PUT")
				local body = await(req.body:readAll())
				assert(req.headers["Content-Length"] and #req.headers["Content-Length"] == 1 and tonumber(req.headers["Content-Length"][1]) == #body, "upload length must match the consumed body")
				if req.headers["Content-Range"][1] == "bytes 0-3276799/3276801" then assert(body == string.rep("a", 3276800)); return response(202, {nextExpectedRanges = {if uploadMode == "bad-progress" then "1-" else "3276800-"}}) end
				assert(body == "Z" and req.headers["Content-Range"][1] == "bytes 3276800-3276800/3276801")
				return response(201, {id = "uploaded", name = "new", size = 3276801})
			end
			if req.url == "https://tenant.files.1drv.com/download" then
				assert(req.headers.Range[1] == "bytes=2-")
				return response(206, "\0\255x", {["content-range"] = {if rangeMode == "normal" then "bytes 2-4/5" else rangeMode}})
			end
			if req.url == api .. "/items/file" and req.method == "DELETE" then assert(req.headers["If-Match"][1] == '"etag"'); return response(204, "") end
			error("unexpected HTTP request " .. req.method .. " " .. req.url)
		end}
		volume = table.clone(volume); volume.publish = function(req) published += 1; return http.request(req) end
	end,
	run = function()
		local function op(name, args) return fixture.volume("filesystem.luau", name, args) end
		local function expect(code, callback) local ok, err = pcall(callback); assert(not ok and err.code == code, tostring(err)) end
		assert(op("capabilities").uploadSizeRequired)
		assert(op("list", {"."})[1].name == "binary")
		nextPage = "https://evil.example/steal"; local before = #requests; expect("permission_denied", function() op("list", {"."}) end); assert(#requests == before + 2); nextPage = nil
		items.link = {id = "link", name = "link", folder = {}, remoteItem = {id = "remote"}}
		expect("unsupported", function() op("stat", {"link/private"}) end)
		items.binary = {id = "file", name = "binary", size = 5, eTag = '"etag"', ["@microsoft.graph.downloadUrl"] = "https://tenant.files.1drv.com/download"}
		assert(op("read", {"binary", 2, "output"}) == 3)
		local output = fs.open("output", "r"); assert(await(output:readAll()) == "\0\255x"); await(output:close())
		for _, malformed in {"bytes 0-4/5", "bytes 2-garbage", "bytes 2-1/5", "bytes 2-5/5", "bytes 2-4/5 trailing"} do
			rangeMode = malformed; expect("transfer_failed", function() op("read", {"binary", 2, "output"}) end)
		end
		rangeMode = "normal"
		items.binary["@microsoft.graph.downloadUrl"] = "https://tenant.files.1drv.com.evil.example/download"
		expect("permission_denied", function() op("read", {"binary", 0, "output"}) end)
		local input = fs.open("input", "w"); await(input:write(string.rep("a", 3276800) .. "Z")); await(input:close())
		assert(op("upload", {"new", "input", 3276801, false}).bytes == 3276801 and published == 0)
		assert(op("stat", {"."}).kind == "directory")
		assert(op("commit") == 3276801 and published == 1)
		op("upload", {"new", "input", 3276801, false}); items.new = {id = "other", name = "new"}
		expect("permission_denied", function() op("commit") end); assert(published == 1); op("abort"); items.new = nil
		uploadMode = "bad-progress"; expect("transfer_failed", function() op("upload", {"new", "input", 3276801, false}) end); assert(requests[#requests].method == "DELETE"); uploadMode = "normal"
		op("remove", {"binary"}); items.binary.id = "replaced"
		expect("permission_denied", function() op("commit") end); assert(published == 1); op("abort"); items.binary.id = "file"
		op("remove", {"binary"}); assert(op("commit") == true and published == 2)
	end,
}
