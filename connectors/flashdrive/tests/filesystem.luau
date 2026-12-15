return {
	scenario = {config = {access_mode = "write", drive_id = "fixture-drive", root = "/"}, auth_method = "api_key", auth_config = {api_key = "fixture-key"}},
	configure = function()
		fs = fixture.files()
		state = {}
		local api = "https://api.flashdrive.space/v1/drives/fixture-drive"
		local function response(status, body)
			return fixture.operation({statusCode = status, headers = {}, body = fixture.reader(if body == nil then "" else json.encode(body))})
		end
		local function request(req)
			assert(not req.headers.Authorization, "credentials must remain parent-owned")
			local normalized = {}
			for name in req.headers do local key = string.lower(name); assert(not normalized[key], "duplicate HTTP header"); normalized[key] = true end
			local signed = string.sub(req.url, 1, 33) == "https://storage.flashdrive.space/"
			local route = string.sub(req.url, #api + 1)
			if signed or req.method == "PUT" and string.sub(route, -8) == "/content" then
				assert(not req.publishing, "transfer must stage without publication")
				if signed then assert(not req.headers["Idempotency-Key"] and not req.headers["Flashdrive-Write-Protocol"]) end
				local data = await(req.body:readAll(4 * 1024 * 1024))
				local size = (req.headers["content-length"] or req.headers["Content-Length"])[1]
				assert(tonumber(size) == #data)
				if state.transport == "multipart" then
					assert(req.headers["content-md5"][1] == volume.md5(data, {encoding = "base64"}))
					local expected = string.sub(state.payload, #state.uploaded + 1, #state.uploaded + #data)
					assert(data == expected and #data > 0)
				end
				state.uploaded ..= data; state.parts += 1
				return response(200)
			end
			assert(string.sub(req.url, 1, #api) == api, "unexpected host " .. req.url)
			if req.method == "GET" then
				if string.sub(route, 1, 9) == "/folders?" then
					local parent = string.match(route, "parent_folder_id=([^&]+)") or "root"
					local items = {}; for _, item in state.folders do if (item.parent_folder_id or "root") == parent then table.insert(items, item) end end
					return response(200, {data = items, complete = not state.incomplete})
				end
				if string.sub(route, 1, 7) == "/files?" then
					local parent = string.match(route, "folder_id=([^&]+)") or "root"
					local items = {}; for _, item in state.files do if (item.folder_id or "root") == parent then table.insert(items, item) end end
					return response(200, {data = items})
				end
				if string.sub(route, 1, 11) == "/documents/" then
					if state.deleted then return response(404, {}) end
					return response(200, state.details)
				end
				if route == "/uploads/upload" then return response(200, {state = "accepted", committed_revision = "committed"}) end
				error("unexpected GET " .. route)
			end
			local key = req.headers["Idempotency-Key"][1]
			assert(type(key) == "string" and key ~= "" and not state.keys[key], "mutation keys must be distinct")
			state.keys[key] = true
			local body = if req.body then json.decode(req.body) else {}
			if route == "/uploads" then
				assert(not req.publishing and body.sha256 == sha.sha256(state.payload) and body.size_bytes == #state.payload)
				state.prepared = body; state.started += 1
				return response(200, {id = "upload"})
			end
			if route == "/uploads/upload/transfer" then
				return response(200, {transport = state.transport, url = state.url or "https://storage.flashdrive.space/blob", headers = if state.badHeader then {Authorization = "forbidden"} else {["Content-Type"] = "application/octet-stream", ["Content-Length"] = tostring(#state.payload)}})
			end
			if route == "/uploads/upload/multipart" then
				assert(not req.publishing)
				local size = 1024 * 1024
				if body.action == "begin" then return response(200, {part_size = size, part_count = math.ceil(#state.payload / size)}) end
				if body.action == "parts" then
					assert(#body.parts == 1)
					local part = body.parts[1]
					local data = string.sub(state.payload, (part.part_number - 1) * size + 1, part.part_number * size)
					assert(part.md5 == volume.md5(data, {encoding = "base64"}))
					return response(200, {parts = {{part_number = part.part_number, size_bytes = #data, url = "https://storage.flashdrive.space/part", headers = {["Content-MD5"] = part.md5, ["Content-Type"] = "application/octet-stream", ["Content-Length"] = tostring(#data)}}}})
				end
				if body.action == "complete" then assert(state.uploaded == state.payload); return response(200, {state = "verifying"}) end
				if body.action == "verify" then state.verified = true; return response(200, {state = "verified", verified_bytes = #state.payload}) end
				error("unexpected multipart action")
			end
			assert(req.publishing, "final mutation reached provider before commit")
			if route == "/uploads/upload/complete" then
				assert(state.uploaded == state.payload)
				assert(body.transport == (if state.transport == "proxy" then nil else "direct"))
				return response(200, {state = "accepted", finalization = {outcome = if state.badReceipt then "not_committed" else "committed", committed_revision = "committed"}})
			end
			if req.method == "PATCH" and route == "/documents/document" then
				assert(req.headers["If-Match"][1] == '"revision"')
				state.details.filename = body.filename; state.details.folder_id = body.folder_id
				return response(200, {operation_id = if state.badReceipt then nil else "operation", documents = {{id = "document", revision = "new"}}})
			end
			if req.method == "DELETE" and route == "/documents/document" then
				assert(req.headers["If-Match"][1] == '"revision"'); state.deleted = true
				return response(200, {operation_id = "operation", documents = {{id = "document", revision = "new"}}})
			end
			error("unexpected mutation " .. route)
		end
		http = {request = request}
		volume = table.clone(volume)
		volume.publish = function(req) req.publishing = true; state.published += 1; return request(req) end
	end,
	run = function()
		local function op(name, args) return fixture.volume("filesystem.luau", name, args) end
		local function expect(code, callback) local ok, err = pcall(callback); assert(not ok and err.code == code, tostring(err)) end
		local function reset(transport, payload)
			state = {transport = transport or "direct", payload = payload or "data", uploaded = "", folders = {}, files = {}, details = {}, keys = {}, parts = 0, started = 0, published = 0}
			local file = fs.open("input", "w"); await(file:write(state.payload)); await(file:close())
		end
		local function existing()
			state.files = {{id = "document", filename = "file.bin", latest_revision = "revision", size_bytes = 4}}
			state.details = {id = "document", filename = "file.bin", latest_revision = "revision", content_revision = "content", external_id = "stable", metadata = {["media.kind"] = "file", ["media.width"] = 10, ["index.text"] = "generated", tags = "one, two", label = "kept"}}
		end
		assert(op("capabilities").uploadSizeRequired)
		for _, transport in {"proxy", "direct", "multipart"} do
			local payload = if transport == "multipart" then string.rep("\0\255xy", 600000) else "\0\255data"
			reset(transport, payload)
			assert(op("upload", {"file.bin", "input", #payload, false}).bytes == #payload)
			assert(state.uploaded == payload and state.published == 0)
			if transport == "multipart" then assert(state.parts == 3 and state.verified) end
			assert(op("commit") == #payload and state.published == 1)
		end
		reset("direct", "replacement"); existing()
		op("upload", {"file.bin", "input", #state.payload, true})
		local body = state.prepared
		assert(body.document_id == "document" and body.external_id == "stable" and body.expected_revision == "revision" and body.base_content_revision == "content")
		assert(body.metadata["media.width"] == nil and body.metadata["media.kind"] == nil and body.metadata["index.text"] == nil)
		assert(body.metadata.label == "kept" and body.metadata.tags[1] == "one" and body.metadata.tags[2] == "two")
		assert(op("commit") == #state.payload)
		reset(); existing(); state.details.id = "another-document"
		expect("transfer_failed", function() op("upload", {"file.bin", "input", #state.payload, true}) end); assert(state.started == 0 and state.published == 0)
		for _, failure in {"host", "header", "receipt"} do
			reset()
			if failure == "host" then state.url = "https://storage.flashdrive.space.evil.example/blob"
			elseif failure == "header" then state.badHeader = true else state.badReceipt = true end
			local upload = function() op("upload", {"file.bin", "input", #state.payload, false}) end
			if failure == "receipt" then
				upload(); expect("commit_unknown", function() op("commit") end)
				local count = state.published; expect("commit_unknown", function() op("commit") end); assert(state.published == count); op("abort")
			else expect("permission_denied", upload); assert(state.parts == 0 and state.published == 0) end
		end
		for _, operation in {"rename", "remove"} do
			reset(); existing()
			if operation == "rename" then op(operation, {"file.bin", "moved.bin"}) else op(operation, {"file.bin"}) end
			assert(state.published == 0); assert(op("commit") == true and state.published == 1)
		end
		reset(); existing(); state.badReceipt = true
		op("rename", {"file.bin", "moved.bin"})
		expect("commit_unknown", function() op("commit") end)
		local attempts = state.published; expect("commit_unknown", function() op("commit") end); assert(state.published == attempts); op("abort")
		for _, operation in {"upload", "mkdir", "rename", "remove"} do
			reset(); existing()
			state.folders = {{id = "parent", name = "Allowed", version = "folder-version"}}
			state.files[1].folder_id = "parent"
			if operation == "upload" then op(operation, {"Allowed/new", "input", #state.payload, false})
			elseif operation == "mkdir" then op(operation, {"Allowed/new"})
			elseif operation == "rename" then op(operation, {"Allowed/file.bin", "Allowed/new"})
			else op(operation, {"Allowed/file.bin"}) end
			state.folders[1].id = "replacement"; state.files[1].folder_id = "replacement"
			if operation == "rename" or operation == "remove" then state.files[1].id = "replaced-file" end
			expect("permission_denied", function() op("commit") end); assert(state.published == 0); op("abort")
		end
		reset(); state.incomplete = true
		expect("transfer_failed", function() op("list", {"."}) end)
		reset(); state.folders = {{id = "parent", name = "Folder", version = "version"}}; existing(); state.files[1].folder_id = "parent"
		expect("permission_denied", function() op("remove", {"Folder"}) end); assert(state.published == 0)
		state.files = {}; op("remove", {"Folder"}); existing(); state.files[1].folder_id = "parent"
		expect("permission_denied", function() op("commit") end); assert(state.published == 0); op("abort")
		reset(); existing(); table.insert(state.files, {id = "other", filename = "file.bin", latest_revision = "revision"})
		expect("already_exists", function() op("stat", {"file.bin"}) end)
	end,
}
