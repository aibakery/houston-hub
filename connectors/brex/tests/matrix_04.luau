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
  "name": "vendors.getVendorById",
  "response": {
   "id": "fixture"
  },
  "status": "200",
  "url": "https://api.brex.com/v1/vendors/fixture-id"
 },
 {
  "args": {
   "body": {},
   "id": "fixture-id",
   "idempotency_key": "intended-operation-1"
  },
  "empty": false,
  "method": "PUT",
  "name": "vendors.updateVendor",
  "response": {
   "id": "fixture"
  },
  "status": "200",
  "url": "https://api.brex.com/v1/vendors/fixture-id"
 },
 {
  "args": {
   "id": "fixture-id"
  },
  "empty": true,
  "method": "DELETE",
  "name": "vendors.deleteVendor",
  "response": null,
  "status": "200",
  "url": "https://api.brex.com/v1/vendors/fixture-id"
 },
 {
  "args": {
   "limit": 2
  },
  "empty": false,
  "method": "GET",
  "name": "fields.listFields",
  "response": {
   "items": [],
   "next_cursor": null
  },
  "status": "200",
  "url": "https://api.brex.com/v1/fields?limit=2"
 },
 {
  "args": {
   "body": {
    "group": "ACCOUNTING",
    "name": "fixture"
   },
   "idempotency_key": "intended-operation-1"
  },
  "empty": false,
  "method": "POST",
  "name": "fields.createField",
  "response": {
   "brex_id": "fixture",
   "is_disabled": true,
   "name": "fixture",
   "updated_at": "2026-12-15T00:00:00Z"
  },
  "status": "200",
  "url": "https://api.brex.com/v1/fields"
 },
 {
  "args": {
   "field_id": "fixture-id",
   "limit": 2
  },
  "empty": false,
  "method": "GET",
  "name": "fields.listFieldValues",
  "response": {
   "items": [],
   "next_cursor": null
  },
  "status": "200",
  "url": "https://api.brex.com/v1/fields/fixture-id/values?limit=2"
 },
 {
  "args": {
   "body": {
    "items": [
     {
      "brex_id": "fixture",
      "data": {}
     }
    ]
   },
   "field_id": "fixture-id"
  },
  "empty": false,
  "method": "PUT",
  "name": "fields.updateFieldValues",
  "response": {
   "items": []
  },
  "status": "200",
  "url": "https://api.brex.com/v1/fields/fixture-id/values"
 },
 {
  "args": {
   "body": {
    "items": [
     {
      "value": "fixture"
     }
    ]
   },
   "field_id": "fixture-id",
   "idempotency_key": "intended-operation-1"
  },
  "empty": false,
  "method": "POST",
  "name": "fields.createFieldValues",
  "response": {
   "items": []
  },
  "status": "200",
  "url": "https://api.brex.com/v1/fields/fixture-id/values"
 },
 {
  "args": {
   "body": {
    "items": [
     {
      "brex_id": "fixture"
     }
    ]
   },
   "field_id": "fixture-id"
  },
  "empty": false,
  "method": "DELETE",
  "name": "fields.deleteFieldValues",
  "response": {},
  "status": "200",
  "url": "https://api.brex.com/v1/fields/fixture-id/values"
 },
 {
  "args": {
   "brex_id": "fixture-id",
   "field_id": "fixture-id"
  },
  "empty": false,
  "method": "GET",
  "name": "fields.getFieldValueById",
  "response": {
   "brex_id": "fixture",
   "field_id": "fixture",
   "is_disabled": true,
   "updated_at": "2026-12-15T00:00:00Z",
   "value": "fixture"
  },
  "status": "200",
  "url": "https://api.brex.com/v1/fields/fixture-id/values/fixture-id"
 },
 {
  "args": {
   "id": "fixture-id"
  },
  "empty": false,
  "method": "GET",
  "name": "fields.getFieldById",
  "response": {
   "brex_id": "fixture",
   "is_disabled": true,
   "name": "fixture",
   "updated_at": "2026-12-15T00:00:00Z"
  },
  "status": "200",
  "url": "https://api.brex.com/v1/fields/fixture-id"
 },
 {
  "args": {
   "body": {},
   "id": "fixture-id"
  },
  "empty": false,
  "method": "PUT",
  "name": "fields.updateField",
  "response": {
   "brex_id": "fixture",
   "is_disabled": true,
   "name": "fixture",
   "updated_at": "2026-12-15T00:00:00Z"
  },
  "status": "200",
  "url": "https://api.brex.com/v1/fields/fixture-id"
 },
 {
  "args": {
   "id": "fixture-id"
  },
  "empty": true,
  "method": "DELETE",
  "name": "fields.deleteField",
  "response": null,
  "status": "200",
  "url": "https://api.brex.com/v1/fields/fixture-id"
 },
 {
  "args": {
   "limit": 2
  },
  "empty": false,
  "method": "GET",
  "name": "travel.listTrips",
  "response": {
   "items": [],
   "next_cursor": null
  },
  "status": "200",
  "url": "https://api.brex.com/v1/trips?limit=2"
 },
 {
  "args": {
   "trip_id": "fixture-id"
  },
  "empty": false,
  "method": "GET",
  "name": "travel.getTrip",
  "response": {
   "booker_user_id": "fixture",
   "created_at": "2026-12-15T00:00:00Z",
   "id": "fixture",
   "status": "PENDING",
   "updated_at": "2026-12-15T00:00:00Z",
   "version": 1
  },
  "status": "200",
  "url": "https://api.brex.com/v1/trips/fixture-id"
 },
 {
  "args": {
   "limit": 2,
   "trip_id": "fixture-id"
  },
  "empty": false,
  "method": "GET",
  "name": "travel.listTripBookings",
  "response": {
   "items": [],
   "next_cursor": null
  },
  "status": "200",
  "url": "https://api.brex.com/v1/trips/fixture-id/bookings?limit=2"
 },
 {
  "args": {
   "booking_id": "fixture-id",
   "trip_id": "fixture-id"
  },
  "empty": false,
  "method": "GET",
  "name": "travel.getBooking",
  "response": {
   "booking_data": {
    "type": "AIR",
    "known_traveler_number": null,
    "redress_number": null,
    "journeys": [],
    "tickets": []
   },
   "created_at": "2026-12-15T00:00:00Z",
   "id": "fixture",
   "source": "BREX_TRAVEL",
   "status": "HOLD",
   "trip_id": "fixture",
   "type": "AIR",
   "updated_at": "2026-12-15T00:00:00Z",
   "version": 1
  },
  "status": "200",
  "url": "https://api.brex.com/v1/trips/fixture-id/bookings/fixture-id"
 },
 {
  "args": {
   "body": {
    "vendor": "CAMPFIRE",
    "vendor_account_id": "fixture"
   },
   "idempotency_key": "intended-operation-1"
  },
  "empty": false,
  "method": "POST",
  "name": "accounting.createIntegration",
  "response": {
   "created_at": "2026-12-15T00:00:00Z",
   "integration_id": "fixture",
   "status": "ACTIVE",
   "vendor": "CAMPFIRE",
   "vendor_account_id": "fixture"
  },
  "status": "200",
  "url": "https://api.brex.com/v3/accounting/integration"
 },
 {
  "args": {
   "integration_id": "fixture-id"
  },
  "empty": false,
  "method": "GET",
  "name": "accounting.getIntegration",
  "response": {
   "created_at": "2026-12-15T00:00:00Z",
   "integration_id": "fixture",
   "status": "ACTIVE",
   "vendor": "CAMPFIRE",
   "vendor_account_id": "fixture"
  },
  "status": "200",
  "url": "https://api.brex.com/v3/accounting/integration/fixture-id"
 },
 {
  "args": {
   "integration_id": "fixture-id",
   "limit": 2
  },
  "empty": false,
  "method": "GET",
  "name": "accounting.listAmortizationTemplates",
  "response": {
   "items": [],
   "next_cursor": null
  },
  "status": "200",
  "url": "https://api.brex.com/v3/accounting/integration/fixture-id/amortization?limit=2"
 },
 {
  "args": {
   "body": {
    "name": "fixture"
   },
   "idempotency_key": "intended-operation-1",
   "integration_id": "fixture-id"
  },
  "empty": false,
  "method": "POST",
  "name": "accounting.createAmortizationTemplate",
  "response": {
   "brex_id": "fixture",
   "is_disabled": true,
   "name": "fixture",
   "updated_at": "2026-12-15T00:00:00Z"
  },
  "status": "201",
  "url": "https://api.brex.com/v3/accounting/integration/fixture-id/amortization"
 },
 {
  "args": {
   "brex_id": "fixture-id",
   "integration_id": "fixture-id"
  },
  "empty": false,
  "method": "GET",
  "name": "accounting.getAmortizationTemplate",
  "response": {
   "brex_id": "fixture",
   "is_disabled": true,
   "name": "fixture",
   "updated_at": "2026-12-15T00:00:00Z"
  },
  "status": "200",
  "url": "https://api.brex.com/v3/accounting/integration/fixture-id/amortization/fixture-id"
 },
 {
  "args": {
   "body": {},
   "brex_id": "fixture-id",
   "integration_id": "fixture-id"
  },
  "empty": false,
  "method": "PATCH",
  "name": "accounting.updateAmortizationTemplate",
  "response": {
   "brex_id": "fixture",
   "is_disabled": true,
   "name": "fixture",
   "updated_at": "2026-12-15T00:00:00Z"
  },
  "status": "200",
  "url": "https://api.brex.com/v3/accounting/integration/fixture-id/amortization/fixture-id"
 },
 {
  "args": {
   "brex_id": "fixture-id",
   "integration_id": "fixture-id"
  },
  "empty": true,
  "method": "DELETE",
  "name": "accounting.deleteAmortizationTemplate",
  "response": null,
  "status": "204",
  "url": "https://api.brex.com/v3/accounting/integration/fixture-id/amortization/fixture-id"
 },
 {
  "args": {
   "idempotency_key": "intended-operation-1",
   "integration_id": "fixture-id"
  },
  "empty": false,
  "method": "POST",
  "name": "accounting.disconnectIntegration",
  "response": {
   "created_at": "2026-12-15T00:00:00Z",
   "integration_id": "fixture",
   "status": "ACTIVE",
   "vendor": "CAMPFIRE",
   "vendor_account_id": "fixture"
  },
  "status": "200",
  "url": "https://api.brex.com/v3/accounting/integration/fixture-id/disconnect"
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
