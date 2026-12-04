-- Contacts at Read, Other contacts at None: the read operations, their requests, and input that never reaches Google.
return {
	scenario = {publisher = {client_id = "fixture-client", client_secret = "fixture-private-secret"}, config = {}, auth_method = "oauth", auth_config = {}},
	access = {contacts = "read", other_contacts = "none"},
	configure = function()
		requests, responses = {}, {}
		http = {request = function(req)
			table.insert(requests, req)
			assert(#responses > 0, "unexpected request: " .. req.url)
			return fixture.operation({statusCode = 200, headers = {}, body = fixture.reader(table.remove(responses, 1))})
		end}
	end,
	run = function(c)
		local API = "https://people.googleapis.com/v1"
		local FIELDS = "personFields=names%2CemailAddresses%2CphoneNumbers%2Corganizations%2Caddresses%2Cbiographies%2Cbirthdays%2Cmemberships"
		local names = {}
		for name in c do table.insert(names, name) end
		table.sort(names)
		assert(table.concat(names, ",") == "getContactGroup,getPeople,getPerson,listContactGroups,listContacts,searchContacts", table.concat(names, ","))
		local function sent(index, href)
			local req = requests[index]
			assert(req.method == "GET" and req.url == href, req.method .. " " .. req.url)
			assert(req.headers == nil and req.body == nil, "a read sent headers or a body")
		end

		-- Lists ask for the default fields and return [] for an empty page.
		responses = {'{"totalPeople":0}', '{"connections":[{"resourceName":"people/c1","etag":"e1","names":[{"displayName":"Ana Silva"}]}],"nextPageToken":"p2","totalPeople":2}'}
		local empty = c.listContacts()
		assert(type(empty.connections) == "table" and #empty.connections == 0 and json.encode(empty.connections) == "[]", json.encode(empty))
		sent(1, API .. "/people/me/connections?" .. FIELDS)
		local page = c.listContacts({personFields = "names", pageSize = 1, pageToken = "p1", sortOrder = "LAST_MODIFIED_DESCENDING"})
		assert(page.connections[1].resourceName == "people/c1" and page.nextPageToken == "p2")
		sent(2, API .. "/people/me/connections?personFields=names&pageSize=1&pageToken=p1&sortOrder=LAST_MODIFIED_DESCENDING")

		-- A resourceName becomes its path segment.
		responses = {'{"resourceName":"people/c1","etag":"e1"}', '{"resourceName":"people/me"}', '{"responses":[{"requestedResourceName":"people/c1","person":{"resourceName":"people/c1"}},{"requestedResourceName":"people/c404","status":{"code":5}}]}'}
		assert(c.getPerson({resourceName = "people/c1"}).etag == "e1")
		sent(3, API .. "/people/c1?" .. FIELDS)
		c.getPerson({resourceName = "people/me", personFields = "names"})
		sent(4, API .. "/people/me?personFields=names")
		local batch = c.getPeople({resourceNames = {"people/c1", "people/c404"}, personFields = "names"})
		assert(#batch.responses == 2 and batch.responses[2].status.code == 5)
		sent(5, API .. "/people:batchGet?resourceNames=people%2Fc1&resourceNames=people%2Fc404&personFields=names")

		-- A search refreshes Google's index with an empty query, then searches; no result is [].
		responses = {"{}", '{"results":[{"person":{"resourceName":"people/c1"}}]}', "{}"}
		assert(c.searchContacts({query = "ana", pageSize = 5}).results[1].person.resourceName == "people/c1")
		sent(6, API .. "/people:searchContacts?query=&readMask=names")
		sent(7, API .. "/people:searchContacts?query=ana&readMask=names%2CemailAddresses%2CphoneNumbers%2Corganizations%2Caddresses%2Cbiographies%2Cbirthdays%2Cmemberships&pageSize=5")
		-- A run refreshes the index once.
		local none = c.searchContacts({query = "zz", readMask = "names"})
		assert(json.encode(none.results) == "[]", json.encode(none))
		sent(8, API .. "/people:searchContacts?query=zz&readMask=names")

		-- Groups: members are asked for by default.
		responses = {'{"contactGroups":[{"resourceName":"contactGroups/myContacts","groupType":"SYSTEM_CONTACT_GROUP"}],"totalItems":1}', '{"resourceName":"contactGroups/1a2b","memberResourceNames":["people/c1"]}', '{"resourceName":"contactGroups/myContacts"}'}
		assert(c.listContactGroups({pageSize = 1000}).contactGroups[1].groupType == "SYSTEM_CONTACT_GROUP")
		sent(9, API .. "/contactGroups?pageSize=1000")
		assert(c.getContactGroup({resourceName = "contactGroups/1a2b"}).memberResourceNames[1] == "people/c1")
		sent(10, API .. "/contactGroups/1a2b?maxMembers=1000")
		c.getContactGroup({resourceName = "contactGroups/myContacts", maxMembers = 0, groupFields = "name"})
		sent(11, API .. "/contactGroups/myContacts?maxMembers=0&groupFields=name")
		assert(#responses == 0)

		-- Invalid input never reaches Google, a search's refresh included.
		local before = #requests
		for _, call in {
			{c.getPerson, {resourceName = "c1"}}, {c.getPerson, {resourceName = "contactGroups/1a2b"}}, {c.getPerson, {resourceName = "people/c1/connections"}},
			{c.getPerson, {resourceName = "people/.."}}, {c.getPerson, {resourceName = "people/"}}, {c.getPerson, {resourceName = "otherContacts/people/c1"}}, {c.getPerson, {}}, {c.getPerson, {resourceName = "people/c1", extra = true}},
			{c.getPeople, {resourceNames = {}}}, {c.getPeople, {}},
			{c.searchContacts, {}}, {c.searchContacts, {query = ""}}, {c.searchContacts, {query = "ana", sources = "READ_SOURCE_TYPE_PROFILE"}},
			{c.getContactGroup, {resourceName = "people/c1"}}, {c.listContacts, {resourceName = "people/c1"}},
		} :: {{any}} do
			assert(not pcall(call[1], call[2]), "accepted " .. json.encode(call[2]))
		end
		assert(#requests == before, "invalid input reached Google")
	end,
}
