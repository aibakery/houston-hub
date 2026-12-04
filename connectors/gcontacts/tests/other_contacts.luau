-- Contacts at Read, Other contacts at Read: Other contacts can be listed and searched, never copied.
return {
	scenario = {publisher = {client_id = "fixture-client", client_secret = "fixture-private-secret"}, config = {}, auth_method = "oauth", auth_config = {}},
	access = {contacts = "read", other_contacts = "read"},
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
		local names = {}
		for name in c do table.insert(names, name) end
		table.sort(names)
		assert(table.concat(names, ",") == "getContactGroup,getPeople,getPerson,listContactGroups,listContacts,listOtherContacts,searchContacts,searchOtherContacts", table.concat(names, ","))

		responses = {'{"totalSize":0}', '{"otherContacts":[{"resourceName":"otherContacts/c9","emailAddresses":[{"value":"bo@example.com"}]}],"totalSize":1}'}
		assert(json.encode(c.listOtherContacts().otherContacts) == "[]")
		assert(requests[1].url == API .. "/otherContacts?readMask=names%2CemailAddresses%2CphoneNumbers", requests[1].url)
		assert(c.listOtherContacts({readMask = "emailAddresses", pageSize = 1000, pageToken = "p2"}).otherContacts[1].resourceName == "otherContacts/c9")
		assert(requests[2].url == API .. "/otherContacts?readMask=emailAddresses&pageSize=1000&pageToken=p2", requests[2].url)

		responses = {"{}", '{"results":[{"person":{"resourceName":"otherContacts/c9"}}]}'}
		assert(c.searchOtherContacts({query = "bo@"}).results[1].person.resourceName == "otherContacts/c9")
		assert(requests[3].method == "GET" and requests[3].url == API .. "/otherContacts:search?query=&readMask=names", requests[3].url)
		assert(requests[4].url == API .. "/otherContacts:search?query=bo%40&readMask=names%2CemailAddresses%2CphoneNumbers", requests[4].url)

		local before = #requests
		assert(not pcall(c.searchOtherContacts, {}))
		assert(not pcall(c.listOtherContacts, {sources = "READ_SOURCE_TYPE_PROFILE"}))
		assert(#requests == before and #responses == 0, "invalid input reached Google")
	end,
}
