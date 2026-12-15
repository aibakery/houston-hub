-- The app-specific password reaches only CalDAV paths on iCloud hosts (/, /<id>/principal/ and /<id>/calendars/…;
-- the proxy cannot name only the pNN-caldav hosts, so reach() in Luau keeps to them), never POSTs or
-- property changes, and writes follow each access row. A connection whose calendar rows are both
-- None never sends the password to iCloud's web hosts.
return {
	contract = function(m)
		local password = {username = "alice@icloud.com", password = "abcd-efgh-ijkl-mnop"}
		local mailConfig = {mail_address = "alice@icloud.com"}
		local eventReads = {"events.list", "events.get", "events.changes"}
		local eventWrites = {"events.create", "events.update", "events.delete", "events.respond"}
		local calendarReads = {"calendars.list", "calendars.freeBusy"}
		local calendarWrites = {"calendars.create", "calendars.delete"}
		local mailReads = {"mail.listMailFolders", "mail.listMessages", "mail.searchMessages", "mail.getMessages", "mail.getMessage", "mail.getAttachment"}
		local mailLevels = {
			none = {},
			read = mailReads,
			draft = m.concat(mailReads, {"mail.createDraft", "mail.updateDraft", "mail.deleteDraft"}),
		}
		mailLevels.organize = m.concat(mailLevels.draft, {"mail.setFlags", "mail.moveMessages", "mail.trashMessages", "mail.createFolder"})
		mailLevels.send = m.concat(mailLevels.organize, {"mail.sendMessage", "mail.sendDraft"})
		local calendarLevels = {"none", "read", "write"}

		-- Each row adds exactly its own operations; a row at None leaves its namespace out.
		for _, events in calendarLevels do
			for _, calendars in calendarLevels do
				for _, mail in {"none", "read", "draft", "organize", "send"} do
					if events == "none" and calendars == "none" and mail == "none" then continue end
					local want = m.concat(mailLevels[mail])
					if events ~= "none" then want = m.concat(want, eventReads) end
					if events == "write" then want = m.concat(want, eventWrites) end
					if calendars ~= "none" then
						want = m.concat(want, calendarReads)
					elseif events ~= "none" then
						-- Events name their calendar by its href and track changes by its sync-token.
						want = m.concat(want, {"calendars.list"})
					end
					if calendars == "write" then want = m.concat(want, calendarWrites) end
					local access = {events = events, calendars = calendars, mail = mail}
					local result, err = m.exports(mailConfig, "app_password", nil, nil, access)
					assert(result and not err and result.type == "result", tostring(err or (result and result.error)))
					m.sortedEqual(want, result.exports)
					if events == "none" then
						assert(not string.find(result.help, "events%.%a"), "root help describes events operations that are not exported")
					end
				end
			end
		end

		local basic = "Basic " .. m.base64("alice@icloud.com:abcd-efgh-ijkl-mnop")
		for _, events in calendarLevels do
			for _, calendars in calendarLevels do
				for _, mail in {"none", "send"} do
					local case = {events = events, calendars = calendars, mail = mail}
					local r, err = m.resolve(nil, mailConfig, password, "app_password", case)
					if events == "none" and calendars == "none" and mail == "none" then
						assert(err and string.find(err, "no proxy rule is active", 1, true), "a connection with every row at None must be refused: " .. tostring(err))
						continue
					end
					assert(not err, tostring(err))
					local calendarOn = events ~= "none" or calendars ~= "none"
					local function route(method: string, url: string, allowed: boolean)
						local caller = {Authorization = {"forged"}}
						local recipe, refusal = m.recipe(r, method, url, caller)
						if not allowed then
							if refusal == nil then m.fail("events=%s calendars=%s mail=%s allowed %s %s", events, calendars, mail, method, url) end
							return
						end
						if refusal ~= nil then m.fail("events=%s calendars=%s mail=%s denied %s %s: %s", events, calendars, mail, method, url, refusal) end
						local headers, prepareErr = m.prepare(recipe, r.Context, caller)
						if prepareErr ~= nil or m.header(headers, "Authorization") ~= basic or m.header(caller, "Authorization") ~= "forged" then
							m.fail("incorrect credential injection: %s", prepareErr)
						end
						m.rejectPreparedOverrides(recipe, r.Context, method .. " " .. url)
					end
					local p49 = "https://p49-caldav.icloud.com/123456789/calendars/"
					route("PROPFIND", "https://caldav.icloud.com/", calendarOn)
					route("PROPFIND", "https://caldav.icloud.com/123456789/principal/", calendarOn)
					route("PROPFIND", "https://p49-caldav.icloud.com/123456789/principal/", calendarOn)
					route("PROPFIND", p49, calendarOn)
					route("PROPFIND", "https://caldav.icloud.com/123456789/calendars/", calendarOn)
					for _, method in {"GET", "PROPFIND", "REPORT"} do
						route(method, p49 .. "home/", calendarOn)
						route(method, p49 .. "home/4f1c2a.ics", calendarOn)
					end
					route("PUT", p49 .. "home/4f1c2a.ics", events == "write")
					route("DELETE", p49 .. "home/4f1c2a.ics", events == "write")
					route("MKCALENDAR", p49 .. "trips/", calendars == "write")
					route("DELETE", p49 .. "trips/", calendars == "write")
					for _, denied in {
						{"DELETE", p49},
						{"MKCALENDAR", p49 .. "home/4f1c2a.ics"},
						{"PUT", p49 .. "home/"},
						{"POST", p49 .. "outbox/"},
						{"PROPPATCH", p49 .. "home/"},
						{"GET", p49 .. "home/sub/4f1c2a.ics"},
						{"PROPFIND", "https://p49-caldav.icloud.com/"},
						{"PROPFIND", "https://p49-contacts.icloud.com/123456789/carddavhome/card/"},
						{"REPORT", "https://contacts.icloud.com/123456789/carddavhome/card/"},
						{"GET", "https://setup.icloud.com/setup/ws/1/accountLogin"},
						{"GET", "https://p49-caldav.icloud.com/123456789/dropbox/attachment"},
						{"PROPFIND", "https://icloud.com/123456789/calendars/"},
						{"PROPFIND", "https://xicloud.com/123456789/calendars/"},
						{"PROPFIND", "https://caldav.icloud.com/123456789/carddavhome/"},
						{"PROPFIND", "https://caldav.icloud.com.attacker.test/123456789/calendars/"},
						{"PROPFIND", "https://p49-caldav.icloud.com:8443/123456789/calendars/"},
						{"GET", "http://p49-caldav.icloud.com/123456789/calendars/home/"},
						{"GET", p49 .. "home/%2e%2e/%2e%2e/carddavhome/"},
						{"GET", "https://imap.mail.me.com/"},
						{"POST", "https://smtp.mail.me.com/"},
					} do
						route(denied[1], denied[2], false)
					end
					-- The IMAP rule is active exactly when Mail is above None.
					local imap, problem = m.database(r, "imap")
					assert((imap ~= nil and problem == nil) == (mail ~= "none"), "events=" .. events .. " calendars=" .. calendars .. " mail=" .. mail .. ": " .. tostring(problem))
				end
			end
		end
	end,
}
