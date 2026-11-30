-- Connection setup rejects a malformed CA before any database query.
return {
	scenario = {
		publisher = {}, auth_method = "", auth_config = {},
		config = {host = "db.internal.example.com", database = "app", username = "reader", password = "fixture-password", ca_certificate = "not a PEM certificate"},
		settings_error = "config.ca_certificate: must be PEM certificates",
	},
}
