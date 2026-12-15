return {
 scenario={access={card_accounts="read",cash_accounts="read",expenses="write",cards="write",card_numbers="write",team="write",budgets="write",vendors="write",payments="write",fields="write",travel="read",accounting="write",webhooks="write"},auth_method="token",auth_config={token="fixture-private-token"}},
 configure=function()
  requests={}
  responses={}
  http={request=function(req)
   table.insert(requests,req)
   assert(#responses>0,"unexpected request")
   local response=table.remove(responses,1)
   return fixture.operation({statusCode=response.status or 200,headers=response.headers or {},body=fixture.reader(response.body or "{}")})
  end}
 end,
 run=function(c)
  local function rejected(fn)
   local before=#requests
   assert(not pcall(fn),"invalid input accepted")
   assert(#requests==before,"invalid input reached Brex")
  end
  for _,id in {"", "..", "../company", "one/two", "%2e%2e", "one\\two"} do
   rejected(function() c.team.getUserById({id=id}) end)
  end
  for _,limit in {0,-1,1001,1.5,"10"} do rejected(function() c.team.listUsers({limit=limit}) end) end
  rejected(function() c.accounting.queryAccountingRecords({limit=101}) end)
  rejected(function() c.team.listUsers({unknown=true}) end)
  rejected(function() c.team.listUsers(false) end)
  rejected(function() c.team.listUsers(json.decode("[]")) end)
  rejected(function() c.team.getUserById("user-id") end)
  rejected(function() c.cards.createCard({body={}}) end)
  rejected(function() c.expenses.updateExpense({expense_id="expense-id",body="bad"}) end)
  rejected(function() c.payments.createTransfer({body={}}) end)
  rejected(function() c.fields.updateFieldValues({field_id="field-id",body={values="not-array"}}) end)

  responses={{body='{"items":[],"next_cursor":"next +/&?","future":{"value":null}}'}}
  local page=c.team.listUsers({limit=2})
  assert(json.encode(page.items)=="[]" and page.next_cursor=="next +/&?" and page.future.value==json.decode("null"))
  assert(#requests==1,"list collected another page")
  responses={{body='{"items":[{"id":"second","email":"fixture.com","first_name":"A","last_name":"User"}],"next_cursor":null}'}}
  local last=c.team.listUsers({limit=2,cursor=page.next_cursor})
  assert(last.items[1].id=="second" and json.encode(last.next_cursor)=="null")
  assert(requests[#requests].url=="https://api.brex.com/v2/users?cursor=next%20%2B%2F%26%3F&limit=2")
  responses={{body='{"items":[],"next_cursor":null,"has_next_page":false}'}}
  c.accounting.queryAccountingRecords({limit=2,ids={"one & two","three"},single_entry=false,erp_posting_date={from="2026-01-01T00:00:00Z"},updated_at={gte="2026-12-01"}})
  local query=requests[#requests].url
  for _,part in {"ids=one%20%26%20two","ids=three","single_entry=false","erp_posting_date%5Bfrom%5D=2026-01-01T00%3A00%3A00Z","updated_at%5Bgte%5D=2026-12-01"} do
   assert(string.find(query,part,1,true),"lost query filter: "..part)
  end
  responses={{body='{"id":"expense-id","updated_at":"2026-12-15T00:00:00Z","memo":null,"receipts":[]}'}}
  local body={memo=json.decode("null")}
  local changed=c.expenses.updateExpense({expense_id="expense-id",body=body})
  assert(json.encode(json.decode(requests[#requests].body).memo)=="null" and json.encode(changed.receipts)=="[]")

  local payment={idempotency_key="same-intended-payment",body={amount={amount=1234,currency="USD"},counterparty={type="VENDOR",payment_instrument_id="vendor-bank-id"},originating_account={type="BREX_CASH",id="cash-id"},description="Invoice",external_memo="INV-1"}}
  local noKey={body=payment.body}
  rejected(function() c.payments.createTransfer(noKey) end)
  for _,amount in {0,-1,12.34} do
   payment.body.amount.amount=amount
   rejected(function() c.payments.createTransfer(payment) end)
  end
  payment.body.amount.amount=1234
  payment.body.amount.currency="EUR"
  rejected(function() c.payments.createTransfer(payment) end)
  payment.body.amount.currency="USD"
  responses={{body='{"id":"transfer-id","status":"PROCESSING","amount":{"amount":1234,"currency":"USD"},"originating_account":{"id":"cash-id","type":"BREX_CASH"},"payment_type":"ACH"}'}}
  c.payments.createTransfer(payment)
  local req=requests[#requests]
  assert(req.headers["Idempotency-Key"][1]=="same-intended-payment")
  assert(json.decode(req.body).amount.amount==1234,"minor currency units changed")
  for _,status in {400,401,403,404,409,422,429,500} do
   responses={{status=status,headers={["retry-after"]={"10"}},body='{"message":"synthetic provider failure"}'}}
   local before=#requests
   local ok,err=pcall(c.payments.createTransfer,payment)
   assert(not ok and #requests==before+1,"ambiguous payment was replayed")
   assert(string.find(tostring(err),tostring(status),1,true),"provider status lost")
  end
  for _,bad in {"not-json","null","[]","true"} do
   responses={{body=bad}}
   local before=#requests
   assert(not pcall(c.team.getUserById,{id="user-id"}),"invalid object response accepted")
   assert(#requests==before+1,"invalid provider response replayed")
  end
  responses={{status=200,body=""}}
  assert(c.team.deleteDepartment({id="department-id"}).ok)
 end,
}
