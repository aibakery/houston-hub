local savedFile = require("lib/filesystem/saved.luau")
-- Mondial Relay API1 (SOAP lookups) and API2 (Dual Carrier shipment/label creation).
local xml = require("xml.luau")
type Node = {ns: string, name: string, attributes: {[string]: string}, children: {Node}, text: string}
type Object = {[string]: any}
type Address = {name: string?, companyName: string?, firstName: string?, lastName: string?, title: string?, address: string, houseNumber: string?, countryCode: string, postalCode: string, city: string, address2: string?, addressLine3: string?, phone: string?, mobilePhone: string?, email: string?}
type Parcel = {weightKg: number, content: string?, lengthCm: number?, widthCm: number?, heightCm: number?}
type ShipmentOptions = {sender: Address, recipient: Address, parcels: {Parcel}, productCode: string?, collectionMode: string?, pickupPointId: string?, collectionPointId: string?, senderReference: string?, recipientReference: string?, instructions: string?, valueEur: number?, insuranceLevel: number?, notificationLanguage: string?, format: string?, labelSize: string?, path: string?}
local NS = "http://www.mondialrelay.fr/webservice/"
local SOAP = "http://schemas.xmlsoap.org/soap/envelope/"
local RESPONSE = "http://www.example.org/Response"
local API1 = "https://api.mondialrelay.com/WebService.asmx"
local API2 = if config.environment == "sandbox" then "https://connect-api-sandbox.mondialrelay.com/api/shipment" else "https://connect-api.mondialrelay.com/api/shipment"
local help = {text = "Mondial Relay shipments, printable labels, tracking and Point Relais/locker searches. Calls return completed values; do not await connector calls. Requests create billable shipments; check Connect before retrying an interrupted creation. Tracking: at most 4–6 queries per parcel per day, stop after completion; no bulk polling.", functions = {} :: Object}
local exports: Object = {help = help}
local function options(value: any, allowed: string): Object
	assert(type(value) == "table", "options must be an object")
	local fields: {[string]: boolean} = {}
	for field in string.gmatch(allowed, "%S+") do fields[field] = true end
	for field in value do assert(fields[field], "Unsupported option: " .. tostring(field)) end
	return value
