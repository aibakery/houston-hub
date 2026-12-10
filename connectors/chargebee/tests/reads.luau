local API = "https://acme-test.chargebee.com/api/v2"

return {
	scenario = {publisher = {}, config = {site = "Acme-Test"}, auth_method = "key", auth_config = {api_key = "test_fixture_key"}},
	configure = function()
		requests = {}
		payload = '{"list":[]}'
		http = {request = function(req)
			table.insert(requests, req)
			return fixture.operation({statusCode = 200, headers = {}, body = fixture.reader(payload)})
		end}
	end,
	run = function(cb)
		local function last() return requests[#requests] end
		local function get(url: string)
			local req = last()
			assert(req.method == "GET" and req.url == url, req.method .. " " .. req.url)
			assert(req.body == nil and req.headers.Accept[1] == "application/json", "GET sent a body or no Accept")
			assert(req.headers.Authorization == nil, "the connector set credentials")
		end
		local function post(url: string, body: string)
			local req = last()
			assert(req.method == "POST" and req.url == url, req.method .. " " .. req.url)
			assert(req.headers["Content-Type"][1] == "application/x-www-form-urlencoded", "POST is not form-encoded")
			assert(req.body == body, "body " .. tostring(req.body))
			assert(req.headers.Authorization == nil, "the connector set credentials")
		end
		assert(#requests == 0, "initialization reached Chargebee")

		local names = {}
		for _, namespace in cb.namespaces do
			for _, name in cb[namespace].functions do table.insert(names, namespace .. "." .. name) end
		end
		table.sort(names)
		assert(table.concat(names, ",") == "attachedItems.list,comments.list,comments.retrieve,configurations.list,couponCodes.list,"
			.. "coupons.list,coupons.retrieve,creditNotes.list,creditNotes.pdf,creditNotes.retrieve,customers.contactsForCustomer,"
			.. "customers.list,customers.retrieve,estimates.createInvoiceForItems,estimates.createSubItemEstimate,"
			.. "estimates.renewalEstimate,estimates.upcomingInvoicesEstimate,estimates.updateSubscriptionForItems,events.list,"
			.. "events.retrieve,invoices.list,invoices.pdf,invoices.retrieve,itemFamilies.list,itemFamilies.retrieve,itemPrices.list,"
			.. "itemPrices.retrieve,items.list,items.retrieve,paymentSources.list,paymentSources.retrieve,promotionalCredits.list,"
			.. "promotionalCredits.retrieve,subscriptions.list,subscriptions.listDiscounts,subscriptions.retrieve,"
			.. "subscriptions.retrieveWithScheduledChanges,transactions.list,transactions.retrieve",
			"wrong surface: " .. table.concat(names, ","))

		local empty = cb.customers.list()
		get(API .. "/customers?limit=100")
		assert(json.encode(empty.list) == "[]", "an empty list lost its array")

		local opts = {email = {is = "ann+eu@example.com"}, sort_by = {desc = "updated_at"}, limit = 20, offset = '["1767225600000","cus_1"]',
			include_deleted = true, cf_region = {is = "EU"}, relationship = {parent_id = {is = "cus_parent"}}}
		cb.customers.list(opts)
		get(API .. "/customers?cf_region%5Bis%5D=EU&email%5Bis%5D=ann%2Beu%40example.com&include_deleted=true&limit=20"
			.. "&offset=%5B%221767225600000%22%2C%22cus_1%22%5D&relationship%5Bparent_id%5D%5Bis%5D=cus_parent&sort_by%5Bdesc%5D=updated_at")
		assert(opts.limit == 20 and opts.email.is == "ann+eu@example.com" and opts.sort_by.desc == "updated_at", "caller options were modified")

		payload = '{"list":[{"subscription":{"id":"sub_1","status":"active","subscription_items":[{"item_price_id":"silver-USD-monthly","quantity":3}],"mrr":4500},'
			.. '"customer":{"id":"cus_1"},"card":{"masked_number":"************1111"}}],"next_offset":"[\\"1767225600000\\",\\"sub_1\\"]"}'
		local page = cb.subscriptions.list({status = {["in"] = {"active", "non_renewing"}}, next_billing_at = {between = {1767225600, 1769904000}},
			remaining_billing_cycles = {lte = 2}})
		get(API .. "/subscriptions?limit=100&next_billing_at%5Bbetween%5D=%5B1767225600%2C1769904000%5D&remaining_billing_cycles%5Blte%5D=2"
			.. "&status%5Bin%5D=%5B%22active%22%2C%22non_renewing%22%5D")
		local entry = page.list[1]
		assert(entry.subscription.subscription_items[1].quantity == 3 and entry.subscription.mrr == 4500 and entry.card.masked_number == "************1111")
		assert(page.next_offset == '["1767225600000","sub_1"]', "next_offset changed")

		cb.transactions.list({payment_method = {is = "card"}, status = {is = "failure"}})
		get(API .. "/transactions?limit=100&payment_method%5Bis%5D=card&status%5Bis%5D=failure")

		payload = '{"customer":{"id":"cus_1","email":"ann@example.com"},"card":{"last4":"1111"}}'
		assert(cb.customers.retrieve("cus_1").customer.email == "ann@example.com")
		get(API .. "/customers/cus_1")
		payload = '{"invoice":{"id":"INV 7","total":49999,"line_items":[]}}'
		assert(cb.invoices.retrieve("INV 7", {line_items_limit = 50}).invoice.total == 49999)
		get(API .. "/invoices/INV%207?line_items_limit=50")
		cb.invoices.retrieve(1043)
		get(API .. "/invoices/1043")

		payload = '{"download":{"download_url":"https://downloads.example/inv.pdf","valid_till":1767229200,"mime_type":"application/pdf"}}'
		assert(cb.invoices.pdf("1043", {disposition_type = "inline"}).download.valid_till == 1767229200)
		post(API .. "/invoices/1043/pdf", "disposition_type=inline")
		cb.creditNotes.pdf("CN-12")
		post(API .. "/credit_notes/CN-12/pdf", "")

		payload = '{"estimate":{"created_at":1767225600,"subscription_estimate":{"status":"active"}}}'
		cb.estimates.createSubItemEstimate({
			subscription_items = {{item_price_id = "silver-USD-monthly", quantity = 3}, {item_price_id = "backup-USD-monthly"}},
			coupon_ids = {"SUMMER20"}, billing_address = {country = "US", zip = "94105"},
			customer = {exemption_details = {"state-resale"}, taxability = "taxable"},
		})
		post(API .. "/estimates/create_subscription_for_items", "billing_address%5Bcountry%5D=US&billing_address%5Bzip%5D=94105"
			.. "&coupon_ids%5B0%5D=SUMMER20&customer%5Bexemption_details%5D=%5B%22state-resale%22%5D&customer%5Btaxability%5D=taxable"
			.. "&subscription_items%5Bitem_price_id%5D%5B0%5D=silver-USD-monthly&subscription_items%5Bquantity%5D%5B0%5D=3"
			.. "&subscription_items%5Bitem_price_id%5D%5B1%5D=backup-USD-monthly")
		cb.estimates.updateSubscriptionForItems({subscription = {id = "sub_1"}, replace_items_list = true, end_of_term = false})
		post(API .. "/estimates/update_subscription_for_items", "end_of_term=false&replace_items_list=true&subscription%5Bid%5D=sub_1")
		cb.estimates.createInvoiceForItems({invoice = {customer_id = "cus_1"}, charges = {{amount = 2500, description = "Onboarding & setup"}}})
		post(API .. "/estimates/create_invoice_for_items", "charges%5Bamount%5D%5B0%5D=2500&charges%5Bdescription%5D%5B0%5D=Onboarding%20%26%20setup"
			.. "&invoice%5Bcustomer_id%5D=cus_1")
		cb.estimates.renewalEstimate("sub_1", {ignore_scheduled_cancellation = true})
		get(API .. "/subscriptions/sub_1/renewal_estimate?ignore_scheduled_cancellation=true")
		cb.estimates.upcomingInvoicesEstimate("cus_1")
		get(API .. "/customers/cus_1/upcoming_invoices_estimate")

		payload = '{"list":[]}'
		cb.attachedItems.list("silver-plan", {type = {is = "mandatory"}})
		get(API .. "/items/silver-plan/attached_items?limit=100&type%5Bis%5D=mandatory")
		cb.customers.contactsForCustomer("cus_1", {limit = 5})
		get(API .. "/customers/cus_1/contacts?limit=5")
		cb.comments.list({entity_type = "customer", entity_id = "cus_1"})
		get(API .. "/comments?entity_id=cus_1&entity_type=customer&limit=100")
		payload = '{"configurations":[{"domain":"acme-test","product_catalog_version":"v2"}]}'
		assert(cb.configurations.list().configurations[1].product_catalog_version == "v2")
		get(API .. "/configurations")

		-- Event content keeps the records the connection reads elsewhere, without bank account numbers or payment tokens.
		local content = '{"subscription":{"id":"sub_1"},"virtual_bank_account":{"account_number":"12345678"},"token":{"id_at_vault":"v"},"payment_intent":{"gateway_account_id":"g"}}'
		payload = '{"list":[{"event":{"id":"ev_1","event_type":"subscription_created","content":' .. content .. '}},{"event":{"id":"ev_2"}}]}'
		local feed = cb.events.list({occurred_at = {after = 1767225600}, sort_by = {asc = "occurred_at"}})
		get(API .. "/events?limit=100&occurred_at%5Bafter%5D=1767225600&sort_by%5Basc%5D=occurred_at")
		local first = feed.list[1].event.content
		assert(first.subscription.id == "sub_1" and first.virtual_bank_account == nil and first.token == nil and first.payment_intent == nil)
		payload = '{"event":{"id":"ev_1","content":' .. content .. '}}'
		local one = cb.events.retrieve("ev_1").event.content
		assert(one.subscription.id == "sub_1" and one.virtual_bank_account == nil and one.token == nil and one.payment_intent == nil)
		get(API .. "/events/ev_1")

		-- Every documented example runs against a response carrying each result shape.
		payload = json.encode({list = json.decode("[]"), configurations = json.decode("[]"), customer = {}, subscription = {}, invoice = {},
			credit_note = {}, transaction = {}, payment_source = {}, item_family = {}, item = {}, item_price = {}, coupon = {}, download = {},
			estimate = {}, event = {}, comment = {}, promotional_credit = {}})
		for _, name in names do
			local before = #requests
			fixture.example(name)
			assert(#requests == before + 1, name .. " example made " .. (#requests - before) .. " requests")
		end
		fixture.example("customers.list", 2)
		fixture.example("subscriptions.list", 2)
		fixture.example("invoices.list", 2)
	end,
}
