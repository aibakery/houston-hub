local API = "https://acme.chargebee.com/api/v2"
-- One response carrying every result shape the write functions declare.
local RESULT = '{"customer":{"id":"cus_1"},"subscription":{"id":"sub_1"},"invoice":{"id":"1043"},"transaction":{"id":"txn_1"},'
	.. '"credit_note":{"id":"CN-12"},"comment":{"id":"cmt_1"},"promotional_credit":{"id":"pc_1"}}'

return {
	scenario = {publisher = {}, access = {data = "write"}, config = {site = "acme"}, auth_method = "key", auth_config = {api_key = "test_fixture_key"}},
	configure = function()
		requests = {}
		-- Replies queued per call; after them every call gets RESULT.
		replies = {}
		http = {request = function(req)
			table.insert(requests, req)
			local reply = table.remove(replies, 1) or {status = 200, body = RESULT}
			if reply.raise then error(reply.raise) end
			return fixture.operation({statusCode = reply.status, headers = {}, body = fixture.reader(reply.body)})
		end}
	end,
	run = function(cb)
		local function post(url: string, body: string, key: string?)
			local req = requests[#requests]
			assert(req.method == "POST" and req.url == url, req.method .. " " .. req.url)
			assert(req.headers["Content-Type"][1] == "application/x-www-form-urlencoded", "POST is not form-encoded")
			assert(req.body == body, "body " .. tostring(req.body))
			assert(req.headers.Authorization == nil, "the connector set credentials")
			local sent = req.headers["chargebee-idempotency-key"]
			assert((sent and sent[1]) == key, "idempotency key " .. tostring(sent and sent[1]))
		end
		local function rejected(fn: () -> (), expected: string)
			local before = #requests
			local ok, err = pcall(fn)
			assert(not ok and string.find(tostring(err), expected, 1, true), "wrong validation error: " .. tostring(err))
			assert(#requests == before, "invalid input reached Chargebee")
		end
		assert(#requests == 0, "initialization reached Chargebee")

		local names = {}
		for _, namespace in cb.namespaces do
			for _, name in cb[namespace].functions do table.insert(names, namespace .. "." .. name) end
		end
		local writes = {
			"comments.create", "comments.delete", "creditNotes.create", "creditNotes.refund", "creditNotes.voidCreditNote",
			"customers.create", "customers.delete", "customers.update", "customers.updateBillingInfo",
			"invoices.applyCredits", "invoices.collectPayment", "invoices.createForChargeItemsAndCharges", "invoices.recordPayment",
			"invoices.recordRefund", "invoices.refund", "invoices.voidInvoice", "promotionalCredits.add", "promotionalCredits.deduct",
			"subscriptions.cancelForItems", "subscriptions.changeTermEnd", "subscriptions.createWithItems", "subscriptions.pause",
			"subscriptions.reactivate", "subscriptions.removeScheduledCancellation", "subscriptions.removeScheduledPause",
			"subscriptions.resume", "subscriptions.updateForItems",
		}
		local present = {}
		for _, name in names do present[name] = true end
		for _, name in writes do assert(present[name], name .. " is missing at the Write level") end
		assert(#names == 39 + #writes, "wrong surface: " .. table.concat(names, ","))

		-- Bodies use Chargebee's bracket notation; the idempotency key travels as a header, never in the body.
		cb.customers.create({first_name = "Ann", email = "ann@example.com", billing_address = {country = "US", zip = "94105"},
			meta_data = {tier = "gold"}, idempotencyKey = "key-1"})
		post(API .. "/customers", "billing_address%5Bcountry%5D=US&billing_address%5Bzip%5D=94105&email=ann%40example.com"
			.. "&first_name=Ann&meta_data=%7B%22tier%22%3A%22gold%22%7D", "key-1")
		cb.customers.update("cus:1", {company = "Acme"})
		post(API .. "/customers/cus%3A1", "company=Acme")
		cb.customers.updateBillingInfo("cus_1", {vat_number = "FR40303265045"})
		post(API .. "/customers/cus_1/update_billing_info", "vat_number=FR40303265045")
		local deleted = cb.customers.delete("cus_1")
		post(API .. "/customers/cus_1/delete", "")
		assert(deleted.customer.id == "cus_1", "the result changed")

		cb.subscriptions.createWithItems("cus_1", {subscription_items = {{item_price_id = "silver-USD-monthly", quantity = 3}, {item_price_id = "backup-USD"}},
			coupon_ids = {"SUMMER20"}, idempotencyKey = "key-2"})
		post(API .. "/customers/cus_1/subscription_for_items", "coupon_ids%5B0%5D=SUMMER20&subscription_items%5Bitem_price_id%5D%5B0%5D=silver-USD-monthly"
			.. "&subscription_items%5Bquantity%5D%5B0%5D=3&subscription_items%5Bitem_price_id%5D%5B1%5D=backup-USD", "key-2")
		cb.subscriptions.updateForItems("sub_1", {subscription_items = {{item_price_id = "gold-USD-monthly"}}, replace_items_list = true, change_option = "end_of_term"})
		post(API .. "/subscriptions/sub_1/update_for_items", "change_option=end_of_term&replace_items_list=true&subscription_items%5Bitem_price_id%5D%5B0%5D=gold-USD-monthly")
		cb.subscriptions.changeTermEnd("sub_1", {term_ends_at = 1769904000})
		post(API .. "/subscriptions/sub_1/change_term_end", "term_ends_at=1769904000")
		cb.subscriptions.pause("sub_1", {pause_option = "specific_date", pause_date = 1769904000})
		post(API .. "/subscriptions/sub_1/pause", "pause_date=1769904000&pause_option=specific_date")
		cb.subscriptions.resume("sub_1", {resume_option = "immediately"})
		post(API .. "/subscriptions/sub_1/resume", "resume_option=immediately")
		cb.subscriptions.cancelForItems("sub_1", {cancel_option = "end_of_term", idempotencyKey = "key-3"})
		post(API .. "/subscriptions/sub_1/cancel_for_items", "cancel_option=end_of_term", "key-3")
		cb.subscriptions.removeScheduledCancellation("sub_1")
		post(API .. "/subscriptions/sub_1/remove_scheduled_cancellation", "")
		cb.subscriptions.removeScheduledPause("sub_1", {idempotencyKey = "key-4"})
		post(API .. "/subscriptions/sub_1/remove_scheduled_pause", "", "key-4")
		cb.subscriptions.reactivate("sub_1", {invoice_immediately = true})
		post(API .. "/subscriptions/sub_1/reactivate", "invoice_immediately=true")

		cb.invoices.createForChargeItemsAndCharges({customer_id = "cus_1", charges = {{amount = 2500, description = "Onboarding & setup"}}, auto_collection = "off"})
		post(API .. "/invoices/create_for_charge_items_and_charges", "auto_collection=off&charges%5Bamount%5D%5B0%5D=2500"
			.. "&charges%5Bdescription%5D%5B0%5D=Onboarding%20%26%20setup&customer_id=cus_1")
		-- payment_method nested under transaction is the offline method, not payment details.
		cb.invoices.recordPayment("1043", {transaction = {payment_method = "check", amount = 49999, reference_number = "CHK 118"}})
		post(API .. "/invoices/1043/record_payment", "transaction%5Bamount%5D=49999&transaction%5Bpayment_method%5D=check&transaction%5Breference_number%5D=CHK%20118")
		cb.invoices.collectPayment("1043", {amount = 49999, idempotencyKey = "key-5"})
		post(API .. "/invoices/1043/collect_payment", "amount=49999", "key-5")
		cb.invoices.refund("1043", {refund_amount = 1000, credit_note = {reason_code = "waiver"}})
		post(API .. "/invoices/1043/refund", "credit_note%5Breason_code%5D=waiver&refund_amount=1000")
		cb.invoices.recordRefund("1043", {transaction = {payment_method = "bank_transfer", date = 1767225600}})
		post(API .. "/invoices/1043/record_refund", "transaction%5Bdate%5D=1767225600&transaction%5Bpayment_method%5D=bank_transfer")
		cb.invoices.voidInvoice("1043", {comment = "Wrong quantity"})
		post(API .. "/invoices/1043/void", "comment=Wrong%20quantity")
		cb.invoices.applyCredits("1043", {credit_notes = {{id = "CN-12", amount = 1000}, {id = "CN-13"}}})
		post(API .. "/invoices/1043/apply_credits", "credit_notes%5Bamount%5D%5B0%5D=1000&credit_notes%5Bid%5D%5B0%5D=CN-12&credit_notes%5Bid%5D%5B1%5D=CN-13")

		cb.creditNotes.create({type = "refundable", reference_invoice_id = "1043", total = 1000, reason_code = "waiver"})
		post(API .. "/credit_notes", "reason_code=waiver&reference_invoice_id=1043&total=1000&type=refundable")
		cb.creditNotes.voidCreditNote("CN-12")
		post(API .. "/credit_notes/CN-12/void", "")
		cb.creditNotes.refund("CN-12", {refund_amount = 1000})
		post(API .. "/credit_notes/CN-12/refund", "refund_amount=1000")

		cb.comments.create({entity_type = "customer", entity_id = "cus_1", notes = "Prefers annual billing"})
		post(API .. "/comments", "entity_id=cus_1&entity_type=customer&notes=Prefers%20annual%20billing")
		cb.comments.delete("cmt_1")
		post(API .. "/comments/cmt_1/delete", "")
		cb.promotionalCredits.add({customer_id = "cus_1", amount = 2000, description = "Referral"})
		post(API .. "/promotional_credits/add", "amount=2000&customer_id=cus_1&description=Referral")
		cb.promotionalCredits.deduct({customer_id = "cus_1", description = "Correction"})
		post(API .. "/promotional_credits/deduct", "customer_id=cus_1&description=Correction")

		-- /customers/{id} is also the shape of the move and merge endpoints.
		for _, value in {"move", "merge", "MOVE", "Merge"} do
			rejected(function() cb.customers.update(value, {company = "Acme"}) end, "not move or merge")
		end
		for _, key in {"", string.rep("k", 101), "a\nb", 7} do
			rejected(function() cb.customers.update("cus_1", {company = "Acme", idempotencyKey = key}) end, "idempotencyKey must be 1 to 100 characters")
		end
		cb.customers.update("cus_1", {idempotencyKey = string.rep("k", 100)})
		post(API .. "/customers/cus_1", "", string.rep("k", 100))
		rejected(function() cb.customers.create({card = {number = "4111111111111111"}}) end, "card is not accepted")
		rejected(function() cb.subscriptions.updateForItems("sub_1", {token_id = "tok_1"}) end, "token_id is not accepted")
		rejected(function() cb.invoices.refund("", {}) end, "id must")

		-- A failed write is reported once, never repeated, and a 409 is not retryable.
		replies = {{status = 409, body = '{"message":"Subscription is already cancelled","api_error_code":"invalid_state_for_request"}'}}
		local before = #requests
		local ok, err = pcall(function() cb.subscriptions.pause("sub_1") end)
		assert(not ok and string.find(tostring(err), "HTTP 409 invalid_state_for_request", 1, true)
			and string.find(tostring(err), '"retryable":false', 1, true), tostring(err))
		assert(#requests == before + 1, "a failed write was repeated or checked the catalog")

		-- A catalog 2.0 write that fails on a Product Catalog 1.0 site says why.
		local rejection = '{"message":"Not supported","api_error_code":"configuration_incompatible"}'
		replies = {{status = 400, body = rejection},
			{status = 200, body = '{"configurations":[{"domain":"acme","product_catalog_version":"v1","chargebee_response_schema_type":"plans_addons"}]}'}}
		before = #requests
		ok, err = pcall(function() cb.subscriptions.updateForItems("sub_1", {replace_items_list = true}) end)
		assert(not ok and string.find(tostring(err), "runs Product Catalog 1.0 only", 1, true)
			and string.find(tostring(err), "configuration_incompatible", 1, true), tostring(err))
		assert(#requests == before + 2 and requests[#requests].method == "GET" and requests[#requests].url == API .. "/configurations", "the catalog was not checked")
		for _, configuration in {'{"configurations":[{"product_catalog_version":"v1","chargebee_response_schema_type":"compat"}]}',
			'{"configurations":[{"product_catalog_version":"v2","chargebee_response_schema_type":"items"}]}'} do
			replies = {{status = 400, body = rejection}, {status = 200, body = configuration}}
			ok, err = pcall(function() cb.invoices.createForChargeItemsAndCharges({customer_id = "cus_1", charges = {{amount = 1, description = "x"}}}) end)
			assert(not ok and not string.find(tostring(err), "Product Catalog 1.0", 1, true) and string.find(tostring(err), "configuration_incompatible", 1, true), tostring(err))
		end
		replies = {{status = 400, body = rejection}, {status = 403, body = '{"api_error_code":"api_authorization_failed"}'}}
		ok, err = pcall(function() cb.subscriptions.cancelForItems("sub_1") end)
		assert(not ok and not string.find(tostring(err), "Product Catalog 1.0", 1, true) and string.find(tostring(err), "HTTP 400", 1, true), tostring(err))
		-- A failed check still reports Chargebee's original error.
		replies = {{status = 400, body = rejection}, {raise = "connection reset"}}
		ok, err = pcall(function() cb.subscriptions.cancelForItems("sub_1") end)
		assert(not ok and string.find(tostring(err), "HTTP 400 configuration_incompatible", 1, true), tostring(err))

		-- Every documented example runs.
		replies = {}
		for _, name in writes do
			before = #requests
			fixture.example(name)
			assert(#requests == before + 1, name .. " example made " .. (#requests - before) .. " requests")
		end
	end,
}
