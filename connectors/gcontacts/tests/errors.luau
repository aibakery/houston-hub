return {
	scenario = {publisher = {client_id = "fixture-client", client_secret = "fixture-private-secret"}, config = {}, auth_method = "oauth", auth_config = {}},
	access = {contacts = "write", other_contacts = "read"},
	configure = function()
		calls, status, payload, responseHeaders = 0, 200, "{}", {}
		http = {request = function(req)
			calls += 1
			return fixture.operation({statusCode = status, headers = responseHeaders, body = fixture.reader(payload)})
		end}
	end,
	run = function(c)
		local function upstream(code, body, headers, expected)
			status, payload, responseHeaders = code, body, headers
			local before = calls
			local ok, err = pcall(c.createContact, {names = {{givenName = "Ana"}}})
			for _, text in expected do
				assert(not ok and string.find(tostring(err), text, 1, true), "missing " .. text .. " in " .. tostring(err))
			end
			assert(string.find(tostring(err), '"operation":"createContact"', 1, true), tostring(err))
			assert(calls == before + 1, "failed write was retried")
		end
		upstream(429, '{"error":{"code":429,"message":"Quota exceeded for quota metric \'Critical write requests\'","status":"RESOURCE_EXHAUSTED","details":[{"@type":"type.googleapis.com/google.rpc.ErrorInfo","reason":"RATE_LIMIT_EXCEEDED"}]}}', {["retry-after"] = {"30"}},
			{"Google HTTP 429 (RESOURCE_EXHAUSTED): Quota exceeded", "[RATE_LIMIT_EXCEEDED]", "Retry-After: 30", '"retryable":true'})
		upstream(403, '{"error":{"code":403,"message":"Request had insufficient authentication scopes.","status":"PERMISSION_DENIED","details":[{"@type":"type.googleapis.com/google.rpc.ErrorInfo","reason":"ACCESS_TOKEN_SCOPE_INSUFFICIENT"}]}}', {},
			{"HTTP 403 (PERMISSION_DENIED): Request had insufficient authentication scopes. [ACCESS_TOKEN_SCOPE_INSUFFICIENT]", '"retryable":false'})
		upstream(401, "not json", {}, {"Google HTTP 401", '"retryable":false'})
		upstream(503, '{"error":{"code":503,"message":"The service is currently unavailable.","status":"UNAVAILABLE"}}', {}, {"HTTP 503 (UNAVAILABLE)", '"retryable":true'})
		upstream(200, "<html>Maintenance</html>", {}, {"invalid JSON object"})
		upstream(200, "[]", {}, {"invalid JSON object"})

		-- A stale etag: the agent reads the contact again before retrying.
		status, payload = 400, '{"error":{"code":400,"message":"Request person.etag is different than the current person.etag. Clear local cache and get the latest person.","status":"FAILED_PRECONDITION"}}'
		local ok, err = pcall(c.updateContact, {resourceName = "people/c1", etag = "old", updatePersonFields = "names", names = {{givenName = "Ana"}}})
		assert(not ok and string.find(tostring(err), "HTTP 400 (FAILED_PRECONDITION)", 1, true) and string.find(tostring(err), '"retryable":false', 1, true), tostring(err))
		status, payload = 404, '{"error":{"code":404,"message":"Requested entity was not found.","status":"NOT_FOUND"}}'
		ok, err = pcall(c.getPerson, {resourceName = "people/c404"})
		assert(not ok and string.find(tostring(err), "HTTP 404 (NOT_FOUND): Requested entity was not found.", 1, true) and string.find(tostring(err), '"operation":"getPerson"', 1, true), tostring(err))
		-- A search whose index refresh fails stops there.
		local before = calls
		status, payload = 503, '{"error":{"code":503,"status":"UNAVAILABLE"}}'
		ok, err = pcall(c.searchContacts, {query = "ana"})
		assert(not ok and string.find(tostring(err), '"operation":"searchContacts"', 1, true) and calls == before + 1, tostring(err))
	end,
}
