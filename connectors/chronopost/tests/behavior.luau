return {
 scenario = {config = {language = "fr_FR", sub_account = 0}, auth_method = "contract", auth_config = {account_number = "12345678", password = "fixture-password"}},
 access = {shipments = "write", pickups = "write"},
 configure = function()
  requests, responses = {}, {}
  fs = fixture.files()
  http = {request = function(request)
   assert(not string.find(request.body, "fixture-password", 1, true), "runtime request must not contain credential")
   assert(request.headers.Authorization == nil, "only proxy handles authentication")
   table.insert(requests, request)
   local response = table.remove(responses, 1); assert(response, "unexpected request")
   return fixture.operation({statusCode = response.status or 200, headers = {}, body = fixture.reader(response.body)})
  end}
 end,
 run = function(c)
  local ns = {tracking = "http://cxf.tracking.soap.chronopost.fr/", shipping = "http://cxf.shipping.soap.chronopost.fr/", rates = "http://cxf.quickcost.soap.chronopost.fr/", points = "http://cxf.rechercheBt.soap.chronopost.fr/"}
  local function response(service, method, body)
   responses = {{body = '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body><c:' .. method .. 'Response xmlns:c="' .. ns[service] .. '"><return>' .. body .. '</return></c:' .. method .. 'Response></s:Body></s:Envelope>'}}
  end
  local function sent(method)
   local req = requests[#requests]
   assert(req.method == "POST" and req.headers["X-Houston-Operation"][1] == method)
   return req.body
  end
  local function rejected(fn)
   local before = #requests; local ok = pcall(fn); assert(not ok and #requests == before, "invalid input sent upstream")
  end
  local event = '<events><code>D</code><eventDate>2026-12-10T10:00:00+01:00</eventDate><eventLabel>Livr&#233; &amp; signé</eventLabel><officeLabel>Lyon</officeLabel></events>'
  response("tracking", "trackSkybillV2", '<errorCode>0</errorCode><listEventInfoComp><skybillNumber>XY123456789FR</skybillNumber>' .. event .. '</listEventInfoComp>')
  local tracked = c.trackShipment("XY123456789FR")
  assert(tracked.trackingNumber == "XY123456789FR" and tracked.status == "Livré & signé" and tracked.events[1].code == "D")
  assert(string.find(sent("trackSkybillV2"), '<skybillNumber>XY123456789FR</skybillNumber>', 1, true))
  response("tracking", "trackESD", '<errorCode>0</errorCode><listEventInfoComp><skybillNumber>ESD42</skybillNumber></listEventInfoComp>')
  assert(#c.trackPickup("ESD42").events == 0)
  response("tracking", "trackWithSenderRef", '<errorCode>0</errorCode><listParcel><skybillNumber>XY123456789FR</skybillNumber>' .. event .. '</listParcel><listParcel><skybillNumber>XY123456790FR</skybillNumber></listParcel>')
  assert(#c.trackByReference("ORDER&42").shipments == 2)
  assert(string.find(sent("trackWithSenderRef"), 'ORDER&amp;42', 1, true))
  response("tracking", "trackSearch", '<errorCode>0</errorCode><listInfosPOD><skybillNumber>XY123456789FR</skybillNumber><shipperRef>ORDER42</shipperRef></listInfosPOD>')
  assert(c.searchShipments({dateFrom = "01/12/2026", dateTo = "10/12/2026", senderReference = "ORDER42"}).shipments[1].trackingNumber == "XY123456789FR")
  assert(string.find(sent("trackSearch"), '<sendersRef>ORDER42</sendersRef>', 1, true))
  local pdf = "%PDF-1.7\n" .. string.rep("label\0\255", 700) .. "\n%%EOF"
  local encoded = base64.encode(pdf)
  response("tracking", "searchPOD", '<errorCode>0</errorCode><podPresente>false</podPresente><statusCode>2</statusCode>')
  assert(c.getProofOfDelivery("XY123456789FR").available == false)
  response("tracking", "searchPOD", '<errorCode>0</errorCode><podPresente>true</podPresente><pod>' .. encoded .. '</pod><formatPOD>PDF</formatPOD><statusCode>0</statusCode>')
  local proof = c.getProofOfDelivery("XY123456789FR")
  assert(proof.available and proof.document.size == #pdf)
  local f = fs.open(proof.document.path, "r"); assert(await(f:readAll()) == pdf); f:close()
  response("shipping", "getReservedSkybillWithTypeAndModeAuth", '<errorCode>0</errorCode><skybill>' .. encoded .. '</skybill><type>PDF</type>')
  local reprinted = c.getLabel({trackingNumber = "XY123456789FR", path = "labels/reprint.pdf"}).labels[1]
  assert(reprinted.size == #pdf and reprinted.path == "labels/reprint.pdf")
  assert(string.find(sent("getReservedSkybillWithTypeAndModeAuth"), '<accountNumber>0</accountNumber><password></password>', 1, true))
  local route = {senderCountry = "FR", senderPostalCode = "75001", recipientCountry = "FR", recipientPostalCode = "69001", weightKg = 1.2, shippingDate = "11/12/2026"}
  response("rates", "calculateProducts", '<errorCode>0</errorCode><productList><productCode>01</productCode><amount>12.5</amount><amountTTC>15</amountTTC></productList>')
  assert(c.getRates(route).rates[1].productCode == "01")
  assert(string.find(sent("calculateProducts"), '<weight>1.2</weight>', 1, true))
  response("rates", "getProducts", '<errorCode>0</errorCode>')
  assert(json.encode(c.getProducts(route).products) == "[]")
  local delivery = table.clone(route); delivery.productCode = "01"
  response("rates", "calculateDeliveryTime", '<errorCode>0</errorCode><date>2026-12-12T13:00:00+01:00</date>')
  assert(c.getDeliveryTime(delivery).date == "2026-12-12T13:00:00+01:00")
  local point = '<listePointRelais><identifiant>1234P</identifiant><nom>Relais &amp; café</nom><coordGeolocalisationLatitude>48.86</coordGeolocalisationLatitude><distanceEnMetre>100</distanceEnMetre><listeHoraireOuverture><jour>1</jour><horairesAsString>09:00-18:00</horairesAsString></listeHoraireOuverture></listePointRelais>'
  response("points", "recherchePointChronopostInter", '<errorCode>0</errorCode>' .. point)
  local found = c.findPickupPoints({postalCode = "75001", city = "Paris", productCode = "86", shippingDate = "11/12/2026"})
  assert(found.points[1].id == "1234P" and found.points[1].latitude == 48.86)
  response("points", "rechercheDetailPointChronopostInter", '<errorCode>0</errorCode>' .. point)
  assert(c.getPickupPoint({id = "1234P"}).points[1].raw.listeHoraireOuverture.jour == "1")
  response("shipping", "rechercherContraintesEnlevementV2", '<codeErreur>0</codeErreur><esdContraintesAgence><codeAgence>012</codeAgence><hla>16:00</hla></esdContraintesAgence>')
  assert(c.getPickupConstraints({postalCode = "75001", city = "Paris"}).agencies[1].hla == "16:00")
  local sender = {name = "Maison & fils", address = "10 rue de Rivoli", postalCode = "75001", city = "Paris", countryCode = "FR", email = "shipping@example.com"}
  local recipient = {firstName = "Alex", lastName = "Martin", companyName = "Example Company", address = "8 rue de la République", postalCode = "69001", city = "Lyon", countryCode = "FR", email = "alex@example.com"}
  local shipment = {sender = sender, recipient = recipient, parcels = {{weightKg = 1, heightCm = 10, lengthCm = 20, widthCm = 15}, {weightKg = 2, heightCm = 15, lengthCm = 25, widthCm = 20}}, productCode = "01", shippingDate = "2026-12-11T12:00:00+01:00", senderReference = "ORDER&42", pickupPointId = "1234P", path = "labels/order42"}
  local labelResult = '<resultMultiParcelValue><skybillNumber>XY123456789FR</skybillNumber><pdfEtiquette>' .. encoded .. '</pdfEtiquette></resultMultiParcelValue>'
  response("shipping", "shippingMultiParcelV4", '<errorCode>0</errorCode><reservationNumber>R42</reservationNumber>' .. labelResult .. '<resultMultiParcelValue><skybillNumber>XY123456790FR</skybillNumber><pdfEtiquette>' .. encoded .. '</pdfEtiquette></resultMultiParcelValue>')
  local created = c.createShipment(shipment)
  assert(created.complete and #created.shipments == 2 and #created.labels == 2 and created.reservationNumber == "R42")
  assert(created.labels[1].path == "labels/order42-1.pdf" and created.labels[2].path == "labels/order42-2.pdf")
  local body = sent("shippingMultiParcelV4")
  assert(string.find(body, '<shipperName>Maison &amp; fils</shipperName>', 1, true) and string.find(body, '<weightUnit>KGM</weightUnit>', 1, true))
  assert(string.find(body, '<numberOfParcel>2</numberOfParcel>', 1, true) and string.find(body, '<idRelais>1234P</idRelais>', 1, true))
  assert(string.find(body, '<recipientName>Example Company</recipientName>', 1, true) and string.find(body, '<recipientContactName>Alex Martin</recipientContactName>', 1, true))
  assert(shipment.sender.shipperName == nil, "call must not mutate supplied address")
  local returned = table.clone(shipment); returned.parcels = {shipment.parcels[1]}; returned.productCode = "4T"
  response("shipping", "shippingMultiParcelV4", '<errorCode>0</errorCode>' .. labelResult)
  assert(c.createReturn(returned).trackingNumber == "XY123456789FR")
  assert(string.find(sent("shippingMultiParcelV4"), '<modeRetour>3</modeRetour>', 1, true))
  assert(string.find(sent("shippingMultiParcelV4"), '<customerName>Example Company</customerName>', 1, true), "return contract holder defaults to recipient")
  assert(string.find(sent("shippingMultiParcelV4"), '<mode>SLT|XML|XML2D|PDF</mode>', 1, true))
  local toShop = table.clone(returned); toShop.productCode = "5Y"
  response("shipping", "shippingMultiParcelV4", '<errorCode>0</errorCode>' .. labelResult)
  assert(c.createReturn(toShop).trackingNumber == "XY123456789FR")
  assert(string.find(sent("shippingMultiParcelV4"), '<service>6</service>', 1, true))
  response("shipping", "shippingMultiParcelV4", '<errorCode>0</errorCode>' .. labelResult)
  assert(not c.createShipment(shipment).complete, "partial confirmation must be explicit")
  response("shipping", "shippingMultiParcelV4", '<errorCode>0</errorCode><resultMultiParcelValue><skybillNumber>XY123456789FR</skybillNumber></resultMultiParcelValue>')
  assert(c.createShipment(returned).shipments[1].labelAvailable == false, "missing label must retain shipment confirmation")
  response("shipping", "shippingMultiParcelV4", '<errorCode>0</errorCode><resultMultiParcelValue><skybillNumber>XY123456789FR</skybillNumber><pdfEtiquette>' .. base64.encode("not a PDF") .. '</pdfEtiquette></resultMultiParcelValue>')
  local invalidLabel = c.createShipment(returned)
  assert(not invalidLabel.complete and invalidLabel.trackingNumber == "XY123456789FR" and invalidLabel.shipments[1].labelError and #invalidLabel.labels == 0, "label failure must preserve the created shipment")
  response("tracking", "cancelSkybill", '<errorCode>0</errorCode><statusCode>0</statusCode>')
  assert(c.cancelShipment("XY123456789FR").cancelled)
  response("shipping", "creerEnlevementNational", '<codeErreur>0</codeErreur><infoEnlevement><numeroUniqueESD>ESD42</numeroUniqueESD><datePassage>2026-12-11T14:00:00+01:00</datePassage></infoEnlevement>')
  local pickup = c.bookPickup({retrievalDateTime = "2026-12-11T14:00:00+01:00", closingDateTime = "2026-12-11T17:00:00+01:00", orderer = {raisonSociale = "Store"}, address = {codePostal = "75001", ville = "Paris", porteAPorte = true}, parcels = {nombreEnvois = 2, poids = 3, hauteur = 15, longueur = 25, largeur = 20, etudeDeFaisabilite = false, grosVolume = false}, senderReference = "COLLECT42"})
  assert(pickup.pickupNumber == "ESD42")
  response("shipping", "annulerEnlevementsV2", '<codeErreur>0</codeErreur><statut><codeErreur>0</codeErreur><numeroESD>ESD42</numeroESD></statut>')
  assert(c.cancelPickup("ESD42").cancelled)
  response("shipping", "annulerEnlevementsV2", '<codeErreur>0</codeErreur><statut><codeErreur>5</codeErreur><numeroESD>ESD42</numeroESD></statut>')
  assert(not pcall(c.cancelPickup, "ESD42"), "per-pickup failure must not report success")
  for _, malformed in {'<errorCode>3</errorCode><errorMessage>Already collected</errorMessage>', '<errorMessage>Missing code</errorMessage>'} do
   response("tracking", "cancelSkybill", malformed); local before = #requests
   assert(not pcall(c.cancelShipment, "XY123456789FR") and #requests == before + 1, "rejected write must not retry")
  end
  responses = {{status = 500, body = '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body><s:Fault><faultstring>Unavailable</faultstring></s:Fault></s:Body></s:Envelope>'}}
  assert(not pcall(c.trackShipment, "XY123456789FR"))
  for _, badXml in {'<!DOCTYPE x [<!ENTITY x SYSTEM "file:///etc/passwd">]><x>&x;</x>', '<x><y></x>', '<x/><y/>', string.rep('<x>', 70) .. string.rep('</x>', 70)} do
   responses = {{body = badXml}}; assert(not pcall(c.trackShipment, "XY123456789FR"))
  end
  rejected(function() c.getLabel({trackingNumber = "x", format = "unknown"}) end)
  rejected(function() c.findPickupPoints({postalCode = "75001", city = "Paris", productCode = "86", shippingDate = "11/12/2026", limit = 51}) end)
  rejected(function() local s = table.clone(shipment); s.parcels = {{weightKg = -1, heightCm = 10, lengthCm = 10, widthCm = 10}}; c.createShipment(s) end)
  rejected(function() local s = table.clone(shipment); s.password = "not-allowed"; c.createShipment(s) end)
  rejected(function() local s = table.clone(shipment); s.parcels = {shipment.parcels[1], hidden = shipment.parcels[1]}; c.createShipment(s) end)
  rejected(function() local s = table.clone(shipment); s.path = 42; c.createShipment(s) end)
  rejected(function() local s = table.clone(returned); s.productCode = "3T"; c.createReturn(s) end)
  rejected(function() local s = table.clone(returned); s.format = "ZPL"; c.createReturn(s) end)
  for _, operation in {"createShipment", "createReturn"} do
   response("shipping", "shippingMultiParcelV4", '<errorCode>0</errorCode>' .. labelResult)
   local example = fixture.example(operation)
   assert(example.trackingNumber == "XY123456789FR" and example.labels[1].size == #pdf, "documented creation example must produce a printable label")
  end
 end,
}
