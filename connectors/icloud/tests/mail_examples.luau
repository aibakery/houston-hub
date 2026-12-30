-- A Mail-only connection at Send: every documented mail example runs as a real call through the
-- mail namespace and reaches the native command it documents, and nothing reaches iCloud's web hosts.
local commands = {
	listMailFolders = "list", listMessages = "search", searchMessages = "searchMessages", getMessages = "fetch",
	getMessage = "fetch", getAttachment = "download", setFlags = "store", moveMessages = "move", trashMessages = "move",
	createFolder = "create", createDraft = "draft", updateDraft = "draft", deleteDraft = "discard",
	sendMessage = "send", sendDraft = "sendDraft",
}
return {
	scenario = {publisher = {}, config = {mail_address = "alice@icloud.com"}, auth_method = "app_password",
		auth_config = {username = "alice@icloud.com", password = "abcd-efgh-ijkl-mnop"}},
	access = {events = "none", calendars = "none", mail = "send"},
	configure = function()
		requests = {}
		fs = fixture.files()
		http = {request = function(req)
			error("a Mail-only connection sent " .. req.method .. " " .. req.url)
		end}
		imap = {command = function(request)
			table.insert(requests, request)
			if request.command == "fetch" then return fixture.operation({{id = request.ids[1], from = "Alice <alice@icloud.com>"}}) end
			if request.command == "download" then
				local output = fs.open(request.path, "w")
				output:write("pdf")
				await(output:close())
				return fixture.operation({path = request.path, size = 3, mimeType = "application/pdf"})
			end
			return fixture.operation({id = "3:1:Drafts", folder = "Drafts", ids = request.ids, messages = json.decode("[]"), sent = true})
		end}
	end,
	run = function(c)
		assert(c.events == nil and c.calendars == nil, "calendar namespaces at None")
		for name, value in c.mail do
			if type(value) ~= "function" or name == "help" then continue end
			local want = assert(commands[name], name .. " has no expected command")
			local index = 1
			while true do
				local before = #requests
				local ok, err = pcall(fixture.example, "mail." .. name, index)
				if not ok and string.find(tostring(err), "example index out of range", 1, true) then break end
				assert(ok, name .. ": " .. tostring(err))
				local sent = requests[#requests]
				assert(#requests > before and sent.command == want, name .. " example " .. index .. " sent the wrong command")
				if want == "draft" or want == "send" then
					assert(sent.from == "alice@icloud.com", name .. " must send from the iCloud Mail address")
				end
				index += 1
			end
			assert(index > 1, name .. " has no example")
		end
	end,
}
