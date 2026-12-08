return {
	scenario = {publisher = {}, auth_method = "", auth_config = {}, config = {
		host = "imap.example.com", username = "ada@example.com", password = "fixture-password", smtp_host = "smtp.example.com", custom_settings = true, save_sent = false,
	}},
	access = {data = "read", sending = "send"},
	configure = function()
		requests = {}
		failSend = false
		imap = {command = function(request)
			table.insert(requests, request)
			if failSend then error("SMTP outcome unknown") end
			return fixture.operation({sent = true, messageId = "sent@example.com", sentCopySaved = false, draftRemoved = true})
		end}
	end,
	run = function(c)
		assert(c.createDraft == nil and c.setFlags == nil and c.sendMessage ~= nil and c.sendDraft ~= nil)
		assert(not pcall(c.sendMessage, {to = "bob@example.com", unsupported = true}))
		assert(not pcall(c.sendDraft, {id = "1:3:Drafts", to = "bob@example.com"}))
		assert(#requests == 0 and houston.rateLimit.get("sent_messages").user.used == 0)
		local sent = c.sendMessage({to = "Bob <bob@example.com>", bcc = {"private@example.com"}, text = "Hi", attachments = {{path = "report.pdf", mimeType = "application/pdf"}}})
		assert(sent.sent and sent.messageId == "sent@example.com")
		assert(requests[1].command == "send" and requests[1].body == "Hi" and requests[1].bcc[1] == "private@example.com")
		assert(requests[1].attachmentPaths[1] == "report.pdf" and requests[1].attachmentTypes[1] == "application/pdf" and requests[1].saveSent == false)
		assert(houston.rateLimit.get("mailbox_operations").user.used == 0)
		assert(c.sendMessage({inReplyTo = "1:2:INBOX", replyAll = true, text = "Thanks"}).sent)
		assert(requests[2].inReplyTo == "1:2:INBOX" and requests[2].replyAll)
		assert(c.sendDraft({id = "1:3:Drafts"}).draftRemoved)
		assert(requests[3].command == "sendDraft" and requests[3].ids[1] == "1:3:Drafts")
		assert(houston.rateLimit.get("mailbox_operations").user.used == 2)
		houston.rateLimit.consume("mailbox_operations", houston.rateLimit.get("mailbox_operations").user.remaining)
		local replyOK, replyError = pcall(c.sendMessage, {inReplyTo = "1:2:INBOX", text = "Blocked reply"})
		assert(not replyOK and replyError.code == "rate_limited" and #requests == 3, "replies need mailbox budget before reading or sending")
		assert(c.sendMessage({to = "bob@example.com", text = "Independent SMTP budget"}).sent and #requests == 4)
		local sends = houston.rateLimit.get("sent_messages")
		houston.rateLimit.consume("sent_messages", sends.user.remaining - 1)
		failSend = true
		assert(not pcall(c.sendMessage, {to = "bob@example.com", text = "Uncertain"}))
		assert(#requests == 5 and houston.rateLimit.get("sent_messages").user.remaining == 0)
		local ok, err = pcall(c.sendMessage, {to = "bob@example.com", text = "Blocked"})
		assert(not ok and err.code == "rate_limited" and #requests == 5, "exhausted sends must not reach SMTP")
	end,
}
