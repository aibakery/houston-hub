return {
	scenario = {publisher = {}, auth_method = "", auth_config = {}, config = {host = "imap.example.com", username = "ada@example.com", password = "fixture-password"}},
	access = {sending = "draft"},
	configure = function()
		requests = {}
		imap = {command = function(request)
			table.insert(requests, request)
			return fixture.operation({messages = json.decode("[]"), folder = "Drafts"})
		end}
	end,
	run = function(c)
		assert(c.sendMessage == nil and c.sendDraft == nil)
		c.listMessages({maxResults = 1})
		c.createDraft({to = "bob@example.com", text = "Review"})
		local reads = houston.rateLimit.get("mailbox_operations")
		assert(reads.user.used == 2 and houston.rateLimit.get("sent_messages").user.used == 0)
		houston.rateLimit.consume("mailbox_operations", reads.user.remaining)
		local ok, err = pcall(c.listMessages, {})
		assert(not ok and err.code == "rate_limited" and #requests == 2, "exhausted mailbox budgets must stop reads before IMAP")
	end,
}
