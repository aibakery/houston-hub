return {
	scenario = {publisher = {client_id = "fixture-client", client_secret = "fixture-private-secret"}, auth_method = "oauth", auth_config = {}},
	access = {messages = "none", drafts = "create", sending = "send"},
	configure = function()
		requests = {}
		failSend = false
		http = {request = function(req)
			table.insert(requests, req)
			return fixture.operation({statusCode = if failSend then 503 else 200, headers = {}, body = fixture.reader(if failSend then '{"error":{"message":"unavailable"}}' else '{"id":"created"}')})
		end}
	end,
	run = function(c)
		local initial = houston.rateLimit.get("sent_messages")
		assert(initial.used == 0 and initial.limit > 1 and initial.reset_at == nil)
		-- Preparing drafts and rejecting invalid sends must leave the budget intact.
		c.createDraft({to = "ana@example.com", text = "Review this"})
		assert(not pcall(c.sendMessage, {to = "ana@example.com"}))
		assert(houston.rateLimit.get("sent_messages").used == 0 and #requests == 1)
		houston.rateLimit.consume("sent_messages", initial.limit - 2)
		assert(c.sendMessage({to = "ana@example.com", text = "Hello"}).id == "created")
		local after = houston.rateLimit.get("sent_messages")
		assert(after.remaining == 1 and type(after.reset_at) == "string")
		-- An ambiguous provider failure still consumes the attempt.
		failSend = true
		assert(not pcall(c.sendMessage, {to = "ana@example.com", text = "Hello again"}))
		assert(houston.rateLimit.get("sent_messages").remaining == 0 and #requests == 3)
		local ok, err = pcall(c.sendMessage, {to = "ana@example.com", text = "Too many"})
		assert(not ok and err.code == "rate_limited" and string.find(tostring(err), "sent_messages", 1, true))
		assert(#requests == 3, "a denied send must not reach Google")
		assert(houston.rateLimit.get("sent_messages").used == initial.limit)
	end,
}
