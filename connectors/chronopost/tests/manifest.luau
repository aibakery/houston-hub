return {contract = function(m)
 local SOAP = "http://schemas.xmlsoap.org/soap/envelope/"
 for _, level in {"read", "write"} do
  local r, err = m.resolve(nil, {}, {account_number = "12345678", password = "fixture&password"}, "contract", {shipments = level, pickups = level})
  assert(r and not err, tostring(err))
  for _, spec in {
   {"shipping-cxf/ShippingServiceWS", "http://cxf.shipping.soap.chronopost.fr/", "shippingMultiParcelV4", "headerValue", true},
   {"shipping-cxf/ShippingServiceWS", "http://cxf.shipping.soap.chronopost.fr/", "creerEnlevementNational", "headerValue", true},
   {"shipping-cxf/ShippingServiceWS", "http://cxf.shipping.soap.chronopost.fr/", "getReservedSkybillWithTypeAndModeAuth", "", false},
   {"tracking-cxf/TrackingServiceWS", "http://cxf.tracking.soap.chronopost.fr/", "cancelSkybill", "", true},
   {"tracking-cxf/TrackingServiceWS", "http://cxf.tracking.soap.chronopost.fr/", "trackSearch", "", false},
   {"quickcost-cxf/QuickcostServiceWS", "http://cxf.quickcost.soap.chronopost.fr/", "calculateProducts", "", false},
   {"recherchebt-ws-cxf/PointRelaisServiceWS", "http://cxf.rechercheBt.soap.chronopost.fr/", "recherchePointChronopostInter", "", false},
  } do
   local headers = {SOAPAction = {'""'}, ["X-Houston-Operation"] = {spec[3]}}
   local recipe, denied = m.recipe(r, "POST", "https://ws.chronopost.fr/" .. spec[1], headers)
   if spec[5] and level == "read" then assert(denied, "write SOAP action must be denied")
   else
    assert(recipe and not denied, tostring(denied))
    local account = '<accountNumber>forged-account</accountNumber>'
    if spec[4] ~= "" then account = '<' .. spec[4] .. '>' .. account .. '</' .. spec[4] .. '>' end
    local body = '<s:Envelope xmlns:s="' .. SOAP .. '"><s:Body><c:' .. spec[3] .. ' xmlns:c="' .. spec[2] .. '">' .. account .. '<password>forged-password</password></c:' .. spec[3] .. '></s:Body></s:Envelope>'
    local prepared, prepareError = m.prepareBody(recipe, r.Context, body)
    assert(not prepareError, tostring(prepareError))
    assert(string.find(prepared, "12345678", 1, true) and string.find(prepared, "fixture&amp;password", 1, true))
    assert(not string.find(prepared, "forged-password", 1, true), "proxy must replace credential input")
    local _, wrongOperation = m.prepareBody(recipe, r.Context, string.gsub(body, spec[3], "otherMethod"))
    assert(wrongOperation, "header cannot inject credentials into a different body operation")
   end
  end
  local _, external = m.recipe(r, "POST", "https://evil.example/tracking-cxf/TrackingServiceWS", {SOAPAction = {'""'}, ["X-Houston-Operation"] = {"trackSearch"}})
  assert(external, "credentials must remain on Chronopost origin")
 end
end}
