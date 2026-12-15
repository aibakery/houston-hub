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
   "body": {},
   "id": "fixture-id",
   "idempotency_key": "intended-operation-1"
  },
  "empty": false,
  "method": "PUT",
  "name": "budgets.updateBudget",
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
 },
 {
  "args": {
   "id": "fixture-id"
  },
  "empty": true,
  "method": "POST",
  "name": "budgets.archiveBudget",
  "response": null,
  "status": "200",
  "url": "https://api.brex.com/v2/budgets/fixture-id/archive"
 },
 {
  "args": {
   "limit": 2
  },
  "empty": false,
  "method": "GET",
  "name": "budgets.listSpendLimits",
  "response": {
   "items": [],
   "next_cursor": null
  },
  "status": "200",
  "url": "https://api.brex.com/v2/spend_limits?limit=2"
 },
 {
  "args": {
   "body": {
    "authorization_settings": {
     "authorization_type": "HARD",
     "base_limit": {
      "amount": 1
     },
     "rollover_refresh_rate": "OFF"
    },
    "authorization_visibility": "PUBLIC",
    "auto_create_limit_cards_setting": "DISABLED",
    "auto_transfer_cards_setting": "DISABLED",
    "expense_policy_id": "fixture",
    "expense_visibility": "SHARED",
    "limit_increase_setting": "ENABLED",
    "name": "fixture",
    "period_recurrence_type": "PER_WEEK",
    "spend_type": "BUDGET_PROVISIONED_CARDS_ONLY"
   },
   "idempotency_key": "intended-operation-1"
  },
  "empty": false,
  "method": "POST",
  "name": "budgets.createSpendLimit",
  "response": {
   "account_id": "fixture",
   "authorization_visibility": "PUBLIC",
   "auto_create_limit_cards_setting": "DISABLED",
   "auto_transfer_cards_setting": "DISABLED",
   "expense_policy_id": "fixture",
   "expense_visibility": "SHARED",
   "id": "fixture",
   "limit_increase_setting": "ENABLED",
   "member_user_ids": [],
   "name": "fixture",
   "owner_user_ids": [],
   "period_recurrence_type": "PER_WEEK",
   "spend_type": "BUDGET_PROVISIONED_CARDS_ONLY",
   "status": "ACTIVE"
  },
  "status": "200",
  "url": "https://api.brex.com/v2/spend_limits"
 },
 {
  "args": {
   "id": "fixture-id"
  },
  "empty": false,
  "method": "GET",
  "name": "budgets.getSpendLimitById",
  "response": {
   "account_id": "fixture",
   "authorization_visibility": "PUBLIC",
   "auto_create_limit_cards_setting": "DISABLED",
   "auto_transfer_cards_setting": "DISABLED",
   "expense_policy_id": "fixture",
   "expense_visibility": "SHARED",
   "id": "fixture",
   "limit_increase_setting": "ENABLED",
   "member_user_ids": [],
   "name": "fixture",
   "owner_user_ids": [],
   "period_recurrence_type": "PER_WEEK",
   "spend_type": "BUDGET_PROVISIONED_CARDS_ONLY",
   "status": "ACTIVE"
  },
  "status": "200",
  "url": "https://api.brex.com/v2/spend_limits/fixture-id"
 },
 {
  "args": {
   "body": {},
   "id": "fixture-id",
   "idempotency_key": "intended-operation-1"
  },
  "empty": false,
  "method": "PUT",
  "name": "budgets.updateSpendLimit",
  "response": {
   "account_id": "fixture",
   "authorization_visibility": "PUBLIC",
   "auto_create_limit_cards_setting": "DISABLED",
   "auto_transfer_cards_setting": "DISABLED",
   "expense_policy_id": "fixture",
   "expense_visibility": "SHARED",
   "id": "fixture",
   "limit_increase_setting": "ENABLED",
   "member_user_ids": [],
   "name": "fixture",
   "owner_user_ids": [],
   "period_recurrence_type": "PER_WEEK",
   "spend_type": "BUDGET_PROVISIONED_CARDS_ONLY",
   "status": "ACTIVE"
  },
  "status": "200",
  "url": "https://api.brex.com/v2/spend_limits/fixture-id"
 },
 {
  "args": {
   "id": "fixture-id"
  },
  "empty": true,
  "method": "POST",
  "name": "budgets.archiveSpendLimit",
  "response": null,
  "status": "200",
  "url": "https://api.brex.com/v2/spend_limits/fixture-id/archive"
 },
 {
  "args": {
   "limit": 2
  },
  "empty": false,
  "method": "GET",
  "name": "cards.listCardsByUserId",
  "response": {
   "items": [],
   "next_cursor": null
  },
  "status": "200",
  "url": "https://api.brex.com/v2/cards?limit=2"
 },
 {
  "args": {
   "body": {
    "card_name": "fixture",
    "card_type": "VIRTUAL",
    "limit_type": "CARD",
    "owner": {
     "type": "USER",
     "user_id": "fixture"
    }
   },
   "idempotency_key": "intended-operation-1"
  },
  "empty": false,
  "method": "POST",
  "name": "cards.createCard",
  "response": {
   "billing_address": {},
   "created_at": "fixture",
   "expiration_date": {
    "month": 1,
    "year": 1
   },
   "id": "fixture",
   "last_four": "fixture",
   "limit_type": "CARD",
   "owner": {
    "type": "USER",
    "user_id": "fixture"
   }
  },
  "status": "200",
  "url": "https://api.brex.com/v2/cards"
 },
 {
  "args": {
   "id": "fixture-id"
  },
  "empty": false,
  "method": "GET",
  "name": "cards.getCardById",
  "response": {
   "billing_address": {},
   "created_at": "fixture",
   "expiration_date": {
    "month": 1,
    "year": 1
   },
   "id": "fixture",
   "last_four": "fixture",
   "limit_type": "CARD",
   "owner": {
    "type": "USER",
    "user_id": "fixture"
   }
  },
  "status": "200",
  "url": "https://api.brex.com/v2/cards/fixture-id"
 },
 {
  "args": {
   "body": {},
   "id": "fixture-id",
   "idempotency_key": "intended-operation-1"
  },
  "empty": false,
  "method": "PUT",
  "name": "cards.updateCard",
  "response": {
   "billing_address": {},
   "created_at": "fixture",
   "expiration_date": {
    "month": 1,
    "year": 1
   },
   "id": "fixture",
   "last_four": "fixture",
   "limit_type": "CARD",
   "owner": {
    "type": "USER",
    "user_id": "fixture"
   }
  },
  "status": "200",
  "url": "https://api.brex.com/v2/cards/fixture-id"
 },
 {
  "args": {
   "body": {
    "reason": "CARD_DAMAGED"
   },
   "id": "fixture-id",
   "idempotency_key": "intended-operation-1"
  },
  "empty": false,
  "method": "POST",
  "name": "cards.lockCard",
  "response": {
   "billing_address": {},
   "created_at": "fixture",
   "expiration_date": {
    "month": 1,
    "year": 1
   },
   "id": "fixture",
   "last_four": "fixture",
   "limit_type": "CARD",
   "owner": {
    "type": "USER",
    "user_id": "fixture"
   }
  },
  "status": "200",
  "url": "https://api.brex.com/v2/cards/fixture-id/lock"
 },
 {
  "args": {
   "id": "fixture-id"
  },
  "empty": false,
  "method": "GET",
  "name": "cards.getCardNumber",
  "response": {
   "cvv": "fixture",
   "expiration_date": {
    "month": 1,
    "year": 1
   },
   "holder_name": "fixture",
   "id": "fixture",
   "number": "fixture"
  },
  "status": "200",
  "url": "https://api.brex.com/v2/cards/fixture-id/pan"
 },
 {
  "args": {
   "body": {
    "recipient_email": "fixture",
    "sender_name": "fixture"
   },
   "id": "fixture-id",
   "idempotency_key": "intended-operation-1"
  },
  "empty": true,
  "method": "POST",
  "name": "cards.emailCardNumber",
  "response": null,
  "status": "200",
  "url": "https://api.brex.com/v2/cards/fixture-id/secure_email"
 },
 {
  "args": {
   "body": {
    "reason": "CARD_DAMAGED"
   },
   "id": "fixture-id",
   "idempotency_key": "intended-operation-1"
  },
  "empty": false,
  "method": "POST",
  "name": "cards.terminateCard",
  "response": {
   "billing_address": {},
   "created_at": "fixture",
   "expiration_date": {
    "month": 1,
    "year": 1
   },
   "id": "fixture",
   "last_four": "fixture",
   "limit_type": "CARD",
   "owner": {
    "type": "USER",
    "user_id": "fixture"
   }
  },
  "status": "200",
  "url": "https://api.brex.com/v2/cards/fixture-id/terminate"
 },
 {
  "args": {
   "id": "fixture-id",
   "idempotency_key": "intended-operation-1"
  },
  "empty": false,
  "method": "POST",
  "name": "cards.unlockCard",
  "response": {
   "billing_address": {},
   "created_at": "fixture",
   "expiration_date": {
    "month": 1,
    "year": 1
   },
   "id": "fixture",
   "last_four": "fixture",
   "limit_type": "CARD",
   "owner": {
    "type": "USER",
    "user_id": "fixture"
   }
  },
  "status": "200",
  "url": "https://api.brex.com/v2/cards/fixture-id/unlock"
 },
 {
  "args": {},
  "empty": false,
  "method": "GET",
  "name": "team.getCompany",
  "response": {
   "accountType": "BREX_CLASSIC",
   "id": "fixture",
   "legal_name": "fixture",
   "mailing_address": {}
  },
  "status": "200",
  "url": "https://api.brex.com/v2/company"
 },
 {
  "args": {
   "limit": 2
  },
  "empty": false,
  "method": "GET",
  "name": "team.listCostCenters",
  "response": {
   "items": [],
   "next_cursor": null
  },
  "status": "200",
  "url": "https://api.brex.com/v2/cost_centers?limit=2"
 },
 {
  "args": {
   "id": "fixture-id"
  },
  "empty": false,
  "method": "GET",
  "name": "team.getCostCenterById",
  "response": {
   "id": "fixture",
   "name": "fixture"
  },
  "status": "200",
  "url": "https://api.brex.com/v2/cost_centers/fixture-id"
 },
 {
  "args": {
   "limit": 2
  },
  "empty": false,
  "method": "GET",
  "name": "team.listDepartments",
  "response": {
   "items": [],
   "next_cursor": null
  },
  "status": "200",
  "url": "https://api.brex.com/v2/departments?limit=2"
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
  "name": "team.createDepartment",
  "response": {
   "id": "fixture",
   "name": "fixture"
  },
  "status": "200",
  "url": "https://api.brex.com/v2/departments"
 },
 {
  "args": {
   "id": "fixture-id"
  },
  "empty": false,
  "method": "GET",
  "name": "team.getDepartmentById",
  "response": {
   "id": "fixture",
   "name": "fixture"
  },
  "status": "200",
  "url": "https://api.brex.com/v2/departments/fixture-id"
 },
 {
  "args": {
   "body": {},
   "id": "fixture-id",
   "idempotency_key": "intended-operation-1"
  },
  "empty": false,
  "method": "PUT",
  "name": "team.updateDepartment",
  "response": {
   "id": "fixture",
   "name": "fixture"
  },
  "status": "200",
  "url": "https://api.brex.com/v2/departments/fixture-id"
 },
 {
  "args": {
   "id": "fixture-id"
  },
  "empty": true,
  "method": "DELETE",
  "name": "team.deleteDepartment",
  "response": null,
  "status": "200",
  "url": "https://api.brex.com/v2/departments/fixture-id"
 },
 {
  "args": {
   "limit": 2
  },
  "empty": false,
  "method": "GET",
  "name": "team.listLegalEntities",
  "response": {
   "items": [],
   "next_cursor": null
  },
  "status": "200",
  "url": "https://api.brex.com/v2/legal_entities?limit=2"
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
