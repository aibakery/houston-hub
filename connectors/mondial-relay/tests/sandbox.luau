return {
	scenario = {publisher = {}, config = {environment = "sandbox", api1_customer = "TEST1234", api2_customer = "TEST1234"}, access = {shipments = "write"}, auth_method = "carrier", auth_config = {api1_key = "fixture-key", api2_login = "fixture-sandbox-login", api2_password = "fixture-sandbox-password"}},
	configure = function()
		fs = fixture.files()
		http = {request = function(req)
			if req.method == "GET" then
				assert(req.url == "https://connect.mondialrelay.com/TEST/etiquette/GetStickersExpeditionsAnonyme?crc=synthetic")
				return fixture.operation({statusCode = 200, headers = {["content-type"] = {"application/pdf"}}, body = fixture.reader("%PDF-sandbox")})
			end
			assert(req.method == "POST" and req.url == "https://connect-api-sandbox.mondialrelay.com/api/shipment")
			assert(string.find(req.body, '<DeliveryMode Mode="HOM"', 1, true))
			return fixture.operation({statusCode = 200, headers = {}, body = fixture.reader('<ShipmentCreationResponse xmlns="http://www.example.org/Response"><ShipmentsList><Shipment ShipmentNumber="12345678"><LabelList><Label><Output>https://connect.mondialrelay.com/TEST/etiquette/GetStickersExpeditionsAnonyme?crc=synthetic</Output></Label></LabelList></Shipment></ShipmentsList><StatusList><Status Code="0" Level="Information" Message="Sandbox"/></StatusList></ShipmentCreationResponse>')})
		end}
	end,
	run = function(c)
		local a = {name = "TEST", address = "RUE TEST", countryCode = "FR", postalCode = "75001", city = "PARIS", phone = "+33123456789"}
		local result = c.createShipment({sender = a, recipient = a, parcels = {{weightKg = 1}}, productCode = "HOM"})
		assert(result.trackingNumber == "12345678" and result.complete and #result.errors == 0)
	end,
}
