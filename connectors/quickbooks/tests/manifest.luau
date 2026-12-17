return {
	contract = function(m)
		local WRITABLE = {"Account", "Attachable", "Bill", "BillPayment", "Budget", "Class", "CompanyCurrency", "CreditCardPayment", "CreditMemo", "Customer", "Department", "Deposit", "Employee", "Estimate", "InventoryAdjustment", "Invoice", "Item", "JournalEntry", "Payment", "PaymentMethod", "Purchase", "PurchaseOrder", "RefundReceipt", "SalesReceipt", "Term", "TimeActivity", "Transfer", "Vendor", "VendorCredit"}
		local READS = {"downloadAttachment", "get", "getChanges", "getCompanyInfo", "getPdf", "getPreferences", "getReport", "query"}
		local realm, other = "9341453000000001", "9341453000000002"
		local hosts = {intuit = "quickbooks.api.intuit.com", own_app = "quickbooks.api.intuit.com", sandbox = "sandbox-quickbooks.api.intuit.com"}
		for method, host in hosts do
			local a = m.raw.auth[method]
			if a.authorize_url ~= "https://appcenter.intuit.com/connect/oauth2"
				or a.token_url ~= "https://oauth.platform.intuit.com/oauth2/v1/tokens/bearer"
				or a.client_auth ~= "basic" or a.pkce ~= "none" or not a.require_refresh or a.brand ~= "quickbooks"
				or a.callback_query.facts.realm_id ~= "realmId"
				or a.account.url ~= "https://" .. host .. "/v3/company/{{auth." .. method .. ".realm_id}}/companyinfo/{{auth." .. method .. ".realm_id}}?minorversion=75"
			then
				m.fail("%s sign-in settings %s %s %s", method, a.authorize_url, a.token_url, a.account.url)
			end
			local publisher = {client_id = "houston-client", client_secret = "houston-secret"}
			local config = {}
			if method ~= "intuit" then
				config = {own_app = true, client_id = "own-client", client_secret = "own-secret"}
			end
			for _, level in {"read", "write", "full"} do
				local r, err = m.resolve(publisher, config, nil, method, {data = level})
				assert(not err, tostring(err))
				if not m.equal(r.Scopes, {"com.intuit.quickbooks.accounting"}) then
					m.fail("%s requests scopes %s", method, r.Scopes)
				end
				r.Context.Auth[method].access_token = "qb-" .. method
				r.Context.Auth[method].realm_id = realm
				r.Proxy, err = m.renderPaths(r, r.Context)
				assert(not err, tostring(err))
				local api = "https://" .. host .. "/v3/company/" .. realm
				m.routes(r, "Bearer qb-" .. method, true, {
					"GET " .. api .. "/companyinfo/" .. realm .. "?minorversion=75",
					"GET " .. api .. "/preferences?minorversion=75",
					"GET " .. api .. "/query?query=SELECT%20%2A%20FROM%20Invoice&minorversion=75",
					"GET " .. api .. "/invoice/130?minorversion=75",
					"GET " .. api .. "/taxcode/TAX?minorversion=75",
					"GET " .. api .. "/invoice/130/pdf?minorversion=75",
					"GET " .. api .. "/reports/ProfitAndLoss?start_date=2026-01-01&minorversion=75",
					"GET " .. api .. "/cdc?entities=Invoice&changedSince=2026-12-01&minorversion=75",
				})
				-- Attachment files come from Intuit's document service through signed links, without the token.
				local documents = "https://financialdocument.platform.intuit.com/v2/no-user-cred/documents/c5225ea3-77c7-4b39-8c26-8bcdc73c578c"
				m.routes(r, "", true, {"GET " .. documents .. "/sources/1?realmId=" .. realm .. "&user-auth-info=signed"})
				m.routes(r, "", false, {
					"POST " .. documents .. "/sources/1",
					"GET " .. documents,
					"GET " .. documents .. "/sources/1/content",
					"GET https://financialdocument.platform.intuit.com/v2/documents/1/sources/1",
					"GET https://financialdocument.platform.intuit.com.evil.test/v2/no-user-cred/documents/1/sources/1",
				})
				-- Write and Full share the POST routes of the writable entities and upload. The proxy can't
				-- filter operation=delete or include=void, so delete and void exist only as Full exports.
				m.routes(r, "Bearer qb-" .. method, level ~= "read", {
					"POST " .. api .. "/invoice?requestid=k1&minorversion=75",
					"POST " .. api .. "/customer?minorversion=75",
					"POST " .. api .. "/upload?minorversion=75",
					"POST " .. api .. "/invoice?operation=delete&minorversion=75",
				})
				local elsewhere = if method == "sandbox" then "https://quickbooks.api.intuit.com" else "https://sandbox-quickbooks.api.intuit.com"
				m.routes(r, "", false, {
					"POST " .. api .. "/invoice/130/send?sendTo=a@example.com",
					"POST " .. api .. "/invoice/130/send",
					"POST " .. api .. "/taxservice/taxcode",
					"POST " .. api .. "/batch",
					"POST " .. api .. "/query",
					"POST " .. api .. "/preferences",
					"POST " .. api .. "/companyinfo",
					"POST " .. api .. "/taxcode",
					"POST " .. api .. "/recurringtransaction",
					"POST " .. api .. "/cdc",
					"GET " .. api .. "/invoice/130/send",
					"PUT " .. api .. "/invoice",
					"DELETE " .. api .. "/invoice/130",
					"GET " .. api .. "/taxclassification/1/children",
					"POST https://" .. host .. "/v3/company/" .. other .. "/invoice",
					"GET https://" .. host .. "/v3/company/" .. other .. "/invoice/130",
					"GET https://" .. host .. "/v3/company/" .. other .. "/companyinfo/" .. other,
					"GET https://" .. host .. "/v3/company/" .. realm .. "0/preferences",
					"GET https://" .. host .. "/v3/company/{{auth." .. method .. ".realm_id}}/preferences",
					"GET https://" .. host .. "/v3/company/%7B%7Bauth." .. method .. ".realm_id%7D%7D/preferences",
					"GET https://" .. host .. "/v3/company/" .. realm .. "/invoice/..%2F..%2F" .. other,
					"GET https://" .. host .. "/manage/entitlements/v3/" .. realm,
					"GET " .. elsewhere .. "/v3/company/" .. realm .. "/preferences",
					"POST " .. elsewhere .. "/v3/company/" .. realm .. "/invoice",
					"GET https://" .. host .. ".evil.test/v3/company/" .. realm .. "/preferences",
					"GET https://evil." .. host .. "/v3/company/" .. realm .. "/preferences",
					"POST https://oauth.platform.intuit.com/oauth2/v1/tokens/bearer",
					"POST https://developer.api.intuit.com/v2/oauth2/tokens/revoke",
					"GET https://accounts.platform.intuit.com/v1/openid_connect/userinfo",
					"GET https://appcenter.intuit.com/connect/oauth2",
				})
				m.rejectOverrides(r, {"GET " .. api .. "/invoice/130"})
				local actual, problem = m.exports(config, method, nil, {realm_id = realm}, {data = level})
				assert(actual and not problem and actual.type == "result", tostring(problem or (actual and actual.error)))
				local want = table.clone(READS)
				if level ~= "read" then
					for _, name in {"create", "update", "uploadAttachment"} do table.insert(want, name) end
				end
				if level == "full" then
					for _, name in {"delete", "void"} do table.insert(want, name) end
				end
				m.sortedEqual(want, actual.exports)
				if level ~= "read" then
					-- Every entity create accepts has a proxy route.
					local routes = {"POST " .. api .. "/upload"}
					-- writes.luau pins the same list to create's accepted entities.
					for _, entity in WRITABLE do
						table.insert(routes, "POST " .. api .. "/" .. string.lower(entity))
					end
					m.routes(r, "Bearer qb-" .. method, true, routes)
				end
			end
		end
		-- The Houston app shows only when the connection doesn't bring its own; own apps offer production or sandbox.
		local draft, err = m.draft({client_id = "houston-client", client_secret = "houston-secret"}, {}, nil, "intuit")
		assert(draft and not err, tostring(err))
		local own, ownErr = m.draft(nil, {own_app = true}, nil, "own_app")
		assert(own and not ownErr, tostring(ownErr))
		if m.raw.auth.intuit["if"] ~= "{{ is config.own_app false }}" or m.raw.auth.own_app["if"] ~= "{{ is config.own_app true }}" or m.raw.auth.sandbox["if"] ~= "{{ is config.own_app true }}" then
			m.fail("sign-in methods must follow the own app switch")
		end
		local budget = m.raw.rate_limits.reads
		if budget.optional or budget.user or budget.connection.default ~= 20000 or budget.connection.max ~= 1000000 or budget.period_seconds ~= 2592000 then
			m.fail("the read budget must be mandatory, per connection, 20,000 per 30 days by default")
		end
	end,
}
