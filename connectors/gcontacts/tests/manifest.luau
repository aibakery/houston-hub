return {
	contract = function(m)
		local function google(contacts, other, scopes)
			local r, err = m.resolve(
				{ client_id = "publisher-client", client_secret = "publisher-secret" },
				{},
				nil,
				"oauth",
				{ contacts = contacts, other_contacts = other }
			)
			assert(r and not err, tostring(err))
			local want = { "https://www.googleapis.com/auth/userinfo.email" }
			for _, scope in scopes do
				table.insert(want, "https://www.googleapis.com/auth/" .. scope)
			end
			assert(m.equal(r.Scopes, want), "requested OAuth scopes for " .. contacts .. "/" .. other)
			r.Context.Auth.oauth.access_token = "fixture-token"
			return r
		end
		local api = "https://people.googleapis.com/v1"
		local reads = {
			"GET " .. api .. "/people/me/connections?personFields=names",
			"GET " .. api .. "/people/c123?personFields=names",
			"GET " .. api .. "/people/me?personFields=names",
			"GET " .. api .. "/people:batchGet?resourceNames=people%2Fc1&personFields=names",
			"GET " .. api .. "/people:searchContacts?query=ana&readMask=names",
			"GET " .. api .. "/contactGroups",
			"GET " .. api .. "/contactGroups/myContacts?maxMembers=1000",
		}
		local others = {
			"GET " .. api .. "/otherContacts?readMask=names",
			"GET " .. api .. "/otherContacts:search?query=ana&readMask=names",
		}
		local writes = {
			"POST " .. api .. "/people:createContact?personFields=names",
			"PATCH " .. api .. "/people/c123:updateContact?updatePersonFields=names",
			"DELETE " .. api .. "/people/c123:deleteContact",
			"POST " .. api .. "/contactGroups",
			"PUT " .. api .. "/contactGroups/1a2b",
			"DELETE " .. api .. "/contactGroups/1a2b",
			"POST " .. api .. "/contactGroups/1a2b/members:modify",
		}
		local copy = { "POST " .. api .. "/otherContacts/c9:copyOtherContactToMyContactsGroup" }
		local denied = {
			"POST https://oauth2.googleapis.com/token",
			"GET https://www.googleapis.com/drive/v3/files",
			"GET https://people.googleapis.com.evil.test/v1/people/me/connections",
			"GET https://content-people.googleapis.com/v1/people/me/connections",
			"POST " .. api .. "/people:batchCreateContacts",
			"POST " .. api .. "/people:batchUpdateContacts",
			"POST " .. api .. "/people:batchDeleteContacts",
			"PATCH " .. api .. "/people/c123:updateContactPhoto",
			"DELETE " .. api .. "/people/c123:deleteContactPhoto",
			"GET " .. api .. "/people:listDirectoryPeople",
			"GET " .. api .. "/people:searchDirectoryPeople?query=ana",
			"GET " .. api .. "/contactGroups:batchGet",
			"PATCH " .. api .. "/people/c123",
			"DELETE " .. api .. "/people/c123",
			"GET " .. api .. "/people/c123:deleteContact",
			"POST " .. api .. "/people/c123:updateContact",
			"GET " .. api .. "/people/%2e%2e/connections",
			"GET " .. api .. "/people/me%2Fconnections",
		}
		for _, case in {
			{ "read", "none", { "contacts.readonly" } },
			{ "read", "read", { "contacts.readonly", "contacts.other.readonly" } },
			{ "write", "none", { "contacts" } },
			{ "write", "read", { "contacts", "contacts.other.readonly" } },
		} do
			local contacts, other = case[1], case[2]
			local r = google(contacts, other, case[3])
			m.routes(r, "Bearer fixture-token", true, reads)
			m.rejectOverrides(r, reads)
			m.routes(r, "Bearer fixture-token", other == "read", others)
			m.routes(r, "Bearer fixture-token", contacts == "write", writes)
			if contacts == "write" then
				m.rejectOverrides(r, writes)
			end
			-- Google accepts the copy with the Other contacts scope alone: only the route keeps it at Write.
			m.routes(r, "Bearer fixture-token", contacts == "write" and other == "read", copy)
			m.routes(r, "Bearer fixture-token", false, denied)
		end
	end,
}
