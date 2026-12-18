return {
 scenario={access={expenses="read"},auth_method="token",auth_config={token="fixture-private-token"}},
 configure=function()
  requests={}
  responses={}
  fs=fixture.files()
  local file=fs.open("receipt.pdf","w")
  file:write("previous receipt")
  await(file:close())
  http={request=function(req)
   table.insert(requests,req)
   assert(#responses>0,"unexpected request")
   local response=table.remove(responses,1)
   return fixture.operation({statusCode=response.status or 200,headers={},body=fixture.reader(response.body or "")})
  end}
 end,
 run=function(c)
  assert(c.expenses.receiptUpload==nil and c.expenses.receiptMatch==nil,"read-only receipt access exposes writes")
  local signed="https://brex-receipts.s3.amazonaws.com/receipt.pdf?X-Amz-Signature=synthetic"
  local expense=json.encode({id="expense-id",dashboard_url="https://dashboard.brex.com/expenses/expense-id",derived_compliance_status="COMPLETED",updated_at="2026-12-15T00:00:00Z",receipts={{id="receipt-id",download_uris={signed}}}})
  responses={{body=expense},{status=503,body="temporary failure"}}
  local args={id="expense-id",receipt_id="receipt-id",path="receipt.pdf"}
  local ok,err=pcall(c.expenses.downloadReceipt,args)
  assert(not ok,"failed receipt download reported success")
  local file=fs.open("receipt.pdf","r")
  assert(await(file:readAll())=="previous receipt","failed download replaced destination")
  await(file:close())
  assert(#requests==2,"unexpected download request count: "..#requests.." "..tostring(err))
  responses={{body=expense},{body="%PDF-downloaded"..string.char(0,255)}}
  local result=c.expenses.downloadReceipt(args)
  assert(result.path=="receipt.pdf" and result.size==17 and type(result.url)=="string")
  file=fs.open(result.path,"r")
  assert(await(file:readAll())=="%PDF-downloaded"..string.char(0,255),"downloaded bytes changed")
  await(file:close())
  assert(requests[3].url=="https://api.brex.com/v1/expenses/expense-id?expand%5B%5D=receipts.download_uris")
  assert(requests[4].method=="GET" and requests[4].url==signed and (not requests[4].headers or requests[4].headers.Authorization==nil))
  local before=#requests
  responses={{body=expense}}
  args.receipt_id="other-receipt"
  assert(not pcall(c.expenses.downloadReceipt,args) and #requests==before+1,"unrelated receipt downloaded")
 end,
}
