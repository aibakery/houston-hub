return {
	scenario = {publisher = {}, auth_method = "", auth_config = {}, config = {
		host = "imap.example.com", username = "ada@example.com", password = "fixture-password", smtp_host = "smtp.example.com",
	}},
	access = {data = "read", sending = "send"},
	configure = function()
		requests = {}
		imap = {command = function(request)
			table.insert(requests, request)
			return fixture.operation({sent = true, sentCopySaved = true})
		end}
	end,
	run = function(c)
		assert(c.sendMessage({to = "bob@example.com", text = "Hi"}).sentCopySaved)
		assert(#requests == 1 and requests[1].saveSent == true, "standard setup saves a Sent copy")
		assert(houston.rateLimit.get("mailbox_operations").user.used == 1)
		assert(houston.rateLimit.get("sent_messages").user.used == 1)
	end,
}
