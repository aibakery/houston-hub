return {
	scenario = {config = {drive_id = "drive-1"}, auth_method = "api_key", auth_config = {api_key = "fixture-key"}},
	access = {files = "write"},
	configure = function()
		media, format, reservations = true, "file", 0
		fs = fixture.files()
		houston = table.clone(houston)
		houston.seal = function(value) return json.encode(value) end
		http = {request = function(req)
			local result, status = {}, 200
			if string.match(req.url, "/documents/doc%-1$") then
				result = {id = "doc-1", filename = "report.txt", folder_id = json.decode("null"), latest_revision = "7", content_revision = "5", metadata = {
					title = "Report", tags = "  team , , quarterly, ", custom = "retained", ["index.state"] = "ready", ["media.width"] = 120,
					["media.kind"] = if media then "image" else nil,
				}}
			elseif string.match(req.url, "/capabilities$") then
				result = {max_file_bytes = 10000000000, server_finalization = "server-v1"}
			elseif string.match(req.url, "/uploads$") then
				reservations += 1
				local body = json.decode(req.body)
				assert(body.document_id == "doc-1" and body.expected_revision == "7" and body.base_content_revision == "5")
				assert(body.format == format and body.metadata.title == "Report" and body.metadata.custom == "retained", "replacement discarded user metadata")
				assert(body.metadata["index.state"] == nil and body.metadata["media.width"] == nil and body.metadata["media.kind"] == nil, "replacement copied provider-owned derived metadata")
				if media and format == "file" then
					assert(#body.metadata.tags == 2 and body.metadata.tags[1] == "team" and body.metadata.tags[2] == "quarterly", "media replacement must normalize tags without empty entries")
				else
					assert(body.metadata.tags == "  team , , quarterly, ", "replacement changed tags outside the provider's media-file contract")
				end
				result, status = {id = "upload-1", state = "pending"}, 201
			elseif string.match(req.url, "/uploads/upload%-1$") then
				result = {id = "upload-1", state = "accepted", document_id = "doc-1", committed_revision = "8"}
			else
				error("unexpected request: " .. req.url)
			end
			return fixture.operation({statusCode = status, headers = {}, body = fixture.reader(json.encode(result))})
		end}
	end,
	run = function(c)
		local source = fs.open("report.txt", "w")
		source:write("new")
		await(source:close())
		local args = {session_path = "report.txt", external_id = "report", filename = "report.txt", format = "file", document_id = "doc-1", expected_revision = "7", idempotency_key = "replace-1"}
		assert(c.upload(args).state == "accepted")
		format, args.format, args.idempotency_key = "md", "md", "replace-2"
		assert(c.upload(args).state == "accepted")
		media, format, args.format, args.idempotency_key = false, "file", "file", "replace-3"
		assert(c.upload(args).state == "accepted" and reservations == 3)
	end,
}
