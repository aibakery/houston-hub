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
  "name": "webhooks.listWebhookSecrets",
  "response": [],
  "status": "200",
  "url": "https://api.brex.com/v1/webhooks/secrets"
 },
 {
  "args": {
   "id": "fixture-id"
  },
  "empty": false,
  "method": "GET",
  "name": "webhooks.getWebhookSubscription",
  "response": {
   "event_types": [],
   "id": "fixture",
   "status": "ACTIVE",
   "url": "fixture"
  },
  "status": "200",
  "url": "https://api.brex.com/v1/webhooks/fixture-id"
 },
 {
  "args": {
   "body": {
    "event_types": [],
    "status": "ACTIVE",
    "url": "fixture"
   },
   "id": "fixture-id"
  },
  "empty": false,
  "method": "PUT",
  "name": "webhooks.updateWebhookSubscription",
  "response": {
   "event_types": [],
   "id": "fixture",
   "status": "ACTIVE",
   "url": "fixture"
  },
  "status": "200",
  "url": "https://api.brex.com/v1/webhooks/fixture-id"
 },
 {
  "args": {
   "id": "fixture-id"
  },
  "empty": true,
  "method": "DELETE",
  "name": "webhooks.deleteWebhookSubscription",
  "response": null,
  "status": "200",
  "url": "https://api.brex.com/v1/webhooks/fixture-id"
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
