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
		assert(initial.connection.used == 0 and initial.user.used == 0 and initial.user.limit > 1 and initial.connection.reset_at == nil and initial.user.reset_at == nil)
		-- Preparing drafts and rejecting invalid sends must leave the budget intact.
		c.createDraft({to = "ana@example.com", text = "Review this"})
		assert(not pcall(c.sendMessage, {to = "ana@example.com"}))
		assert(houston.rateLimit.get("sent_messages").connection.used == 0 and #requests == 1)
		houston.rateLimit.consume("sent_messages", initial.user.limit - 2)
		assert(c.sendMessage({to = "ana@example.com", text = "Hello"}).id == "created")
		local after = houston.rateLimit.get("sent_messages")
		assert(after.user.remaining == 1 and type(after.user.reset_at) == "string" and after.connection.used == after.user.used)
		-- An ambiguous provider failure still consumes the attempt.
		failSend = true
		assert(not pcall(c.sendMessage, {to = "ana@example.com", text = "Hello again"}))
		local exhausted = houston.rateLimit.get("sent_messages")
		assert(exhausted.user.remaining == 0 and exhausted.connection.remaining > 0 and #requests == 3)
		local ok, err = pcall(c.sendMessage, {to = "ana@example.com", text = "Too many"})
		assert(not ok and err.code == "rate_limited" and string.find(tostring(err), "sent_messages", 1, true))
		assert(#requests == 3, "a denied send must not reach Google")
		local denied = houston.rateLimit.get("sent_messages")
		assert(denied.user.used == initial.user.limit and denied.connection.used == exhausted.connection.used, "user exhaustion must not partially charge the connection budget")
	end,
}
