return {
	contract = function(m)
		m.authentication({
			{
				auth = {},
				config = {access_mode = "read", root = "/", drive_id = "fixture-library"},
				endpoint = {"GET", "https://graph.microsoft.com/v1.0/sites/root/drives"},
				expected = "Bearer synthetic-oauth-token",
				header = "Authorization",
				method = "oauth",
				oauth = true,
				publisher = {client_id = "synthetic-public-client", client_secret = "synthetic-client-secret"},
				scopes = true,
			},
		})
	end,
}
