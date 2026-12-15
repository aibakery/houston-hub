return {
	scenario = {publisher = {client_id = "fixture-client", client_secret = "fixture-secret"}, config = {access_mode = "write", root = "/"}, auth_method = "oauth"},
	configure = function()
		fs = fixture.files()
		state = {}
		local function response(status, body, headers)
			return fixture.operation({statusCode = status, headers = headers or {}, body = fixture.reader(if body == nil then "" else json.encode(body))})
		end
		local function request(req)
			assert(not req.headers.Authorization, "credentials must remain parent-owned")
			if req.method == "GET" then
				local query = string.match(req.url, "[?&]q=([^&]+)")
				assert(query, "unexpected request " .. req.url)
				query = string.gsub(query, "%%(%x%x)", function(hex) return string.char(tonumber(hex, 16)) end)
				local parent = string.match(query, "^'([^']+)' in parents")
				local name = string.match(query, "name = '([^']+)'")
				local items = {}
				for _, item in state.files or {} do
					if item.parents[1] == parent and (not name or name == item.name) then table.insert(items, item) end
				end
				return response(200, {files = items, incompleteSearch = state.incomplete, nextPageToken = if state.cursorLoop then "again" else nil})
			end
			if string.find(req.url, "uploadType=resumable", 1, true) then
				assert(not req.publishing)
				state.metadata = json.decode(req.body)
				return response(200, nil, {location = {state.session or "https://www.googleapis.com/session"}})
			end
			if req.url == "https://www.googleapis.com/session" then
				state.puts += 1
				local range = req.headers["Content-Range"][1]
				local body = if type(req.body) == "string" then req.body else await(req.body:readAll())
				assert(req.headers["Content-Length"] and #req.headers["Content-Length"] == 1 and tonumber(req.headers["Content-Length"][1]) == #body, "upload length must match the consumed body")
				state.uploaded ..= body
				if string.sub(range, -2) == "/*" then
					assert(not req.publishing)
					local last = #state.uploaded - (if state.mode == "ack" then 2 else 1)
					return response(308, nil, {range = {"bytes=0-" .. tostring(last)}})
				end
				assert(req.publishing, "final content reached provider before commit")
				assert(range == (if #state.payload == 0 then "bytes */0" else string.format("bytes %d-%d/%d", #state.uploaded - #body, #state.uploaded - 1, #state.payload)))
				if state.mode == "lost" then error("connection lost") end
				return response(200, {id = if state.mode == "receipt" then nil else "published", name = state.metadata.name, size = tostring(#state.uploaded)})
			end
			assert(req.publishing, "mutation reached provider before commit")
			state.mutations += 1
			if req.method == "DELETE" then return response(204) end
			local body = json.decode(req.body)
			return response(200, {id = "created", name = body.name, mimeType = body.mimeType})
		end
		http = {request = request}
		volume = table.clone(volume)
		volume.publish = function(req) req.publishing = true; state.published += 1; return request(req) end
	end,
	run = function()
		local function op(name, args) return fixture.volume("filesystem.luau", name, args) end
		local function expect(code, callback) local ok, err = pcall(callback); assert(not ok and err.code == code, tostring(err)) end
		local function reset(mode, payload)
			state = {mode = mode, payload = payload or "", files = {}, uploaded = "", puts = 0, published = 0, mutations = 0}
			local file = fs.open("input", "w"); await(file:write(state.payload)); await(file:close())
		end
		assert(op("capabilities").seek)
		for _, size in {0, 1024 * 1024, 1024 * 1024 + 13} do
			for _, mode in {"success", "ack", "receipt", "lost"} do
				if mode == "ack" and size <= 1024 * 1024 then continue end
				local payload = string.rep("\0\255xy", math.floor(size / 4)) .. string.rep("z", size % 4)
				reset(mode, payload)
				local upload = function() return op("upload", {"file.bin", "input", json.decode("null"), false}) end
				if mode == "ack" then
					expect("transfer_failed", upload); assert(state.puts == 1 and state.published == 0)
				else
					assert(upload().bytes == size and state.published == 0)
					if mode == "success" then assert(op("commit") == size)
					else
						expect("commit_unknown", function() op("commit") end)
						local attempts = state.puts; expect("commit_unknown", function() op("commit") end); assert(state.puts == attempts)
						op("abort")
					end
					assert(state.uploaded == payload and state.published == 1)
				end
			end
		end
		reset("success", "data")
		state.session = "https://www.googleapis.com.evil.example/session"
		expect("permission_denied", function() op("upload", {"file.bin", "input", json.decode("null"), false}) end)
		assert(state.puts == 0 and state.published == 0)
		local folder = "application/vnd.google-apps.folder"
		local function item(id, name, parent, mime) return {id = id, name = name, parents = {parent}, mimeType = mime or "application/octet-stream", size = "4"} end
		reset()
		state.files = {item("one", "same", "root"), item("two", "same", "root")}
		expect("already_exists", function() op("stat", {"same"}) end)
		state.files = {}; state.incomplete = true
		expect("transfer_failed", function() op("list", {"."}) end)
		state.incomplete = false; state.cursorLoop = true
		expect("transfer_failed", function() op("list", {"."}) end)
		for _, operation in {"upload", "mkdir", "rename", "remove"} do
			reset("success", "data")
			state.files = {item("allowed", "Allowed", "root", folder), item("original", "existing", "allowed")}
			if operation == "upload" then op(operation, {"Allowed/new", "input", json.decode("null"), false})
			elseif operation == "mkdir" then op(operation, {"Allowed/new"})
			elseif operation == "rename" then op(operation, {"Allowed/existing", "Allowed/new"})
			else op(operation, {"Allowed/existing"}) end
			state.files[1].id = "replacement"
			state.files[2].parents = {"replacement"}
			if operation == "remove" or operation == "rename" then state.files[2].id = "other-file" end
			expect("permission_denied", function() op("commit") end)
			assert(state.published == 0 and state.mutations == 0)
			op("abort")
		end
		reset(); state.files = {item("directory", "folder", "root", folder)}
		expect("unsupported", function() op("remove", {"folder"}) end); assert(state.published == 0)
	end,
}
