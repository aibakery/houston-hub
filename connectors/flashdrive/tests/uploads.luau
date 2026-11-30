return {
	scenario = {config = {drive_id = "drive-1"}, auth_method = "api_key", auth_config = {api_key = "fixture-key"}},
	access = {files = "write"},
	configure = function()
		local tokens, count = {}, 0
		houston = table.clone(houston)
		houston.seal = function(value)
			count += 1
			local token = "protected:" .. tostring(count)
			tokens[token] = json.encode(value)
			return token
		end
		houston.unseal = function(token)
			assert(tokens[token], "Invalid continuation token")
			return json.decode(tokens[token])
		end
		requests, transferred, unsafeHeaders, completed = {}, 0, false, false
		failNextTransfer, expectedTransferKey = false, "upload-1-transfer"
		transport = "direct"
		fs = fixture.files()
		http = {request = function(req)
			table.insert(requests, req)
			local result, status = {}, 200
			if string.find(req.url, "/uploads/capabilities", 1, true) then
				result = {max_file_bytes = 10000000000, server_finalization = "server-v1"}
			elseif string.match(req.url, "/uploads$") then
				local body = json.decode(req.body)
				assert(body.filename == "report.bin" and body.external_id == "stable-key" and body.format == "file")
				assert(body.size_bytes == expectedSize and #body.sha256 == 64, "upload must reserve actual size and digest")
				assert(req.headers["Idempotency-Key"][1] == "upload-1-prepare")
				result, status = {id = "upload-1", state = "pending"}, 201
			elseif string.match(req.url, "/transfer$") then
				assert(req.headers["Idempotency-Key"][1] == expectedTransferKey)
				result = if transport == "direct" then {transport = "direct", url = "https://storage.flashdrive.space/signed?signature=private", headers = if unsafeHeaders then {Authorization = "private"} else {["Content-Type"] = "application/octet-stream", ["Content-Length"] = tostring(expectedSize)}, expires_in = 600} else {transport = "proxy"}
			elseif req.method == "PUT" then
				assert(type(req.body) ~= "string", "upload buffered the file into Luau")
				assert(req.headers["Content-Length"][1] == tostring(expectedSize))
				for name in req.headers do assert(string.lower(name) ~= "authorization", "connector must not handle API credentials") end
				if transport == "direct" then
					assert(req.url == "https://storage.flashdrive.space/signed?signature=private")
					assert(req.headers["Idempotency-Key"] == nil, "provider credentials must not accompany signed storage PUTs")
				else
					assert(req.url == "https://api.flashdrive.space/v1/drives/drive-1/uploads/upload-1/content")
					assert(req.headers["Idempotency-Key"][1] == "upload-1-content")
				end
				local count = 0
				while true do
					local chunk = await(req.body:read(64 * 1024))
					if chunk.done then break end
					assert(chunk.data == string.rep("u", #chunk.data), "uploaded bytes changed")
					count += #chunk.data
				end
				await(req.body:close())
				assert(count == expectedSize)
				if failNextTransfer then
					failNextTransfer = false
					return fixture.operation({statusCode = 403, headers = {}, body = fixture.reader("signed destination expired")})
				end
				transferred += 1
				result = {id = "upload-1", state = "uploaded", uploaded = true}
			elseif string.match(req.url, "/complete$") then
				assert(transferred > 0, "completion preceded the transfer")
				assert(req.headers["Flashdrive-Write-Protocol"][1] == "server-v1")
				assert(req.headers["Idempotency-Key"][1] == "upload-1-complete")
				local body = json.decode(req.body)
				assert((transport == "direct" and body.transport == "direct") or (transport == "proxy" and body.transport == nil))
				result, status = {id = "upload-1", state = "received"}, 202
				completed = true
			elseif string.match(req.url, "/uploads/upload%-1$") then
				result = if completed then {id = "upload-1", state = "accepted", document_id = "new-document", finalization = {outcome = "committed", committed_revision = "1"}} else {id = "upload-1", state = "awaiting_content"}
			else
				error("unexpected request: " .. req.url)
			end
			return fixture.operation({statusCode = status, headers = {}, body = fixture.reader(json.encode(result))})
		end}
	end,
	run = function(c)
		expectedSize = 8 * 1024 * 1024 + 17
		local file = fs.open("upload.bin", "w")
		file:write(fixture.reader(string.rep("u", expectedSize)))
		await(file:close())
		local args = {session_path = "upload.bin", external_id = "stable-key", filename = "report.bin", format = "file", idempotency_key = "upload-1"}
		local uploaded = c.upload(args)
		assert(transferred == 1 and uploaded.state == "received" and type(uploaded.upload_token) == "string", "draft receipt must remain distinct from committed state")
		local status = c.getUpload(uploaded.upload_token)
		assert(status.state == "accepted" and status.finalization.outcome == "committed")
		local replayed = c.upload(args)
		assert(replayed.state == "accepted" and transferred == 1, "replayed completed upload transferred bytes again")
		local before = #requests
		assert(not pcall(c.getUpload, "upload-1"), "raw upload IDs bypass the sealed path binding")
		assert(#requests == before)

		transport, completed = "proxy", false
		uploaded = c.upload(args)
		assert(transferred == 2 and uploaded.state == "received", "proxy transfer was not supported")

		transport, unsafeHeaders, completed = "direct", true, false
		before = transferred
		assert(not pcall(c.upload, args), "unsafe signed transfer headers were accepted")
		assert(transferred == before, "unsafe transfer reached storage")

		unsafeHeaders, failNextTransfer = false, true
		assert(not pcall(c.upload, args), "expired signed upload destination returned success")
		assert(transferred == before and completed == false, "failed transfer completed or retried automatically")
		local retry = table.clone(args)
		retry.transfer_key = "fresh-destination"
		expectedTransferKey = "fresh-destination-transfer"
		uploaded = c.upload(retry)
		assert(uploaded.state == "received" and transferred == before + 1, "retry did not renew its transfer while retaining reservation and completion keys")
	end,
}
