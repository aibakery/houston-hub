return {
	scenario = {
		publisher = {client_id = "fixture-client", client_secret = "fixture-private-secret"},
		config = {access_mode = "read", root = "/Reports", drive_id = "fixture-library"},
		auth_method = "oauth",
	},
	access = {data = "write"},
	configure = function()
		requests = {}
		listTemplate = "documentLibrary"
		http = {request = function(req)
			table.insert(requests, req)
			local body = if string.find(req.url, "?$select=list", 1, true)
				then json.encode({list = {template = listTemplate}}) else '{"id":"5","value":[]}'
			return fixture.operation({statusCode = 200, headers = {}, body = fixture.reader(body)})
		end}
	end,
	run = function(c)
		local listURL = "https://graph.microsoft.com/v1.0/sites/root/lists/documents"
		for _, template in {"documentLibrary", "unknown", ""} do
			listTemplate = template
			for _, invoke in {
				function() c.lists.listItems({siteId = "root", listId = "documents"}) end,
				function() c.lists.listItems({nextLink = listURL .. "/items?$skiptoken=next"}) end,
				function() c.lists.getItem({siteId = "root", listId = "documents", itemId = "5"}) end,
				function() c.lists.createItem({siteId = "root", listId = "documents", fields = {Title = "changed"}}) end,
				function() c.lists.updateItem({siteId = "root", listId = "documents", itemId = "5", fields = {FileLeafRef = "renamed.txt"}}) end,
				function() c.lists.deleteItem({siteId = "root", listId = "documents", itemId = "5"}) end,
			} do
				requests = {}
				assert(not pcall(invoke), "unverified list type reached item operations")
				assert(#requests == 1 and requests[1].method == "GET" and requests[1].url == listURL .. "?$select=list",
					"document-library refusal must precede item reads and mutations")
			end
		end
		listTemplate = "genericList"
		requests = {}
		assert(c.lists.createItem({siteId = "root", listId = "documents", fields = {Title = "new"}}).id == "5")
		assert(#requests == 2 and requests[2].method == "POST" and requests[2].url == listURL .. "/items")
	end,
}
