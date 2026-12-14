return {
	contract = function(m)
		m.authentication({
			{
				auth = {username = "alice@icloud.com", password = "synthetic-method-secret"},
				config = {},
				access = {mail = "none"},
				endpoint = {"PROPFIND", "https://caldav.icloud.com/"},
				expected = "Basic " .. m.base64("alice@icloud.com:synthetic-method-secret"),
				header = "Authorization",
				method = "app_password",
				publisher = {},
			},
		})
	end,
}
