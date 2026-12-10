return {
	scenario = {publisher = {}, config = {api1_customer = "TEST1234"}, auth_method = "carrier", auth_config = {api1_key = "fixture-api1-key"}},
	configure = function()
		requests, responses = {}, {}
		fs = fixture.files()
		function queue(method, content, httpStatus)
			table.insert(responses, {statusCode = httpStatus or 200, headers = {}, body = fixture.reader('<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body><' .. method .. 'Response xmlns="http://www.mondialrelay.fr/webservice/"><' .. method .. 'Result>' .. content .. '</' .. method .. 'Result></' .. method .. 'Response></s:Body></s:Envelope>')})
		end
		http = {request = function(req)
			table.insert(requests, req)
			assert(req.headers.Authorization == nil)
			if req.method == "POST" then
				assert(req.url == "https://api.mondialrelay.com/WebService.asmx")
				assert(string.find(req.body, "<Enseigne/>", 1, true) and string.find(req.body, "<Security/>", 1, true), "runtime must emit empty credential targets")
				assert(not string.find(req.body, "fixture-api1-key", 1, true) and not string.find(req.body, "TEST1234", 1, true))
			end
			assert(#responses > 0, "unexpected request " .. req.url)
			return fixture.operation(table.remove(responses, 1))
		end}
		function rejects(fn, fragment)
			local ok, err = pcall(fn)
			local message = tostring(if type(err) == "table" then err.message or err else err)
			assert(not ok and (fragment == nil or string.find(message, fragment, 1, true)), message)
		end
	end,
	run = function(c)
		assert(c.createShipment == nil and c.createReturn == nil)
		assert(#requests == 0, "initialization and help must be pure")
		queue("WSI2_TracingColisDetaille", '<STAT>82</STAT><Libelle01>Colis livré</Libelle01><Libelle02>Retiré</Libelle02><Relais_Num>012345</Relais_Num><Relais_Libelle>LIBRAIRIE</Relais_Libelle><Tracing><ret_WSI2_sub_TracingColisDetaille><Libelle>Pris en charge</Libelle><Date>07/12/2026</Date><Heure>10:15</Heure><Emplacement>LILLE</Emplacement></ret_WSI2_sub_TracingColisDetaille><ret_WSI2_sub_TracingColisDetaille><Libelle>Livré &amp; retiré</Libelle><Date>09/12/2026</Date><Heure>14:12</Heure><Relais_Num>012345</Relais_Num><Relais_Pays>FR</Relais_Pays></ret_WSI2_sub_TracingColisDetaille></Tracing>')
		local tracked = c.trackShipment("12345678")
		assert(tracked.status == "delivered" and tracked.providerStatus == "82" and tracked.trackingNumber == "12345678")
		assert(#tracked.events == 2 and tracked.events[2].description == "Livré & retiré" and tracked.events[1].location == "LILLE")
		assert(tracked.pickupPointId == "012345" and tracked.events[2].date == "09/12/2026")
		assert(requests[1].headers.SOAPAction[1] == "http://www.mondialrelay.fr/webservice/WSI2_TracingColisDetaille")
		assert(string.find(requests[1].body, "<Expedition>12345678</Expedition><Langue>FR</Langue>", 1, true))
		for _, pair in {{"80", "registered"}, {"81", "in_transit"}, {"83", "exception"}, {"84", "unknown"}, {"0", "unknown"}} do
			queue("WSI2_TracingColisDetaille", "<STAT>" .. pair[1] .. "</STAT><Tracing/>")
			local result = c.trackShipment("12345678")
			assert(result.status == pair[2] and json.encode(result.events) == "[]")
		end
		for _, code in {"8", "94", "97", "99", ""} do
			queue("WSI2_TracingColisDetaille", "<STAT>" .. code .. "</STAT>")
			rejects(function() c.trackShipment("12345678") end, "STAT " .. code)
		end
		queue("WSI4_PointRelais_Recherche", '<STAT>0</STAT><PointsRelais><PointRelais_Details><STAT>0</STAT><Num>012345</Num><LgAdr1>RELAIS &amp; CIE</LgAdr1><LgAdr3>10 RUE TEST</LgAdr3><CP>75001</CP><Ville>PARIS</Ville><Pays>FR</Pays><Latitude>48.8600000</Latitude><Longitude>2.3400000</Longitude><Distance>1200</Distance><Horaires_Lundi><string>0900</string><string>1200</string><string>1400</string><string>1900</string></Horaires_Lundi><Informations_Dispo><Periode><Debut>2026-12-25T00:00:00</Debut><Fin>2026-12-26T00:00:00</Fin></Periode></Informations_Dispo></PointRelais_Details></PointsRelais>')
		local points = c.findPickupPoints({countryCode = "FR", postalCode = "75001", action = "APM", weightKg = 1.25, dispatchDelayDays = 2, radiusKm = 20, limit = 5})
		assert(#points.points == 1 and points.points[1].id == "012345" and points.points[1].locationId == "FR-012345")
		assert(points.points[1].distanceMeters == 1200 and points.points[1].name == "RELAIS & CIE")
		assert(points.points[1].openingHours.monday[4] == "1900" and #points.points[1].closures == 1)
		local request = requests[#requests]
		assert(string.find(request.body, "<Poids>1250</Poids><Action>APM</Action><DelaiEnvoi>2</DelaiEnvoi><RayonRecherche>20</RayonRecherche>", 1, true))
		assert(string.find(request.body, "<NombreResultats>5</NombreResultats>", 1, true))
		queue("WSI4_PointRelais_Recherche", "<STAT>0</STAT><PointsRelais/>")
		assert(json.encode(c.findPickupPoints({countryCode = "FR", latitude = 48.8, longitude = 2.3}).points) == "[]")
		assert(string.find(requests[#requests].body, "<Latitude>48.8000000</Latitude><Longitude>02.3000000</Longitude>", 1, true))
		queue("WSI4_PointRelais_Recherche", "<STAT>0</STAT><PointsRelais/>")
		c.findPickupPoints({countryCode = "FR", pickupPointId = "012345"})
		assert(string.find(requests[#requests].body, "<NumPointRelais>012345</NumPointRelais>", 1, true))
		queue("WSI2_RechercheCP", "<STAT>0</STAT><Liste><Commune><CP>75001</CP><Ville>PARIS 01</Ville><Pays>FR</Pays></Commune></Liste>")
		local towns = c.findPostalCodes({countryCode = "FR", city = "PAR", limit = 3})
		assert(towns.locations[1].postalCode == "75001" and towns.locations[1].countryCode == "FR")
		assert(string.find(requests[#requests].body, "<Ville>PAR</Ville><CP></CP><NbResult>3</NbResult>", 1, true))
		queue("WSI2_STAT_Label", "Clé de sécurité invalide")
		assert(c.getStatusDescription("97").description == "Clé de sécurité invalide")
		assert(string.find(requests[#requests].body, "<STAT_ID>97</STAT_ID><Langue>FR</Langue>", 1, true))
		local before = #requests
		for _, call in {
			function() c.trackShipment("123") end,
			function() c.findPickupPoints({countryCode = "FR"}) end,
			function() c.findPickupPoints({countryCode = "FR", latitude = 48}) end,
			function() c.findPickupPoints({countryCode = "FR", postalCode = "75001", limit = 31}) end,
			function() c.findPickupPoints({countryCode = "FR", pickupPointId = "FR-012345"}) end,
			function() c.findPostalCodes({countryCode = "FR", city = "PA"}) end,
			function() c.getStatusDescription("97<x>") end,
			function() c.downloadLabel({url = "https://connect.mondialrelay.com.evil.test/x", path = "label.pdf"}) end,
			function() c.downloadLabel({url = "https://connect.mondialrelay.com/admin", path = "label.pdf"}) end,
		} do rejects(call) end
		assert(#requests == before, "invalid arguments must fail before I/O")
		table.insert(responses, {statusCode = 200, headers = {["content-type"] = {"application/pdf"}}, body = fixture.reader("%PDF-1.7 fixture")})
		local label = c.downloadLabel({url = "http://connect.mondialrelay.com//TEST/etiquette/GetStickersExpeditionsAnonyme?expedition=12345678&crc=synthetic", path = "labels/existing.pdf"})
		assert(label.path == "labels/existing.pdf" and label.format == "PDF" and label.url == "https://houston.test/labels/existing.pdf")
		assert(requests[#requests].url == "https://connect.mondialrelay.com/TEST/etiquette/GetStickersExpeditionsAnonyme?expedition=12345678&crc=synthetic")
		local file = fs.open(label.path, "r")
		assert(await(file:readAll()) == "%PDF-1.7 fixture")
		await(file:close())
		table.insert(responses, {statusCode = 200, headers = {["content-type"] = {"text/html"}}, body = fixture.reader("<html>login</html>")})
		rejects(function() c.downloadLabel({url = label.sourceUrl, path = "bad.pdf"}) end, "non-PDF")
		queue("WSI2_TracingColisDetaille", "<STAT>0</STAT>", 503)
		rejects(function() c.trackShipment("12345678") end, "HTTP 503")
		table.insert(responses, {statusCode = 200, headers = {}, body = fixture.reader('<!DOCTYPE x [<!ENTITY x SYSTEM "file:///secret">]><x/>')})
		rejects(function() c.trackShipment("12345678") end, "DOCTYPE")
		table.insert(responses, {statusCode = 200, headers = {}, body = fixture.reader('<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body><s:Fault><faultstring>failure</faultstring></s:Fault></s:Body></s:Envelope>')})
		rejects(function() c.trackShipment("12345678") end, "SOAP fault")
		assert(#responses == 0)
	end,
}
