return {
	contract = function(m)
		local resolved, problem = m.resolve({client_id = "fixture-client", client_secret = "fixture-secret"}, {}, {}, "gusto")
		assert(resolved and not problem, tostring(problem))
		for _, scope in resolved.Scopes do
			assert(string.match(scope, ":read$") ~= nil, scope .. " is not a read permission")
		end
		resolved.Context.Auth.gusto.access_token = "fixture-token"
		m.routes(resolved, "Bearer fixture-token", true, {
			"POST https://mcp.api.gusto.com/",
			"DELETE https://mcp.api.gusto.com/",
		})
		m.routes(resolved, "Bearer fixture-token", false, {
			"GET https://mcp.api.gusto.com/",
			"POST http://mcp.api.gusto.com/",
			"POST https://mcp.api.gusto.com/oauth/token",
			"POST https://mcp.api.gusto.com/oauth/register",
			"POST https://mcp.api.gusto.com.example.com/",
			"POST https://api.gusto.com/",
		})
	end,
}
