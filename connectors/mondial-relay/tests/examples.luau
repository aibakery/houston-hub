return {
	scenario = {publisher = {}, config = {api1_customer = "TEST1234", api2_customer = "TEST1234"}, access = {shipments = "write"}, auth_method = "carrier", auth_config = {api1_key = "fixture-key", api2_login = "fixture-login", api2_password = "fixture-password"}},
	configure = function()
		calls = 0
		fs = fixture.files()
		http = {request = function(req)
			calls += 1
			local body = ""
			local headers = {}
			if req.method == "GET" then body = "%PDF-printable"; headers["content-type"] = {"application/pdf"}
			elseif req.url == "https://connect-api.mondialrelay.com/api/shipment" then
				body = '<ShipmentCreationResponse xmlns="http://www.example.org/Response"><ShipmentsList><Shipment ShipmentNumber="12345678"><LabelList><Label><Output>https://connect.mondialrelay.com/TEST/etiquette/GetStickersExpeditionsAnonyme?crc=synthetic</Output></Label></LabelList></Shipment></ShipmentsList><StatusList/></ShipmentCreationResponse>'
			else
				local method = string.match(req.headers.SOAPAction[1], "/([^/]+)$")
				local content = if method == "WSI2_STAT_Label" then "Clé de sécurité invalide" elseif method == "WSI2_TracingColisDetaille" then "<STAT>82</STAT><Tracing/>" else "<STAT>0</STAT>"
				body = '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body><' .. method .. 'Response xmlns="http://www.mondialrelay.fr/webservice/"><' .. method .. 'Result>' .. content .. '</' .. method .. 'Result></' .. method .. 'Response></s:Body></s:Envelope>'
			end
			return fixture.operation({statusCode = 200, headers = headers, body = fixture.reader(body)})
		end}
	end,
	run = function(c)
		for name, fn in c do
			if type(fn) == "function" then
				local before = calls
				local result = fixture.example(name)
				assert(calls > before, name .. " example must reach the provider")
				if name == "createShipment" or name == "createReturn" then assert(result.complete and result.labels[1].path) end
			end
		end
	end,
}
