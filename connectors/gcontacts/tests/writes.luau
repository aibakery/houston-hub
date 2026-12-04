-- Contacts at Write, Other contacts at Read: every operation, and the requests the writes send.
return {
	scenario = {publisher = {client_id = "fixture-client", client_secret = "fixture-private-secret"}, config = {}, auth_method = "oauth", auth_config = {}},
	access = {contacts = "write", other_contacts = "read"},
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
		assert(table.concat(names, ",") == "copyOtherContactToMyContactsGroup,createContact,createContactGroup,deleteContact,deleteContactGroup,getContactGroup,getPeople,getPerson,"
			.. "listContactGroups,listContacts,listOtherContacts,modifyContactGroupMembers,searchContacts,searchOtherContacts,updateContact,updateContactGroup", table.concat(names, ","))
		local function sent(method, href, body)
			local req = requests[#requests]
			assert(req.method == method and req.url == href, req.method .. " " .. req.url)
			assert(req.headers == nil or req.headers.Authorization == nil, "connector set credentials")
			if body then
				assert(req.headers["Content-Type"][1] == "application/json")
				assert(req.body == body, req.body)
			else
				assert(req.body == nil and req.headers == nil, "unexpected body")
			end
		end

		responses = {'{"resourceName":"people/c1","etag":"e1"}'}
		assert(c.createContact({names = {{givenName = "Ana", familyName = "Silva"}}, emailAddresses = {{value = "ana@example.com", type = "work"}}}).resourceName == "people/c1")
		sent("POST", API .. "/people:createContact?" .. FIELDS, '{"emailAddresses":[{"type":"work","value":"ana@example.com"}],"names":[{"familyName":"Silva","givenName":"Ana"}]}')

		-- An update names its fields and carries the etag of the last read; resourceName goes in the path only.
		responses = {'{"resourceName":"people/c1","etag":"e2"}'}
		assert(c.updateContact({resourceName = "people/c1", etag = "e1", updatePersonFields = "emailAddresses", personFields = "emailAddresses",
			emailAddresses = {{value = "ana@example.org"}}}).etag == "e2")
		sent("PATCH", API .. "/people/c1:updateContact?updatePersonFields=emailAddresses&personFields=emailAddresses", '{"emailAddresses":[{"value":"ana@example.org"}],"etag":"e1"}')

		responses = {"{}", '{"resourceName":"contactGroups/1a2b","name":"Suppliers"}', '{"resourceName":"contactGroups/1a2b","name":"Key suppliers"}', "{}", "{}"}
		assert(next(c.deleteContact({resourceName = "people/c1"})) == nil)
		sent("DELETE", API .. "/people/c1:deleteContact")
		assert(c.createContactGroup({contactGroup = {name = "Suppliers"}}).name == "Suppliers")
		sent("POST", API .. "/contactGroups", '{"contactGroup":{"name":"Suppliers"}}')
		c.updateContactGroup({resourceName = "contactGroups/1a2b", contactGroup = {name = "Key suppliers", etag = "g1"}})
		sent("PUT", API .. "/contactGroups/1a2b", '{"contactGroup":{"etag":"g1","name":"Key suppliers"}}')
		c.modifyContactGroupMembers({resourceName = "contactGroups/1a2b", resourceNamesToAdd = {"people/c1"}, resourceNamesToRemove = {"people/c2"}})
		sent("POST", API .. "/contactGroups/1a2b/members:modify", '{"resourceNamesToAdd":["people/c1"],"resourceNamesToRemove":["people/c2"]}')
		-- Deleting a group never asks Google to delete its contacts.
		c.deleteContactGroup({resourceName = "contactGroups/1a2b"})
		sent("DELETE", API .. "/contactGroups/1a2b")

		responses = {'{"resourceName":"people/c7","etag":"e7"}'}
		assert(c.copyOtherContactToMyContactsGroup({resourceName = "otherContacts/c9"}).resourceName == "people/c7")
		sent("POST", API .. "/otherContacts/c9:copyOtherContactToMyContactsGroup", '{"copyMask":"names,emailAddresses,phoneNumbers"}')
		assert(#responses == 0)

		local before = #requests
		for _, call in {
			{c.deleteContactGroup, {resourceName = "contactGroups/1a2b", deleteContacts = true}},
			{c.updateContact, {resourceName = "people/c1", updatePersonFields = "names", names = {{givenName = "Ana"}}}},
			{c.updateContact, {resourceName = "people/c1", etag = "e1", names = {{givenName = "Ana"}}}},
			{c.updateContact, {resourceName = "otherContacts/c9", etag = "e1", updatePersonFields = "names"}},
			{c.deleteContact, {resourceName = "contactGroups/1a2b"}}, {c.deleteContact, {resourceName = "people/c1", extra = 1}},
			{c.createContactGroup, {}}, {c.createContactGroup, {contactGroup = {}}},
			{c.updateContactGroup, {resourceName = "contactGroups/1a2b"}},
			{c.modifyContactGroupMembers, {resourceName = "people/c1", resourceNamesToAdd = {"people/c2"}}},
			{c.copyOtherContactToMyContactsGroup, {resourceName = "people/c1"}},
			{c.createContact, {}}, {c.createContact, {personFields = "names"}}, {c.createContact, {names = {}}},
			{c.modifyContactGroupMembers, {resourceName = "contactGroups/1a2b"}}, {c.modifyContactGroupMembers, {resourceName = "contactGroups/1a2b", resourceNamesToAdd = {}}},
		} :: {{any}} do
			assert(not pcall(call[1], call[2]), "accepted " .. json.encode(call[2]))
		end
		assert(#requests == before, "invalid input reached Google")
	end,
}
