return {
 scenario={access={card_accounts="read",cash_accounts="read",expenses="write",cards="write",card_numbers="write",team="write",budgets="write",vendors="write",payments="write",fields="write",travel="read",accounting="write",webhooks="write"},auth_method="token",auth_config={token="fixture-private-token"}},
 configure=function()
  http={request=function() error("discovery must not contact Brex") end}
 end,
 run=function(c)
  local root=c.help()
  assert(#root<4000,"root discovery should be a compact namespace index")
  assert(#c.functions==0,"root should expose resource namespaces")
  local expected={accounts=true,transactions=true,expenses=true,cards=true,team=true,budgets=true,vendors=true,payments=true,fields=true,travel=true,accounting=true,webhooks=true}
  local count=0
  for _,namespace in c.namespaces do
   assert(expected[namespace],"unexpected namespace: "..namespace)
   expected[namespace]=nil
   assert(string.find(root,namespace,1,true),"missing namespace discovery")
   local node=c[namespace]
   local index=node.help()
   for _,name in node.functions do
    assert(type(node[name])=="function" and string.find(index,name,1,true),"undocumented callable operation")
    local details=node.help({section=name})
    assert(#details>0,"operation lacks scoped help")
    count+=1
   end
  end
  assert(next(expected)==nil and count==130,"official API operations missing from discovery")
  local payment=c.payments.help({section="createTransfer.schema"})
  assert(string.find(payment,"idempotency_key",1,true) and string.find(payment,"amount",1,true),"money transfer contract unavailable")
  local receipt=c.expenses.help({section="receiptUpload.schema"})
  assert(string.find(receipt,"path",1,true) and string.find(receipt,"expense_id",1,true),"upload contract unavailable")
 end,
}
