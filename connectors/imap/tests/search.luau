-- Exercise the public search binding and rate budgets; native IMAP tests cover matching.
return {
	scenario = {publisher = {}, auth_method = "", auth_config = {}, config = {host = "imap.example.com", username = "ada@example.com", password = "fixture-password"}},
	access = {sending = "read"},
	configure = function()
		requests, replies = {}, {}
		imap = {command = function(request)
			table.insert(requests, request)
			assert(#replies > 0, "unexpected command " .. tostring(request.command))
			return fixture.operation(table.remove(replies, 1))
		end}
	end,
	run = function(c)
		local empty = json.decode("[]")
		replies = {{scope = "account", order = "folderThenNewestAdded", messages = empty, complete = false,
			coverage = {searched = {"INBOX"}, excluded = {{folder = "Trash", reason = "trash"}}, failed = empty, pending = {"Archive"}},
			nextPageToken = "opaque-account-page"}}
		local page = c.searchMessages()
		assert(requests[1].command == "searchMessages" and requests[1].folders == nil)
		assert(#page.messages == 0 and not page.complete and page.nextPageToken == "opaque-account-page")
		assert(page.coverage.pending[1] == "Archive" and page.coverage.excluded[1].folder == "Trash")
		assert(houston.rateLimit.get("mailbox_operations").user.used == 5)

		local opts = {folders = {"inbox", "sent"}, includeJunk = true, includeTrash = true, maxResults = 25,
			filter = {all = {{any = {{from = "alice@example.com"}, {from = "bob@example.com"}}},
				{subject = "invoice"}, {since = "2026-11-01"}, {['not'] = {draft = true}}}}}
		replies = {{scope = "folders", order = "folderThenNewestAdded", messages = {{id = "7:43:INBOX", folder = "INBOX", subject = "Invoice"}},
			complete = false, coverage = {searched = {"INBOX"}, excluded = empty, failed = empty, pending = {"Sent"}}, nextPageToken = "opaque-folder-page"}}
		page = c.searchMessages(opts)
		local request = requests[2]
		assert(request.command == "searchMessages" and request.folders[2] == "sent" and request.includeJunk and request.includeTrash)
		assert(request.maxResults == 25 and request.filter.all[1].any[2].from == "bob@example.com")
		assert(request.filter.all[4]['not'].draft == true and opts.command == nil, "preserve structured filters and caller options")
		assert(page.messages[1].id == "7:43:INBOX" and page.messages[1].subject == "Invoice")
		assert(houston.rateLimit.get("mailbox_operations").user.used == 7)

		opts.pageToken = page.nextPageToken
		replies = {{scope = "folders", order = "folderThenNewestAdded", messages = empty, complete = false,
			coverage = {searched = {"INBOX"}, excluded = empty, failed = {{folder = "Sent", error = "permission denied"}}, pending = empty}}}
		page = c.searchMessages(opts)
		assert(requests[3].pageToken == "opaque-folder-page" and requests[3].filter.all[3].since == "2026-11-01")
		assert(page.nextPageToken == nil and not page.complete and page.coverage.failed[1].folder == "Sent", "preserve failed coverage at the end of pagination")

		replies = {{messages = empty, complete = true}}
		c.searchMessages({folders = {"INBOX", "Sent", "Archive", "Drafts", "Receipts", "Projects"}})
		local reads = houston.rateLimit.get("mailbox_operations")
		assert(reads.user.used == 14 and houston.rateLimit.get("sent_messages").user.used == 0)
		houston.rateLimit.consume("mailbox_operations", reads.user.remaining - 4)
		local ok, err = pcall(c.searchMessages, {})
		assert(not ok and err.code == "rate_limited" and #requests == 4, "account search must reserve its folder budget before IMAP")
		assert(houston.rateLimit.get("mailbox_operations").user.remaining == 4, "failed reservation must be atomic")
		replies = {{messages = empty, complete = true}}
		assert(c.searchMessages({folders = {"INBOX"}}).complete)
		assert(houston.rateLimit.get("mailbox_operations").user.remaining == 3 and #requests == 5)
		assert(not pcall(c.searchMessages, "invoice") and #requests == 5, "search takes named options")
	end,
}
