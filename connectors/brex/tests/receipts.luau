return {
 scenario={access={expenses="write"},auth_method="token",auth_config={token="fixture-private-token"}},
 configure=function()
  requests={}
  responses={}
  fs=fixture.files()
  local file=fs.open("receipt.pdf","w")
  file:write("%PDF-receipt"..string.char(0,255))
  await(file:close())
  http={request=function(req)
   table.insert(requests,req)
   if type(req.body)=="userdata" then req.uploaded=await(req.body:readAll()) end
   assert(#responses>0,"unexpected request")
   local response=table.remove(responses,1)
   return fixture.operation({statusCode=response.status or 200,headers={},body=fixture.reader(response.body or "")})
  end}
 end,
 run=function(c)
  local signed="https://brex-receipts.s3.amazonaws.com/file.pdf?X-Amz-Signature=synthetic"
  responses={{status=201,body=json.encode({id="receipt-id",uri=signed})},{status=200}}
  local result=c.expenses.receiptUpload({expense_id="expense-id",body={receipt_name="receipt.pdf"},path="receipt.pdf",content_type="application/pdf"})
  assert(result.id=="receipt-id" and result.uploaded and result.uri==nil,"receipt upload not completed")
  assert(#requests==2 and requests[1].url=="https://api.brex.com/v1/expenses/card/expense-id/receipt_upload")
  local put=requests[2]
  assert(put.method=="PUT" and put.url==signed)
  assert(put.uploaded=="%PDF-receipt"..string.char(0,255),"file bytes changed")
  assert(put.headers["Content-Type"][1]=="application/pdf" and put.headers.Authorization==nil,"wrong storage headers")
  for _,href in {"http://brex-receipts.s3.amazonaws.com/file","https://evil.test/file","https://api.brex.com/v2/company","https://brex-receipts.s3.amazonaws.com.evil.test/file","https://user@brex-receipts.s3.amazonaws.com/file","https://brex-receipts.s3.amazonaws.com:8443/file"} do
   responses={{status=201,body=json.encode({id="receipt-id",uri=href})}}
   local before=#requests
   assert(not pcall(c.expenses.receiptMatch,{body={receipt_name="receipt.pdf"},path="receipt.pdf"}),"untrusted file URL accepted")
   assert(#requests==before+1,"untrusted file URL requested")
  end
  responses={{status=201,body=json.encode({id="receipt-id",uri=signed})},{status=503,body="temporary failure"}}
  local before=#requests
  assert(not pcall(c.expenses.receiptMatch,{body={receipt_name="receipt.pdf"},path="receipt.pdf"}),"failed upload reported success")
  assert(#requests==before+2,"failed receipt replayed")
  before=#requests
  assert(not pcall(c.expenses.receiptMatch,{body={receipt_name="receipt.pdf"},path="missing.pdf"}),"missing file accepted")
  assert(#requests==before,"missing file requested upload slot")
 end,
}
