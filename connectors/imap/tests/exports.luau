-- Each access level adds only its own operations, with help for exactly those.
return {
	contract = function(m)
		local config = {host = "imap.example.com", username = "ada@example.com", password = "fixture-password", smtp_host = "smtp.example.com"}
		local reading = {"listMailFolders", "listMessages", "searchMessages", "getMessages", "getMessage", "getAttachment"}
		local drafting = m.concat(reading, {"createDraft", "updateDraft", "deleteDraft"})
		local organizing = m.concat(drafting, {"setFlags", "moveMessages", "trashMessages", "createFolder"})
		for _, case in {
			{"read", reading},
			{"draft", drafting},
			{"organize", organizing},
			{"send", m.concat(organizing, {"sendMessage", "sendDraft"})},
		} do
			local result, err = m.exports(config, "", nil, nil, {sending = case[1]})
			assert(result and not err and result.type == "result", tostring(err or (result and result.error)))
			m.sortedEqual(case[2], result.exports)
		end
	end,
}
