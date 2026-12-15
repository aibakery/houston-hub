-- Drafts and sent mail are only ever from the configured iCloud Mail address: an absent from takes
-- it, a display name may be added, any other address is refused before IMAP or SMTP, and a draft
-- is sent only when its own From is that address.
return {
	scenario = {publisher = {}, config = {mail_address = " Alice@iCloud.com ", save_sent = false}, auth_method = "app_password",
		auth_config = {username = "alice.apple@example.com", password = "abcd-efgh-ijkl-mnop"}},
	access = {events = "none", calendars = "none", mail = "send"},
	configure = function()
		requests = {}
		draftFrom = "Alice <alice@icloud.com>"
		imap = {command = function(request)
			table.insert(requests, request)
			if request.command == "fetch" then return fixture.operation({{id = request.ids[1], from = draftFrom, subject = "Agenda"}}) end
			return fixture.operation({id = "3:9:Drafts", folder = "Drafts", messageId = "m@icloud.com", sent = true, draftRemoved = true})
		end}
	end,
	run = function(c)
		local mail = c.mail
		mail.createDraft({to = "bob@example.com", text = "Hi"})
		assert(requests[1].command == "draft" and requests[1].from == "alice@icloud.com", "an absent from takes the normalized iCloud Mail address")
		mail.createDraft({from = "Alice Martin <alice@icloud.com>", to = "bob@example.com"})
		assert(requests[2].from == "Alice Martin <alice@icloud.com>", "a display name and any letter case are kept")
		mail.updateDraft({id = "3:1:Drafts", from = " ALICE@ICLOUD.COM ", text = "Hello"})
		assert(requests[3].command == "draft" and requests[3].replace == "3:1:Drafts")
		assert(mail.sendMessage({to = "bob@example.com", text = "Hi"}).sent and requests[4].command == "send" and requests[4].from == "alice@icloud.com")

		for _, other in {"bob@icloud.com", "Alice <bob@icloud.com>", "alice@icloud.com, bob@example.com", "bob@evil.com, Alice <alice@icloud.com>", "bob@evil.com; Alice <alice@icloud.com>", "\"bob\" bob@evil.com <alice@icloud.com>",
			"Alice <alice@icloud.com>, Bob <bob@example.com>", "alice@icloud.com.evil.test", "alice", ""} do
			assert(not pcall(mail.createDraft, {from = other, to = "bob@example.com"}), "createDraft from " .. other)
			assert(not pcall(mail.updateDraft, {id = "3:1:Drafts", from = other}), "updateDraft from " .. other)
			assert(not pcall(mail.sendMessage, {from = other, to = "bob@example.com", text = "Hi"}), "sendMessage from " .. other)
		end
		assert(#requests == 4 and houston.rateLimit.get("sent_messages").user.used == 1, "refused senders reach neither IMAP nor SMTP")
		mail.createDraft({from = "\"Martin, Alice\" <alice@icloud.com>", to = "bob@example.com"})
		assert(requests[5].from == "\"Martin, Alice\" <alice@icloud.com>", "a quoted display name may hold a comma")

		draftFrom = "\"Martin, Alice\" <alice@icloud.com>"
		assert(mail.sendDraft({id = "3:1:Drafts"}).sent)
		assert(requests[6].command == "fetch" and requests[6].ids[1] == "3:1:Drafts" and requests[6].maxBodyBytes == 0, "the draft's From is read first")
		assert(requests[7].command == "sendDraft" and requests[7].ids[1] == "3:1:Drafts")

		for _, other in {"Bob <bob@example.com>", "Alice <alice@icloud.com>, Bob <bob@example.com>", "bob@evil.com, Alice <alice@icloud.com>", ""} do
			draftFrom = other
			local before = #requests
			assert(not pcall(mail.sendDraft, {id = "3:2:Drafts"}), "sendDraft of a draft from " .. other)
			assert(#requests == before + 1 and requests[#requests].command == "fetch", "a draft from another address is never sent")
		end
		assert(houston.rateLimit.get("sent_messages").user.used == 2, "refused drafts use no send budget")
	end,
}
