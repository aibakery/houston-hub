return {
 scenario={access={accounting="write"},auth_method="token",auth_config={token="fixture-private-token"}},
 configure=function()
  calls=0
  responseValue={results={
   {accounting_record_id="record-one",status="updated",accounting_record={id="record-one"}},
   {accounting_record_id="record-two",status="failed",error={code="UPDATE_OUTCOME_UNKNOWN",message="Verify the expense before retrying"}},
  }}
  http={request=function(req)
   calls+=1
   request=req
   return fixture.operation({statusCode=200,headers={},body=fixture.reader(json.encode(responseValue))})
  end}
 end,
 run=function(c)
  local args={body={accounting_record_ids={"record-one","record-two"},accounting_fields={{field_id="department",string_value=json.decode("null")}}}}
  local result=c.accounting.updateAccountingRecords(args)
  assert(calls==1 and #result.results==2,"partial accounting update was replayed or dropped")
  assert(result.results[1].status=="updated" and result.results[2].error.code=="UPDATE_OUTCOME_UNKNOWN")
  assert(json.encode(json.decode(request.body).accounting_fields[1].string_value)=="null","field clear was lost")
  args.body.accounting_record_ids=json.decode("[]")
  assert(not pcall(c.accounting.updateAccountingRecords,args) and calls==1,"empty accounting batch reached provider")
  args.body.accounting_record_ids={}
  for i=1,51 do table.insert(args.body.accounting_record_ids,"record-"..i) end
  assert(not pcall(c.accounting.updateAccountingRecords,args) and calls==1,"oversized accounting batch reached provider")
  args.body.accounting_record_ids={"record-one"}
  for _,item in {false,{status="updated",accounting_record={id="record-one"}},{accounting_record_id="record-one",status="unknown"},{accounting_record_id="record-one",status="updated"},{accounting_record_id="record-one",status="failed"}} do
   responseValue={results={item}}
   local before=calls
   assert(not pcall(c.accounting.updateAccountingRecords,args),"malformed item confirmation accepted")
   assert(calls==before+1,"malformed accounting confirmation replayed")
  end
 end,
}
