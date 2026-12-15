return {
	scenario = {publisher = {client_id = "fixture-client", client_secret = "fixture-secret"}, config = {access_mode = "read", root = "/"}, auth_method = "oauth", facts = {account_id = "account", root_namespace_id = "team:root"}},
	configure = function()
		account, calls = {}, 0
		http = {request = function(request)
			calls += 1
			assert(request.url == "https://api.dropboxapi.com/2/users/get_current_account" and request.headers["Dropbox-API-Path-Root"] == nil)
			return fixture.operation({statusCode = 200, headers = {}, body = fixture.reader(json.encode(account))})
		end}
	end,
	run = function()
		local function verify(expected)
			local ok, err = pcall(function() return fixture.volume("filesystem.luau", "capabilities") end)
			assert(not ok and err.code == expected, tostring(err))
		end
		for _, metadata in {{}, {root_namespace_id = ""}, {root_namespace_id = "bad/namespace"}, {root_namespace_id = 42}} do
			account = {account_id = "account", root_info = metadata}; verify("transfer_failed")
		end
		account = {account_id = "other", root_info = {root_namespace_id = "team:root"}}; verify("root_changed")
		account = {account_id = "account", root_info = {root_namespace_id = "other-root"}}; verify("root_changed")
		account = {account_id = "account", root_info = {[".tag"] = "user", root_namespace_id = "team:root", home_namespace_id = "different-home"}}
		assert(fixture.volume("filesystem.luau", "capabilities").seek and calls == 7)
		assert(fixture.volume("filesystem.luau", "stat", {"."}).kind == "directory" and calls == 7)
	end,
}
