return {
	contract = function(m)
		local auth = {api1_key = "fixture-api1-key", api2_login = "api-user", api2_password = "private<&password"}
		local connection, err = m.resolve({}, {api1_customer = "TEST1234", api2_customer = "CUSTOMER"}, auth, "carrier", {shipments = "write"})
		assert(connection and not err, tostring(err))
		-- Independent MD5 vectors of the provider-ordered field values plus the private key.
		local cases = {
			{"WSI2_TracingColisDetaille", "<Expedition>12345678</Expedition><Langue>FR</Langue>", "2F427D869EF43ABF7EFBDF17BD52DFDC"},
			{"WSI4_PointRelais_Recherche", "<Pays>FR</Pays><NumPointRelais/><Ville/><CP>75001</CP><Latitude/><Longitude/><Taille/><Poids>1250</Poids><Action>APM</Action><DelaiEnvoi>2</DelaiEnvoi><RayonRecherche>20</RayonRecherche><TypeActivite/><NACE/><NombreResultats>5</NombreResultats>", "35FECD6C520E33706DD4392FC706B2E3"},
			{"WSI2_RechercheCP", "<Pays>FR</Pays><Ville>PAR</Ville><CP/><NbResult>3</NbResult>", "1910C32C82B5064D07C3EA534613CFE2"},
			{"WSI2_STAT_Label", "<STAT_ID>97</STAT_ID><Langue>FR</Langue>", "6272DD383A508E72EB615C9CA7E24E53"},
		}
		for _, case in cases do
			local headers = {SOAPAction = {"http://www.mondialrelay.fr/webservice/" .. case[1]}}
			local recipe, recipeErr = m.recipe(connection, "POST", "https://api.mondialrelay.com/WebService.asmx", headers)
			assert(recipe and not recipeErr, tostring(recipeErr))
			local body = '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body><' .. case[1] .. ' xmlns="http://www.mondialrelay.fr/webservice/"><Enseigne>attacker</Enseigne>' .. case[2] .. '<Security>forged</Security></' .. case[1] .. '></s:Body></s:Envelope>'
			local prepared, prepareErr = m.prepareBody(recipe, connection.Context, body)
			assert(prepared and not prepareErr, tostring(prepareErr))
			assert(string.find(prepared, "TEST1234", 1, true) and string.find(prepared, case[3], 1, true), prepared)
			assert(not string.find(prepared, "attacker", 1, true) and not string.find(prepared, "forged", 1, true))
			assert(not string.find(prepared, "fixture-api1-key", 1, true), "API1 private key must only appear in the signature input")
		end
		for _, method in {"WSI2_CreationExpedition", "WSI2_CreationEtiquette", "WSI3_GetEtiquettes"} do
			local _, denied = m.recipe(connection, "POST", "https://api.mondialrelay.com/WebService.asmx", {SOAPAction = {"http://www.mondialrelay.fr/webservice/" .. method}})
			assert(denied ~= nil, "deprecated creation routes must not obtain credentials")
		end
		local recipe = m.recipe(connection, "POST", "https://connect-api.mondialrelay.com/api/shipment")
		local prepared, prepareErr = m.prepareBody(recipe, connection.Context, '<ShipmentCreationRequest xmlns="http://www.example.org/Request"><Context><Login/><Password/><CustomerId/><Culture>fr-FR</Culture><VersionAPI>1.0</VersionAPI></Context></ShipmentCreationRequest>')
		assert(prepared and not prepareErr, tostring(prepareErr))
		assert(string.find(prepared, "api-user", 1, true) and string.find(prepared, "private&lt;&amp;password", 1, true) and string.find(prepared, "CUSTOMER", 1, true))
		local _, sandboxDenied = m.recipe(connection, "POST", "https://connect-api-sandbox.mondialrelay.com/api/shipment")
		assert(sandboxDenied ~= nil)
		local read = m.resolve({}, {api1_customer = "TEST1234"}, {api1_key = "fixture-api1-key"}, "carrier", {tracking = "read", shipments = "none"})
		assert(read)
		local _, productionDenied = m.recipe(read, "POST", "https://connect-api.mondialrelay.com/api/shipment")
		local _, readSandboxDenied = m.recipe(read, "POST", "https://connect-api-sandbox.mondialrelay.com/api/shipment")
		assert(productionDenied ~= nil and readSandboxDenied ~= nil)
		local _, labelDenied = m.recipe(read, "GET", "https://connect.mondialrelay.com/TEST/etiquette/GetStickersExpeditionsAnonyme?crc=synthetic")
		assert(labelDenied ~= nil)
		for _, endpoint in {"https://connect.mondialrelay.com/admin", "https://connect.mondialrelay.com.evil.test/TEST/etiquette/GetStickersExpeditionsAnonyme", "https://api.mondialrelay.com/Other.asmx"} do
			local _, denied = m.recipe(connection, "GET", endpoint)
			assert(denied ~= nil)
		end
	end,
}
