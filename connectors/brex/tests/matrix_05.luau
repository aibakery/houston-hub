-- Requests and samples derive independently from Brex's published OpenAPI contracts.
return {
 scenario={access={card_accounts="read",cash_accounts="read",expenses="write",cards="write",card_numbers="write",team="write",budgets="write",vendors="write",payments="write",fields="write",travel="read",accounting="write",webhooks="write"},auth_method="token",auth_config={token="fixture-brex-private-token"}},
 configure=function()
  requests={}
  http={request=function(req)
   table.insert(requests,req)
   return fixture.operation({statusCode=status,headers={},body=fixture.reader(payload)})
  end}
 end,
 run=function(c)
  local cases=json.decode([==[[
 {
  "args": {
   "idempotency_key": "intended-operation-1",
   "integration_id": "fixture-id"
  },
  "empty": false,
  "method": "POST",
  "name": "accounting.reactivateIntegration",
  "response": {
   "created_at": "2026-12-15T00:00:00Z",
   "integration_id": "fixture",
   "status": "ACTIVE",
   "vendor": "CAMPFIRE",
   "vendor_account_id": "fixture"
  },
  "status": "200",
  "url": "https://api.brex.com/v3/accounting/integration/fixture-id/reactivate"
 },
 {
  "args": {
   "integration_id": "fixture-id",
   "limit": 2
  },
  "empty": false,
  "method": "GET",
  "name": "accounting.listTaxCodes",
  "response": {
   "items": [],
   "next_cursor": null
  },
  "status": "200",
  "url": "https://api.brex.com/v3/accounting/integration/fixture-id/tax-codes?limit=2"
 },
 {
  "args": {
   "body": {
    "name": "fixture",
    "rate": 1,
    "subsidiary_ids": []
   },
   "idempotency_key": "intended-operation-1",
   "integration_id": "fixture-id"
  },
  "empty": false,
  "method": "POST",
  "name": "accounting.createTaxCode",
  "response": {
   "brex_id": "fixture",
   "name": "fixture",
   "subsidiaries": [],
   "updated_at": "2026-12-15T00:00:00Z"
  },
  "status": "201",
  "url": "https://api.brex.com/v3/accounting/integration/fixture-id/tax-codes"
 },
 {
  "args": {
   "brex_id": "fixture-id",
   "integration_id": "fixture-id"
  },
  "empty": false,
  "method": "GET",
  "name": "accounting.getTaxCode",
  "response": {
   "brex_id": "fixture",
   "name": "fixture",
   "subsidiaries": [],
   "updated_at": "2026-12-15T00:00:00Z"
  },
  "status": "200",
  "url": "https://api.brex.com/v3/accounting/integration/fixture-id/tax-codes/fixture-id"
 },
 {
  "args": {
   "body": {
    "subsidiaries": []
   },
   "brex_id": "fixture-id",
   "idempotency_key": "intended-operation-1",
   "integration_id": "fixture-id"
  },
  "empty": false,
  "method": "PATCH",
  "name": "accounting.updateTaxCode",
  "response": {
   "brex_id": "fixture",
   "name": "fixture",
   "subsidiaries": [],
   "updated_at": "2026-12-15T00:00:00Z"
  },
  "status": "200",
  "url": "https://api.brex.com/v3/accounting/integration/fixture-id/tax-codes/fixture-id"
 },
 {
  "args": {
   "brex_id": "fixture-id",
   "integration_id": "fixture-id"
  },
  "empty": true,
  "method": "DELETE",
  "name": "accounting.deleteTaxCode",
  "response": null,
  "status": "204",
  "url": "https://api.brex.com/v3/accounting/integration/fixture-id/tax-codes/fixture-id"
 },
 {
  "args": {
   "integration_id": "fixture-id",
   "limit": 2
  },
  "empty": false,
  "method": "GET",
  "name": "accounting.listTaxGroups",
  "response": {
   "items": [],
   "next_cursor": null
  },
  "status": "200",
  "url": "https://api.brex.com/v3/accounting/integration/fixture-id/tax-groups?limit=2"
 },
 {
  "args": {
   "body": {
    "name": "fixture",
    "subsidiary_ids": [],
    "tax_code_ids": []
   },
   "idempotency_key": "intended-operation-1",
   "integration_id": "fixture-id"
  },
  "empty": false,
  "method": "POST",
  "name": "accounting.createTaxGroup",
  "response": {
   "brex_id": "fixture",
   "name": "fixture",
   "subsidiaries": [],
   "tax_codes": [],
   "updated_at": "2026-12-15T00:00:00Z"
  },
  "status": "201",
  "url": "https://api.brex.com/v3/accounting/integration/fixture-id/tax-groups"
 },
 {
  "args": {
   "brex_id": "fixture-id",
   "integration_id": "fixture-id"
  },
  "empty": false,
  "method": "GET",
  "name": "accounting.getTaxGroup",
  "response": {
   "brex_id": "fixture",
   "name": "fixture",
   "subsidiaries": [],
   "tax_codes": [],
   "updated_at": "2026-12-15T00:00:00Z"
  },
  "status": "200",
  "url": "https://api.brex.com/v3/accounting/integration/fixture-id/tax-groups/fixture-id"
 },
 {
  "args": {
   "body": {
    "subsidiaries": []
   },
   "brex_id": "fixture-id",
   "idempotency_key": "intended-operation-1",
   "integration_id": "fixture-id"
  },
  "empty": false,
  "method": "PATCH",
  "name": "accounting.updateTaxGroup",
  "response": {
   "brex_id": "fixture",
   "name": "fixture",
   "subsidiaries": [],
   "tax_codes": [],
   "updated_at": "2026-12-15T00:00:00Z"
  },
  "status": "200",
  "url": "https://api.brex.com/v3/accounting/integration/fixture-id/tax-groups/fixture-id"
 },
 {
  "args": {
   "brex_id": "fixture-id",
   "integration_id": "fixture-id"
  },
  "empty": true,
  "method": "DELETE",
  "name": "accounting.deleteTaxGroup",
  "response": null,
  "status": "204",
  "url": "https://api.brex.com/v3/accounting/integration/fixture-id/tax-groups/fixture-id"
 },
 {
  "args": {
   "limit": 2
  },
  "empty": false,
  "method": "GET",
  "name": "accounting.listIntegrations",
  "response": {
   "items": [],
   "next_cursor": null
  },
  "status": "200",
  "url": "https://api.brex.com/v3/accounting/integrations?limit=2"
 },
 {
  "args": {
   "limit": 2
  },
  "empty": false,
  "method": "GET",
  "name": "accounting.queryAccountingRecords",
  "response": {
   "has_next_page": true,
   "items": [],
   "next_cursor": null
  },
  "status": "200",
  "url": "https://api.brex.com/v3/accounting/records?limit=2"
 },
 {
  "args": {
   "body": {
    "accounting_fields": [
     {
      "field_id": "fixture"
     }
    ],
    "accounting_record_ids": [
     "fixture"
    ]
   }
  },
  "empty": false,
  "method": "POST",
  "name": "accounting.updateAccountingRecords",
  "response": {
   "results": []
  },
  "status": "200",
  "url": "https://api.brex.com/v3/accounting/records"
 },
 {
  "args": {
   "body": {
    "results": [
     {
      "accounting_record_id": "fixture",
      "success": {}
     }
    ]
   }
  },
  "empty": false,
  "method": "POST",
  "name": "accounting.reportAccountingExportResults",
  "response": {
   "updated_accounting_record_ids": []
  },
  "status": "200",
  "url": "https://api.brex.com/v3/accounting/records/export-results"
 },
 {
  "args": {
   "record_id": "fixture-id"
  },
  "empty": false,
  "method": "GET",
  "name": "accounting.getAccountingRecord",
  "response": {
   "amount": {
    "amount": 1,
    "currency": "fixture"
   },
   "erp_posting_date": "2026-12-15T00:00:00Z",
   "id": "fixture",
   "line_items": [],
   "posted_at": "2026-12-15T00:00:00Z",
   "review_status": "READY_FOR_EXPORT",
   "source_type": "CARD",
   "type": "CARD_EXPENSE_POST",
   "updated_at": "2026-12-15T00:00:00Z",
   "version": 1
  },
  "status": "200",
  "url": "https://api.brex.com/v3/accounting/records/fixture-id"
 },
 {
  "args": {
   "limit": 2
  },
  "empty": false,
  "method": "GET",
  "name": "webhooks.listWebhookSubscriptions",
  "response": {
   "items": [],
   "next_cursor": null
  },
  "status": "200",
  "url": "https://api.brex.com/v1/webhooks?limit=2"
 },
 {
  "args": {
   "body": {
    "event_types": [
     "REFERRAL_CREATED"
    ],
    "url": "fixture"
   },
   "idempotency_key": "intended-operation-1"
  },
  "empty": false,
  "method": "POST",
  "name": "webhooks.createWebhookSubscription",
  "response": {
   "event_types": [],
   "id": "fixture",
   "status": "ACTIVE",
   "url": "fixture"
  },
  "status": "200",
  "url": "https://api.brex.com/v1/webhooks"
 },
 {
  "args": {
   "limit": 2
  },
  "empty": false,
  "method": "GET",
  "name": "webhooks.listWebhookGroups",
  "response": {
   "items": [],
   "next_cursor": null
  },
  "status": "200",
  "url": "https://api.brex.com/v1/webhooks/groups?limit=2"
 },
 {
  "args": {
   "body": {
    "name": "fixture"
   },
   "idempotency_key": "intended-operation-1"
  },
  "empty": false,
  "method": "POST",
  "name": "webhooks.createWebhookGroup",
  "response": {
   "id": "fixture",
   "name": "fixture"
  },
  "status": "200",
  "url": "https://api.brex.com/v1/webhooks/groups"
 },
 {
  "args": {
   "id": "fixture-id"
  },
  "empty": false,
  "method": "GET",
  "name": "webhooks.getWebhookGroup",
  "response": {
   "id": "fixture",
   "name": "fixture"
  },
  "status": "200",
  "url": "https://api.brex.com/v1/webhooks/groups/fixture-id"
 },
 {
  "args": {
   "id": "fixture-id"
  },
  "empty": true,
  "method": "DELETE",
  "name": "webhooks.deleteWebhookGroup",
  "response": null,
  "status": "200",
  "url": "https://api.brex.com/v1/webhooks/groups/fixture-id"
 },
 {
  "args": {
   "body": {
    "members": [
     {
      "member_id": "fixture",
      "member_type": "ACCOUNT"
     }
    ]
   },
   "id": "fixture-id"
  },
  "empty": true,
  "method": "POST",
  "name": "webhooks.addWebhookGroupMembers",
  "response": null,
  "status": "200",
  "url": "https://api.brex.com/v1/webhooks/groups/fixture-id/add_members"
 },
 {
  "args": {
   "id": "fixture-id",
   "limit": 2
  },
  "empty": false,
  "method": "GET",
  "name": "webhooks.listWebhookGroupMembers",
  "response": {
   "items": [],
   "next_cursor": null
  },
  "status": "200",
  "url": "https://api.brex.com/v1/webhooks/groups/fixture-id/members?limit=2"
 },
 {
  "args": {
   "body": {
    "members": [
     {
      "member_id": "fixture",
      "member_type": "ACCOUNT"
     }
    ]
   },
   "id": "fixture-id"
  },
  "empty": true,
  "method": "POST",
  "name": "webhooks.removeWebhookGroupMembers",
  "response": null,
  "status": "200",
  "url": "https://api.brex.com/v1/webhooks/groups/fixture-id/remove_members"
 }
]]==])
  for _,case in cases do
   status=tonumber(case.status)
   payload=if case.empty then "" else json.encode(case.response)
   local namespace,name=string.match(case.name,"^([^.]+)%.(.+)$")
   local before=#requests
   local original=json.encode(case.args)
   local result=c[namespace][name](case.args)
   assert(#requests==before+1,"unexpected replay or paging: "..case.name)
   local req=requests[#requests]
   assert(req.method==case.method and req.url==case.url,"wrong route: "..case.name.." "..req.url)
   assert(json.encode(case.args)==original,"mutated arguments: "..case.name)
   assert(not req.headers or req.headers.Authorization==nil,"credential entered Luau")
   if case.args.body then
    assert(json.encode(json.decode(req.body))==json.encode(case.args.body),"changed provider body: "..case.name)
   else assert(req.body==nil,"unexpected request body: "..case.name) end
   if case.args.idempotency_key then
    assert(req.headers["Idempotency-Key"][1]==case.args.idempotency_key,"lost idempotency key: "..case.name)
   end
   if case.empty then assert(result.ok,"empty success lost: "..case.name)
   else assert(json.encode(result)==json.encode(case.response),"changed provider response: "..case.name) end
  end
 end,
}
