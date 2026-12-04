-- Every documented example runs as a real call and sends the request it documents. Write with
-- Other contacts documents every operation.
local API = "https://people.googleapis.com/v1"
local FIELDS = "names%2CemailAddresses%2CphoneNumbers%2Corganizations%2Caddresses%2Cbiographies%2Cbirthdays%2Cmemberships"
local OTHER = "names%2CemailAddresses%2CphoneNumbers"
local ANA = "/people/c1234567890"
-- For each operation, the last request of each example: method, URL after the API base, and body.
local expected = {
	listContacts = {{"GET", "/people/me/connections?personFields=" .. FIELDS},
		{"GET", "/people/me/connections?personFields=names%2CemailAddresses&pageSize=1000&sortOrder=LAST_MODIFIED_DESCENDING"}},
	getPerson = {{"GET", ANA .. "?personFields=" .. FIELDS}, {"GET", ANA .. "?personFields=names%2CphoneNumbers"}},
	getPeople = {{"GET", "/people:batchGet?resourceNames=people%2Fc1234567890&resourceNames=people%2Fc9876543210&personFields=names%2CemailAddresses"}},
	searchContacts = {{"GET", "/people:searchContacts?query=ana&readMask=" .. FIELDS}, {"GET", "/people:searchContacts?query=%2B33%206&readMask=names%2CphoneNumbers"}},
	listContactGroups = {{"GET", "/contactGroups"}, {"GET", "/contactGroups?pageSize=1000"}},
	getContactGroup = {{"GET", "/contactGroups/myContacts?maxMembers=1000"}, {"GET", "/contactGroups/1a2b3c?maxMembers=0"}},
	listOtherContacts = {{"GET", "/otherContacts?readMask=" .. OTHER}, {"GET", "/otherContacts?readMask=" .. OTHER .. "&pageSize=1000"}},
	searchOtherContacts = {{"GET", "/otherContacts:search?query=ana%40&readMask=" .. OTHER}},
	createContact = {{"POST", "/people:createContact?personFields=" .. FIELDS,
		'{"emailAddresses":[{"type":"work","value":"ana@example.com"}],"names":[{"familyName":"Silva","givenName":"Ana"}],"organizations":[{"name":"Example Corp","title":"CTO"}],"phoneNumbers":[{"type":"mobile","value":"+33 6 12 34 56 78"}]}'}},
	updateContact = {{"PATCH", ANA .. ":updateContact?updatePersonFields=emailAddresses&personFields=" .. FIELDS,
		'{"emailAddresses":[{"type":"work","value":"ana@example.com"},{"type":"home","value":"ana.silva@example.org"}],"etag":"%EgUBAi43PRoEAQIFByIMR0xQYzRwTnN0TkU9"}'}},
	deleteContact = {{"DELETE", ANA .. ":deleteContact"}},
	createContactGroup = {{"POST", "/contactGroups", '{"contactGroup":{"name":"Suppliers"}}'}},
	updateContactGroup = {{"PUT", "/contactGroups/1a2b3c", '{"contactGroup":{"name":"Key suppliers"}}'}},
	deleteContactGroup = {{"DELETE", "/contactGroups/1a2b3c"}},
	modifyContactGroupMembers = {{"POST", "/contactGroups/1a2b3c/members:modify", '{"resourceNamesToAdd":["people/c1234567890"]}'},
		{"POST", "/contactGroups/starred/members:modify", '{"resourceNamesToRemove":["people/c1234567890"]}'}},
	copyOtherContactToMyContactsGroup = {{"POST", "/otherContacts/c1234567890:copyOtherContactToMyContactsGroup", '{"copyMask":"names,emailAddresses,phoneNumbers"}'}},
}
return {
	scenario = {publisher = {client_id = "fixture-client", client_secret = "fixture-private-secret"}, config = {}, auth_method = "oauth", auth_config = {}},
	access = {contacts = "write", other_contacts = "read"},
	configure = function()
		requests = {}
		http = {request = function(req)
			table.insert(requests, req)
			return fixture.operation({statusCode = 200, headers = {}, body = fixture.reader('{"resourceName":"people/c1"}')})
		end}
	end,
	run = function(c)
		for name in c do
			local calls = assert(expected[name], name .. " has no expected example")
			local index = 1
			while true do
				local before = #requests
				local ok, err = pcall(fixture.example, name, index)
				if not ok and string.find(tostring(err), "example index out of range", 1, true) then break end
				assert(ok, name .. ": " .. tostring(err))
				local want = assert(calls[index], name .. " example " .. tostring(index) .. " has no expected request")
				local sent = requests[#requests]
				assert(#requests > before and sent.method == want[1] and sent.url == API .. want[2], name .. " sent " .. sent.method .. " " .. sent.url)
				assert(sent.body == want[3], name .. " sent " .. tostring(sent.body))
				index += 1
			end
			assert(index - 1 == #calls, name .. " lost a documented example")
		end
	end,
}
