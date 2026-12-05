return {
	contract = function(m)
		for _, case in
			{
				{ scopes = {}, exports = {} },
				{ scopes = { "account_info.read" }, exports = { "getCurrentAccount", "getSpaceUsage" } },
				{
					scopes = { "files.metadata.read" },
					exports = {
						"getMetadata",
						"listFolder",
						"listFolderContinue",
						"listFolderGetLatestCursor",
						"listRevisions",
						"search",
						"searchContinue",
						"statFile",
					},
				},
				-- Rows gate exports even when the token holds broader scopes.
				{
					scopes = { "account_info.read", "file_requests.read", "file_requests.write", "sharing.read" },
					access = { sharing = "none", file_requests = "write" },
					exports = {
						"createFileRequest",
						"deleteFileRequest",
						"getCurrentAccount",
						"getFileRequest",
						"getSpaceUsage",
						"listFileRequests",
						"listFileRequestsContinue",
						"updateFileRequest",
					},
				},
			}
		do
			local access = case.access or { sharing = "write", file_requests = "write" }
			local result, err = m.exports({access_mode = "write"}, "oauth", case.scopes, nil, access)
			assert(result and not err, tostring(err))
			if #case.exports == 0 then
				assert(
					result.type == "error"
						and string.find(result.error, "configured bundle has no exports", 1, true),
					"empty grant exposed operations"
				)
			else
				assert(
					result.type == "result" and m.equal(result.exports, case.exports),
					"wrong configured exports"
				)
				-- Discovery validates structured records against this exact export set;
				-- m.exports returns only the introductory text in result.help.
			end
		end
	end,
}
