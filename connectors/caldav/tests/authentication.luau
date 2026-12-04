return {
	contract = function(m)
		m.authentication({
			{
				auth = {username = "alice@example.com", password = "synthetic-method-secret"},
				config = {server = "dav.example.com"},
				endpoint = {"PROPFIND", "https://dav.example.com/.well-known/caldav"},
				expected = "Basic YWxpY2VAZXhhbXBsZS5jb206c3ludGhldGljLW1ldGhvZC1zZWNyZXQ=",
				header = "Authorization",
				method = "password",
				publisher = {},
			},
		})
	end,
}
