return {
	scenario = {config = {drive_id = "drive-1", access_mode = "write", path_access = '{"/Reports":"read-only"}'}, auth_method = "api_key", auth_config = {api_key = "fixture-key"}},
	configure = function()
		requests, mutations = {}, {}
		houston = table.clone(houston)
		houston.seal = function(value) return json.encode(value) end
		http = {request = function(req)
			table.insert(requests, req)
			local result, status
			if req.method == "GET" then
				if string.match(req.url, "/folders/folder%-1$") then
					result, status = {id = "folder-1", name = "Drafts", path = "Drafts", parent_folder_id = json.decode("null"), version = "1"}, 200
				else
					assert(req.url == "https://api.flashdrive.space/v1/drives/drive-1/documents/doc-1")
					result, status = {id = "doc-1", filename = "report.md", folder_id = json.decode("null"), latest_revision = "7", content_revision = "6"}, 200
				end
			else
				table.insert(mutations, req)
				assert(req.headers["Flashdrive-Write-Protocol"][1] == "server-v1")
				if string.match(req.url, "/edits$") then
					local body = json.decode(req.body)
					assert(body.expected_revision == "7" and #body.edits == 2)
					assert(body.edits[1].old == "30 days" and body.edits[1].new == "45 days")
					assert(body.edits[2].old == "obsolete" and body.edits[2].new == "")
					assert(req.headers["Idempotency-Key"][1] == "edit-1")
					result, status = {upload_id = "upload-1", operation_id = "operation-1", state = "received", base_revision = "7", replacements = 2}, 202
				elseif string.match(req.url, "/folders/folder%-1$") then
					local body = json.decode(req.body)
					assert(body.parent_folder_id == json.decode("null") and body.name == "Archive")
					assert(req.headers["Idempotency-Key"][1] == "move-folder-1" and req.headers["If-Match"][1] == '"1"')
					result, status = {id = "folder-1", name = "Archive", path = "Archive", version = "2"}, 200
				elseif req.method == "PATCH" then
					local body = json.decode(req.body)
					assert(body.folder_id == json.decode("null") and body.filename == "renamed.md", "root destination must be encoded as JSON null")
					assert(req.headers["If-Match"][1] == '"7"')
					assert(req.headers["Idempotency-Key"][1] == "move-1")
					result, status = {operation_id = "operation-2", documents = {{id = "doc-1", revision = "8"}}}, 202
				elseif req.method == "DELETE" then
					assert(req.headers["If-Match"][1] == '"7"' and req.headers["Idempotency-Key"][1] == "delete-1")
					result, status = {operation_id = "operation-3", sequence = "9", usage = {document_count = 0}}, 202
				else
					error("unexpected mutation: " .. req.url)
				end
			end
			return fixture.operation({statusCode = status, headers = {}, body = fixture.reader(json.encode(result))})
		end}
	end,
	run = function(c)
		for _, name in {"upload", "createFolder", "moveFile", "moveFolder", "deleteFile", "deleteFolder", "editFile"} do
			assert(type(c[name]) == "function", "Write mode hides " .. name)
		end
		local receipt = c.editFile({document_id = "doc-1", expected_revision = "7", edits = {{old = "30 days", new = "45 days"}, {old = "obsolete", new = ""}}, idempotency_key = "edit-1"})
		assert(receipt.operation_id == "operation-1" and receipt.replacements == 2 and type(receipt.upload_token) == "string")
		assert(#mutations == 1 and #requests == 2, "exact edits must run server-side without downloading source bytes")
		assert(not pcall(c.editFile, {document_id = "doc-1", expected_revision = "6", edits = {{old = "30 days", new = "45 days"}}, idempotency_key = "edit-stale"}))
		assert(#mutations == 1, "stale caller revision was replaced with the latest revision")
		assert(c.moveFile({document_id = "doc-1", expected_revision = "7", filename = "renamed.md", folder_id = "root", idempotency_key = "move-1"}).operation_id == "operation-2")
		assert(#mutations == 2)
		assert(c.moveFolder({folder_id = "folder-1", expected_revision = "1", name = "Archive", parent_folder_id = "root", idempotency_key = "move-folder-1"}).id == "folder-1")
		assert(#mutations == 3)
		local deleted = c.deleteFile({document_id = "doc-1", expected_revision = "7", idempotency_key = "delete-1"})
		assert(deleted.operation_id == "operation-3" and deleted.sequence == "9" and #mutations == 4, "accepted deletion must preserve its receipt even without document revisions")
	end,
}
