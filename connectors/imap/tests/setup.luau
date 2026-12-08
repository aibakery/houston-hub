return {
	contract = function(m)
		local config = {host = "imap.example.com", username = "ada@example.com", password = "mailbox-secret"}
		local function resolve(sending)
			local resolved, err = m.resolve({}, config, {}, "", {data = "draft", sending = sending})
			assert(resolved and not err, tostring(err))
			local target, problem = m.database(resolved)
			assert(target and not problem, tostring(problem))
			return target, resolved
		end
		local target = resolve("none")
		assert(target.Port == 993 and target.TLSMode == "verify-full" and target.SMTP == nil)
		config.smtp_host = "smtp.example.com"
		target = resolve("send")
		assert(target.SMTP.Mode == "tls" and target.SMTP.Connection.Port == 465)
		assert(target.SMTP.Connection.User == config.username and target.SMTP.Connection.Password == config.password)
		config.custom_settings = true
		config.port = 1993
		config.smtp_security = "starttls"
		target = resolve("send")
		assert(target.Port == 1993 and target.SMTP.Mode == "starttls" and target.SMTP.Connection.Port == 587)
		config.smtp_port = 2525
		config.smtp_custom_credentials = true
		config.smtp_username = "sender@example.com"
		config.smtp_password = "smtp-secret"
		local resolved
		target, resolved = resolve("send")
		assert(target.SMTP.Connection.Port == 2525 and target.SMTP.Connection.User == "sender@example.com")
		assert(target.SMTP.Connection.Password == "smtp-secret" and resolved.PublicConfig.smtp_password == nil)
		config.smtp_custom_credentials = false
		target = resolve("send")
		assert(target.SMTP.Connection.User == config.username and target.SMTP.Connection.Password == config.password)
		config.custom_settings = false
		target = resolve("send")
		assert(target.Port == 993 and target.TLSMode == "verify-full")
		assert(target.SMTP.Mode == "tls" and target.SMTP.Connection.Port == 465)
		assert(target.SMTP.Connection.Password == config.password, "inactive custom credentials must not reach SMTP")
		target = resolve("none")
		assert(target.SMTP == nil, "revoked sending must not resolve retained SMTP settings")
	end,
}
