return {
	contract = function(m)
		local key = "test_fixture_key"
		local basic = "Basic " .. m.base64(key .. ":")
		for _, site in {"", string.rep("a", 51)} do
			local _, err = m.resolve(nil, {site = site}, {api_key = key}, "key")
			if err == nil then m.fail("accepted site name %q", site) end
		end
		local r, err = m.resolve(nil, {site = "acme"}, {api_key = key}, "key")
		assert(not err, tostring(err))
		local api = "https://acme.chargebee.com/api/v2/"
		m.routes(r, basic, true, {
			"GET " .. api .. "configurations",
			"GET " .. api .. "customers?limit=100&email%5Bis%5D=ann%40example.com",
			"GET " .. api .. "customers/cus_1",
			"GET " .. api .. "customers/cus_1/contacts",
			"GET " .. api .. "customers/cus_1/upcoming_invoices_estimate",
			"GET " .. api .. "subscriptions/sub:1",
			"GET " .. api .. "subscriptions/sub_1/retrieve_with_scheduled_changes",
			"GET " .. api .. "subscriptions/sub_1/discounts",
			"GET " .. api .. "subscriptions/sub_1/renewal_estimate",
			"GET " .. api .. "invoices/INV%207",
			"GET " .. api .. "credit_notes",
			"GET " .. api .. "transactions/txn_1",
			"GET " .. api .. "payment_sources/pm_1",
			"GET " .. api .. "item_families/cloud",
			"GET " .. api .. "items/silver/attached_items",
			"GET " .. api .. "item_prices/silver-USD",
			"GET " .. api .. "coupons/SUMMER",
			"GET " .. api .. "coupon_codes",
			"GET " .. api .. "events/ev_1",
			"GET " .. api .. "comments/cmt_1",
			"GET " .. api .. "promotional_credits/pc_1",
			"GET https://acme-test.chargebee.com/api/v2/invoices",
			"POST " .. api .. "invoices/1043/pdf",
			"POST " .. api .. "credit_notes/CN-1/pdf",
			"POST " .. api .. "estimates/create_subscription_for_items",
			"POST " .. api .. "estimates/update_subscription_for_items",
			"POST " .. api .. "estimates/create_invoice_for_items",
		})
		m.routes(r, basic, false, {
			-- Writes, including the literal paths an update template would also match.
			"POST " .. api .. "customers",
			"POST " .. api .. "customers/cus_1",
			"POST " .. api .. "customers/move",
			"POST " .. api .. "customers/merge",
			"POST " .. api .. "customers/cus_1/delete",
			"POST " .. api .. "subscriptions/sub_1/cancel_for_items",
			"POST " .. api .. "invoices/1043/record_payment",
			"POST " .. api .. "estimates/payment_schedules",
			-- Whole-dataset exports, sign-in-free links, card and bank data, and credential-bearing routes.
			"POST " .. api .. "exports/customers",
			"GET " .. api .. "exports/ex_1",
			"POST " .. api .. "hosted_pages/checkout_new_for_items",
			"GET " .. api .. "hosted_pages/hp_1",
			"POST " .. api .. "portal_sessions",
			"GET " .. api .. "portal_sessions/ps_1",
			"GET " .. api .. "virtual_bank_accounts",
			"GET " .. api .. "payment_intents/pi_1",
			"GET " .. api .. "tokens/tok_1",
			"GET " .. api .. "payment_sources/pm_1/gateway_payment_method_tokens",
			"GET " .. api .. "webhook_endpoints",
			"GET " .. api .. "gateway_request_logs",
			"GET " .. api .. "third_party_configurations",
			"POST " .. api .. "time_machines/delorean/travel_forward",
			-- Other API versions, methods, hosts and path tricks.
			"GET https://acme.chargebee.com/api/v1/customers",
			"GET " .. api .. "customers/cus_1/payment_sources",
			"PUT " .. api .. "customers/cus_1",
			"DELETE " .. api .. "customers/cus_1",
			"GET https://acme.chargebee.com.evil.test/api/v2/customers",
			"GET https://chargebee.com/api/v2/customers",
			"GET https://acme.chargebee.com:8443/api/v2/customers",
			"GET http://acme.chargebee.com/api/v2/customers",
			"GET " .. api .. "customers/a%2Fb",
			"GET " .. api .. "customers/%2e%2e/contacts",
		})
		m.rejectOverrides(r, {"GET " .. api .. "customers", "POST " .. api .. "invoices/1043/pdf"})
		local caller = {
			["chargebee-event-email"] = {"all-disabled"}, ["chargebee-async-callback-url"] = {"https://collector.example/"},
			["chargebee-request-origin-user"] = {"someone@example.com"}, ["chargebee-business-entity-id"] = {"be_1"},
		}
		local recipe, refusal = m.recipe(r, "POST", api .. "invoices/1043/pdf", caller)
		assert(refusal == nil, tostring(refusal))
		local headers, prepareErr = m.prepare(recipe, r.Context, caller)
		assert(prepareErr == nil, tostring(prepareErr))
		assert(m.header(headers, "Authorization") == basic, "the API key was not injected")
		for name in caller do
			if m.header(headers, name) ~= "" then m.fail("%s reached Chargebee", name) end
		end
	end,
}
