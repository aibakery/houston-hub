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
   "id": "fixture-id"
  },
  "empty": false,
  "method": "GET",
  "name": "team.getLegalEntity",
  "response": {
   "billingAddress": {},
   "createdAt": "2026-12-15T00:00:00Z",
   "displayName": "fixture",
   "id": "fixture",
   "status": "UNSUBMITTED"
  },
  "status": "200",
  "url": "https://api.brex.com/v2/legal_entities/fixture-id"
 },
 {
  "args": {
   "limit": 2
  },
  "empty": false,
  "method": "GET",
  "name": "team.listLocations",
  "response": {
   "items": [],
   "next_cursor": null
  },
  "status": "200",
  "url": "https://api.brex.com/v2/locations?limit=2"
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
  "name": "team.createLocation",
  "response": {
   "id": "fixture",
   "name": "fixture"
  },
  "status": "200",
  "url": "https://api.brex.com/v2/locations"
 },
 {
  "args": {
   "id": "fixture-id"
  },
  "empty": false,
  "method": "GET",
  "name": "team.getLocationById",
  "response": {
   "id": "fixture",
   "name": "fixture"
  },
  "status": "200",
  "url": "https://api.brex.com/v2/locations/fixture-id"
 },
 {
  "args": {
   "body": {},
   "id": "fixture-id",
   "idempotency_key": "intended-operation-1"
  },
  "empty": false,
  "method": "PUT",
  "name": "team.updateLocation",
  "response": {
   "id": "fixture",
   "name": "fixture"
  },
  "status": "200",
  "url": "https://api.brex.com/v2/locations/fixture-id"
 },
 {
  "args": {
   "id": "fixture-id"
  },
  "empty": true,
  "method": "DELETE",
  "name": "team.deleteLocation",
  "response": null,
  "status": "200",
  "url": "https://api.brex.com/v2/locations/fixture-id"
 },
 {
  "args": {
   "limit": 2
  },
  "empty": false,
  "method": "GET",
  "name": "team.listTitles",
  "response": {
   "items": [],
   "next_cursor": null
  },
  "status": "200",
  "url": "https://api.brex.com/v2/titles?limit=2"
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
  "name": "team.createTitle",
  "response": {
   "id": "fixture",
   "name": "fixture"
  },
  "status": "200",
  "url": "https://api.brex.com/v2/titles"
 },
 {
  "args": {
   "id": "fixture-id"
  },
  "empty": false,
  "method": "GET",
  "name": "team.getTitleById",
  "response": {
   "id": "fixture",
   "name": "fixture"
  },
  "status": "200",
  "url": "https://api.brex.com/v2/titles/fixture-id"
 },
 {
  "args": {
   "body": {
    "name": "fixture"
   },
   "id": "fixture-id",
   "idempotency_key": "intended-operation-1"
  },
  "empty": false,
  "method": "PUT",
  "name": "team.updateTitle",
  "response": {
   "id": "fixture",
   "name": "fixture"
  },
  "status": "200",
  "url": "https://api.brex.com/v2/titles/fixture-id"
 },
 {
  "args": {
   "id": "fixture-id"
  },
  "empty": true,
  "method": "DELETE",
  "name": "team.deleteTitle",
  "response": null,
  "status": "200",
  "url": "https://api.brex.com/v2/titles/fixture-id"
 },
 {
  "args": {
   "limit": 2
  },
  "empty": false,
  "method": "GET",
  "name": "team.listUsers",
  "response": {
   "items": [],
   "next_cursor": null
  },
  "status": "200",
  "url": "https://api.brex.com/v2/users?limit=2"
 },
 {
  "args": {
   "body": {
    "email": "fixture@example.com",
    "first_name": "fixture",
    "last_name": "fixture"
   },
   "idempotency_key": "intended-operation-1"
  },
  "empty": false,
  "method": "POST",
  "name": "team.createUser",
  "response": {
   "email": "fixture",
   "first_name": "fixture",
   "id": "fixture",
   "last_name": "fixture"
  },
  "status": "200",
  "url": "https://api.brex.com/v2/users"
 },
 {
  "args": {
   "body": {
    "email": "fixture@example.com",
    "first_name": "fixture",
    "last_name": "fixture"
   },
   "idempotency_key": "intended-operation-1"
  },
  "empty": false,
  "method": "POST",
  "name": "team.addUser",
  "response": {
   "email": "fixture",
   "first_name": "fixture",
   "id": "fixture",
   "last_name": "fixture"
  },
  "status": "200",
  "url": "https://api.brex.com/v2/users/create"
 },
 {
  "args": {},
  "empty": false,
  "method": "GET",
  "name": "team.getMe",
  "response": {
   "email": "fixture",
   "first_name": "fixture",
   "id": "fixture",
   "last_name": "fixture"
  },
  "status": "200",
  "url": "https://api.brex.com/v2/users/me"
 },
 {
  "args": {
   "id": "fixture-id"
  },
  "empty": false,
  "method": "GET",
  "name": "team.getUserById",
  "response": {
   "email": "fixture",
   "first_name": "fixture",
   "id": "fixture",
   "last_name": "fixture"
  },
  "status": "200",
  "url": "https://api.brex.com/v2/users/fixture-id"
 },
 {
  "args": {
   "body": {},
   "id": "fixture-id",
   "idempotency_key": "intended-operation-1"
  },
  "empty": false,
  "method": "PUT",
  "name": "team.updateUser",
  "response": {
   "email": "fixture",
   "first_name": "fixture",
   "id": "fixture",
   "last_name": "fixture"
  },
  "status": "200",
  "url": "https://api.brex.com/v2/users/fixture-id"
 },
 {
  "args": {
   "limit": 2
  },
  "empty": false,
  "method": "GET",
  "name": "team.listRoles",
  "response": {
   "items": [],
   "next_cursor": null
  },
  "status": "200",
  "url": "https://api.brex.com/v2/roles?limit=2"
 },
 {
  "args": {
   "body": {
    "amount": {
     "amount": 1
    },
    "counterparty": {
     "id": "fixture",
     "type": "BANK"
    },
    "description": "fixture",
    "receiving_account": {
     "id": "fixture",
     "type": "BREX_CASH"
    }
   },
   "idempotency_key": "intended-operation-1"
  },
  "empty": false,
  "method": "POST",
  "name": "payments.createIncomingTransfer",
  "response": {
   "amount": {
    "amount": 1
   },
   "id": "fixture",
   "originating_account": {
    "id": "fixture",
    "type": "BREX_CASH"
   },
   "payment_type": "ACH",
   "status": "PROCESSING"
  },
  "status": "200",
  "url": "https://api.brex.com/v1/incoming_transfers"
 },
 {
  "args": {
   "limit": 2
  },
  "empty": false,
  "method": "GET",
  "name": "payments.listLinkedAccounts",
  "response": {
   "items": [],
   "next_cursor": null
  },
  "status": "200",
  "url": "https://api.brex.com/v1/linked_accounts?limit=2"
 },
 {
  "args": {
   "limit": 2
  },
  "empty": false,
  "method": "GET",
  "name": "payments.listTransfers",
  "response": {
   "items": [],
   "next_cursor": null
  },
  "status": "200",
  "url": "https://api.brex.com/v1/transfers?limit=2"
 },
 {
  "args": {
   "body": {
    "amount": {
     "amount": 1
    },
    "counterparty": {
     "payment_instrument_id": "fixture",
     "type": "VENDOR"
    },
    "description": "fixture",
    "external_memo": "fixture",
    "originating_account": {
     "id": "fixture",
     "type": "BREX_CASH"
    }
   },
   "idempotency_key": "intended-operation-1"
  },
  "empty": false,
  "method": "POST",
  "name": "payments.createTransfer",
  "response": {
   "amount": {
    "amount": 1
   },
   "id": "fixture",
   "originating_account": {
    "id": "fixture",
    "type": "BREX_CASH"
   },
   "payment_type": "ACH",
   "status": "PROCESSING"
  },
  "status": "200",
  "url": "https://api.brex.com/v1/transfers"
 },
 {
  "args": {
   "id": "fixture-id"
  },
  "empty": false,
  "method": "GET",
  "name": "payments.getTransfersById",
  "response": {
   "amount": {
    "amount": 1
   },
   "id": "fixture",
   "originating_account": {
    "id": "fixture",
    "type": "BREX_CASH"
   },
   "payment_type": "ACH",
   "status": "PROCESSING"
  },
  "status": "200",
  "url": "https://api.brex.com/v1/transfers/fixture-id"
 },
 {
  "args": {
   "limit": 2
  },
  "empty": false,
  "method": "GET",
  "name": "vendors.listVendors",
  "response": {
   "items": [],
   "next_cursor": null
  },
  "status": "200",
  "url": "https://api.brex.com/v1/vendors?limit=2"
 },
 {
  "args": {
   "body": {
    "company_name": "fixture"
   },
   "idempotency_key": "intended-operation-1"
  },
  "empty": false,
  "method": "POST",
  "name": "vendors.createVendor",
  "response": {
   "id": "fixture"
  },
  "status": "200",
  "url": "https://api.brex.com/v1/vendors"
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
