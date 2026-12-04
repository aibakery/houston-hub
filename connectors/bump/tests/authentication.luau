return {
	contract = function(m)
		m.authentication({{
			publisher = {client_id = "fixture-client"}, config = {}, auth = {}, method = "oauth", oauth = true, scopes = true,
			endpoint = {"POST", "https://mcp-beta.amo.co/mcp"},
			header = "Authorization", expected = "Bearer synthetic-oauth-token",
		}})
		local resolved, problem = m.resolve({client_id = "fixture-client"}, {}, {}, "oauth")
		assert(resolved and not problem, tostring(problem))
		resolved.Context.Auth.oauth.access_token = "fixture-token"
		m.routes(resolved, "Bearer fixture-token", true, {
			"POST https://mcp-beta.amo.co/mcp",
			"DELETE https://mcp-beta.amo.co/mcp",
		})
		m.routes(resolved, "Bearer fixture-token", false, {
			"POST http://mcp-beta.amo.co/mcp",
			"POST https://mcp-beta.amo.co/oauth/token",
			"POST https://mcp-beta.amo.co/mcp/other",
			"GET https://mcp-beta.amo.co/mcp",
			"POST https://mcp-beta.amo.co.example.com/mcp",
		})
	end,
}
