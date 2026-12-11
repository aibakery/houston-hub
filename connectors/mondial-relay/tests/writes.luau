return {
	scenario = {publisher = {}, config = {api2_customer = "TEST1234"}, access = {tracking = "none", shipments = "write"}, auth_method = "carrier", auth_config = {api2_login = "fixture-login", api2_password = "fixture-password"}},
	configure = function()
		requests, responses = {}, {}
		fs = fixture.files()
		function shipmentResponse(labels, status, number)
			return '<ShipmentCreationResponse xmlns="http://www.example.org/Response"><ShipmentsList><Shipment ShipmentNumber="' .. (number or "12345678") .. '"><LabelList>' .. labels .. '</LabelList></Shipment></ShipmentsList><StatusList>' .. (status or "") .. '</StatusList></ShipmentCreationResponse>'
		end
		function queue(body, status)
			table.insert(responses, {statusCode = status or 200, headers = {}, body = fixture.reader(body)})
		end
		function label(output, status)
			return '<Label><Output>' .. output .. '</Output><StatusList>' .. (status or "") .. '</StatusList></Label>'
		end
		http = {request = function(req)
			table.insert(requests, req)
			assert(req.headers.Authorization == nil)
			if req.method == "POST" then
				assert(req.url == "https://connect-api.mondialrelay.com/api/shipment")
				assert(string.find(req.body, "<Login/><Password/><CustomerId/>", 1, true), "credentials must be absent in runtime")
				assert(not string.find(req.body, "fixture-password", 1, true) and not string.find(req.body, "fixture-login", 1, true))
			end
			assert(#responses > 0, "unexpected request")
			return fixture.operation(table.remove(responses, 1))
		end}
		function rejects(fn, fragment)
			local ok, err = pcall(fn)
			local message = tostring(if type(err) == "table" then err.message or err else err)
			assert(not ok and (fragment == nil or string.find(message, fragment, 1, true)), message)
		end
		function shipment()
			return {sender = {name = "BOUTIQUE", address = "RUE TEST", houseNumber = "4", postalCode = "59000", city = "LILLE", countryCode = "FR", email = "shop@example.test"}, recipient = {firstName = "ALICE", lastName = "MARTIN", address = "RUE DE PARIS", houseNumber = "10", postalCode = "75001", city = "PARIS", countryCode = "FR", mobilePhone = "+33612345678"}, parcels = {{weightKg = 1.25, content = "LIVRES", lengthCm = 20, widthCm = 15, heightCm = 10}}, pickupPointId = "FR-012345", senderReference = "ORDER-42"}
		end
	end,
	run = function(c)
		assert(c.createShipment and c.createReturn and c.downloadLabel)
		assert(c.trackShipment == nil and c.findPickupPoints == nil and c.findPostalCodes == nil and c.getStatusDescription == nil)
		local source = 'https://connect.mondialrelay.com/TEST/etiquette/GetStickersExpeditionsAnonyme?expedition=12345678&amp;crc=synthetic'
		queue(shipmentResponse(label(source), '<Status Code="10014" Level="Warning" Message="Order senderReference ignored"/>'))
		table.insert(responses, {statusCode = 200, headers = {["content-type"] = {"application/pdf"}}, body = fixture.reader("%PDF-default")})
		local opts = shipment()
		opts.insuranceLevel, opts.notificationLanguage, opts.valueEur, opts.instructions = 3, "FR", 29.95, "SONNER & ATTENDRE"
		local result = c.createShipment(opts)
		assert(result.trackingNumber == "12345678" and result.complete and #result.labels == 1 and #result.warnings == 1 and #result.errors == 0)
		assert(result.labels[1].format == "PDF" and string.find(result.labels[1].sourceUrl, "&crc=synthetic", 1, true))
		assert(result.labels[1].path == "mondial-relay/12345678-1.pdf" and result.labels[1].url ~= result.labels[1].sourceUrl)
		local defaultFile = fs.open(result.labels[1].path, "r")
		assert(await(defaultFile:readAll()) == "%PDF-default"); await(defaultFile:close())
		local body = requests[1].body
		for _, fragment in {'xmlns="http://www.example.org/Request"', '<Option Key="ASS" Value="3"/>', '<Option Key="LNG" Value="FR"/>', '<DeliveryMode Mode="24R" Location="FR-012345"/>', '<CollectionMode Mode="CCC" Location=""/>', '<Weight Value="1250" Unit="gr"/>', '<Depth Value="10" Unit="cm"/>', '<ShipmentValue Amount="29.95" Currency="EUR"/>', '<DeliveryInstruction>SONNER &amp; ATTENDRE</DeliveryInstruction>'} do assert(string.find(body, fragment, 1, true), fragment) end
		assert(requests[1].headers.Accept[1] == "application/xml")
		queue(shipmentResponse(label(source)))
		table.insert(responses, {statusCode = 200, headers = {["content-type"] = {"application/pdf"}}, body = fixture.reader("%PDF-printable")})
		opts = shipment(); opts.path = "labels/outbound.pdf"
		local saved = c.createShipment(opts)
		assert(saved.labels[1].path == "labels/outbound.pdf")
		local file = fs.open(saved.labels[1].path, "r")
		assert(await(file:readAll()) == "%PDF-printable"); await(file:close())
		queue(shipmentResponse(label(base64.encode("^XA^FO20,20^FDShipment^FS^XZ"))))
		opts = shipment(); opts.format = "ZPL"; opts.pickupPointId = nil
		opts.sender, opts.recipient = opts.recipient, opts.sender
		local returned = c.createReturn(opts)
		assert(returned.complete and returned.labels[1].format == "ZPL")
		body = requests[#requests].body
		assert(string.find(body, '<DeliveryMode Mode="LCC" Location=""/><CollectionMode Mode="REL" Location=""/>', 1, true))
		assert(string.find(body, "<OutputFormat>Generic_ZPL_10x15_200dpi</OutputFormat><OutputType>ZplCode</OutputType>", 1, true))
		file = fs.open(returned.labels[1].path, "r")
		assert(await(file:readAll()) == "^XA^FO20,20^FDShipment^FS^XZ"); await(file:close())
		queue(shipmentResponse(label(base64.encode("IPL fixture"))))
		opts = shipment(); opts.format = "IPL"
		assert(c.createShipment(opts).labels[1].format == "IPL")
		assert(string.find(requests[#requests].body, "Generic_IPL_10x15_204dpi", 1, true))
		queue(shipmentResponse(label(source) .. label("", '<Status Code="10061" Level="Error" Message="Label formatting failed"/>')))
		table.insert(responses, {statusCode = 200, headers = {["content-type"] = {"application/pdf"}}, body = fixture.reader("%PDF-partial")})
		opts = shipment(); opts.productCode = "24L"; table.insert(opts.parcels, {weightKg = 2})
		local partial = c.createShipment(opts)
		assert(partial.trackingNumber == "12345678" and not partial.complete and #partial.labels == 1 and partial.errors[1].code == "10061")
		queue(shipmentResponse(""))
		local missing = c.createShipment(shipment())
		assert(missing.trackingNumber == "12345678" and missing.errors[1].code == "missing_label" and not missing.complete)
		queue(shipmentResponse(label(source)))
		queue("expired label", 410)
		opts = shipment(); opts.path = "labels/expired.pdf"
		local expired = c.createShipment(opts)
		assert(expired.trackingNumber == "12345678" and not expired.complete and expired.errors[1].code == "label_unavailable")
		queue(shipmentResponse(label("https://evil.test/label.pdf")))
		local beforeUnsafe = #requests
		local unsafe = c.createShipment(shipment())
		assert(unsafe.trackingNumber == "12345678" and not unsafe.complete and #requests == beforeUnsafe + 1, "unsafe label host must not be contacted or hide created shipment")
		queue(shipmentResponse(label(source), '<Status Code="10061" Level="Error" Message="Shipment invalid"/>'))
		local failed = c.createShipment(shipment())
		assert(failed.trackingNumber == "12345678" and not failed.complete and #failed.labels == 0, "root errors invalidate labels")
		queue('<ShipmentCreationResponse xmlns="http://www.example.org/Response"><StatusList><Status Code="10001" Level="Critical error" Message="Invalid credentials"/></StatusList></ShipmentCreationResponse>')
		rejects(function() c.createShipment(shipment()) end, "Invalid credentials")
		queue(shipmentResponse(label(source), nil, ""))
		rejects(function() c.createShipment(shipment()) end, "shipment number")
		queue("failure", 500)
		local before = #requests
		rejects(function() c.createShipment(shipment()) end, "HTTP 500")
		assert(#requests == before + 1, "ambiguous mutations must not be retried")
		before = #requests
		for _, mutate in {
			function(o) o.pickupPointId = nil end,
			function(o) o.recipient.countryCode = "BE" end,
			function(o) o.parcels[1].weightKg = -1 end,
			function(o) o.parcels[1].lengthCm = 1.5 end,
			function(o) o.parcels = {} end,
			function(o) o.parcels.extra = {weightKg = 1} end,
			function(o) table.insert(o.parcels, {weightKg = 1}) end,
			function(o) o.sender.name = nil end,
			function(o) o.sender.firstName = "ALICE" end,
			function(o) o.format = "HTML" end,
			function(o) o.productCode = "XOH" end,
			function(o) o.password = "forged" end,
		} do
			opts = shipment(); mutate(opts)
			rejects(function() c.createShipment(opts) end)
		end
		rejects(function() c.downloadLabel({url = "https://connect.mondialrelay.com.evil.test/x", path = "label.pdf"}) end)
		rejects(function() c.downloadLabel({url = "https://connect.mondialrelay.com/admin", path = "label.pdf"}) end)
		assert(#requests == before and #responses == 0)
		table.insert(responses, {statusCode = 200, headers = {["content-type"] = {"application/pdf"}}, body = fixture.reader("%PDF-1.7 fixture")})
		local label = c.downloadLabel({url = "http://connect.mondialrelay.com//TEST/etiquette/GetStickersExpeditionsAnonyme?expedition=12345678&crc=synthetic", path = "labels/existing.pdf"})
		assert(label.path == "labels/existing.pdf" and label.format == "PDF" and label.url == "https://houston.test/labels/existing.pdf")
		assert(requests[#requests].url == "https://connect.mondialrelay.com/TEST/etiquette/GetStickersExpeditionsAnonyme?expedition=12345678&crc=synthetic")
		local file = fs.open(label.path, "r")
		assert(await(file:readAll()) == "%PDF-1.7 fixture")
		await(file:close())
		table.insert(responses, {statusCode = 200, headers = {["content-type"] = {"text/html"}}, body = fixture.reader("<html>login</html>")})
		rejects(function() c.downloadLabel({url = label.sourceUrl, path = "bad.pdf"}) end, "non-PDF")
		assert(#responses == 0)
	end,
}
