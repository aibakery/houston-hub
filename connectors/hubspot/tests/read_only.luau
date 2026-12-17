return {
	scenario = {publisher = {}, config = {}, auth_method = "token", auth_config = {token = "fixture-token"}},
	configure = function()
		requests, responses = {}, {}
		http = {request = function(req)
			for name in req.headers or {} do assert(string.lower(name) ~= "authorization", "the proxy injects Authorization") end
			table.insert(requests, req)
			assert(#responses > 0, "unexpected request: " .. req.url)
			local response = table.remove(responses, 1)
			return fixture.operation({statusCode = response.status or 200, headers = response.headers or {}, body = fixture.reader(response.body or "")})
		end}
	end,
	run = function(c)
		local API = "https://api.hubapi.com"
		local OBJECTS = API .. "/crm/objects/2026-09/"
		local function last() return requests[#requests] end
		local function same(a: any, b: any): boolean
			if type(a) ~= "table" or type(b) ~= "table" then return a == b end
			for key, value in a do if not same(value, b[key]) then return false end end
			for key in b do if a[key] == nil then return false end end
			return true
		end
		local function get(href: string)
			assert(last().method == "GET" and last().url == href and last().body == nil, last().method .. " " .. last().url)
		end
		local function post(href: string, expected: any)
			assert(last().method == "POST" and last().url == href, last().method .. " " .. last().url)
			assert(last().headers["Content-Type"][1] == "application/json", "JSON body without Content-Type")
			assert(same(json.decode(last().body), expected), "unexpected body " .. last().body)
		end
		local function empty(value: any)
			assert(#value.results == 0 and json.encode(value.results) == "[]", json.encode(value))
		end
		local function rejected(fn: (...any) -> any, ...: any)
			local before = #requests
			local ok = pcall(fn, ...)
			assert(not ok, "invalid input succeeded")
			assert(#requests == before, "invalid input reached the provider")
		end
		local function fails(expected: {string}, fn: (...any) -> any, ...: any)
			local ok, err = pcall(fn, ...)
			assert(not ok, "call succeeded")
			for _, text in expected do assert(string.find(tostring(err), text, 1, true), "missing " .. text .. " in " .. tostring(err)) end
		end
		local names = {}
		for name in c do table.insert(names, name) end
		table.sort(names)
		assert(table.concat(names, ",") == "batchReadAssociations,batchReadObjects,getObject,getOwner,getPipeline,getProperty,listAssociationLabels,"
			.. "listAssociations,listObjects,listOwners,listPipelines,listProperties,searchObjects", "read-only got " .. table.concat(names, ","))

		-- Records: one page at a time, query lists comma-separated in a fixed order, archived only when true.
		responses = {
			{body = '{"results":[{"id":"101","properties":{"email":"ana@example.com","firstname":"Ana"},"archived":false}],"paging":{"next":{"after":"102","link":"x"}}}'},
			{body = '{"results":[]}'}, {body = '{}'}, {body = '{"results":[]}'},
			{body = '{"id":"101","properties":{"email":"ana@example.com"},"associations":{"companies":{"results":[{"id":"512","type":"contact_to_company"}]}}}'},
			{body = '{"id":"512","properties":{"name":"Acme"}}'},
		}
		local page = c.listObjects({objectType = "contacts", limit = 2, after = "100", properties = {"email", "first name"},
			propertiesWithHistory = {"lifecyclestage"}, associations = {"companies", "deals"}, archived = true})
		get(OBJECTS .. "contacts?limit=2&after=100&properties=email,first%20name&propertiesWithHistory=lifecyclestage&associations=companies,deals&archived=true")
		assert(page.results[1].properties.firstname == "Ana" and page.paging.next.after == "102", json.encode(page))
		empty(c.listObjects({objectType = "contacts", after = page.paging.next.after}))
		get(OBJECTS .. "contacts?after=102")
		empty(c.listObjects({objectType = "deals", archived = false}))
		get(OBJECTS .. "deals")
		-- A cursor cannot add query parameters of its own.
		empty(c.listObjects({objectType = "contacts", after = "1&archived=true"}))
		get(OBJECTS .. "contacts?after=1%26archived%3Dtrue")
		local contact = c.getObject({objectType = "contacts", objectId = "ana@example.com", idProperty = "email", properties = {"email"}, associations = {"companies"}})
		get(OBJECTS .. "contacts/ana%40example.com?idProperty=email&properties=email&associations=companies")
		assert(contact.associations.companies.results[1].id == "512", json.encode(contact))
		assert(c.getObject({objectType = "companies", objectId = "512", propertiesWithHistory = {"name"}, archived = true}).properties.name == "Acme")
		get(OBJECTS .. "companies/512?propertiesWithHistory=name&archived=true")
		-- A unique property value may hold characters such as a colon, sent percent-encoded.
		responses = {{body = '{"id":"77","properties":{"sku":"sku:123"}}'}}
		assert(c.getObject({objectType = "contacts", objectId = "sku:123", idProperty = "sku"}).id == "77")
		get(OBJECTS .. "contacts/sku%3A123?idProperty=sku")

		-- Search and batch reads POST exactly the given fields; 207 partial batches are results.
		responses = {
			{body = '{"total":1,"results":[{"id":"9876","properties":{"dealname":"Renewal"}}],"paging":{"next":{"after":"21"}}}'},
			{body = '{"total":0,"results":[]}'},
			{status = 207, body = '{"status":"COMPLETE","results":[{"id":"101"}],"numErrors":1,"errors":[{"status":"error","category":"OBJECT_NOT_FOUND","message":"Could not get some CONTACT objects"}]}'},
			{body = '{"status":"COMPLETE","results":[{"id":"101","properties":{"email":"ana@example.com"}}]}'},
			{body = '{"status":"COMPLETE","results":[]}'}, {body = '{"status":"COMPLETE"}'},
		}
		local filterGroups = {{filters = {{propertyName = "dealstage", operator = "EQ", value = "contractsent"}}},
			{filters = {{propertyName = "amount", operator = "BETWEEN", value = "1000", highValue = "5000"}, {propertyName = "hs_tag_ids", operator = "IN", values = {"a", "b"}}}}}
		local sorts = {{propertyName = "closedate", direction = "ASCENDING"}}
		local found = c.searchObjects({objectType = "deals", query = "renewal", filterGroups = filterGroups, sorts = sorts,
			properties = {"dealname"}, limit = 200, after = "20"})
		assert(found.total == 1 and found.results[1].id == "9876" and found.paging.next.after == "21")
		post(OBJECTS .. "deals/search", {query = "renewal", filterGroups = filterGroups, sorts = sorts, properties = {"dealname"}, limit = 200, after = "20"})
		local none = c.searchObjects({objectType = "notes"})
		empty(none)
		assert(none.total == 0 and last().body == "{}", last().body)
		post(OBJECTS .. "notes/search", {})
		local batch = c.batchReadObjects({objectType = "contacts", inputs = {{id = "101"}, {id = "999"}}, properties = {"email"},
			propertiesWithHistory = {"lifecyclestage"}, archived = true})
		assert(batch.results[1].id == "101" and batch.numErrors == 1 and batch.errors[1].category == "OBJECT_NOT_FOUND")
		post(OBJECTS .. "contacts/batch/read?archived=true", {inputs = {{id = "101"}, {id = "999"}}, properties = {"email"}, propertiesWithHistory = {"lifecyclestage"}})
		c.batchReadObjects({objectType = "contacts", idProperty = "email", inputs = {{id = "ana@example.com"}}})
		post(OBJECTS .. "contacts/batch/read", {idProperty = "email", inputs = {{id = "ana@example.com"}}})
		-- Body IDs are JSON values, not path segments: any nonempty unique value goes out unchanged.
		empty(c.batchReadObjects({objectType = "companies", idProperty = "path", inputs = {{id = "a/b"}, {id = "50%"}, {id = ".."}}}))
		post(OBJECTS .. "companies/batch/read", {idProperty = "path", inputs = {{id = "a/b"}, {id = "50%"}, {id = ".."}}})
		empty(c.batchReadObjects({objectType = "tickets", inputs = {{id = "5"}}}))
		post(OBJECTS .. "tickets/batch/read", {inputs = {{id = "5"}}})

		-- Associations between records, read one record or many at a time, and their labels.
		responses = {
			{body = '{"results":[{"toObjectId":101,"associationTypes":[{"category":"HUBSPOT_DEFINED","typeId":3,"label":null}]}],"paging":{"next":{"after":"x2"}}}'},
			{body = '{"results":[]}'},
			{status = 207, body = '{"status":"COMPLETE","results":[{"from":{"id":"9876"},"to":[{"toObjectId":512,"associationTypes":[{"category":"HUBSPOT_DEFINED","typeId":5,"label":"Primary"}]}]}],"errors":[{"status":"error","category":"OBJECT_NOT_FOUND"}]}'},
			{body = '{"status":"COMPLETE","results":[]}'},
			{body = '{"results":[{"category":"HUBSPOT_DEFINED","typeId":1,"label":"Primary"},{"category":"USER_DEFINED","typeId":36,"label":"Decision maker"}]}'},
			{body = '{"results":[]}'},
		}
		local linked = c.listAssociations({objectType = "deals", objectId = "9876", toObjectType = "contacts", limit = 500, after = "x1"})
		get(OBJECTS .. "deals/9876/associations/contacts?limit=500&after=x1")
		assert(linked.results[1].toObjectId == 101 and linked.paging.next.after == "x2")
		empty(c.listAssociations({objectType = "contacts", objectId = "101", toObjectType = "notes"}))
		get(OBJECTS .. "contacts/101/associations/notes")
		local many = c.batchReadAssociations({fromObjectType = "deals", toObjectType = "companies", inputs = {{id = "9876"}, {id = "9877", after = "abc"}}})
		assert(many.results[1].to[1].associationTypes[1].label == "Primary" and many.errors[1].category == "OBJECT_NOT_FOUND")
		post(API .. "/crm/associations/2026-09/deals/companies/batch/read", {inputs = {{id = "9876"}, {id = "9877", after = "abc"}}})
		empty(c.batchReadAssociations({fromObjectType = "contacts", toObjectType = "notes", inputs = {{id = "101"}}}))
		post(API .. "/crm/associations/2026-09/contacts/notes/batch/read", {inputs = {{id = "101"}}})
		assert(c.listAssociationLabels({fromObjectType = "contacts", toObjectType = "companies"}).results[2].typeId == 36)
		get(API .. "/crm/associations/2026-09/contacts/companies/labels")
		empty(c.listAssociationLabels({fromObjectType = "tickets", toObjectType = "deals"}))
		get(API .. "/crm/associations/2026-09/tickets/deals/labels")

		-- Pipelines, owners and property definitions.
		responses = {
			{body = '{"results":[{"id":"default","label":"Sales Pipeline","stages":[{"id":"appointmentscheduled","label":"Appointment scheduled","metadata":{"probability":"0.2"}}]}]}'},
			{body = '{"results":[]}'},
			{body = '{"id":"0","label":"Support Pipeline","stages":[{"id":"1","metadata":{"ticketState":"OPEN"}}]}'},
			{body = '{"results":[{"id":"41629779","email":"ana@example.com","userId":9586504,"type":"PERSON","teams":[]}],"paging":{"next":{"after":"6"}}}'},
			{body = '{"results":[]}'},
			{body = '{"id":"41629779","userId":9586504,"firstName":"Ana"}'},
			{body = '{"results":[{"name":"dealstage","type":"enumeration","options":[{"label":"Closed won","value":"closedwon"}]}]}'},
			{body = '{}'},
			{body = '{"name":"hs_task_status","options":[{"value":"NOT_STARTED"},{"value":"COMPLETED"}]}'},
		}
		assert(c.listPipelines({objectType = "deals"}).results[1].stages[1].id == "appointmentscheduled")
		get(API .. "/crm/pipelines/2026-09/deals")
		empty(c.listPipelines({objectType = "tickets"}))
		get(API .. "/crm/pipelines/2026-09/tickets")
		assert(c.getPipeline({objectType = "tickets", pipelineId = "0"}).stages[1].metadata.ticketState == "OPEN")
		get(API .. "/crm/pipelines/2026-09/tickets/0")
		local owners = c.listOwners({email = "ana@example.com", limit = 500, after = "5", archived = true})
		get(API .. "/crm/owners/2026-09?email=ana%40example.com&limit=500&after=5&archived=true")
		assert(owners.results[1].id == "41629779" and owners.paging.next.after == "6")
		empty(c.listOwners())
		get(API .. "/crm/owners/2026-09")
		assert(c.getOwner({ownerId = "9586504", idProperty = "userId", archived = true}).firstName == "Ana")
		get(API .. "/crm/owners/2026-09/9586504?idProperty=userId&archived=true")
		assert(c.listProperties({objectType = "deals", archived = true}).results[1].options[1].value == "closedwon")
		get(API .. "/crm/properties/2026-09/deals?archived=true")
		empty(c.listProperties({objectType = "emails"}))
		get(API .. "/crm/properties/2026-09/emails")
		assert(c.getProperty({objectType = "tasks", propertyName = "hs_task_status"}).options[2].value == "COMPLETED")
		get(API .. "/crm/properties/2026-09/tasks/hs_task_status")
		assert(#responses == 0)

		-- Invalid input never reaches the network.
		local before = #requests
		rejected(c.listObjects, "contacts")
		rejected(c.listObjects, {objectType = "contacts", sort = "email"})
		rejected(c.listObjects, {})
		rejected(c.listObjects, {objectType = "products"})
		rejected(c.searchObjects, {objectType = "Contacts"})
		rejected(c.listAssociations, {objectType = "deals", objectId = "1", toObjectType = "products"})
		rejected(c.batchReadAssociations, {fromObjectType = "2-1234", toObjectType = "deals", inputs = {{id = "1"}}})
		-- The proxy admits any association type, so Luau keeps it to the nine.
		rejected(c.listAssociations, {objectType = "contacts", objectId = "101", toObjectType = "quotes"})
		rejected(c.listAssociationLabels, {fromObjectType = "contacts", toObjectType = "quotes"})
		rejected(c.batchReadAssociations, {fromObjectType = "quotes", toObjectType = "contacts", inputs = {{id = "7"}}})
		rejected(c.getObject, {objectType = "contacts", objectId = 101})
		rejected(c.getObject, {objectType = "contacts", objectId = "abc"})
		rejected(c.getObject, {objectType = "contacts", objectId = "../users"})
		rejected(c.listAssociations, {objectType = "contacts", objectId = "ana@example.com", toObjectType = "companies"})
		rejected(c.getObject, {objectType = "contacts", objectId = "../users", idProperty = "email"})
		rejected(c.getObject, {objectType = "contacts", objectId = "a/b", idProperty = "email"})
		for _, limit in {0, 101, 1.5, "10"} do
			rejected(c.listObjects, {objectType = "contacts", limit = limit})
		end
		rejected(c.listOwners, {limit = 501})
		rejected(c.listObjects, {objectType = "contacts", archived = "true"})
		rejected(c.listObjects, {objectType = "contacts", after = 102})
		rejected(c.listObjects, {objectType = "contacts", associations = {"products"}})
		local filter = {propertyName = "email", operator = "HAS_PROPERTY"}
		local function groups(count: number, size: number)
			local list = {}
			for _ = 1, count do
				local filters = {}
				for _ = 1, size do table.insert(filters, filter) end
				table.insert(list, {filters = filters})
			end
			return list
		end
		rejected(c.searchObjects, {objectType = "contacts", filterGroups = groups(6, 1)})
		rejected(c.searchObjects, {objectType = "contacts", filterGroups = groups(1, 7)})
		rejected(c.searchObjects, {objectType = "contacts", filterGroups = groups(4, 5)})
		rejected(c.searchObjects, {objectType = "contacts", filterGroups = {{filter = {filter}}}})
		rejected(c.searchObjects, {objectType = "contacts", filterGroups = {{filters = {"email"}}}})
		rejected(c.searchObjects, {objectType = "contacts", sorts = {{propertyName = "a"}, {propertyName = "b"}}})
		local function search(f: any, s: any?) return {objectType = "contacts", filterGroups = {{filters = {f}}}, sorts = s} end
		rejected(c.searchObjects, search({propertyName = "email"}))
		rejected(c.searchObjects, search({propertyName = "email", operator = "CONTAINS"}))
		rejected(c.searchObjects, search({propertyName = "", operator = "EQ", value = "x"}))
		rejected(c.searchObjects, search({property = "email", propertyName = "email", operator = "EQ"}))
		rejected(c.searchObjects, search({propertyName = "amount", operator = "GT", value = 5}))
		rejected(c.searchObjects, search({propertyName = "amount", operator = "BETWEEN", value = "1", highValue = 9}))
		rejected(c.searchObjects, search({propertyName = "hs_tag_ids", operator = "IN", values = "a"}))
		rejected(c.searchObjects, search({propertyName = "hs_tag_ids", operator = "IN", values = {"a", 2}}))
		local ok = {propertyName = "email", operator = "HAS_PROPERTY"}
		rejected(c.searchObjects, search(ok, {"createdate"}))
		rejected(c.searchObjects, search(ok, {{propertyName = "createdate"}}))
		rejected(c.searchObjects, search(ok, {{direction = "ASCENDING"}}))
		rejected(c.searchObjects, search(ok, {{propertyName = "createdate", direction = "ASCENDING", order = 1}}))
		rejected(c.searchObjects, {objectType = "contacts", limit = 201})
		rejected(c.searchObjects, {objectType = "contacts", archived = true})
		rejected(c.batchReadObjects, {objectType = "contacts", inputs = {}})
		local ids = {}
		for index = 1, 1001 do table.insert(ids, {id = tostring(index)}) end
		rejected(c.batchReadObjects, {objectType = "contacts", inputs = table.move(ids, 1, 101, 1, {})})
		rejected(c.batchReadObjects, {objectType = "contacts", inputs = {{id = 101}}})
		rejected(c.batchReadObjects, {objectType = "contacts", idProperty = "email", inputs = {{id = ""}}})
		rejected(c.batchReadObjects, {objectType = "contacts", inputs = {{id = "1", properties = {"email"}}}})
		rejected(c.batchReadAssociations, {fromObjectType = "deals", toObjectType = "companies", inputs = ids})
		rejected(c.listObjects, {objectType = "contacts", properties = {}})
		rejected(c.searchObjects, {objectType = "contacts", properties = "email"})
		rejected(c.getObject, {objectType = "contacts", objectId = "1", properties = {"email,phone"}})
		rejected(c.listPipelines, {objectType = "contacts"})
		rejected(c.getPipeline, {objectType = "deals"})
		rejected(c.getPipeline, {objectType = "deals", pipelineId = ".."})
		rejected(c.getProperty, {objectType = "contacts", propertyName = "a/b"})
		rejected(c.getOwner, {ownerId = "abc"})
		rejected(c.getOwner, {ownerId = "1", idProperty = "email"})
		assert(#requests == before, "invalid input reached the network")
	end,
}
