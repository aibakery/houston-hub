-- A configured iCloud Mail address that is not one email address fixes no sender: reading still
-- works, but every draft and send is refused before IMAP or SMTP, naming the configured value.
return {
	scenario = {publisher = {}, config = {mail_address = "alice, bob@example.com"}, auth_method = "app_password",
		auth_config = {username = "alice@icloud.com", password = "abcd-efgh-ijkl-mnop"}},
	access = {mail = "send"},
	configure = function()
		requests = {}
		imap = {command = function(request)
			table.insert(requests, request)
			if request.command == "fetch" then return fixture.operation({{id = request.ids[1], from = "alice@icloud.com"}}) end
			return fixture.operation({id = "3:9:Drafts", folder = "Drafts", sent = true})
		end}
	end,
	run = function(c)
		local mail = c.mail
		for _, call in {
			function() return mail.createDraft({to = "bob@example.com"}) end,
			function() return mail.createDraft({from = "alice@icloud.com", to = "bob@example.com"}) end,
			function() return mail.updateDraft({id = "3:1:Drafts", text = "Hi"}) end,
			function() return mail.sendMessage({to = "bob@example.com", text = "Hi"}) end,
			function() return mail.sendDraft({id = "3:1:Drafts"}) end,
		} do
			local ok, err = pcall(call)
			assert(not ok and string.find(tostring(err), "alice, bob@example.com", 1, true), "an invalid configured sender must be refused and named: " .. tostring(err))
		end
		assert(#requests == 0 and houston.rateLimit.get("sent_messages").user.used == 0, "nothing reaches IMAP or SMTP")
		mail.listMailFolders()
		assert(#requests == 1 and requests[1].command == "list", "reading still works")
	end,
}
