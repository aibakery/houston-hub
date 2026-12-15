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
  "args": {},
  "empty": false,
  "method": "GET",
  "name": "accounts.listCardAccounts",
  "response": [],
  "status": "200",
  "url": "https://api.brex.com/v2/accounts/card"
 },
 {
  "args": {
   "limit": 2
  },
  "empty": false,
  "method": "GET",
  "name": "accounts.listPrimaryCardStatements",
  "response": {
   "items": [],
   "next_cursor": null
  },
  "status": "200",
  "url": "https://api.brex.com/v2/accounts/card/primary/statements?limit=2"
 },
 {
  "args": {},
  "empty": false,
  "method": "GET",
  "name": "accounts.listCashAccounts",
  "response": {
   "items": [],
   "next_cursor": null
  },
  "status": "200",
  "url": "https://api.brex.com/v2/accounts/cash"
 },
 {
  "args": {},
  "empty": false,
  "method": "GET",
  "name": "accounts.getPrimaryCashAccount",
  "response": {
   "account_number": "fixture",
   "available_balance": {
    "amount": 1
   },
   "current_balance": {
    "amount": 1
   },
   "id": "fixture",
   "name": "fixture",
   "primary": true,
   "routing_number": "fixture"
  },
  "status": "200",
  "url": "https://api.brex.com/v2/accounts/cash/primary"
 },
 {
  "args": {
   "id": "fixture-id"
  },
  "empty": false,
  "method": "GET",
  "name": "accounts.getCashAccount",
  "response": {
   "account_number": "fixture",
   "available_balance": {
    "amount": 1
   },
   "current_balance": {
    "amount": 1
   },
   "id": "fixture",
   "name": "fixture",
   "primary": true,
   "routing_number": "fixture"
  },
  "status": "200",
  "url": "https://api.brex.com/v2/accounts/cash/fixture-id"
 },
 {
  "args": {
   "id": "fixture-id",
   "limit": 2
  },
  "empty": false,
  "method": "GET",
  "name": "accounts.listCashStatements",
  "response": {
   "items": [],
   "next_cursor": null
  },
  "status": "200",
  "url": "https://api.brex.com/v2/accounts/cash/fixture-id/statements?limit=2"
 },
 {
  "args": {
   "limit": 2
  },
  "empty": false,
  "method": "GET",
  "name": "transactions.listPrimaryCardTransactions",
  "response": {
   "items": [],
   "next_cursor": null
  },
  "status": "200",
  "url": "https://api.brex.com/v2/transactions/card/primary?limit=2"
 },
 {
  "args": {
   "id": "fixture-id",
   "limit": 2
  },
  "empty": false,
  "method": "GET",
  "name": "transactions.listCashTransactions",
  "response": {
   "items": [],
   "next_cursor": null
  },
  "status": "200",
  "url": "https://api.brex.com/v2/transactions/cash/fixture-id?limit=2"
 },
 {
  "args": {
   "limit": 2
  },
  "empty": false,
  "method": "GET",
  "name": "expenses.listExpenses",
  "response": {
   "items": [],
   "next_cursor": null
  },
  "status": "200",
  "url": "https://api.brex.com/v1/expenses?limit=2"
 },
 {
  "args": {
   "limit": 2
  },
  "empty": false,
  "method": "GET",
  "name": "expenses.listCardExpenses",
  "response": {
   "items": [],
   "next_cursor": null
  },
  "status": "200",
  "url": "https://api.brex.com/v1/expenses/card?limit=2"
 },
 {
  "args": {
   "body": {
    "receipt_name": "fixture"
   }
  },
  "empty": false,
  "method": "POST",
  "name": "expenses.receiptMatch",
  "response": {
   "id": "receipt-id",
   "uri": "https://brex-receipts.s3.amazonaws.com/receipt?X-Amz-Signature=synthetic"
  },
  "status": "201",
  "url": "https://api.brex.com/v1/expenses/card/receipt_match"
 },
 {
  "args": {
   "expense_id": "fixture-id"
  },
  "empty": false,
  "method": "GET",
  "name": "expenses.getCardExpense",
  "response": {
   "dashboard_url": "fixture",
   "derived_compliance_status": "COMPLETED",
   "id": "fixture",
   "updated_at": "2026-12-15T00:00:00Z"
  },
  "status": "200",
  "url": "https://api.brex.com/v1/expenses/card/fixture-id"
 },
 {
  "args": {
   "body": {},
   "expense_id": "fixture-id"
  },
  "empty": false,
  "method": "PUT",
  "name": "expenses.updateExpense",
  "response": {
   "id": "fixture",
   "updated_at": "2026-12-15T00:00:00Z"
  },
  "status": "200",
  "url": "https://api.brex.com/v1/expenses/card/fixture-id"
 },
 {
  "args": {
   "body": {
    "receipt_name": "fixture"
   },
   "expense_id": "fixture-id"
  },
  "empty": false,
  "method": "POST",
  "name": "expenses.receiptUpload",
  "response": {
   "id": "receipt-id",
   "uri": "https://brex-receipts.s3.amazonaws.com/receipt?X-Amz-Signature=synthetic"
  },
  "status": "201",
  "url": "https://api.brex.com/v1/expenses/card/fixture-id/receipt_upload"
 },
 {
  "args": {
   "id": "fixture-id"
  },
  "empty": false,
  "method": "GET",
  "name": "expenses.getExpense",
  "response": {
   "dashboard_url": "fixture",
   "derived_compliance_status": "COMPLETED",
   "id": "fixture",
   "updated_at": "2026-12-15T00:00:00Z"
  },
  "status": "200",
  "url": "https://api.brex.com/v1/expenses/fixture-id"
 },
 {
  "args": {
   "limit": 2
  },
  "empty": false,
  "method": "GET",
  "name": "budgets.listBudgetPrograms",
  "response": {
   "items": [],
   "next_cursor": null
  },
  "status": "200",
  "url": "https://api.brex.com/v1/budget_programs?limit=2"
 },
 {
  "args": {
   "id": "fixture-id"
  },
  "empty": false,
  "method": "GET",
  "name": "budgets.getBudgetProgramById",
  "response": {
   "budget_blueprints": [],
   "budget_program_status": "BUDGET_PROGRAM_STATUS_ACTIVE",
   "created_at": "2026-12-15",
   "id": "fixture",
   "name": "fixture",
   "updated_at": "2026-12-15"
  },
  "status": "200",
  "url": "https://api.brex.com/v1/budget_programs/fixture-id"
 },
 {
  "args": {
   "limit": 2
  },
  "empty": false,
  "method": "GET",
  "name": "budgets.listLegacySpendLimits",
  "response": {
   "items": [],
   "next_cursor": null
  },
  "status": "200",
  "url": "https://api.brex.com/v1/budgets?limit=2"
 },
 {
  "args": {
   "body": {
    "description": "fixture",
    "limit": {
     "amount": 1
    },
    "limit_type": "HARD",
    "limit_visibility": "SHARED",
    "name": "fixture",
    "parent_budget_id": "fixture",
    "period_type": "WEEKLY",
    "spend_type": "BUDGET_PROVISIONED_CARDS_ONLY"
   },
   "idempotency_key": "intended-operation-1"
  },
  "empty": false,
  "method": "POST",
  "name": "budgets.createLegacySpendLimit",
  "response": {
   "account_id": "fixture",
   "budget_id": "fixture",
   "budget_status": "APPROVED",
   "budget_type": "BUDGET",
   "limit_visibility": "SHARED",
   "member_user_ids": [],
   "name": "fixture",
   "owner_user_ids": [],
   "period_type": "WEEKLY",
   "spend_type": "BUDGET_PROVISIONED_CARDS_ONLY"
  },
  "status": "200",
  "url": "https://api.brex.com/v1/budgets"
 },
 {
  "args": {
   "id": "fixture-id"
  },
  "empty": false,
  "method": "GET",
  "name": "budgets.getLegacySpendLimitById",
  "response": {
   "account_id": "fixture",
   "budget_id": "fixture",
   "budget_status": "APPROVED",
   "budget_type": "BUDGET",
   "limit_visibility": "SHARED",
   "member_user_ids": [],
   "name": "fixture",
   "owner_user_ids": [],
   "period_type": "WEEKLY",
   "spend_type": "BUDGET_PROVISIONED_CARDS_ONLY"
  },
  "status": "200",
  "url": "https://api.brex.com/v1/budgets/fixture-id"
 },
 {
  "args": {
   "body": {},
   "id": "fixture-id",
   "idempotency_key": "intended-operation-1"
  },
  "empty": false,
  "method": "PUT",
  "name": "budgets.updateLegacySpendLimit",
  "response": {
   "account_id": "fixture",
   "budget_id": "fixture",
   "budget_status": "APPROVED",
   "budget_type": "BUDGET",
   "limit_visibility": "SHARED",
   "member_user_ids": [],
   "name": "fixture",
   "owner_user_ids": [],
   "period_type": "WEEKLY",
   "spend_type": "BUDGET_PROVISIONED_CARDS_ONLY"
  },
  "status": "200",
  "url": "https://api.brex.com/v1/budgets/fixture-id"
 },
 {
  "args": {
   "id": "fixture-id"
  },
  "empty": true,
  "method": "POST",
  "name": "budgets.archiveLegacySpendLimit",
  "response": null,
  "status": "200",
  "url": "https://api.brex.com/v1/budgets/fixture-id/archive"
 },
 {
  "args": {
   "limit": 2
  },
  "empty": false,
  "method": "GET",
  "name": "budgets.listBudgets",
  "response": {
   "items": [],
   "next_cursor": null
  },
  "status": "200",
  "url": "https://api.brex.com/v2/budgets?limit=2"
 },
 {
  "args": {
   "body": {
    "amount": {
     "amount": 1
    },
    "description": "fixture",
    "name": "fixture",
    "parent_budget_id": "fixture",
    "period_recurrence_type": "WEEKLY"
   },
   "idempotency_key": "intended-operation-1"
  },
  "empty": false,
  "method": "POST",
  "name": "budgets.createBudget",
  "response": {
   "account_id": "fixture",
   "budget_id": "fixture",
   "name": "fixture",
   "owner_user_ids": [],
   "period_recurrence_type": "WEEKLY",
   "spend_budget_status": "ACTIVE"
  },
  "status": "200",
  "url": "https://api.brex.com/v2/budgets"
 },
 {
  "args": {
   "id": "fixture-id"
  },
  "empty": false,
  "method": "GET",
  "name": "budgets.getBudget",
  "response": {
   "account_id": "fixture",
   "budget_id": "fixture",
   "name": "fixture",
   "owner_user_ids": [],
   "period_recurrence_type": "WEEKLY",
   "spend_budget_status": "ACTIVE"
  },
  "status": "200",
  "url": "https://api.brex.com/v2/budgets/fixture-id"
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
