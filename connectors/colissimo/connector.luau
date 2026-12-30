local savedFile = require("lib/filesystem/saved.luau")
local mime = require("mime.luau")
type Record = {[string]: any}
local SLS = "https://ws.colissimo.fr/sls-ws/SlsServiceWSRest/3.1/"
local POINTS = "https://ws.colissimo.fr/pointretrait-ws-cxf/rest/v2/pointretrait/"
local help = {text = "Colissimo: shipments, printable labels, returns, tracking, pickup points and mailbox collections. Check complete, labelErrors and documentErrors after creation. Never retry an ambiguous shipment creation; check tracking and reprint with getLabel.", functions = {} :: Record}
local exports: Record = {help = help}
local object = {type = "object", additionalProperties = true}
local text = {type = "string", minLength = 1}
local fileSchema = {type = "object", properties = {path = text, url = text, format = text, contentType = text, size = {type = "integer"}}, required = {"path", "url", "format", "contentType", "size"}, additionalProperties = false}
local resultSchema = {type = "object", properties = {trackingNumber = text, labels = {type = "array", items = fileSchema}, documents = {type = "array", items = fileSchema}, complete = {type = "boolean"}, labelErrors = {type = "array", items = text}, documentErrors = {type = "array", items = text}, raw = object}, required = {"labels", "documents", "complete", "labelErrors", "documentErrors", "raw"}, additionalProperties = false}
local addressSchema = {type = "object", properties = {name = text, companyName = text, firstName = text, lastName = text, address = text, address2 = text, line0 = text, line1 = text, city = text, postalCode = text, countryCode = {type = "string", minLength = 2, maxLength = 2}, email = text, phone = text, mobilePhone = text, stateOrProvinceCode = text}, required = {"address", "city", "postalCode", "countryCode"}, additionalProperties = true, description = "Postal address. name maps to Colissimo lastName when firstName/lastName are not supplied; companyName is supported separately. countryCode is ISO 3166-1 alpha-2. Recipient mobile/email are required for pickup-point delivery and some international products. Additional documented Colissimo address fields such as doorCode1, line0/line1 and language are preserved."}
local shipmentProperties = {
	productCode = {type = "string", description = "Contract product, e.g. DOM without signature, DOS with signature, HD pickup point, COLI international, CORE/CORI/CORF return. Ask Colissimo which products your contract permits."},
	shippingDate = {type = "string", description = "Actual parcel handover date YYYY-MM-DD."},
	sender = addressSchema, recipient = addressSchema,
	parcels = {type = "array", minItems = 1, maxItems = 1, items = {type = "object", properties = {weightKg = {type = "number", exclusiveMinimum = 0, maximum = 30}, pickupLocationId = text, insuranceValue = {type = "number"}, nonMachinable = {type = "boolean"}}, required = {"weightKg"}, additionalProperties = true}, description = "Exactly one parcel per Colissimo shipment. weightKg is kilograms; pickupLocationId for HD; insuranceValue in euro cents. Additional documented SLS parcel fields are preserved. SLS uses nonMachinable rather than parcel dimensions."},
	service = {type = "object", additionalProperties = true, description = "Extra SLS service fields: orderNumber, commercialName, totalAmount, mailBoxPickingDate and return options. productCode/depositDate come from productCode/shippingDate."},
	customsDeclarations = {type = "object", additionalProperties = true, description = "SLS customsDeclarations: include (boolean), contents {article [{description,quantity,weight,value,hsCode,originCountry,currency}],category {value}}, and supported invoice/EORI fields. Required for customs destinations."},
	fields = {type = "object", additionalProperties = true, description = "SLS fields {field:[{key,value}]} for delegated user/product-specific identifiers. Never provide authentication credentials."},
	format = {type = "string", default = "PDF_A4_300dpi", description = "SLS outputPrintingType: PDF_A4_300dpi, PDF_10x15_300dpi, ZPL_10x15_203dpi/300dpi, DPL_10x15_203dpi/300dpi, or another documented format."},
	path = {type = "string", description = "Session file prefix, without extension; default colissimo/<trackingNumber>. Attachments use -label.pdf, -cn23.pdf, etc."},
	senderReference = text, recipientReference = text,
	outputFormat = {type = "object", properties = {x = {type = "integer", minimum = -9999, maximum = 9999}, y = {type = "integer", minimum = -120, maximum = 120}, returnType = {type = "string", enum = {"SendPDFByMail", "SendPDFLinkByMail"}}, printCODDocument = {type = "boolean"}}, additionalProperties = false, description = "Label positioning and cash-on-delivery document printing. returnType explicitly emails the return label or its link to sender.email. Printing format comes only from format; internal dematerialized mode is unsupported."},
	customizationFields = {type = "object", additionalProperties = true, description = "SLS 3.1 label customization fields."},
}
local shipmentSchema = {type = "object", properties = shipmentProperties, required = {"productCode", "shippingDate", "sender", "recipient", "parcels"}, additionalProperties = false}
local shipmentExample = {productCode = "DOM", shippingDate = "2026-12-15", sender = {companyName = "Boutique", address = "10 rue de Rivoli", city = "Paris", postalCode = "75001", countryCode = "FR"}, recipient = {firstName = "Camille", lastName = "Martin", address = "20 rue de la République", city = "Lyon", postalCode = "69002", countryCode = "FR"}, parcels = {{weightKg = 1.2}}}
local returnExample: Record = table.clone(shipmentExample)
returnExample.productCode = "CORE"
returnExample.sender, returnExample.recipient = shipmentExample.recipient, shipmentExample.sender
local customsExample: Record = table.clone(shipmentExample)
customsExample.path = "customs/order-42"
customsExample.customsDeclarations = {include = true, contents = {article = {{description = "Book", quantity = 1, weight = 1.2, value = 20, hsCode = "490199", originCountry = "FR", currency = "EUR"}}, category = {value = 3}}}
local function stringValue(value: any, name: string): string
	assert(type(value) == "string" and #value > 0 and #value <= 1024 and not string.find(value, "[%c]"), name .. " must be a nonempty string without control characters")
	return value
end
local function options(value: any, allowed: Record): Record
	assert(type(value) == "table", "options must be an object")
	for key in value do assert(allowed[key] ~= nil, "Unknown option " .. tostring(key)) end
	return value
end
local function address(value: any): Record
	assert(type(value) == "table", "address must be an object")
	for _, key in {"address", "city", "postalCode", "countryCode"} do stringValue(value[key], key) end
	assert(#value.countryCode == 2, "countryCode must contain two letters")
	local result = table.clone(value)
	result.line2, result.line3, result.zipCode = value.address, value.address2, value.postalCode
	result.phoneNumber, result.mobileNumber = value.phone, value.mobilePhone
	if value.name then result.lastName = value.lastName or value.name end
	result.address, result.address2, result.postalCode = nil, nil, nil
	result.phone, result.mobilePhone, result.name = nil, nil, nil
	return result
end
local function schema(properties: Record, required: {string}, example: Record): Record
	return {type = "object", properties = {options = {type = "object", properties = properties, required = required, additionalProperties = false}}, required = {"options"}, additionalProperties = false, examples = {{options = example}}}
end
local function copy(value: Record?): Record
	return if value then table.clone(value) else {}
end
local function check(data: any): Record
	assert(type(data) == "table" and data ~= json.decode("null"), "Colissimo returned an invalid JSON object")
	if type(data.messages) == "table" then
		for _, message in data.messages do
			if message.type == "ERROR" then error("Colissimo rejected request (" .. tostring(message.id) .. "): " .. string.sub(tostring(message.messageContent), 1, 300), 0) end
		end
	end
	if data.errorCode ~= nil and tostring(data.errorCode) ~= "0" then error("Colissimo rejected request (" .. tostring(data.errorCode) .. ")", 0) end
	return data
end
local function request(endpoint: string, body: Record): (Record, {any})
	local response = await(http.request({method = "POST", url = endpoint, headers = {["Content-Type"] = {"application/json"}, Accept = {"application/json, multipart/mixed"}}, body = json.encode(body)}))
	if response.statusCode < 200 or response.statusCode >= 300 then
		response.body:close()
		error("Colissimo HTTP " .. tostring(response.statusCode) .. ". Check connection permissions for 401/403. A failed write may already have succeeded; verify before repeating.", 0)
	end
	local contentType = mime.header(response.headers, "content-type")
	local bytes = await(response.body:readAll(8 * 1024 * 1024))
	if not string.find(string.lower(contentType), "multipart/", 1, true) then return check(json.decode(bytes)), {} end
	local attachments, data = {}, nil
	for _, part in mime.parse(contentType, bytes) do
		if part.id == "jsonInfos" or string.find(string.lower(part.contentType), "json", 1, true) then
			assert(data == nil, "Colissimo returned duplicate JSON metadata")
			data = check(json.decode(part.body))
		else table.insert(attachments, part) end
	end
	assert(data ~= nil, "Colissimo returned attachments without JSON metadata")
	return data, attachments
end
local function saveFiles(data: Record, attachments: {any}, prefix: string, format: string, preserveConfirmation: boolean?): Record
	local labels, documents = json.decode("[]"), json.decode("[]")
	local labelErrors, documentErrors = json.decode("[]"), json.decode("[]")
	local seen = {}
	for index, part in attachments do
		local id = part.id
		local isLabel = id == "label" or string.find(id, "label", 1, true) ~= nil
		local kind = if isLabel then "label" elseif id == "cn23" then "cn23" elseif id == "proforma" then "proforma" else "document-" .. tostring(index)
		local ok, file = pcall(function()
			assert(not seen[kind], "Colissimo returned duplicate document type")
			seen[kind] = true
			local extension = if isLabel then string.lower(string.match(format, "^[A-Z]+") or "bin") else "pdf"
			local path = prefix .. "-" .. kind .. "." .. extension
			assert(#part.body > 0, "Colissimo returned an empty document")
			local output = fs.open(path, "w")
			local saved, err = pcall(function() output:write(part.body); await(output:close()) end)
			if not saved then output:cancel(); pcall(function() await(output:close()) end); error(err, 0) end
			local saved = savedFile(path)
			return {path = path, url = saved.url, size = saved.size, format = if isLabel then format else "PDF", contentType = if extension == "pdf" then "application/pdf" else "application/octet-stream"}
		end)
		if ok then table.insert(if isLabel then labels else documents, file)
		elseif preserveConfirmation then
			table.insert(if isLabel then labelErrors else documentErrors, "Shipment created; " .. kind .. " could not be saved. " .. (if isLabel then "Use getLabel with the tracking number; do not create it again." else "Recover the customs document separately; do not create the shipment again."))
		else error(file, 0) end
	end
	return {trackingNumber = data.parcelNumber, labels = labels, documents = documents, complete = #labelErrors == 0 and #documentErrors == 0, labelErrors = labelErrors, documentErrors = documentErrors, raw = data}
end
local function hasLabel(attachments: {any}): boolean
	for _, part in attachments do
		if part.id == "label" and #part.body > 0 then return true end
	end
	return false
end
local function shipment(value: any): Record
	local o = options(value, shipmentProperties)
	stringValue(o.productCode, "productCode"); stringValue(o.shippingDate, "shippingDate")
	assert(string.match(o.shippingDate, "^%d%d%d%d%-%d%d%-%d%d$"), "shippingDate must be YYYY-MM-DD")
	assert(type(o.parcels) == "table" and #o.parcels == 1, "Colissimo requires exactly one parcel")
	local parcel = copy(o.parcels[1])
	assert(type(parcel.weightKg) == "number" and parcel.weightKg > 0 and parcel.weightKg <= 30, "parcels[1].weightKg must be greater than 0 and at most 30")
	assert(parcel.lengthCm == nil and parcel.widthCm == nil and parcel.heightCm == nil, "Colissimo SLS accepts nonMachinable instead of parcel dimensions")
	parcel.weight, parcel.weightKg = parcel.weightKg, nil
	local service, outputFormat = copy(o.service), copy(o.outputFormat)
	options(outputFormat, {x = true, y = true, returnType = true, printCODDocument = true})
	local offsetLimits: {[string]: number} = {x = 9999, y = 120}
	for key, limit in offsetLimits do
		local offset = outputFormat[key]
		assert(offset == nil or (type(offset) == "number" and offset % 1 == 0 and math.abs(offset) <= limit), "outputFormat." .. key .. " must be an integer within its supported range")
	end
	assert(outputFormat.returnType == nil or outputFormat.returnType == "SendPDFByMail" or outputFormat.returnType == "SendPDFLinkByMail", "Unsupported outputFormat.returnType")
	assert(outputFormat.printCODDocument == nil or type(outputFormat.printCODDocument) == "boolean", "outputFormat.printCODDocument must be boolean")
	service.productCode, service.depositDate = o.productCode, o.shippingDate
	outputFormat.outputPrintingType = stringValue(o.format or "PDF_A4_300dpi", "format")
	outputFormat.x, outputFormat.y = outputFormat.x or 0, outputFormat.y or 0
	if o.path then stringValue(o.path, "path") end
	return {outputFormat = outputFormat, letter = {service = service, parcel = parcel, sender = {address = address(o.sender), senderParcelRef = o.senderReference}, addressee = {address = address(o.recipient), addresseeParcelRef = o.recipientReference}, customsDeclarations = o.customsDeclarations}, fields = o.fields, customizationFields = o.customizationFields}
end
local function create(o: Record, route: string): Record
	local body = shipment(o)
	local data, attachments = request(SLS .. route, body)
	stringValue(data.parcelNumber, "Colissimo tracking number")
	if route ~= "generateLabel" then stringValue(data.token, "Colissimo return code") end
	local result = saveFiles(data, attachments, o.path or "colissimo/" .. url.segment(data.parcelNumber, "tracking number"), o.format or "PDF_A4_300dpi", true)
	if route == "generateLabel" and not hasLabel(attachments) then
		result.complete = false
		table.insert(result.labelErrors, "Shipment created without a label. Use getLabel with the tracking number; do not create it again.")
	end
	return result
end

help.functions.validateShipment = {description = "Validate shipment details with checkGenerateLabel without creating a parcel or printable label. Provider business errors throw; successful result preserves warnings/messages.", args = {"options"}, inputSchema = {type = "object", properties = {options = shipmentSchema}, required = {"options"}, additionalProperties = false, examples = {{options = shipmentExample}}}, outputSchema = object, annotations = {readOnlyHint = true}}
function exports.validateShipment(o: Record): Record
	local data = request(SLS .. "checkGenerateLabel", shipment(o))
	assert(type(data.messages) == "table", "Colissimo returned no validation result")
	return data
end

help.functions.getLabel = {description = "Reprint a previously created shipment label. Returns session files. CN23 is not regenerated; some international non-GeoLabel products cannot be reprinted. This does not create a new shipment.", args = {"options"}, inputSchema = schema({trackingNumber = text, format = shipmentProperties.format, path = shipmentProperties.path}, {"trackingNumber"}, {trackingNumber = "6A19660344355"}), outputSchema = resultSchema, annotations = {readOnlyHint = true}}
function exports.getLabel(o: Record): Record
	options(o, {trackingNumber = true, format = true, path = true})
	local number = stringValue(o.trackingNumber, "trackingNumber")
	local format = o.format or "PDF_A4_300dpi"
	local data, parts = request(SLS .. "getLabel", {parcelNumber = number, outputPrintingType = format})
	assert(hasLabel(parts), "Colissimo returned no label attachment")
	data.parcelNumber = number
	return saveFiles(data, parts, o.path or "colissimo/" .. url.segment(number, "trackingNumber"), format)
end

help.functions.getPickupDates = {description = "Check a French sender address for return collection from a mailbox. Returns mailBoxPickingDates (provider epoch milliseconds), mailBoxPickingDateMaxHour and validityTime. Use an eligible date in the return shipment and bookPickup.", args = {"sender"}, inputSchema = {type = "object", properties = {sender = addressSchema}, required = {"sender"}, additionalProperties = false, examples = {{sender = shipmentExample.sender}}}, outputSchema = object, annotations = {readOnlyHint = true}}
function exports.getPickupDates(sender: Record): Record
	assert(sender.countryCode == "FR", "Mailbox collection is only available in France")
	local data = request(SLS .. "getListMailBoxPickingDates", {sender = address(sender)})
	assert(type(data.mailBoxPickingDates) == "table", "Colissimo returned no pickup dates")
	return data
end

help.functions.getDeliveryOptions = {description = "Get international product and undeliverable-return options for a destination. This is not a price quote. Returns product, partnerType and returnTypeChoice as documented by Colissimo.", args = {"options"}, inputSchema = schema({productCode = text, countryCode = text, postalCode = text, insurance = {type = "boolean"}, nonMachinable = {type = "boolean"}, returnReceipt = {type = "boolean"}}, {"productCode", "countryCode", "postalCode"}, {productCode = "COLI", countryCode = "DZ", postalCode = "2000"}), outputSchema = object, annotations = {readOnlyHint = true}}
function exports.getDeliveryOptions(o: Record): Record
	options(o, {productCode = true, countryCode = true, postalCode = true, insurance = true, nonMachinable = true, returnReceipt = true})
	for _, key in {"productCode", "countryCode", "postalCode"} do stringValue(o[key], key) end
	local body = copy(o); body.zipCode, body.postalCode = o.postalCode, nil
	local data = request(SLS .. "getProductInter", body)
	assert(type(data.product) == "table", "Colissimo returned no product options")
	return data
end

local pointProperties = {address = text, postalCode = text, city = text, countryCode = text, latitude = {type = "number", minimum = -90, maximum = 90}, longitude = {type = "number", minimum = -180, maximum = 180}, shippingDate = {type = "string", description = "DD/MM/YYYY"}, weightKg = {type = "number", minimum = 0.001, maximum = 30, description = "Parcel weight in kilograms; converted to provider grams."}, filterRelay = text, optionInter = text, requestId = text, lang = text}
local function pickupPoint(point: Record): Record
	stringValue(point.identifiant, "Colissimo pickup point id")
	return {id = point.identifiant, name = point.nom, address = point.adresse1,
		address2 = point.adresse2, postalCode = point.codePostal, city = point.localite,
		countryCode = point.codePays, latitude = tonumber(point.coordGeolocalisationLatitude),
		longitude = tonumber(point.coordGeolocalisationLongitude), distanceMeters = point.distanceEnMetre,
		raw = point}
end
help.functions.findPickupPoints = {description = "Find available pickup points/lockers by postal address or latitude/longitude. Supply shippingDate DD/MM/YYYY and optional weightKg. filterRelay and optionInter preserve Colissimo filters. Returns {points,raw}, including addresses, opening hours, distance and service constraints.", args = {"options"}, inputSchema = schema(pointProperties, {"shippingDate"}, {postalCode = "75001", city = "Paris", countryCode = "FR", shippingDate = "15/12/2026"}), outputSchema = {type = "object", properties = {points = {type = "array", items = object}, raw = object}, required = {"points", "raw"}}, annotations = {readOnlyHint = true}}
function exports.findPickupPoints(o: Record): Record
	options(o, pointProperties); stringValue(o.shippingDate, "shippingDate")
	assert(string.match(o.shippingDate, "^%d%d/%d%d/%d%d%d%d$"), "shippingDate must be DD/MM/YYYY")
	local route = "findRDVPointRetraitAcheminement"
	if o.latitude ~= nil or o.longitude ~= nil then
		assert(type(o.latitude) == "number" and o.latitude >= -90 and o.latitude <= 90 and type(o.longitude) == "number" and o.longitude >= -180 and o.longitude <= 180, "latitude and longitude must be valid coordinates")
		assert(o.address == nil and o.postalCode == nil and o.city == nil and o.countryCode == nil, "Choose coordinates or a postal address")
		route = "findPointRetraitAcheminementByLongitudeLatitude"
	else for _, key in {"postalCode", "city", "countryCode"} do stringValue(o[key], key) end end
	if o.weightKg ~= nil then assert(type(o.weightKg) == "number" and o.weightKg >= 0.001 and o.weightKg <= 30, "weightKg must be between 0.001 and 30") end
	local body = copy(o)
	body.apikey = ""
	body.zipCode, body.postalCode = o.postalCode, nil
	body.weight, body.weightKg = if o.weightKg then tostring(math.floor(o.weightKg * 1000 + 0.5)) else nil, nil
	for _, key in {"latitude", "longitude", "weight"} do if body[key] ~= nil then body[key] = tostring(body[key]) end end
	local data = request(POINTS .. route, body)
	assert(type(data.listePointRetraitAcheminement) == "table", "Colissimo returned no pickup-point list")
	local points = json.decode("[]")
	for _, point in data.listePointRetraitAcheminement do table.insert(points, pickupPoint(point)) end
	return {points = points, raw = data}
end

help.functions.getPickupPoint = {description = "Get one pickup point's current availability, address, opening hours and restrictions for shippingDate DD/MM/YYYY. Optional weightKg is kilograms; reseau is the provider network code (e.g. R03).", args = {"options"}, inputSchema = schema({id = text, shippingDate = text, weightKg = pointProperties.weightKg, filterRelay = text, reseau = text, langue = text}, {"id", "shippingDate"}, {id = "013641", shippingDate = "15/12/2026"}), outputSchema = object, annotations = {readOnlyHint = true}}
function exports.getPickupPoint(o: Record): Record
	options(o, {id = true, shippingDate = true, weightKg = true, filterRelay = true, reseau = true, langue = true})
	stringValue(o.id, "id"); stringValue(o.shippingDate, "shippingDate")
	assert(string.match(o.shippingDate, "^%d%d/%d%d/%d%d%d%d$"), "shippingDate must be DD/MM/YYYY")
	if o.weightKg ~= nil then assert(type(o.weightKg) == "number" and o.weightKg >= 0.001 and o.weightKg <= 30, "weightKg must be between 0.001 and 30") end
	local body = copy(o); body.apikey = ""
	body.date, body.shippingDate = o.shippingDate, nil
	body.weight, body.weightKg = if o.weightKg then tostring(math.floor(o.weightKg * 1000 + 0.5)) else nil, nil
	local data = request(POINTS .. "findPointRetraitAcheminementByID", body)
	assert(type(data.pointRetraitAcheminement) == "table", "Colissimo returned no pickup point")
	return pickupPoint(data.pointRetraitAcheminement)
end

help.functions.trackShipment = {description = "Track one Colissimo/partner parcel number or delivery-notice reference using Tracking Timeline. Returns trackingNumber, latest active delivery step as status (announced/accepted/in_transit/at_delivery_depot/out_for_delivery/delivered/unknown), chronological provider events and raw carrier detail. The contract must enable tracking; Colissimo may require IP allowlisting.", args = {"trackingNumber", "options"}, inputSchema = {type = "object", properties = {trackingNumber = text, options = {type = "object", properties = {language = {type = "string", enum = {"fr_FR", "de_DE", "en_GB", "es-ES", "it_IT", "nl_NL"}, default = "fr_FR"}}, additionalProperties = false}}, required = {"trackingNumber"}, additionalProperties = false, examples = {{trackingNumber = "6A19660344355"}}}, outputSchema = {type = "object", properties = {trackingNumber = text, status = text, events = {type = "array", items = object}, raw = object}, required = {"trackingNumber", "status", "events", "raw"}}, annotations = {readOnlyHint = true}}
function exports.trackShipment(trackingNumber: string, o: Record?): Record
	stringValue(trackingNumber, "trackingNumber")
	local opts = options(o or {}, {language = true})
	local language = opts.language or "fr_FR"
	assert(table.find({"fr_FR", "de_DE", "en_GB", "es-ES", "it_IT", "nl_NL"}, language), "Unsupported tracking language")
	local data = request("https://ws.colissimo.fr/tracking-timeline-ws/rest/tracking/timelineCompany", {apiKey = "", parcelNumber = trackingNumber, lang = language})
	assert(type(data.status) == "table" and #data.status > 0, "Colissimo returned no tracking request status")
	for _, status in data.status do assert(tostring(status.code) == "0", "Colissimo tracking failed (" .. tostring(status.code) .. ")") end
	assert(type(data.parcel) == "table" and type(data.parcel.parcelNumber) == "string", "Colissimo returned no tracked parcel")
	local latest = -1
	for _, step in data.parcel.step or {} do
		if step.status == "STEP_STATUS_ACTIVE" and type(step.stepId) == "number" and step.stepId > latest then latest = step.stepId end
	end
	local statuses = {[0] = "announced", [1] = "accepted", [2] = "in_transit", [3] = "at_delivery_depot", [4] = "out_for_delivery", [5] = "delivered"}
	return {trackingNumber = data.parcel.parcelNumber, status = statuses[latest] or "unknown", events = data.parcel.event or json.decode("[]"), raw = data}
end

if houston.allows("shipments:write") then
	help.functions.createShipment = {description = "Create and announce a Colissimo shipment, saving printable label and customs attachments to session files. Shipment weight is kg; product/customer-specific SLS fields are supported in service/parcel/customsDeclarations. Returns trackingNumber, labels, documents, complete, labelErrors, documentErrors and raw metadata. Missing labels or failed file saves preserve the confirmed shipment with complete=false: recover with getLabel or generateCustomsDocument; do not recreate it. May incur carrier charges. Never retry blindly after a timeout; the parcel may exist.", args = {"options"}, inputSchema = {type = "object", properties = {options = shipmentSchema}, required = {"options"}, additionalProperties = false, examples = {{options = shipmentExample}}}, outputSchema = resultSchema, annotations = {readOnlyHint = false}}
	function exports.createShipment(o: Record): Record return create(o, "generateLabel") end

	help.functions.createReturn = {description = "Create a return shipment and printable label. Supply the returning customer as sender and merchant as recipient, with a return product CORE, CORI or CORF. Same files, customs and ambiguity behavior as createShipment.", args = {"options"}, inputSchema = {type = "object", properties = {options = shipmentSchema}, required = {"options"}, additionalProperties = false, examples = {{options = returnExample}}}, outputSchema = resultSchema, annotations = {readOnlyHint = false}}
	function exports.createReturn(o: Record): Record
		assert(type(o) == "table" and (o.productCode == "CORE" or o.productCode == "CORI" or o.productCode == "CORF"), "createReturn requires productCode CORE, CORI or CORF")
		return create(o, "generateLabel")
	end

	help.functions.generateReturnCode = {description = "Create a secured return code (raw.token) and tracking number using generateToken instead of a printed return label. Requires enabling secured returns in Colissimo Box. Supply return product and reversed sender/recipient. May also return printable code attachments.", args = {"options"}, inputSchema = {type = "object", properties = {options = shipmentSchema}, required = {"options"}, additionalProperties = false, examples = {{options = returnExample}}}, outputSchema = resultSchema, annotations = {readOnlyHint = false}}
	function exports.generateReturnCode(o: Record): Record
		assert(type(o) == "table" and (o.productCode == "CORE" or o.productCode == "CORI" or o.productCode == "CORF"), "generateReturnCode requires a return product")
		return create(o, "generateToken")
	end

	help.functions.createManifest = {description = "Create a PDF handover manifest for 1–100 existing tracking numbers from this same account. Returns documents and raw.bordereauHeader with the manifest number. Does not create new shipments.", args = {"options"}, inputSchema = schema({trackingNumbers = {type = "array", items = text, minItems = 1, maxItems = 100}, path = text}, {"trackingNumbers", "path"}, {trackingNumbers = {"6A19660344355"}, path = "manifests/day"}), outputSchema = resultSchema, annotations = {readOnlyHint = false}}
	function exports.createManifest(o: Record): Record
		options(o, {trackingNumbers = true, path = true}); stringValue(o.path, "path")
		assert(type(o.trackingNumbers) == "table" and #o.trackingNumbers >= 1 and #o.trackingNumbers <= 100, "Provide 1–100 trackingNumbers")
		for _, number in o.trackingNumbers do stringValue(number, "trackingNumber") end
		local data, parts = request(SLS .. "generateBordereauByParcelsNumbers", {generateBordereauParcelNumberList = {parcelsNumbers = o.trackingNumbers}})
		assert(type(data.bordereauHeader) == "table" and data.bordereauHeader.bordereauNumber ~= nil and #parts > 0, "Colissimo returned no confirmed manifest document")
		return saveFiles(data, parts, o.path, "PDF")
	end

	help.functions.generateCustomsDocument = {description = "Generate CN23 separately for a customs shipment; createShipment normally returns it automatically. Uses the same shipment details including customsDeclarations. Returns documents in session files; does not request a new label.", args = {"options"}, inputSchema = {type = "object", properties = {options = shipmentSchema}, required = {"options"}, additionalProperties = false, examples = {{options = customsExample}}}, outputSchema = resultSchema, annotations = {readOnlyHint = false}}
	function exports.generateCustomsDocument(o: Record): Record
		local body = shipment(o); body.outputFormat = nil
		assert(type(o.customsDeclarations) == "table" and o.path ~= nil, "Supply customsDeclarations and a session path prefix")
		local data, parts = request(SLS .. "generateCN23", body)
		assert(#parts > 0, "Colissimo returned no customs document")
		return saveFiles(data, parts, o.path, "PDF")
	end

	help.functions.bookPickup = {description = "Book collection of an already announced CORE/CORF return from the sender's French mailbox. Check getPickupDates first. pickupDate is YYYY-MM-DD. This confirms a real collection; verify before retrying an ambiguous failure.", args = {"options"}, inputSchema = schema({trackingNumber = text, pickupDate = text, sender = addressSchema}, {"trackingNumber", "pickupDate", "sender"}, {trackingNumber = "6A19660344355", pickupDate = "2026-12-15", sender = shipmentExample.sender}), outputSchema = object, annotations = {readOnlyHint = false}}
	function exports.bookPickup(o: Record): Record
		options(o, {trackingNumber = true, pickupDate = true, sender = true})
		stringValue(o.trackingNumber, "trackingNumber"); stringValue(o.pickupDate, "pickupDate"); address(o.sender)
		assert(o.sender.countryCode == "FR", "Mailbox collection is only available in France")
		local data = request(SLS .. "planPickup", {parcelNumber = o.trackingNumber, mailBoxPickingDate = o.pickupDate, sender = address(o.sender)})
		assert(type(data.messages) == "table" and #data.messages > 0, "Colissimo returned no pickup confirmation")
		return data
	end
end
return exports
