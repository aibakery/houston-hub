return {
	scenario = {publisher = {}, config = {}, auth_method = "api_key", auth_config = {token = "fixture-colissimo-key"}},
	access = {shipments = "write"},
	configure = function()
		requests, responses = {}, {}
		fs = fixture.files()
		http = {request = function(req)
			assert(req.headers.apiKey == nil and req.headers.Authorization == nil, "credentials belong to the proxy")
			table.insert(requests, req)
			assert(#responses > 0, "Unexpected HTTP request")
			local response = table.remove(responses, 1)
			return fixture.operation({statusCode = response.status or 200, headers = response.headers or {}, body = fixture.reader(response.body or "{}")})
		end}
	end,
	run = function(c)
		local success = {messages = {{id = "0", type = "INFOS", messageContent = "OK"}}}
		local function reply(data) responses = {{body = json.encode(data)}} end
		local function multipartReply(data, parts)
			local chunks = {'--fixture.boundary\r\nContent-Type: application/json\r\nContent-ID: <jsonInfos>\r\n\r\n', json.encode(data)}
			for _, part in parts do
				table.insert(chunks, '\r\n--fixture.boundary\r\nContent-ID: <' .. part.id .. '>\r\nContent-Type: application/octet-stream\r\nContent-Transfer-Encoding: binary\r\n\r\n' .. part.body)
			end
			table.insert(chunks, '\r\n--fixture.boundary--\r\n')
			responses = {{headers = {["Content-Type"] = {'multipart/mixed; boundary="fixture.boundary"'}}, body = table.concat(chunks)}}
		end
		local function sent(route)
			local req = requests[#requests]
			assert(req.method == "POST" and string.sub(req.url, -#route) == route, req.url)
			return json.decode(req.body)
		end
		local function rejected(fn)
			local before = #requests
			local ok = pcall(fn)
			assert(not ok, "invalid input succeeded")
			assert(#requests == before, "invalid input reached the carrier")
		end
		local function fails(needle, fn)
			local ok, err = pcall(fn)
			assert(not ok and string.find(tostring(err), needle, 1, true), tostring(err))
		end
		local shipment = {productCode = "DOM", shippingDate = "2026-12-15", sender = {companyName = "Maison", address = "10 rue de Rivoli", city = "Paris", postalCode = "75001", countryCode = "FR"}, recipient = {firstName = "Camille", lastName = "Martin", address = "20 rue de la République", city = "Lyon", postalCode = "69002", countryCode = "FR"}, parcels = {{weightKg = 1.2}}, senderReference = "order-42", service = {orderNumber = "42"}, path = "labels/order42"}
		reply(success)
		assert(c.validateShipment(shipment).messages[1].id == "0")
		local validation = sent("checkGenerateLabel")
		assert(validation.letter.parcel.weight == 1.2 and validation.letter.addressee.address.city == "Lyon")
		assert(validation.letter.sender.senderParcelRef == "order-42" and validation.letter.service.orderNumber == "42")
		assert(validation.outputFormat.outputPrintingType == "PDF_A4_300dpi" and shipment.service.productCode == nil)
		local data = table.clone(success); data.parcelNumber = "6A19660344355"
		local pdf = "%PDF-1.7\n\0\255binary\r\n--fixture.boundaryNOT-DELIMITER\n%%EOF"
		multipartReply(data, {{id = "label", body = pdf}, {id = "cn23", body = "%PDF-customs"}, {id = "proforma", body = "%PDF-invoice"}})
		local created = c.createShipment(shipment)
		assert(created.trackingNumber == data.parcelNumber and #created.labels == 1 and #created.documents == 2)
		assert(created.complete and #created.labelErrors == 0 and #created.documentErrors == 0)
		assert(created.labels[1].path == "labels/order42-label.pdf" and created.labels[1].contentType == "application/pdf")
		assert(created.labels[1].size == #pdf and type(created.labels[1].url) == "string")
		local file = fs.open(created.labels[1].path, "r"); assert(await(file:readAll()) == pdf); file:close()
		sent("generateLabel")

		-- File storage can fail after the carrier has already created a billable shipment.
		local open, cancelled = fs.open, false
		fs.open = function(path, mode)
			if mode == "w" and path == "labels/order42-label.pdf" then
				return {write = function() error("fixture storage write failed") end, cancel = function() cancelled = true end, close = function() return fixture.operation({}) end}
			end
			return open(path, mode)
		end
		multipartReply(data, {{id = "label", body = pdf}, {id = "cn23", body = "%PDF-customs"}})
		local partial = c.createShipment(shipment)
		assert(partial.trackingNumber == data.parcelNumber and not partial.complete and #partial.labels == 0 and #partial.documents == 1)
		assert(#partial.labelErrors == 1 and #partial.documentErrors == 0 and cancelled)
		assert(string.find(partial.labelErrors[1], "getLabel", 1, true))
		fs.open = open

		multipartReply(success, {{id = "label", body = "^XA^FO50,50^FDLabel^FS^XZ"}})
		local reprint = c.getLabel({trackingNumber = data.parcelNumber, format = "ZPL_10x15_203dpi", path = "reprinted"})
		assert(reprint.labels[1].path == "reprinted-label.zpl" and reprint.labels[1].format == "ZPL_10x15_203dpi")
		assert(sent("getLabel").parcelNumber == data.parcelNumber)

		local returning = table.clone(shipment); returning.productCode = "CORE"; returning.path = "return"
		multipartReply(data, {{id = "label", body = "%PDF-return"}})
		assert(c.createReturn(returning).trackingNumber == data.parcelNumber)
		assert(sent("generateLabel").letter.service.productCode == "CORE")
		local token = table.clone(data); token.token = "039PMJ5HW"
		reply(token)
		assert(c.generateReturnCode(returning).raw.token == "039PMJ5HW")
		sent("generateToken")

		local manifest = table.clone(success); manifest.bordereauHeader = {bordereauNumber = 5, numberOfParcels = 2}
		multipartReply(manifest, {{id = "bordereau", body = "%PDF-manifest"}})
		local batch = c.createManifest({trackingNumbers = {"6A19660344355", "6A19662941699"}, path = "manifests/day"})
		assert(#batch.documents == 1 and batch.raw.bordereauHeader.bordereauNumber == 5)
		assert(#sent("generateBordereauByParcelsNumbers").generateBordereauParcelNumberList.parcelsNumbers == 2)

		local customs = table.clone(shipment); customs.customsDeclarations = {include = true, contents = {article = {{description = "Book", quantity = 1, weight = 1.2, value = 20, hsCode = "490199", originCountry = "FR", currency = "EUR"}}, category = {value = 3}}}
		multipartReply(success, {{id = "cn23", body = "%PDF-cn23"}})
		assert(#c.generateCustomsDocument(customs).documents == 1)
		local cn23 = sent("generateCN23")
		assert(cn23.outputFormat == nil and cn23.letter.customsDeclarations.contents.article[1].hsCode == "490199")

		local pickupDates = table.clone(success); pickupDates.mailBoxPickingDates = {1797292800000}; pickupDates.mailBoxPickingDateMaxHour = "08h00"
		reply(pickupDates)
		assert(c.getPickupDates(shipment.sender).mailBoxPickingDates[1] == 1797292800000)
		assert(sent("getListMailBoxPickingDates").sender.zipCode == "75001")
		reply(success)
		assert(c.bookPickup({trackingNumber = data.parcelNumber, pickupDate = "2026-12-15", sender = shipment.sender}).messages[1].id == "0")
		assert(sent("planPickup").mailBoxPickingDate == "2026-12-15")
		local products = table.clone(success); products.product = {"CF"}; products.returnTypeChoice = {"2", "3"}
		reply(products)
		assert(c.getDeliveryOptions({productCode = "COLI", countryCode = "DZ", postalCode = "2000"}).returnTypeChoice[2] == "3")
		sent("getProductInter")

		local point = {identifiant = "013641", nom = "CHANGE", codePostal = "4631NC", horairesOuvertureMardi = "10:00-17:30", reseau = "R03"}
		reply({errorCode = 0, listePointRetraitAcheminement = {point}})
		local found = c.findPickupPoints({postalCode = "75001", city = "Paris", countryCode = "FR", shippingDate = "15/12/2026", weightKg = 1.2})
		assert(found.points[1].id == "013641" and found.points[1].raw.horairesOuvertureMardi == "10:00-17:30")
		local search = sent("findRDVPointRetraitAcheminement"); assert(search.apikey == "" and search.weight == "1200")
		reply({errorCode = 0, listePointRetraitAcheminement = json.decode("[]")})
		assert(#c.findPickupPoints({latitude = 48.86, longitude = 2.35, shippingDate = "15/12/2026"}).points == 0)
		assert(sent("findPointRetraitAcheminementByLongitudeLatitude").latitude == "48.86")
		reply({errorCode = 0, pointRetraitAcheminement = point})
		assert(c.getPickupPoint({id = "013641", shippingDate = "15/12/2026", weightKg = 1.2}).raw.reseau == "R03")
		assert(sent("findPointRetraitAcheminementByID").apikey == "")

		reply({status = {{code = "0", message = "OK"}}, parcel = {parcelNumber = data.parcelNumber, step = {{stepId = 1, status = "STEP_STATUS_ACTIVE"}, {stepId = 5, status = "STEP_STATUS_ACTIVE"}}, event = {{date = "2026-12-16T10:00:00", code = "DI1", labelLong = "Delivered"}}}})
		local tracked = c.trackShipment(data.parcelNumber, {language = "en_GB"})
		assert(tracked.status == "delivered" and tracked.events[1].code == "DI1" and tracked.trackingNumber == data.parcelNumber)
		local track = sent("timelineCompany"); assert(track.apiKey == "" and track.lang == "en_GB")
		reply({status = {{code = "104", message = "Unknown parcel"}}})
		fails("104", function() c.trackShipment(data.parcelNumber) end)

		-- Validation happens before requests; invalid arguments cannot create paid shipments.
		local count = #requests
		rejected(function() local bad = table.clone(shipment); bad.parcels = {{weightKg = -1}}; c.createShipment(bad) end)
		rejected(function() c.getLabel({trackingNumber = "x", apiKey = "forged"}) end)
		rejected(function() c.generateReturnCode(shipment) end)
		rejected(function() c.findPickupPoints({latitude = 100, longitude = 0, shippingDate = "15/12/2026"}) end)
		rejected(function() local bad = table.clone(shipment); bad.outputFormat = {dematerialized = true}; c.createShipment(bad) end)
		rejected(function() local bad = table.clone(shipment); bad.outputFormat = {outputPrintingType = "OTHER"}; c.createShipment(bad) end)
		rejected(function() local bad = table.clone(shipment); bad.outputFormat = {returnType = "OTHER"}; c.createShipment(bad) end)
		assert(#requests == count)
		-- Success HTTP does not imply carrier acceptance or completed printable output.
		reply({messages = {{id = "30015", type = "ERROR", messageContent = "Invalid product"}}})
		fails("30015", function() c.createShipment(shipment) end)
		reply(data)
		local missingLabel = c.createShipment(shipment)
		assert(missingLabel.trackingNumber == data.parcelNumber and not missingLabel.complete and #missingLabel.labelErrors == 1)
		multipartReply(success, {{id = "cn23", body = "%PDF-customs"}})
		fails("no label attachment", function() c.getLabel({trackingNumber = data.parcelNumber}) end)
		reply({})
		fails("validation result", function() c.validateShipment(shipment) end)
		responses = {{status = 503, body = "upstream unavailable"}}
		fails("HTTP 503", function() c.createShipment(shipment) end)
		responses = {{headers = {["content-type"] = {"multipart/mixed; boundary=broken"}}, body = "--broken\r\nContent-ID: jsonInfos\r\n\r\n{}"}}
		fails("truncated MIME", function() c.getLabel({trackingNumber = data.parcelNumber, path = "broken"}) end)
		assert(not await(fs.exists("broken-label.pdf")) and #responses == 0)
	end,
}
