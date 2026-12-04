-- Contacts at Write, Other contacts at None: no operation reaches Other contacts, the copy included.
return {
	scenario = {publisher = {client_id = "fixture-client", client_secret = "fixture-private-secret"}, config = {}, auth_method = "oauth", auth_config = {}},
	access = {contacts = "write", other_contacts = "none"},
	configure = function()
		http = {request = function(req) error("unexpected request: " .. req.url) end}
	end,
	run = function(c)
		local names = {}
		for name in c do table.insert(names, name) end
		table.sort(names)
		assert(table.concat(names, ",") == "createContact,createContactGroup,deleteContact,deleteContactGroup,getContactGroup,getPeople,getPerson,"
			.. "listContactGroups,listContacts,modifyContactGroupMembers,searchContacts,updateContact,updateContactGroup", table.concat(names, ","))
	end,
}
