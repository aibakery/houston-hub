return {
	scenario = {publisher = {client_id = "fixture-client", client_secret = "fixture-secret"}, config = {access_mode = "write", root = "/"}, auth_method = "oauth", facts = {account_id = "account", root_namespace_id = "team:root"}},
	configure = function()
		fs = fixture.files()
		queue, requests, published = {}, {}, 0
		local function request(req)
			table.insert(requests, req)
			local expected = table.remove(queue, 1)
			assert(expected, "unexpected HTTP request " .. req.url)
			assert(req.url == expected.url, req.url)
			assert(not req.headers.Authorization, "credentials must remain parent-owned")
			if expected.account then assert(not req.headers["Dropbox-API-Path-Root"])
			else assert(json.decode(req.headers["Dropbox-API-Path-Root"][1]).root == "team:root") end
			if expected.check then expected.check(req) end
			return fixture.operation({statusCode = expected.status or 200, headers = expected.headers or {}, body = fixture.reader(expected.body or "")})
		end
		http = {request = request}
		volume = table.clone(volume)
		volume.publish = function(req) published += 1; return request(req) end
	end,
	run = function()
		local API, CONTENT = "https://api.dropboxapi.com/2/", "https://content.dropboxapi.com/2/files/"
		local function op(name, args) return fixture.volume("filesystem.luau", name, args) end
		local function expect(code, callback) local ok, err = pcall(callback); assert(not ok and err.code == code, tostring(err)) end
		queue = {{url = API .. "users/get_current_account", account = true, body = '{"account_id":"account","root_info":{"root_namespace_id":"team:root","home_namespace_id":"personal"}}'}}
		assert(op("capabilities").atomicReplace)
		assert(op("stat", {"."}).kind == "directory" and #queue == 0)
		queue = {
			{url = API .. "files/list_folder", body = '{"entries":[{".tag":"folder","name":"Personal"}],"has_more":true,"cursor":"next"}', check = function(req) local body = json.decode(req.body); assert(body.path == "" and body.recursive == false) end},
			{url = API .. "files/list_folder/continue", body = '{"entries":[{".tag":"folder","name":"Team"}],"has_more":false}', check = function(req) assert(json.decode(req.body).cursor == "next") end},
		}
		local list = op("list", {"."}); assert(#list == 2 and list[1].name == "Personal" and list[2].name == "Team")
		local filename = "été-😀.bin"
		queue = {{url = CONTENT .. "download", status = 206, headers = {["content-range"] = {"bytes 2-4/5"}}, body = "\0\255x", check = function(req)
			assert(req.headers.Range[1] == "bytes=2-")
			local argument = req.headers["Dropbox-API-Arg"][1]
			assert(not string.find(argument, "[\127-\255]") and json.decode(argument).path == "/" .. filename)
		end}}
		assert(op("read", {filename, 2, "output"}) == 3)
		local out = fs.open("output", "r"); assert(await(out:readAll()) == "\0\255x"); await(out:close())
		local input = fs.open("input", "w"); await(input:write("\0\255payload")); await(input:close())
		queue = {
			{url = CONTENT .. "upload_session/start", body = '{"session_id":"session"}'},
			{url = CONTENT .. "upload_session/append_v2", check = function(req)
				local body = await(req.body:readAll())
				assert(req.headers["Content-Length"] and #req.headers["Content-Length"] == 1 and tonumber(req.headers["Content-Length"][1]) == #body)
				assert(body == "\0\255payload" and json.decode(req.headers["Dropbox-API-Arg"][1]).cursor.offset == 0)
			end},
		}
		assert(op("upload", {filename, "input", json.decode("null"), false}).bytes == 9 and published == 0 and #queue == 0)
		assert(op("stat", {"."}).kind == "directory")
		queue = {{url = CONTENT .. "upload_session/finish", body = json.encode({name = filename, size = 9}), check = function(req)
			local args = json.decode(req.headers["Dropbox-API-Arg"][1]); assert(args.cursor.offset == 9 and args.commit.mode == "add" and args.commit.autorename == false and args.commit.path == "/" .. filename)
		end}}
		assert(op("commit") == 9 and published == 1)
		queue = {{url = API .. "files/create_folder_v2", body = '{"metadata":{".tag":"folder","name":"New"}}'}}
		op("mkdir", {"New"}); assert(published == 1); assert(op("commit") == true and published == 2)
		queue = {{url = API .. "files/move_v2", body = '{"metadata":{".tag":"file","name":"moved"}}'}}
		op("rename", {"old", "moved"}); assert(op("commit") == true)
		queue = {{url = API .. "files/get_metadata", body = '{".tag":"file","name":"moved","rev":"revision"}'}}
		op("remove", {"moved"}); assert(#queue == 0)
		queue = {{url = API .. "files/delete_v2", body = '{}', check = function(req) assert(json.decode(req.body).parent_rev == "revision") end}}
		assert(op("commit") == true)
		queue = {{url = API .. "files/list_folder", body = '{"entries":[],"has_more":true,"cursor":"loop"}'}, {url = API .. "files/list_folder/continue", body = '{"entries":[],"has_more":true,"cursor":"loop"}'}}
		expect("transfer_failed", function() op("list", {"."}) end); assert(#queue == 0)
		queue = {{url = API .. "files/create_folder_v2", status = 422, body = '{"error":{".tag":"invalid_root","invalid_root":{"root_namespace_id":"changed"}}}'}}
		op("mkdir", {"Rejected"}); expect("root_changed", function() op("commit") end)
		local count = #requests; expect("root_changed", function() op("list", {"."}) end); assert(#requests == count and #queue == 0)
	end,
}
