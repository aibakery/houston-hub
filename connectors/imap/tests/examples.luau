-- Every documented example runs as a real call and reaches the native command it documents. Send
-- access documents every operation.
local commands = {
	listMailFolders = "list", listMessages = "search", searchMessages = "searchMessages", getMessages = "fetch",
	getMessage = "fetch", getAttachment = "download", setFlags = "store", moveMessages = "move", trashMessages = "move",
	createFolder = "create", createDraft = "draft", updateDraft = "draft", deleteDraft = "discard",
	sendMessage = "send", sendDraft = "sendDraft",
}
return {
	scenario = {publisher = {}, auth_method = "", auth_config = {}, config = {
		host = "imap.example.com", username = "ada@example.com", password = "fixture-password", smtp_host = "smtp.example.com",
	}},
	access = {sending = "send"},
	configure = function()
		requests = {}
		fs = fixture.files()
		imap = {command = function(request)
			table.insert(requests, request)
			if request.command == "fetch" then return fixture.operation({{id = request.ids[1]}}) end
			if request.command == "download" then return fixture.operation({path = request.path, size = 3, mimeType = "application/pdf"}) end
			return fixture.operation({id = "3:1:Drafts", folder = "Drafts", ids = request.ids, messages = json.decode("[]"), sent = true})
		end}
	end,
	run = function(c)
		local documented = 0
		for name in c do
			local want = assert(commands[name], name .. " has no expected command")
			documented += 1
			local index = 1
			while true do
				local before = #requests
				local ok, err = pcall(fixture.example, name, index)
				if not ok and string.find(tostring(err), "example index out of range", 1, true) then break end
				assert(ok, name .. ": " .. tostring(err))
				assert(#requests == before + 1 and requests[#requests].command == want, name .. " example " .. index .. " sent the wrong command")
				index += 1
			end
			assert(index > 1, name .. " has no example")
		end
		assert(documented == 15, "documented " .. documented .. " operations")
	end,
}