end
local function text(value: any, field: string, maximum: number, optional: boolean?): string
	if optional and value == nil then return "" end
	assert(type(value) == "string" and #value <= maximum and (optional or #value > 0), field .. " must be a string of at most " .. maximum .. " bytes")
	assert(not string.find(value, "[%z\1-\8\11\12\14-\31]"), field .. " contains an XML control character")
	return value
end
local function number(value: any, field: string, minimum: number, maximum: number, whole: boolean?): number
	assert(type(value) == "number" and value >= minimum and value <= maximum and (not whole or value % 1 == 0), field .. " is outside the supported range")
	return value
end
local function country(value: any): string
	local result = text(value, "countryCode", 2)
	assert(string.match(result, "^[A-Z][A-Z]$"), "countryCode must be two uppercase letters")
	return result
end
local function element(name: string, value: string): string
	return "<" .. name .. ">" .. xml.escape(value) .. "</" .. name .. ">"
end
local function child(node: Node?, ns: string, name: string): Node?
	return if node then xml.child(node, ns, name) else nil
end
local function value(node: Node?, ns: string, name: string): string
	local found = child(node, ns, name)
	return if found then found.text else ""
end
local function children(node: Node?, ns: string, name: string): {Node}
	return if node then xml.children(node, ns, name) else {}
end
local function failure(operation: string, message: string, code: string?): never
	return houston.fail({operation = operation, layer = "upstream", upstream_code = code, retryable = false, message = message})
end
local function request(operation: string, endpoint: string, body: string, soapAction: string?): Node
	local headers: HttpHeaders = {["Content-Type"] = {"text/xml; charset=utf-8"}, Accept = {"application/xml"}}
	if soapAction then headers.SOAPAction = {NS .. soapAction} end
	local response = await(http.request({method = "POST", url = endpoint, headers = headers, body = body}))
	if response.statusCode < 200 or response.statusCode >= 300 then
		response.body:close()
		return houston.fail({operation = operation, layer = "upstream", upstream_status = response.statusCode, retryable = false, message = "Mondial Relay HTTP " .. response.statusCode .. "; a shipment creation may already have succeeded. Check Connect before retrying."})
	end
	return xml.parse(await(response.body:readAll(8 * 1024 * 1024)))
end
local function soap(operation: string, method: string, fields: {{string}}, tracking: boolean?): Node
	local parts = {[[<soap:Envelope xmlns:soap="http://schemas.xmlsoap.org/soap/envelope/"><soap:Body><]] .. method .. [[ xmlns="http://www.mondialrelay.fr/webservice/">]], "<Enseigne/>"}
	for _, field in fields do table.insert(parts, element(field[1], field[2])) end
	table.insert(parts, "<Security/></" .. method .. "></soap:Body></soap:Envelope>")
	local document = request(operation, API1, table.concat(parts), method)
	local body = child(child(document, SOAP, "Envelope"), SOAP, "Body")
	if child(body, SOAP, "Fault") then failure(operation, "Mondial Relay returned a SOAP fault") end
	local result = child(child(body, NS, method .. "Response"), NS, method .. "Result")
	if result == nil then failure(operation, "Mondial Relay response is missing " .. method .. "Result") end
	if method ~= "WSI2_STAT_Label" then
		local status = value(result, NS, "STAT")
		local code = tonumber(status)
		if code == nil or (code ~= 0 and not (tracking and code >= 80 and code <= 89)) then
			failure(operation, "Mondial Relay rejected the request (STAT " .. status .. "); use getStatusDescription for its meaning", status)
		end
	end
	return result :: Node
end
local function validLabelURL(input: any): string
	local candidate = text(input, "url", 4096)
	-- Older API2 responses use HTTP links. Upgrade the known label host to TLS.
	candidate = string.gsub(candidate, "^http://connect%.mondialrelay%.com/", "https://connect.mondialrelay.com/")
	candidate = string.gsub(candidate, "^https://connect%.mondialrelay%.com//", "https://connect.mondialrelay.com/")
	assert(string.match(candidate, "^https://connect%.mondialrelay%.com/"), "label URL must use connect.mondialrelay.com over HTTPS")
	local path = string.match(candidate, "^https://connect%.mondialrelay%.com([^?]*)") :: string
	assert(string.match(path, "^//?[%w_%-]+/etiquette/GetStickersExpeditionsAnonyme$"), "unsupported Mondial Relay label URL path")
	return candidate
end
local function download(labelURL: string, path: string): Object
	local endpoint = validLabelURL(labelURL)
	text(path, "path", 512)
	local response = await(http.request({method = "GET", url = endpoint, headers = {Accept = {"application/pdf"}}}))
	if response.statusCode ~= 200 then
		response.body:close()
		return failure("downloadLabel", "Mondial Relay label download failed with HTTP " .. response.statusCode)
	end
	local contentType = response.headers["content-type"] or response.headers["Content-Type"]
	if not contentType or not string.find(string.lower(contentType[1]), "application/pdf", 1, true) then
		response.body:close()
		return failure("downloadLabel", "Mondial Relay returned a non-PDF label response")
	end
	local output = fs.open(path, "w")
	local ok, err = pcall(function() output:write(response.body); await(output:close()) end)
	if not ok then output:cancel(); pcall(function() await(output:close()) end); error(err, 0) end
	local saved = savedFile(path)
	return {path = path, url = saved.url, format = "PDF", contentType = "application/pdf", size = saved.size, sourceUrl = endpoint}
end
local stringSchema = {type = "string"}
local resultSchema = {type = "object", additionalProperties = true}
local function input(properties: Object, required: {string}): Object
	return {type = "object", properties = properties, required = required, additionalProperties = false}
end
local function bound(schema: Object): Object
	return input({options = schema}, {"options"})
end

if houston.allows("tracking:read") then
	help.functions.trackShipment = {
		description = "Get one 8-digit shipment's current status and events in provider order. Status is registered, in_transit, delivered, exception or unknown; providerStatus retains STAT. Events keep date/time as supplied (local carrier time). Query at most 4–6 times per day and stop after delivery.",
		args = {"trackingNumber"}, inputSchema = input({trackingNumber = {type = "string", pattern = "^[0-9]{8}$"}}, {"trackingNumber"}), outputSchema = resultSchema,
		annotations = {readOnlyHint = true, openWorldHint = true},
	}
	help.functions.trackShipment.inputSchema.examples = {{trackingNumber = "12345678"}}
	function exports.trackShipment(trackingNumber: string): Object
		assert(type(trackingNumber) == "string" and string.match(trackingNumber, "^%d%d%d%d%d%d%d%d$"), "trackingNumber must contain exactly 8 digits")
		local result = soap("trackShipment", "WSI2_TracingColisDetaille", {{"Expedition", trackingNumber}, {"Langue", config.language or "FR"}}, true)
		local code = value(result, NS, "STAT")
		local statuses: {[number]: string} = {[80] = "registered", [81] = "in_transit", [82] = "delivered", [83] = "exception"}
		local events = json.decode("[]")
		for _, event in children(child(result, NS, "Tracing"), NS, "ret_WSI2_sub_TracingColisDetaille") do
			table.insert(events, {description = value(event, NS, "Libelle"), date = value(event, NS, "Date"), time = value(event, NS, "Heure"), location = value(event, NS, "Emplacement"), pickupPointId = value(event, NS, "Relais_Num"), countryCode = value(event, NS, "Relais_Pays")})
		end
		return {trackingNumber = trackingNumber, status = statuses[tonumber(code) :: number] or "unknown", providerStatus = code, description = value(result, NS, "Libelle01"), detail = value(result, NS, "Libelle02"), pickupPointId = value(result, NS, "Relais_Num"), pickupPointName = value(result, NS, "Relais_Libelle"), events = events}
	end

	help.functions.findPickupPoints = {
		description = "Find up to 30 currently eligible Point Relais/lockers by countryCode plus postalCode, coordinates, or pickupPointId. action APM finds lockers, REL collection points, 24R general pickup delivery (default), MED/24L larger points, SMA small parcels, XOH D+1. Search APM/SMA/MED results use productCode 24R when creating. radiusKm defaults to carrier 50; 0 ignores radius subject to carrier caps. Recheck saved points before each shipment. Returns points with 6-digit id, shipment locationId (FR-123456), address, coordinates, distanceMeters, openingHours (four HHMM slots per day) and closure periods.",
		args = {"options"}, inputSchema = bound(input({countryCode = stringSchema, postalCode = stringSchema, pickupPointId = stringSchema, latitude = {type = "number"}, longitude = {type = "number"}, weightKg = {type = "number", minimum = 0.015}, action = {type = "string", enum = {"SMA", "APM", "REL", "MED", "24R", "24L", "XOH"}}, dispatchDelayDays = {type = "integer", minimum = 0, maximum = 99}, radiusKm = {type = "integer", minimum = 0, maximum = 9999}, activityType = stringSchema, limit = {type = "integer", minimum = 1, maximum = 30}}, {"countryCode"})), outputSchema = resultSchema,
		annotations = {readOnlyHint = true, openWorldHint = true},
	}
	help.functions.findPickupPoints.inputSchema.examples = {{options = {countryCode = "FR", postalCode = "75001", action = "APM", limit = 10}}}
	function exports.findPickupPoints(opts: Object): Object
		options(opts, "countryCode postalCode pickupPointId latitude longitude weightKg action dispatchDelayDays radiusKm activityType limit")
		local originCountry = country(opts.countryCode)
		local latitude, longitude = "", ""
		if opts.latitude ~= nil or opts.longitude ~= nil then
			latitude = string.format("%010.7f", number(opts.latitude, "latitude", -90, 90))
			longitude = string.format("%010.7f", number(opts.longitude, "longitude", -180, 180))
		end
		local postalCode = text(opts.postalCode, "postalCode", 10, true)
		local point = text(opts.pickupPointId, "pickupPointId", 6, true)
		assert(point == "" or string.match(point, "^%d%d%d%d%d%d$"), "pickupPointId must contain six digits")
		assert(postalCode ~= "" or latitude ~= "" or point ~= "", "provide postalCode, coordinates or pickupPointId")
		local action = opts.action or "24R"
		assert(table.find({"SMA", "APM", "REL", "MED", "24R", "24L", "XOH"}, action), "unsupported action")
		local weight = if opts.weightKg ~= nil then tostring(math.floor(number(opts.weightKg, "weightKg", 0.015, 999.999) * 1000 + 0.5)) else ""
		local result = soap("findPickupPoints", "WSI4_PointRelais_Recherche", {{"Pays", originCountry}, {"NumPointRelais", point}, {"Ville", ""}, {"CP", postalCode}, {"Latitude", latitude}, {"Longitude", longitude}, {"Taille", ""}, {"Poids", weight}, {"Action", action}, {"DelaiEnvoi", if opts.dispatchDelayDays ~= nil then tostring(number(opts.dispatchDelayDays, "dispatchDelayDays", 0, 99, true)) else ""}, {"RayonRecherche", if opts.radiusKm ~= nil then tostring(number(opts.radiusKm, "radiusKm", 0, 9999, true)) else ""}, {"TypeActivite", text(opts.activityType, "activityType", 100, true)}, {"NACE", ""}, {"NombreResultats", tostring(number(opts.limit or 10, "limit", 1, 30, true))}})
		local points = json.decode("[]")
		for _, p in children(child(result, NS, "PointsRelais"), NS, "PointRelais_Details") do
			local status = value(p, NS, "STAT")
			assert(status == "" or tonumber(status) == 0, "Mondial Relay returned an unavailable pickup point")
			local id, cc = value(p, NS, "Num"), value(p, NS, "Pays")
			assert(id ~= "" and cc ~= "", "Mondial Relay returned a pickup point without its identifier")
			local hours: Object = {}
			for _, day in {{"monday", "Lundi"}, {"tuesday", "Mardi"}, {"wednesday", "Mercredi"}, {"thursday", "Jeudi"}, {"friday", "Vendredi"}, {"saturday", "Samedi"}, {"sunday", "Dimanche"}} do
				local slots = json.decode("[]")
				for _, slot in children(child(p, NS, "Horaires_" .. day[2]), NS, "string") do table.insert(slots, slot.text) end
				hours[day[1]] = slots
			end
			local closures = json.decode("[]")
			for _, period in children(child(p, NS, "Informations_Dispo"), NS, "Periode") do table.insert(closures, {startDate = value(period, NS, "Debut"), endDate = value(period, NS, "Fin")}) end
			table.insert(points, {id = id, locationId = cc .. "-" .. id, name = value(p, NS, "LgAdr1"), address = {name = value(p, NS, "LgAdr2"), address = value(p, NS, "LgAdr3"), address2 = value(p, NS, "LgAdr4"), postalCode = value(p, NS, "CP"), city = value(p, NS, "Ville"), countryCode = cc}, latitude = tonumber(value(p, NS, "Latitude")), longitude = tonumber(value(p, NS, "Longitude")), distanceMeters = tonumber(value(p, NS, "Distance")), openingHours = hours, closures = closures, activityType = value(p, NS, "TypeActivite"), information = value(p, NS, "Information"), locationDetails = {value(p, NS, "Localisation1"), value(p, NS, "Localisation2")}, photoUrl = value(p, NS, "URL_Photo"), mapUrl = value(p, NS, "URL_Plan")})
		end
		return {points = points}
	end

	help.functions.findPostalCodes = {
		description = "Find up to 15 towns/postal codes using a countryCode and a city prefix (3–26 characters); optional postalCode narrows the search. Returns locations containing city, postalCode and countryCode.",
		args = {"options"}, inputSchema = bound(input({countryCode = stringSchema, city = {type = "string", minLength = 3, maxLength = 26}, postalCode = stringSchema, limit = {type = "integer", minimum = 1, maximum = 15}}, {"countryCode", "city"})), outputSchema = resultSchema,
		annotations = {readOnlyHint = true, openWorldHint = true},
	}
	help.functions.findPostalCodes.inputSchema.examples = {{options = {countryCode = "FR", city = "PAR", limit = 5}}}
	function exports.findPostalCodes(opts: Object): Object
		options(opts, "countryCode city postalCode limit")
		local city = text(opts.city, "city", 26)
		assert(#city >= 3, "city must contain at least three characters")
		local result = soap("findPostalCodes", "WSI2_RechercheCP", {{"Pays", country(opts.countryCode)}, {"Ville", city}, {"CP", text(opts.postalCode, "postalCode", 10, true)}, {"NbResult", tostring(number(opts.limit or 10, "limit", 1, 15, true))}})
		local locations = json.decode("[]")
		for _, item in children(child(result, NS, "Liste"), NS, "Commune") do table.insert(locations, {postalCode = value(item, NS, "CP"), city = value(item, NS, "Ville"), countryCode = value(item, NS, "Pays")}) end
		return {locations = locations}
	end

	help.functions.getStatusDescription = {
		description = "Translate a numeric API1 STAT code into Mondial Relay's French description; this does not query a shipment.", args = {"statusCode"}, inputSchema = input({statusCode = {type = "string", pattern = "^[0-9]{1,3}$"}}, {"statusCode"}), outputSchema = resultSchema, annotations = {readOnlyHint = true, openWorldHint = true},
	}
	help.functions.getStatusDescription.inputSchema.examples = {{statusCode = "97"}}
	function exports.getStatusDescription(statusCode: string): Object
		assert(type(statusCode) == "string" and #statusCode <= 3 and string.match(statusCode, "^%d+$"), "statusCode must contain 1–3 digits")
		local result = soap("getStatusDescription", "WSI2_STAT_Label", {{"STAT_ID", statusCode}, {"Langue", "FR"}})
		assert(result.text ~= "", "Mondial Relay returned an empty status description")
		return {statusCode = statusCode, description = result.text}
	end
end

if houston.allows("shipments:write") then
	help.functions.downloadLabel = {
		description = "Download an existing API2 PDF label URL into a session file. Pass the sourceUrl returned by createShipment/createReturn. Returns path, signed url, format and sourceUrl. Save labels promptly; generating another shipment is not a reprint.", args = {"options"}, inputSchema = bound(input({url = stringSchema, path = stringSchema}, {"url", "path"})), outputSchema = resultSchema, annotations = {readOnlyHint = true, openWorldHint = true},
	}
	help.functions.downloadLabel.inputSchema.examples = {{options = {url = "https://connect.mondialrelay.com/TEST/etiquette/GetStickersExpeditionsAnonyme?expedition=12345678&crc=provider-token", path = "labels/shipment.pdf"}}}
	function exports.downloadLabel(opts: Object): Object
		options(opts, "url path")
		return download(opts.url, opts.path)
	end
end

local function address(a: Address): string
	options(a, "name companyName firstName lastName title address houseNumber countryCode postalCode city address2 addressLine3 phone mobilePhone email")
	assert(a.name == nil or a.companyName == nil, "supply name or companyName, not both")
	local name = a.name or a.companyName
	assert((name ~= nil and a.firstName == nil and a.lastName == nil) or (name == nil and a.firstName ~= nil and a.lastName ~= nil), "address requires name/companyName OR firstName and lastName")
	local first = text(a.firstName, "firstName", 32, true)
	local last = text(a.lastName, "lastName", 32, true)
	local title = text(a.title, "title", 10, true)
	assert(#first + #last + #title <= 32, "combined title, firstName and lastName must not exceed 32 bytes")
	local address = text(a.address, "address", 40)
	local house = text(a.houseNumber, "houseNumber", 10, true)
	assert(#address + #house <= 40, "combined address and houseNumber must not exceed 40 bytes")
	return "<Address>" .. element("Title", title) .. element("Firstname", first) .. element("Lastname", last) .. element("Streetname", address) .. element("HouseNo", house) .. element("CountryCode", country(a.countryCode)) .. element("PostCode", text(a.postalCode, "postalCode", 10)) .. element("City", text(a.city, "city", 30)) .. element("AddressAdd1", text(name, "name or companyName", 30, true)) .. element("AddressAdd2", text(a.address2, "address2", 30, true)) .. element("AddressAdd3", text(a.addressLine3, "addressLine3", 30, true)) .. element("PhoneNo", text(a.phone, "phone", 20, true)) .. element("MobileNo", text(a.mobilePhone, "mobilePhone", 20, true)) .. element("Email", text(a.email, "email", 70, true)) .. "</Address>"
end
local function statuses(node: Node, warnings: {Object}, errors: {Object})
	for _, status in children(child(node, RESPONSE, "StatusList"), RESPONSE, "Status") do
		local entry = {code = status.attributes.Code or status.attributes.code or "", level = status.attributes.Level or status.attributes.level or "", message = status.attributes.Message or status.attributes.message or status.text}
		if entry.code == "0" then continue end
		if string.lower(entry.level) == "warning" then table.insert(warnings, entry) else table.insert(errors, entry) end
	end
end
local function create(opts: ShipmentOptions, isReturn: boolean): Object
	options(opts, "sender recipient parcels productCode collectionMode pickupPointId collectionPointId senderReference recipientReference instructions valueEur insuranceLevel notificationLanguage format labelSize path")
	local operation = if isReturn then "createReturn" else "createShipment"
	local delivery = opts.productCode or (if isReturn then "LCC" else "24R")
	local collection = opts.collectionMode or (if isReturn then "REL" else "CCC")
	assert(table.find({"24R", "24L", "HOM", "LCC"}, delivery), "productCode must be 24R, 24L, HOM or LCC; XOH additionally requires EDI and is unsupported")
	assert(collection == "REL" or collection == "CCC", "collectionMode must be REL or CCC")
	assert((isReturn and delivery == "LCC" and collection == "REL") or (not isReturn and delivery ~= "LCC"), "returns require productCode LCC and collectionMode REL; use createReturn")
	local location = text(opts.pickupPointId, "pickupPointId", 10, true)
	if delivery == "24R" or delivery == "24L" then
		assert(string.match(location, "^[A-Z][A-Z]%-%d+$"), "pickupPointId must be a location ID such as FR-123456")
		assert(string.sub(location, 1, 2) == opts.recipient.countryCode, "pickup point and recipient countries must match")
	else assert(location == "", "pickupPointId is only valid for pickup delivery") end
	local collectionPoint = text(opts.collectionPointId, "collectionPointId", 10, true)
	assert(collectionPoint == "" or (collection == "REL" and string.match(collectionPoint, "^[A-Z][A-Z]%-%d+$")), "collectionPointId requires REL and a locationId such as FR-123456")
	local format = opts.format or "PDF"
	assert(table.find({"PDF", "ZPL", "IPL"}, format), "format must be PDF, ZPL or IPL")
	local size = opts.labelSize or "10x15"
	if format == "PDF" then assert(table.find({"10x15", "A4", "A5"}, size), "labelSize must be 10x15, A4 or A5") else assert(size == "10x15", "thermal labels require 10x15") end
	local outputType = if format == "PDF" then "PdfUrl" elseif format == "ZPL" then "ZplCode" else "IplCode"
	local outputFormat = if format == "PDF" then size elseif format == "ZPL" then "Generic_ZPL_10x15_200dpi" else "Generic_IPL_10x15_204dpi"
	assert(type(opts.parcels) == "table" and #opts.parcels >= 1 and #opts.parcels <= 10, "parcels must contain 1–10 parcels")
	for index in opts.parcels do assert(type(index) == "number" and index % 1 == 0 and index >= 1 and index <= #opts.parcels, "parcels must be a contiguous array") end
	assert(#opts.parcels == 1 or delivery == "24L", "this service supports only one parcel; multi-parcel requires 24L and carrier contract approval")
	local parcelParts = {}
	for _, parcel in opts.parcels do
		options(parcel, "weightKg content lengthCm widthCm heightCm")
		local p = {"<Parcel>", element("Content", text(parcel.content, "content", 40, true))}
		for _, pair in {{"lengthCm", "Length"}, {"widthCm", "Width"}, {"heightCm", "Depth"}} do
			local dimension = (parcel :: any)[pair[1]]
			if dimension ~= nil then table.insert(p, "<" .. pair[2] .. ' Value="' .. tostring(number(dimension, pair[1], 1, 1000, true)) .. '" Unit="cm"/>') end
		end
		table.insert(p, '<Weight Value="' .. tostring(math.floor(number(parcel.weightKg, "weightKg", 0.01, 150) * 1000 + 0.5)) .. '" Unit="gr"/></Parcel>')
		table.insert(parcelParts, table.concat(p))
	end
	local sender, recipient = address(opts.sender), address(opts.recipient)
	if delivery == "HOM" then text(opts.recipient.phone, "recipient.phone for home delivery", 20) end
	local customOptions = {}
	assert(not isReturn or (opts.insuranceLevel == nil and opts.notificationLanguage == nil), "insurance and notification options are unavailable for returns")
	if opts.insuranceLevel ~= nil then table.insert(customOptions, '<Option Key="ASS" Value="' .. tostring(number(opts.insuranceLevel, "insuranceLevel", 1, 5, true)) .. '"/>') end
	if opts.notificationLanguage ~= nil then
		local language = text(opts.notificationLanguage, "notificationLanguage", 2)
		assert(string.match(language, "^[A-Z][A-Z]$"), "notificationLanguage must be two uppercase letters")
		table.insert(customOptions, '<Option Key="LNG" Value="' .. language .. '"/>')
	end
	local declaredValue = if opts.valueEur ~= nil then '<ShipmentValue Amount="' .. string.format("%.2f", number(opts.valueEur, "valueEur", 0, 9999999.99)) .. '" Currency="EUR"/>' else ""
	local path = if opts.path ~= nil then text(opts.path, "path", 512) else nil
	local requestBody = [[<ShipmentCreationRequest xmlns="http://www.example.org/Request"><Context><Login/><Password/><CustomerId/>]] .. element("Culture", config.culture or "fr-FR") .. [[<VersionAPI>1.0</VersionAPI></Context><OutputOptions>]] .. element("OutputFormat", outputFormat) .. element("OutputType", outputType) .. "</OutputOptions><ShipmentsList><Shipment>"
		.. element("OrderNo", text(opts.senderReference, "senderReference", 15, true)) .. element("CustomerNo", text(opts.recipientReference, "recipientReference", 9, true)) .. element("ParcelCount", tostring(#opts.parcels)) .. declaredValue .. "<Options>" .. table.concat(customOptions) .. "</Options>"
		.. '<DeliveryMode Mode="' .. delivery .. '" Location="' .. xml.escape(location) .. '"/><CollectionMode Mode="' .. collection .. '" Location="' .. xml.escape(collectionPoint) .. '"/><Parcels>' .. table.concat(parcelParts) .. "</Parcels>" .. element("DeliveryInstruction", text(opts.instructions, "instructions", 30, true)) .. "<Sender>" .. sender .. "</Sender><Recipient>" .. recipient .. "</Recipient></Shipment></ShipmentsList></ShipmentCreationRequest>"
	local document = request(operation, API2, requestBody)
	local response = child(document, RESPONSE, "ShipmentCreationResponse")
	assert(response, "Mondial Relay returned no shipment response; check Connect before retrying")
	local warnings, errors = json.decode("[]"), json.decode("[]")
	statuses(response, warnings, errors)
	local shipments = children(child(response, RESPONSE, "ShipmentsList"), RESPONSE, "Shipment")
	if #shipments == 0 then
		local first = errors[1]
		return failure(operation, if first then "Mondial Relay shipment rejected: " .. first.message else "Mondial Relay returned no shipment; check Connect before retrying", if first then first.code else nil)
	end
	assert(#shipments == 1, "Mondial Relay returned an unexpected shipment count; check Connect before retrying")
	local shipment = shipments[1]
	local trackingNumber = shipment.attributes.ShipmentNumber
	assert(trackingNumber and string.match(trackingNumber, "^%d%d%d%d%d%d%d%d$"), "Mondial Relay returned no valid shipment number; check Connect before retrying")
	statuses(shipment, warnings, errors)
	local shipmentFailed = #errors > 0
	local labels = json.decode("[]")
	for index, label in children(child(shipment, RESPONSE, "LabelList"), RESPONSE, "Label") do
		local labelWarnings, labelErrors = json.decode("[]"), json.decode("[]")
		statuses(label, labelWarnings, labelErrors)
		for _, warning in labelWarnings do table.insert(warnings, warning) end
		for _, err in labelErrors do table.insert(errors, err) end
		local output = value(label, RESPONSE, "Output")
		if not shipmentFailed and #labelErrors == 0 and output ~= "" then
			local labelPath = if path then (if #opts.parcels == 1 then path else path .. "-" .. index .. "." .. string.lower(format)) else "mondial-relay/" .. trackingNumber .. "-" .. index .. "." .. string.lower(format)
			local ok, saved = pcall(function(): Object
				if format == "PDF" then
					local endpoint = validLabelURL(output)
					return download(endpoint, labelPath)
				end
				local destination = labelPath
				local file = fs.open(destination, "w")
				local written, err = pcall(function() file:write(base64.decode(output)); await(file:close()) end)
				if not written then file:cancel(); pcall(function() await(file:close()) end); error(err, 0) end
				local saved = savedFile(destination)
				return {path = destination, url = saved.url, format = format, contentType = "application/octet-stream", size = saved.size}
			end)
			if ok then table.insert(labels, saved) else
				local detail = if type(saved) == "table" then saved.message else tostring(saved)
				table.insert(errors, {code = "label_unavailable", level = "Error", message = "Shipment created; label " .. index .. " could not be saved. Retrieve it in Connect; do not recreate the shipment. " .. string.sub(tostring(detail), 1, 300)})
			end
		end
	end
	if #labels == 0 and #errors == 0 then table.insert(errors, {code = "missing_label", level = "Error", message = "Shipment exists but no label was returned. Retrieve it in Connect; do not recreate the shipment."}) end
	return {trackingNumber = trackingNumber, labels = labels, documents = json.decode("[]"), warnings = warnings, errors = errors, complete = #errors == 0 and #labels == #opts.parcels}
end
local addressSchema = input({name = stringSchema, companyName = stringSchema, firstName = stringSchema, lastName = stringSchema, title = stringSchema, address = stringSchema, houseNumber = stringSchema, countryCode = stringSchema, postalCode = stringSchema, city = stringSchema, address2 = stringSchema, addressLine3 = stringSchema, phone = stringSchema, mobilePhone = stringSchema, email = stringSchema}, {"address", "countryCode", "postalCode", "city"})
local shipmentSchema = input({sender = addressSchema, recipient = addressSchema, parcels = {type = "array", minItems = 1, maxItems = 10, items = input({weightKg = {type = "number", minimum = 0.01, maximum = 150}, content = stringSchema, lengthCm = {type = "integer", minimum = 1}, widthCm = {type = "integer", minimum = 1}, heightCm = {type = "integer", minimum = 1}}, {"weightKg"})}, productCode = {type = "string", enum = {"24R", "24L", "HOM", "LCC"}}, collectionMode = {type = "string", enum = {"CCC", "REL"}}, pickupPointId = stringSchema, collectionPointId = stringSchema, senderReference = stringSchema, recipientReference = stringSchema, instructions = stringSchema, valueEur = {type = "number", minimum = 0}, insuranceLevel = {type = "integer", minimum = 1, maximum = 5}, notificationLanguage = stringSchema, format = {type = "string", enum = {"PDF", "ZPL", "IPL"}}, labelSize = {type = "string", enum = {"10x15", "A4", "A5"}}, path = stringSchema}, {"sender", "recipient", "parcels"})
if houston.allows("shipments:write") then
	local exampleAddress = {name = "BOUTIQUE", address = "RUE TEST", countryCode = "FR", postalCode = "75001", city = "PARIS", phone = "+33123456789"}
	help.functions.createShipment = {
		description = "Create one billable outbound shipment with 1–10 parcels (multi-parcel requires 24L and contract approval). sender/recipient use name/companyName OR firstName+lastName, address, countryCode, postalCode, city, optional phone/mobilePhone/email and address2/3. Weight is kg, dimensions cm. productCode defaults 24R (Point Relais/locker; requires pickupPointId=locationId), alternatives 24L (XL) and HOM (home, requires phone). collectionMode defaults CCC (merchant collection), REL drops off at a point. Optional senderReference (15 chars), recipientReference (9), instructions (30), valueEur, insuranceLevel 1–5 and notificationLanguage depend on contract. format PDF/ZPL/IPL defaults PDF; labelSize 10x15/A4/A5 defaults 10x15. All labels are saved as session files with a signed download URL. Optional path selects the filename (or prefix for multiple parcels); default mondial-relay/<trackingNumber>-<index>.<format>. PDF sourceUrl retains the provider link for reprints. Returns trackingNumber, labels, documents, warnings, errors and complete. A partial result can contain a real shipment with label errors: do not recreate it. No automatic retries; verify Connect after an uncertain failure.",
		args = {"options"}, inputSchema = bound(shipmentSchema), outputSchema = resultSchema, annotations = {readOnlyHint = false, openWorldHint = true},
	}
	help.functions.createShipment.inputSchema.examples = {{options = {sender = exampleAddress, recipient = exampleAddress, parcels = {{weightKg = 1}}, pickupPointId = "FR-012345", path = "labels/shipment.pdf"}}}
	function exports.createShipment(opts: ShipmentOptions): Object
		return create(opts, false)
	end
	help.functions.createReturn = {
		description = "Create a billable return shipment using the createShipment address/parcel/label options. sender is the customer returning the parcel; recipient is the merchant receiving it. productCode is LCC and collectionMode REL; optional collectionPointId uses FR-123456 form. Insurance and notification options are not supported on returns. Returns require carrier contract activation. Preserve trackingNumber and labels; an interrupted call may already have created the return.",
		args = {"options"}, inputSchema = bound(shipmentSchema), outputSchema = resultSchema, annotations = {readOnlyHint = false, openWorldHint = true},
	}
	help.functions.createReturn.inputSchema.examples = {{options = {sender = exampleAddress, recipient = exampleAddress, parcels = {{weightKg = 1}}, path = "labels/return.pdf"}}}
	function exports.createReturn(opts: ShipmentOptions): Object
		return create(opts, true)
	end
end
return exports
