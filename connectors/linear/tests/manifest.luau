return {
	contract = function(m)
		local api = "https://api.linear.app/graphql"
		for _, access in {"read", "write"} do
			local draft, problem = m.draft(nil, nil, nil, "token", {data = access})
			assert(draft and not problem, tostring(problem))
			assert(#draft.Methods == 1 and draft.Methods[1].key == "token" and draft.Methods[1].available,
				"setup must offer a single available API key method")
			assert(#draft.ConfigFields == 0, "setup needs only access and an API key")
			local keyField, writeHint = false, false
			for _, field in draft.AuthFields do
				if field.name == "token" then
					keyField = field.field.type == "secret" and field.field.required
				elseif field.name == "write_help" then
					writeHint = true
				end
			end
			assert(keyField, "setup must require a secret API key")
			assert(writeHint == (access == "write"), "key permission guidance must follow selected access")

			local r, err = m.resolve(nil, nil, {token = "lin_api_fixture"}, "token", {data = access})
			assert(r and not err, tostring(err))
			assert(m.count(r.PublicConfig) == 0, "key and guidance must not become public settings")
			m.routes(r, "lin_api_fixture", true, {
				"GET " .. api .. "?query=%7Bviewer%7Bid%7D%7D",
				"GET " .. api,
			})
			m.routes(r, "lin_api_fixture", access == "write", {"POST " .. api})
			m.routes(r, "lin_api_fixture", false, {
				"PUT " .. api,
				"DELETE " .. api,
				"POST https://api.linear.app/oauth/token",
				"POST https://api.linear.app/oauth/revoke",
				"GET https://api.linear.app/graphql/x",
				"GET https://linear.app/graphql",
				"GET https://uploads.linear.app/o1/file",
				"GET https://api.linear.app.example.com/graphql",
				"GET http://api.linear.app:8080/graphql",
			})
			m.rejectOverrides(r, {"GET " .. api})
			if access == "write" then m.rejectOverrides(r, {"POST " .. api}) end
		end
		for _, input in {{}, {token = ""}} do
			local _, err = m.resolve(nil, nil, input, "token")
			assert(err, "connection accepted a missing API key")
		end
	end,
}
