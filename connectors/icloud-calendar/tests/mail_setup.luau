-- Mail signs in to Apple's IMAP and SMTP servers with the iCloud Mail address and the app-specific
-- password, verifying certificates; SMTP resolves only at Send, and the address is required only
-- while Mail is above None.
return {
	contract = function(m)
		local password = {username = "alice.apple@example.com", password = "abcd-efgh-ijkl-mnop"}
		local config = {mail_address = "alice@icloud.com"}
		for _, mail in {"read", "draft", "organize", "send"} do
			for _, calendar in {"none", "read"} do
				local r, err = m.resolve(nil, config, password, "app_password", {events = calendar, calendars = calendar, mail = mail})
				assert(r and not err, mail .. ": " .. tostring(err))
				local imap, problem = m.database(r, "imap")
				assert(imap and not problem, mail .. ": " .. tostring(problem))
				assert(imap.Host == "imap.mail.me.com" and imap.Port == 993 and imap.TLSMode == "verify-full" and imap.TLSCA == "", mail .. ": IMAP target")
				assert(imap.User == "alice@icloud.com" and imap.Password == "abcd-efgh-ijkl-mnop", mail .. ": IMAP sign-in")
				if mail == "send" then
					local smtp = imap.SMTP
					assert(smtp and smtp.Mode == "starttls", "Send needs SMTP with STARTTLS")
					assert(smtp.Connection.Host == "smtp.mail.me.com" and smtp.Connection.Port == 587 and smtp.Connection.TLSMode == "verify-full", "SMTP target")
					assert(smtp.Connection.User == "alice@icloud.com" and smtp.Connection.Password == "abcd-efgh-ijkl-mnop", "SMTP sign-in")
				else
					assert(imap.SMTP == nil, mail .. " must not resolve SMTP")
				end
				for _, rule in r.Proxy do
					assert(calendar ~= "none" or rule.match.protocol == "imap", "a Mail-only connection resolved a " .. rule.match.protocol .. " rule")
				end
			end
		end

		local _, missing = m.resolve(nil, {}, password, "app_password", {mail = "read"})
		assert(missing and string.find(missing, "mail_address", 1, true), "Mail needs the iCloud Mail address: " .. tostring(missing))
		local calendarOnly, err = m.resolve(nil, {}, password, "app_password", {mail = "none"})
		assert(calendarOnly and not err, "a calendar-only connection needs no mail address: " .. tostring(err))
		assert(calendarOnly.PublicConfig.mail_address == nil and calendarOnly.PublicConfig.save_sent == nil)
	end,
}
