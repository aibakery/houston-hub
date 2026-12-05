return {
	-- Broad provider scopes must not bypass Read or the default disabled optional features.
	scenario = {publisher = {client_id = "fixture-app-key", client_secret = "fixture-private-secret"}, auth_method = "oauth", granted_scopes = {"account_info.read", "files.metadata.read", "files.content.read", "files.content.write", "sharing.read", "sharing.write", "file_requests.read", "file_requests.write"}},
	config = {access_mode = "read"},
	run = function(c)
		local reads = {}
		for _, name in {
			"getCurrentAccount", "getSpaceUsage", "statFile",
			"getMetadata", "listFolder", "listFolderContinue", "listFolderGetLatestCursor", "search", "searchContinue", "listRevisions",
			"getTemporaryLink", "download", "downloadZip", "export", "getPreview", "getThumbnail",
		} do
			reads[name] = true
			assert(type(c[name]) == "function", "read-only lacks " .. name)
		end
		for name in c do
			assert(name == "help" or reads[name], "read-only exposes " .. name)
		end
	end,
}
