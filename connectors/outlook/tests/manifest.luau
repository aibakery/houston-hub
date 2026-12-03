return {
	contract = function(m)
		local api = "https://graph.microsoft.com/v1.0/me"
		local publisher = {client_id = "publisher-client", client_secret = "publisher-secret"}
		-- Routes of one access requirement, allowed only where it holds.
		local function gated(r, allowed, routes)
			m.routes(r, "Bearer fixture-token", allowed, routes)
			if allowed then m.rejectOverrides(r, routes) end
		end
		do
			local _, err = m.resolve(publisher, {}, nil, "oauth", {messages = "none", drafts = "none", sending = "none"})
			assert(string.find(tostring(err), "raise at least one access row", 1, true), "a connection with every row on None must be refused: " .. tostring(err))
		end
		-- Microsoft has no permission for drafts or organizing alone: both ask for Mail.ReadWrite, and
		-- it may keep permissions from an earlier grant to the same app. The routes hold each level.
		for _, case in {
			{access = {messages = "read", drafts = "none", sending = "none"}, scopes = {"Mail.Read"}},
			{access = {messages = "organize", drafts = "none", sending = "none"}, scopes = {"Mail.ReadWrite"}},
			{access = {messages = "none", drafts = "create", sending = "none"}, scopes = {"Mail.ReadWrite"}},
			{access = {messages = "none", drafts = "manage", sending = "none"}, scopes = {"Mail.ReadWrite"}},
			{access = {messages = "none", drafts = "none", sending = "send"}, scopes = {"Mail.Send"}},
			{access = {messages = "read", drafts = "create", sending = "send"}, scopes = {"Mail.ReadWrite", "Mail.Send"}},
			{access = {messages = "organize", drafts = "manage", sending = "send"}, scopes = {"Mail.ReadWrite", "Mail.Send"}},
		} do
			local access = case.access
			local reads, organizes = access.messages ~= "none", access.messages == "organize"
			local creates, manages, sends = access.drafts ~= "none", access.drafts == "manage", access.sending == "send"
			local label = access.messages .. "/" .. access.drafts .. "/" .. access.sending

			local expected = {"getProfile"}
			for _, group in {
				{reads, {"listMailFolders", "folders.get", "messages.getConversation"}},
				{reads or manages, {"messages.list", "messages.get", "attachments.list", "attachments.get"}},
				{creates, {"messages.createDraft"}},
				{creates and reads, {"messages.createReply", "messages.createReplyAll", "messages.createForward"}},
				{organizes or manages, {"messages.update"}},
				{manages, {"messages.delete", "attachments.add", "attachments.delete"}},
				{organizes, {"messages.updateMany", "messages.move", "messages.moveMany", "folders.create", "folders.update", "folders.delete"}},
				{sends, {"messages.send"}},
				{sends and reads, {"messages.reply", "messages.replyAll", "messages.forward"}},
			} do
				if group[1] then expected = m.concat(expected, group[2]) end
			end
			local result, failure = m.exports({}, "oauth", nil, nil, access)
			assert(result and not failure and result.type == "result", label .. ": " .. tostring(failure or result.error))
			m.sortedEqual(expected, result.exports)

			local r, err = m.resolve(publisher, {}, nil, "oauth", access)
			assert(r and not err, tostring(err))
			assert(m.equal(r.Scopes, m.concat({"offline_access", "User.Read"}, case.scopes)), "requested OAuth scopes for " .. label .. ": " .. table.concat(r.Scopes, " "))
			r.Context.Auth.oauth.access_token = "fixture-token"

			gated(r, true, {"GET " .. api .. "?$select=userPrincipalName"})
			gated(r, reads, {
				"GET " .. api .. "/mailFolders?$top=100", "GET " .. api .. "/mailFolders/inbox", "GET " .. api .. "/mailFolders/F1/childFolders",
				"GET " .. api .. "/mailFolders/inbox/messages?%24skip=10", "GET " .. api .. "/messages?$search=%22from%3Aana%22",
			})
			gated(r, reads or manages, {
				"GET " .. api .. "/mailFolders/drafts/messages?%24skip=10", "GET " .. api .. "/messages/AAMk-_%3D",
				"GET " .. api .. "/messages/m1/attachments", "GET " .. api .. "/messages/m1/attachments/A1%3D/$value",
			})
			gated(r, creates, {"POST " .. api .. "/messages"})
			gated(r, creates and reads, {
				"POST " .. api .. "/messages/m1/createReply", "POST " .. api .. "/messages/m1/createReplyAll", "POST " .. api .. "/messages/m1/createForward",
			})
			gated(r, manages, {"POST " .. api .. "/messages/m1/attachments", "DELETE " .. api .. "/messages/m1", "DELETE " .. api .. "/messages/m1/attachments/A1%3D"})
			gated(r, organizes or manages, {"PATCH " .. api .. "/messages/m1"})
			gated(r, organizes, {
				"POST " .. api .. "/messages/m1/move", "POST " .. api .. "/mailFolders", "POST " .. api .. "/mailFolders/F1/childFolders",
				"PATCH " .. api .. "/mailFolders/F1", "DELETE " .. api .. "/mailFolders/F1",
			})
			gated(r, sends, {"POST " .. api .. "/sendMail"})
			gated(r, sends and reads, {"POST " .. api .. "/messages/m1/reply", "POST " .. api .. "/messages/m1/replyAll", "POST " .. api .. "/messages/m1/forward"})
			-- The token stays off Microsoft's token endpoint, batches that could wrap writes, other users
			-- and APIs, lookalike hosts and mailbox routes the connector never calls: sending a draft,
			-- MIME, permanent deletes, copies, folder moves, direct folder posts and deletes, and attachment edits.
			m.routes(r, "Bearer fixture-token", false, {
				"POST https://login.microsoftonline.com/common/oauth2/v2.0/token", "POST https://graph.microsoft.com/v1.0/$batch",
				"GET https://graph.microsoft.com/v1.0/users/other@example.com/messages", "GET https://graph.microsoft.com/beta/me/messages",
				"GET " .. api .. "/events", "GET " .. api .. "/drive", "GET https://graph.microsoft.com.evil.test/v1.0/me",
				"GET " .. api .. "/messages/%2e%2e/x", "GET " .. api .. "/messages/m1/$value", "POST " .. api .. "/messages/m1/send",
				"POST " .. api .. "/messages/m1/permanentDelete", "POST " .. api .. "/messages/m1/copy",
				"POST " .. api .. "/messages/m1/attachments/createUploadSession",
				"POST " .. api .. "/mailFolders/F1/permanentDelete", "POST " .. api .. "/mailFolders/F1/move", "PUT " .. api .. "/messages/m1",
				"GET " .. api .. "/mailFolders/inbox/messages/delta", "POST " .. api .. "/mailFolders/inbox/messages",
				"DELETE " .. api .. "/mailFolders/F1/messages/m1", "PATCH " .. api .. "/messages/m1/attachments/A1",
			})
		end
	end,
}
