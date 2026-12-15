-- Independent route/access expectations from Brex's published API inventory.
return {contract=function(m)
 local routes={
  {name="accounts.listCardAccounts",route="GET https://api.brex.com/v2/accounts/card",access="card_accounts",level="read"},
  {name="accounts.listPrimaryCardStatements",route="GET https://api.brex.com/v2/accounts/card/primary/statements",access="card_accounts",level="read"},
  {name="accounts.listCashAccounts",route="GET https://api.brex.com/v2/accounts/cash",access="cash_accounts",level="read"},
  {name="accounts.getPrimaryCashAccount",route="GET https://api.brex.com/v2/accounts/cash/primary",access="cash_accounts",level="read"},
  {name="accounts.getCashAccount",route="GET https://api.brex.com/v2/accounts/cash/fixture-id",access="cash_accounts",level="read"},
  {name="accounts.listCashStatements",route="GET https://api.brex.com/v2/accounts/cash/fixture-id/statements",access="cash_accounts",level="read"},
  {name="transactions.listPrimaryCardTransactions",route="GET https://api.brex.com/v2/transactions/card/primary",access="card_accounts",level="read"},
  {name="transactions.listCashTransactions",route="GET https://api.brex.com/v2/transactions/cash/fixture-id",access="cash_accounts",level="read"},
  {name="expenses.listExpenses",route="GET https://api.brex.com/v1/expenses",access="expenses",level="read"},
  {name="expenses.listCardExpenses",route="GET https://api.brex.com/v1/expenses/card",access="expenses",level="read"},
  {name="expenses.receiptMatch",route="POST https://api.brex.com/v1/expenses/card/receipt_match",access="expenses",level="write"},
  {name="expenses.getCardExpense",route="GET https://api.brex.com/v1/expenses/card/fixture-id",access="expenses",level="read"},
  {name="expenses.updateExpense",route="PUT https://api.brex.com/v1/expenses/card/fixture-id",access="expenses",level="write"},
  {name="expenses.receiptUpload",route="POST https://api.brex.com/v1/expenses/card/fixture-id/receipt_upload",access="expenses",level="write"},
  {name="expenses.getExpense",route="GET https://api.brex.com/v1/expenses/fixture-id",access="expenses",level="read"},
  {name="budgets.listBudgetPrograms",route="GET https://api.brex.com/v1/budget_programs",access="budgets",level="read"},
  {name="budgets.getBudgetProgramById",route="GET https://api.brex.com/v1/budget_programs/fixture-id",access="budgets",level="read"},
  {name="budgets.listLegacySpendLimits",route="GET https://api.brex.com/v1/budgets",access="budgets",level="read"},
  {name="budgets.createLegacySpendLimit",route="POST https://api.brex.com/v1/budgets",access="budgets",level="write"},
  {name="budgets.getLegacySpendLimitById",route="GET https://api.brex.com/v1/budgets/fixture-id",access="budgets",level="read"},
  {name="budgets.updateLegacySpendLimit",route="PUT https://api.brex.com/v1/budgets/fixture-id",access="budgets",level="write"},
  {name="budgets.archiveLegacySpendLimit",route="POST https://api.brex.com/v1/budgets/fixture-id/archive",access="budgets",level="write"},
  {name="budgets.listBudgets",route="GET https://api.brex.com/v2/budgets",access="budgets",level="read"},
  {name="budgets.createBudget",route="POST https://api.brex.com/v2/budgets",access="budgets",level="write"},
  {name="budgets.getBudget",route="GET https://api.brex.com/v2/budgets/fixture-id",access="budgets",level="read"},
  {name="budgets.updateBudget",route="PUT https://api.brex.com/v2/budgets/fixture-id",access="budgets",level="write"},
  {name="budgets.archiveBudget",route="POST https://api.brex.com/v2/budgets/fixture-id/archive",access="budgets",level="write"},
  {name="budgets.listSpendLimits",route="GET https://api.brex.com/v2/spend_limits",access="budgets",level="read"},
  {name="budgets.createSpendLimit",route="POST https://api.brex.com/v2/spend_limits",access="budgets",level="write"},
  {name="budgets.getSpendLimitById",route="GET https://api.brex.com/v2/spend_limits/fixture-id",access="budgets",level="read"},
  {name="budgets.updateSpendLimit",route="PUT https://api.brex.com/v2/spend_limits/fixture-id",access="budgets",level="write"},
  {name="budgets.archiveSpendLimit",route="POST https://api.brex.com/v2/spend_limits/fixture-id/archive",access="budgets",level="write"},
  {name="cards.listCardsByUserId",route="GET https://api.brex.com/v2/cards",access="cards",level="read"},
  {name="cards.createCard",route="POST https://api.brex.com/v2/cards",access="cards",level="write"},
  {name="cards.getCardById",route="GET https://api.brex.com/v2/cards/fixture-id",access="cards",level="read"},
  {name="cards.updateCard",route="PUT https://api.brex.com/v2/cards/fixture-id",access="cards",level="write"},
  {name="cards.lockCard",route="POST https://api.brex.com/v2/cards/fixture-id/lock",access="cards",level="write"},
  {name="cards.getCardNumber",route="GET https://api.brex.com/v2/cards/fixture-id/pan",access="card_numbers",level="read"},
  {name="cards.emailCardNumber",route="POST https://api.brex.com/v2/cards/fixture-id/secure_email",access="card_numbers",level="write"},
  {name="cards.terminateCard",route="POST https://api.brex.com/v2/cards/fixture-id/terminate",access="cards",level="write"},
  {name="cards.unlockCard",route="POST https://api.brex.com/v2/cards/fixture-id/unlock",access="cards",level="write"},
  {name="team.getCompany",route="GET https://api.brex.com/v2/company",access="team",level="read"},
  {name="team.listCostCenters",route="GET https://api.brex.com/v2/cost_centers",access="team",level="read"},
  {name="team.getCostCenterById",route="GET https://api.brex.com/v2/cost_centers/fixture-id",access="team",level="read"},
  {name="team.listDepartments",route="GET https://api.brex.com/v2/departments",access="team",level="read"},
  {name="team.createDepartment",route="POST https://api.brex.com/v2/departments",access="team",level="write"},
  {name="team.getDepartmentById",route="GET https://api.brex.com/v2/departments/fixture-id",access="team",level="read"},
  {name="team.updateDepartment",route="PUT https://api.brex.com/v2/departments/fixture-id",access="team",level="write"},
  {name="team.deleteDepartment",route="DELETE https://api.brex.com/v2/departments/fixture-id",access="team",level="write"},
  {name="team.listLegalEntities",route="GET https://api.brex.com/v2/legal_entities",access="team",level="read"},
  {name="team.getLegalEntity",route="GET https://api.brex.com/v2/legal_entities/fixture-id",access="team",level="read"},
  {name="team.listLocations",route="GET https://api.brex.com/v2/locations",access="team",level="read"},
  {name="team.createLocation",route="POST https://api.brex.com/v2/locations",access="team",level="write"},
  {name="team.getLocationById",route="GET https://api.brex.com/v2/locations/fixture-id",access="team",level="read"},
  {name="team.updateLocation",route="PUT https://api.brex.com/v2/locations/fixture-id",access="team",level="write"},
  {name="team.deleteLocation",route="DELETE https://api.brex.com/v2/locations/fixture-id",access="team",level="write"},
  {name="team.listTitles",route="GET https://api.brex.com/v2/titles",access="team",level="read"},
  {name="team.createTitle",route="POST https://api.brex.com/v2/titles",access="team",level="write"},
  {name="team.getTitleById",route="GET https://api.brex.com/v2/titles/fixture-id",access="team",level="read"},
  {name="team.updateTitle",route="PUT https://api.brex.com/v2/titles/fixture-id",access="team",level="write"},
  {name="team.deleteTitle",route="DELETE https://api.brex.com/v2/titles/fixture-id",access="team",level="write"},
  {name="team.listUsers",route="GET https://api.brex.com/v2/users",access="team",level="read"},
  {name="team.createUser",route="POST https://api.brex.com/v2/users",access="team",level="write"},
  {name="team.addUser",route="POST https://api.brex.com/v2/users/create",access="team",level="write"},
  {name="team.getMe",route="GET https://api.brex.com/v2/users/me",access="team",level="read"},
  {name="team.getUserById",route="GET https://api.brex.com/v2/users/fixture-id",access="team",level="read"},
  {name="team.updateUser",route="PUT https://api.brex.com/v2/users/fixture-id",access="team",level="write"},
  {name="team.listRoles",route="GET https://api.brex.com/v2/roles",access="team",level="read"},
  {name="payments.createIncomingTransfer",route="POST https://api.brex.com/v1/incoming_transfers",access="payments",level="write"},
  {name="payments.listLinkedAccounts",route="GET https://api.brex.com/v1/linked_accounts",access="payments",level="read"},
  {name="payments.listTransfers",route="GET https://api.brex.com/v1/transfers",access="payments",level="read"},
  {name="payments.createTransfer",route="POST https://api.brex.com/v1/transfers",access="payments",level="write"},
  {name="payments.getTransfersById",route="GET https://api.brex.com/v1/transfers/fixture-id",access="payments",level="read"},
  {name="vendors.listVendors",route="GET https://api.brex.com/v1/vendors",access="vendors",level="read"},
  {name="vendors.createVendor",route="POST https://api.brex.com/v1/vendors",access="vendors",level="write"},
  {name="vendors.getVendorById",route="GET https://api.brex.com/v1/vendors/fixture-id",access="vendors",level="read"},
  {name="vendors.updateVendor",route="PUT https://api.brex.com/v1/vendors/fixture-id",access="vendors",level="write"},
  {name="vendors.deleteVendor",route="DELETE https://api.brex.com/v1/vendors/fixture-id",access="vendors",level="write"},
  {name="fields.listFields",route="GET https://api.brex.com/v1/fields",access="fields",level="read"},
  {name="fields.createField",route="POST https://api.brex.com/v1/fields",access="fields",level="write"},
  {name="fields.listFieldValues",route="GET https://api.brex.com/v1/fields/fixture-id/values",access="fields",level="read"},
  {name="fields.updateFieldValues",route="PUT https://api.brex.com/v1/fields/fixture-id/values",access="fields",level="write"},
  {name="fields.createFieldValues",route="POST https://api.brex.com/v1/fields/fixture-id/values",access="fields",level="write"},
  {name="fields.deleteFieldValues",route="DELETE https://api.brex.com/v1/fields/fixture-id/values",access="fields",level="write"},
  {name="fields.getFieldValueById",route="GET https://api.brex.com/v1/fields/fixture-id/values/fixture-id",access="fields",level="read"},
  {name="fields.getFieldById",route="GET https://api.brex.com/v1/fields/fixture-id",access="fields",level="read"},
  {name="fields.updateField",route="PUT https://api.brex.com/v1/fields/fixture-id",access="fields",level="write"},
  {name="fields.deleteField",route="DELETE https://api.brex.com/v1/fields/fixture-id",access="fields",level="write"},
  {name="travel.listTrips",route="GET https://api.brex.com/v1/trips",access="travel",level="read"},
  {name="travel.getTrip",route="GET https://api.brex.com/v1/trips/fixture-id",access="travel",level="read"},
  {name="travel.listTripBookings",route="GET https://api.brex.com/v1/trips/fixture-id/bookings",access="travel",level="read"},
  {name="travel.getBooking",route="GET https://api.brex.com/v1/trips/fixture-id/bookings/fixture-id",access="travel",level="read"},
  {name="accounting.createIntegration",route="POST https://api.brex.com/v3/accounting/integration",access="accounting",level="write"},
  {name="accounting.getIntegration",route="GET https://api.brex.com/v3/accounting/integration/fixture-id",access="accounting",level="read"},
  {name="accounting.listAmortizationTemplates",route="GET https://api.brex.com/v3/accounting/integration/fixture-id/amortization",access="accounting",level="read"},
  {name="accounting.createAmortizationTemplate",route="POST https://api.brex.com/v3/accounting/integration/fixture-id/amortization",access="accounting",level="write"},
  {name="accounting.getAmortizationTemplate",route="GET https://api.brex.com/v3/accounting/integration/fixture-id/amortization/fixture-id",access="accounting",level="read"},
  {name="accounting.updateAmortizationTemplate",route="PATCH https://api.brex.com/v3/accounting/integration/fixture-id/amortization/fixture-id",access="accounting",level="write"},
  {name="accounting.deleteAmortizationTemplate",route="DELETE https://api.brex.com/v3/accounting/integration/fixture-id/amortization/fixture-id",access="accounting",level="write"},
  {name="accounting.disconnectIntegration",route="POST https://api.brex.com/v3/accounting/integration/fixture-id/disconnect",access="accounting",level="write"},
  {name="accounting.reactivateIntegration",route="POST https://api.brex.com/v3/accounting/integration/fixture-id/reactivate",access="accounting",level="write"},
  {name="accounting.listTaxCodes",route="GET https://api.brex.com/v3/accounting/integration/fixture-id/tax-codes",access="accounting",level="read"},
  {name="accounting.createTaxCode",route="POST https://api.brex.com/v3/accounting/integration/fixture-id/tax-codes",access="accounting",level="write"},
  {name="accounting.getTaxCode",route="GET https://api.brex.com/v3/accounting/integration/fixture-id/tax-codes/fixture-id",access="accounting",level="read"},
  {name="accounting.updateTaxCode",route="PATCH https://api.brex.com/v3/accounting/integration/fixture-id/tax-codes/fixture-id",access="accounting",level="write"},
  {name="accounting.deleteTaxCode",route="DELETE https://api.brex.com/v3/accounting/integration/fixture-id/tax-codes/fixture-id",access="accounting",level="write"},
  {name="accounting.listTaxGroups",route="GET https://api.brex.com/v3/accounting/integration/fixture-id/tax-groups",access="accounting",level="read"},
  {name="accounting.createTaxGroup",route="POST https://api.brex.com/v3/accounting/integration/fixture-id/tax-groups",access="accounting",level="write"},
  {name="accounting.getTaxGroup",route="GET https://api.brex.com/v3/accounting/integration/fixture-id/tax-groups/fixture-id",access="accounting",level="read"},
  {name="accounting.updateTaxGroup",route="PATCH https://api.brex.com/v3/accounting/integration/fixture-id/tax-groups/fixture-id",access="accounting",level="write"},
  {name="accounting.deleteTaxGroup",route="DELETE https://api.brex.com/v3/accounting/integration/fixture-id/tax-groups/fixture-id",access="accounting",level="write"},
  {name="accounting.listIntegrations",route="GET https://api.brex.com/v3/accounting/integrations",access="accounting",level="read"},
  {name="accounting.queryAccountingRecords",route="GET https://api.brex.com/v3/accounting/records",access="accounting",level="read"},
  {name="accounting.updateAccountingRecords",route="POST https://api.brex.com/v3/accounting/records",access="accounting",level="write"},
  {name="accounting.reportAccountingExportResults",route="POST https://api.brex.com/v3/accounting/records/export-results",access="accounting",level="write"},
  {name="accounting.getAccountingRecord",route="GET https://api.brex.com/v3/accounting/records/fixture-id",access="accounting",level="read"},
  {name="webhooks.listWebhookSubscriptions",route="GET https://api.brex.com/v1/webhooks",access="webhooks",level="read"},
  {name="webhooks.createWebhookSubscription",route="POST https://api.brex.com/v1/webhooks",access="webhooks",level="write"},
  {name="webhooks.listWebhookGroups",route="GET https://api.brex.com/v1/webhooks/groups",access="webhooks",level="read"},
  {name="webhooks.createWebhookGroup",route="POST https://api.brex.com/v1/webhooks/groups",access="webhooks",level="write"},
  {name="webhooks.getWebhookGroup",route="GET https://api.brex.com/v1/webhooks/groups/fixture-id",access="webhooks",level="read"},
  {name="webhooks.deleteWebhookGroup",route="DELETE https://api.brex.com/v1/webhooks/groups/fixture-id",access="webhooks",level="write"},
  {name="webhooks.addWebhookGroupMembers",route="POST https://api.brex.com/v1/webhooks/groups/fixture-id/add_members",access="webhooks",level="write"},
  {name="webhooks.listWebhookGroupMembers",route="GET https://api.brex.com/v1/webhooks/groups/fixture-id/members",access="webhooks",level="read"},
  {name="webhooks.removeWebhookGroupMembers",route="POST https://api.brex.com/v1/webhooks/groups/fixture-id/remove_members",access="webhooks",level="write"},
  {name="webhooks.listWebhookSecrets",route="GET https://api.brex.com/v1/webhooks/secrets",access="webhooks",level="read"},
  {name="webhooks.getWebhookSubscription",route="GET https://api.brex.com/v1/webhooks/fixture-id",access="webhooks",level="read"},
  {name="webhooks.updateWebhookSubscription",route="PUT https://api.brex.com/v1/webhooks/fixture-id",access="webhooks",level="write"},
  {name="webhooks.deleteWebhookSubscription",route="DELETE https://api.brex.com/v1/webhooks/fixture-id",access="webhooks",level="write"},
 }
 local rows={"card_accounts","cash_accounts","expenses","cards","card_numbers","team","budgets","vendors","payments","fields","travel","accounting","webhooks"}
 local readonly={card_accounts=true,cash_accounts=true,travel=true}
 local scopes={
  card_accounts={read={"accounts.card.readonly","statements.card.readonly","transactions.card.readonly"}},
  cash_accounts={read={"accounts.cash.readonly","statements.cash.readonly","transactions.cash.readonly"}},
  expenses={read={"expenses.card.readonly"},write={"expenses.card"}},
  cards={read={"cards.readonly"},write={"cards"}},
  card_numbers={read={"cards.pan"}},
  team={read={"companies.readonly","users.readonly","departments.readonly","locations.readonly","titles.readonly","cost_centers.readonly","legal_entities.readonly","roles.readonly"},write={"users","departments","locations","titles"}},
  budgets={read={"budgets.readonly"},write={"budgets"}},
  vendors={read={"vendors.readonly"},write={"vendors"}},
  payments={read={"transfers.readonly","linked_accounts.readonly"},write={"transfers","incoming_transfers"}},
  fields={read={"fields.read","field_values.read"},write={"fields.write","field_values.write"}},
  travel={read={"travel.trips.readonly"}},
  accounting={read={"accounting.integration.read","accounting.record.read"},write={"accounting.integration.write","accounting.record.write"}},
 }
 local _,missing=m.resolve(nil,nil,nil,"token")
 assert(missing,"missing token accepted")
 local _,empty=m.resolve(nil,nil,{token=""},"token")
 assert(empty,"empty token accepted")
 local _,unknown=m.resolve(nil,nil,{token="synthetic-secret"},"oauth")
 assert(unknown,"undeclared authentication accepted")
 for rotation=0,2 do
  local access={}
  for i,row in rows do
   local choices=if readonly[row] then {"none","read"} else {"none","read","write"}
   access[row]=choices[(i+rotation)%#choices+1]
  end
  local connection,err=m.resolve(nil,nil,{token="synthetic-secret"},"token",access)
  assert(connection and not err,tostring(err))
  for _,value in connection.PublicConfig do assert(value~="synthetic-secret","secret in public config") end
  local want={}
  for _,entry in routes do
   local level=access[entry.access]
   local allowed=level=="write" or (level=="read" and entry.level=="read")
   m.routes(connection,"Bearer synthetic-secret",allowed,{entry.route})
   if allowed then table.insert(want,entry.name) end
  end
  if access.expenses~="none" then table.insert(want,"expenses.downloadReceipt") end
  local actual,problem=m.exports({},"token",nil,nil,access)
  assert(actual and not problem and actual.type=="result",tostring(problem or (actual and actual.error)))
  m.sortedEqual(want,actual.exports)
  local draft,draftError=m.draft(nil,nil,nil,"token",access)
  assert(draft and not draftError,tostring(draftError))
  local visible={}
  for _,field in draft.ConnectionFields do
   if field.field.type=="markdown" then
    for scope in string.gmatch(field.field.content,"`([^`]+)`") do visible[scope]=true end
   end
  end
  for row,groups in scopes do
   for level,values in groups do
    local expected=access[row]=="write" or (access[row]=="read" and level=="read")
    for _,scope in values do assert((visible[scope]==true)==expected,"wrong setup scope visibility: "..scope) end
   end
  end
 end
 local all={}
 for _,row in rows do all[row]=if readonly[row] then "read" else "write" end
 local connection=assert(m.resolve(nil,nil,{token="synthetic-secret"},"token",all))
 local allowed={}
 for _,entry in routes do table.insert(allowed,entry.route) end
 m.rejectOverrides(connection,allowed)
 local storage="https://brex-receipts.s3.amazonaws.com/receipt?X-Amz-Signature=synthetic"
 for _,method in {"GET","PUT"} do
  local recipe,err=m.recipe(connection,method,storage)
  assert(recipe and not err,tostring(err))
  local headers,problem=m.prepare(recipe,connection.Context,{Authorization={"forged"},Cookie={"private"}})
  assert(not problem,tostring(problem))
  assert(m.header(headers,"Authorization")=="" and m.header(headers,"Cookie")=="","credentials escaped to receipt storage")
 end
 m.routes(connection,"",false,{"POST "..storage,"DELETE "..storage})
 local none={}
 for _,row in rows do none[row]="none" end
 local hidden,hiddenError=m.draft(nil,nil,nil,"token",none)
 assert(hidden and not hiddenError,tostring(hiddenError))
 for _,field in hidden.ConnectionFields do
  if field.field.type=="markdown" then
   for _,groups in scopes do for _,values in groups do for _,scope in values do
    assert(not string.find(field.field.content,"`"..scope.."`",1,true),"disabled scope remained in setup")
   end end end
  end
 end
 assert(#(hidden.ProxyIndices or {})==0,"all-none access retained provider admission")
 local _,noneError=m.resolve(nil,nil,{token="synthetic-secret"},"token",none)
 assert(noneError,"all-none access produced a usable connection")
 m.routes(connection,"",false,{
  "GET https://api.brex.com.evil.test/v2/company",
  "GET http://api.brex.com/v2/company",
  "GET https://api.brex.com:8443/v2/company",
  "GET https://api-staging.brex.com/v2/company",
  "GET https://api.brex.com/v2/users/fixture-id/secrets",
  "GET https://api.brex.com/v2/cards/fixture-id/pan/unlisted",
  "POST https://api.brex.com/v1/onboarding/referrals",
  "POST https://api.brex.com/oauth2/token",
  "GET https://api.brex.com/v2/users/%2e%2e/company",
  "PATCH https://api.brex.com/v2/cards/fixture-id",
 })
end}
