local savedFile = require("lib/filesystem/saved.luau")
-- Contract shipping APIs, not the separate Chronopost Pro online checkout API.
local xml = require("xml.luau")
local wire = require("wire.luau")
type Object = {[string]: any}
type Element = {ns: string, name: string, attributes: {[string]: string}, children: {Element}, text: string}
local SOAP = "http://schemas.xmlsoap.org/soap/envelope/"
local SERVICES = {
 shipping = {path = "/shipping-cxf/ShippingServiceWS", ns = "http://cxf.shipping.soap.chronopost.fr/"},
 tracking = {path = "/tracking-cxf/TrackingServiceWS", ns = "http://cxf.tracking.soap.chronopost.fr/"},
 rates = {path = "/quickcost-cxf/QuickcostServiceWS", ns = "http://cxf.quickcost.soap.chronopost.fr/"},
 points = {path = "/recherchebt-ws-cxf/PointRelaisServiceWS", ns = "http://cxf.rechercheBt.soap.chronopost.fr/"},
}
local help = {text = "Chronopost: contract shipments, printable labels, tracking, returns, prices, pickup points and collections. Weights are kg, dimensions cm. Writes may already succeed if a response is lost; check your reference before retrying.", functions = {} :: Object}
local exports: Object = {help = help}
local function object(value: any, label: string, allowed: {string}?): Object
 assert(type(value) == "table", label .. " must be an object")
 if allowed then for key in value do assert(type(key) == "string" and table.find(allowed, key), label .. " has an unsupported field: " .. tostring(key)) end end
 return value
end
local function text(value: any, label: string): string
 assert(type(value) == "string" and #value > 0 and #value <= 2048, label .. " must be a nonempty string of at most 2048 characters")
 assert(not string.find(value, "[%z\1-\8\11\12\14-\31]"), label .. " contains an invalid XML character")
 return value
end
local function positive(value: any, label: string): number
 assert(type(value) == "number" and value > 0 and value < math.huge, label .. " must be positive and finite")
 return value
end
local function array(): {any} return json.decode("[]") end
local function field(parent: Element?, name: string): Element? return xml.child(parent, "", name) end
local function value(parent: Element?, name: string): string? local item = field(parent, name); return if item then item.text else nil end
local function failure(operation: string, message: string, code: number?): never
 return houston.fail({operation = operation, layer = "upstream", upstream_status = code, retryable = false, message = string.sub(message, 1, 1000)})
end
local function encode(kind: string, values: Object): string
 local schema = (wire :: any)[kind]
 assert(schema, "unsupported SOAP record")
 local allowed: {[string]: boolean} = {}
 local parts: {string} = {}
 for _, definition in schema do
  local name, fieldType, repeated = definition.name, definition.kind, definition.repeated
  allowed[name] = true
  local supplied = values[name]
  assert(not definition.required or supplied ~= nil, kind .. "." .. name .. " is required")
  if supplied ~= nil then
   local list = if repeated then supplied else {supplied}
   assert(type(list) == "table" and #list <= 100, name .. " must be an array of at most 100 values")
   for _, entry in list do
    local contents: string
    if (wire :: any)[fieldType] then contents = encode(fieldType, object(entry, name))
    elseif fieldType == "string" or fieldType == "dateTime" then
     assert(type(entry) == "string" and #entry <= 8192, name .. " must be a string of at most 8192 characters")
     assert(not string.find(entry, "[%z\1-\8\11\12\14-\31]"), name .. " contains an invalid XML character")
     contents = xml.escape(entry)
    elseif fieldType == "boolean" then assert(type(entry) == "boolean", name .. " must be boolean"); contents = tostring(entry)
    else
     assert(type(entry) == "number" and entry == entry and math.abs(entry) < math.huge, name .. " must be finite")
     if fieldType == "int" then assert(entry % 1 == 0, name .. " must be an integer") end
     contents = tostring(entry)
    end
    table.insert(parts, "<" .. name .. ">" .. contents .. "</" .. name .. ">")
   end
  end
 end
 for key in values do assert(allowed[key], "unsupported " .. kind .. " field: " .. tostring(key)) end
 return table.concat(parts)
end
local function call(service: string, operation: string, args: Object): Element
 local target = (SERVICES :: any)[service]
 local body = '<s:Envelope xmlns:s="' .. SOAP .. '"><s:Body><c:' .. operation .. ' xmlns:c="' .. target.ns .. '">'
  .. encode(operation, args) .. '</c:' .. operation .. '></s:Body></s:Envelope>'
 local response = await(http.request({method = "POST", url = "https://ws.chronopost.fr" .. target.path,
  headers = {["Content-Type"] = {"text/xml; charset=utf-8"}, SOAPAction = {'""'}, ["X-Houston-Operation"] = {operation}}, body = body}))
 local raw = await(response.body:readAll(8 * 1024 * 1024))
 local ok, root = pcall(xml.parse, raw)
 if not ok then return failure(operation, "Chronopost returned malformed XML", response.statusCode) end
 local envelope = xml.child(root, SOAP, "Envelope")
 local responseBody = xml.child(envelope, SOAP, "Body")
 local fault = xml.child(responseBody, SOAP, "Fault")
 if fault then return failure(operation, "Chronopost SOAP fault: " .. (value(fault, "faultstring") or "unspecified"), response.statusCode) end
 if response.statusCode < 200 or response.statusCode >= 300 then return failure(operation, "Chronopost HTTP request failed", response.statusCode) end
 local wrapper = xml.child(responseBody, target.ns, operation .. "Response")
 local result = field(wrapper, "return")
 if result == nil then return failure(operation, "Chronopost response is missing its result") end
 local code = tonumber(value(result, "errorCode") or value(result, "codeErreur") or "")
 if code == nil then return failure(operation, "Chronopost response is missing its error code") end
 if code ~= 0 then return failure(operation, "Chronopost " .. tostring(code) .. ": " .. (value(result, "errorMessage") or value(result, "libelleErreur") or "request rejected")) end
 return result
end
local function plain(node: Element): any
 if #node.children == 0 then return node.text end
 local result: Object = {}; local counts: {[string]: number} = {}
 for _, child in node.children do counts[child.name] = (counts[child.name] or 0) + 1 end
 for _, child in node.children do
  if counts[child.name] > 1 then
   if result[child.name] == nil then result[child.name] = array() end
   table.insert(result[child.name], plain(child))
  else result[child.name] = plain(child) end
 end
 return result
end
local function auth(args: Object): Object
 args.accountNumber = ""; args.password = "" -- replaced only by the trusted proxy
 return args
end
local function language(): string return config.language or "fr_FR" end
local function pathToken(name: string): string return (string.gsub(name, "[^%w_-]", "_")) end
local function binaryText(input: any, label: string): string
 assert(type(input) == "string" and #input > 0 and #input <= 8 * 1024 * 1024, label .. " is missing or exceeds the file limit")
 return input
end
local function save(encoded: string, stem: string, format: string, destination: string?): Object
 local bytes = base64.decode((string.gsub(encoded, "%s", "")))
 assert(#bytes > 0 and #bytes <= 6 * 1024 * 1024, "Chronopost file is empty or exceeds 6 MiB")
 local extension = if format == "PDF" then "pdf" elseif format == "ZPL" then "zpl" else "bin"
 if format == "PDF" then assert(string.sub(bytes, 1, 5) == "%PDF-", "Chronopost label is not a PDF") end
 local path = destination or "chronopost-" .. pathToken(stem) .. "." .. extension
 local output = fs.open(path, "w")
 local ok, err = pcall(function() output:write(bytes); await(output:close()) end)
 if not ok then output:cancel(); error(err) end
 local saved = savedFile(path)
 return {path = path, url = saved.url, format = format, size = saved.size,
  contentType = if format == "PDF" then "application/pdf" else "application/octet-stream"}
end
local function tracking(result: Element, trackingNumber: string): Object
 local container = field(result, "listEventInfoComp") or field(result, "listEvents") or result
 local events = array()
 for _, item in xml.children(container, "", "events") do
  table.insert(events, {code = value(item, "code"), date = value(item, "eventDate"), description = value(item, "eventLabel"), location = value(item, "officeLabel"), postalCode = value(item, "zipCode"), raw = plain(item)})
 end
 local latest: Object? = nil
 for _, item in events do if latest == nil or (item.date or "") > (latest.date or "") then latest = item end end
 return {trackingNumber = value(container, "skybillNumber") or trackingNumber, status = if latest then latest.description else "No events", events = events}
end
local stringSchema = {type = "string", minLength = 1}
local objectSchema = {type = "object", additionalProperties = true}
local function wireSchema(kind: string): Object
 local properties: Object = {}; local required = {}
 for _, definition in (wire :: any)[kind] do
  local property: Object
  if (wire :: any)[definition.kind] then property = wireSchema(definition.kind)
  else property = {type = if definition.kind == "int" then "integer" elseif definition.kind == "float" then "number" elseif definition.kind == "boolean" then "boolean" else "string"} end
  if definition.repeated then property = {type = "array", items = property, maxItems = 100} end
  properties[definition.name] = property
  if definition.required then table.insert(required, definition.name) end
 end
 return {type = "object", properties = properties, required = if #required > 0 then required else nil, additionalProperties = false}
end
local function optionsHelp(description: string, properties: Object, required: {string}, readOnly: boolean, example: Object): Object
 return {description = description, args = {"options"}, inputSchema = {type = "object", properties = {options = {type = "object", properties = properties, required = if #required > 0 then required else nil, additionalProperties = false}}, required = {"options"}, additionalProperties = false, examples = {{options = example}}}, outputSchema = objectSchema, annotations = {readOnlyHint = readOnly, openWorldHint = true}}
end
local function idHelp(description: string, argument: string, example: string): Object
 return {description = description, args = {argument}, inputSchema = {type = "object", properties = {[argument] = stringSchema}, required = {argument}, additionalProperties = false, examples = {{[argument] = example}}}, outputSchema = objectSchema, annotations = {readOnlyHint = true, openWorldHint = true}}
end
help.functions.trackShipment = idHelp("Get shipment status and dated events. Preserves carrier event codes; no invented universal status mapping.", "trackingNumber", "XY123456789FR")
function exports.trackShipment(trackingNumber: string): Object
 return tracking(call("tracking", "trackSkybillV2", {language = language(), skybillNumber = text(trackingNumber, "trackingNumber")}), trackingNumber)
end
help.functions.trackPickup = idHelp("Track a collection by its ESD pickup number; returns status and events.", "pickupNumber", "12345678")
function exports.trackPickup(pickupNumber: string): Object
 return tracking(call("tracking", "trackESD", {language = language(), esdNumber = text(pickupNumber, "pickupNumber")}), pickupNumber)
end
help.functions.trackByReference = idHelp("Find tracking events for parcels bearing your sender reference. Returns shipments[].", "senderReference", "ORDER-1042")
function exports.trackByReference(reference: string): Object
 local result = call("tracking", "trackWithSenderRef", auth({language = language(), sendersRef = text(reference, "reference")}))
 local shipments = array(); for _, parcel in xml.children(result, "", "listParcel") do table.insert(shipments, tracking(parcel, value(parcel, "skybillNumber") or "")) end
 return {shipments = shipments}
end
help.functions.searchShipments = optionsHelp("Search your contract's shipments. Dates use DD/MM/YYYY; narrow the range because the provider offers no pagination. Returns shipments with references, destination and latest event.", {dateFrom = stringSchema, dateTo = stringSchema, senderReference = stringSchema, recipientReference = stringSchema, recipientCountry = stringSchema, recipientPostalCode = stringSchema, status = stringSchema, serviceCode = stringSchema}, {"dateFrom", "dateTo"}, true, {dateFrom = "01/12/2026", dateTo = "10/12/2026"})
function exports.searchShipments(options: Object): Object
 local o = object(options, "options", {"dateFrom", "dateTo", "senderReference", "recipientReference", "recipientCountry", "recipientPostalCode", "status", "serviceCode"})
 local result = call("tracking", "trackSearch", auth({language = language(), dateDeposit = text(o.dateFrom, "dateFrom"), dateEndDeposit = text(o.dateTo, "dateTo"), sendersRef = o.senderReference, consigneesRef = o.recipientReference, consigneesCountry = o.recipientCountry, consigneesZipCode = o.recipientPostalCode, parcelState = o.status, serviceCode = o.serviceCode}))
 local shipments = array(); for _, entry in xml.children(result, "", "listInfosPOD") do table.insert(shipments, {trackingNumber = value(entry, "skybillNumber"), raw = plain(entry)}) end
 return {shipments = shipments}
end
help.functions.getProofOfDelivery = idHelp("Download the proof of delivery as PDF. Returns available=false when the carrier has no proof yet, otherwise document {path,url,format,size}.", "trackingNumber", "XY123456789FR")
function exports.getProofOfDelivery(trackingNumber: string): Object
 local result = call("tracking", "searchPOD", auth({language = language(), skybillNumber = text(trackingNumber, "trackingNumber"), pdf = true}))
 local present = value(result, "podPresente")
 if present == "false" or present == "0" then return {trackingNumber = trackingNumber, available = false, statusCode = value(result, "statusCode")} end
 if present ~= "true" and present ~= "1" then return failure("getProofOfDelivery", "Chronopost omitted proof availability") end
 return {trackingNumber = trackingNumber, available = true, document = save(binaryText(value(result, "pod"), "proof of delivery"), trackingNumber .. "-proof", "PDF")}
end
help.functions.getLabel = optionsHelp("Retrieve/reprint an existing label using exactly one of trackingNumber or reservationNumber, without creating another shipment. Returns labels[]. PDF is the default; ZPL is also supported when enabled on the contract. Optional path is the session destination filename.", {trackingNumber = stringSchema, reservationNumber = stringSchema, format = {type = "string", enum = {"PDF", "ZPL"}}, path = stringSchema}, {}, true, {trackingNumber = "XY123456789FR"})
function exports.getLabel(options: Object): Object
 local o = object(options, "options", {"trackingNumber", "reservationNumber", "format", "path"}); local format = o.format or "PDF"
 if o.path ~= nil then text(o.path, "path") end
 assert((o.trackingNumber ~= nil) ~= (o.reservationNumber ~= nil), "provide exactly one of trackingNumber or reservationNumber")
 local number = text(o.trackingNumber or o.reservationNumber, "trackingNumber or reservationNumber")
 assert(format == "PDF" or format == "ZPL", "format must be PDF or ZPL")
 local result = call("shipping", "getReservedSkybillWithTypeAndModeAuth", {numberSearch = number, mode = format, accountNumber = 0, password = ""})
 return {labels = {save(binaryText(value(result, "skybill"), "label data"), number, format, o.path)}, providerFormat = value(result, "type")}
end
local routeProperties = {senderCountry = stringSchema, senderPostalCode = stringSchema, recipientCountry = stringSchema, recipientPostalCode = stringSchema, recipientCity = stringSchema, weightKg = {type = "number", exclusiveMinimum = 0}, heightCm = {type = "number"}, lengthCm = {type = "number"}, widthCm = {type = "number"}, shippingDate = stringSchema, objectType = {type = "string", enum = {"M", "D"}}}
local routeRequired = {"senderCountry", "senderPostalCode", "recipientCountry", "recipientPostalCode", "weightKg", "shippingDate"}
local routeExample = {senderCountry = "FR", senderPostalCode = "75001", recipientCountry = "FR", recipientPostalCode = "69001", weightKg = 1, shippingDate = "11/12/2026"}
local function route(o: Object): Object
 object(o, "options", {"senderCountry", "senderPostalCode", "recipientCountry", "recipientPostalCode", "recipientCity", "weightKg", "heightCm", "lengthCm", "widthCm", "shippingDate", "objectType", "productCode", "serviceCode"})
 return {depCountryCode = text(o.senderCountry, "senderCountry"), depZipCode = text(o.senderPostalCode, "senderPostalCode"), arrCountryCode = text(o.recipientCountry, "recipientCountry"), arrZipCode = text(o.recipientPostalCode, "recipientPostalCode"), arrCity = o.recipientCity, type = o.objectType or "M", weight = tostring(positive(o.weightKg, "weight")), height = if o.heightCm then tostring(positive(o.heightCm, "height")) else nil, length = if o.lengthCm then tostring(positive(o.lengthCm, "length")) else nil, width = if o.widthCm then tostring(positive(o.widthCm, "width")) else nil, shippingDate = text(o.shippingDate, "shippingDate")}
end
help.functions.getRates = optionsHelp("Calculate available products and your contract prices for a route. Dates DD/MM/YYYY, weight kg, dimensions cm. Returns rates[] with productCode, amount excluding VAT, amountTTC and amountTVA in the provider's currency (French contract prices EUR).", routeProperties, routeRequired, true, routeExample)
function exports.getRates(options: Object): Object
 local result = call("rates", "calculateProducts", auth(route(options))); local rates = array()
 for _, item in xml.children(result, "", "productList") do table.insert(rates, plain(item)) end
 return {rates = rates}
end
help.functions.getProducts = optionsHelp("List eligible product codes for a route without buying postage. Dates DD/MM/YYYY; weight kg and dimensions cm.", routeProperties, routeRequired, true, routeExample)
function exports.getProducts(options: Object): Object
 local result = call("rates", "getProducts", auth(route(options))); local products = array()
 for _, item in xml.children(result, "", "productList") do table.insert(products, plain(item)) end
 return {products = products}
end
local deliveryProperties = table.clone(routeProperties); deliveryProperties.productCode = stringSchema; deliveryProperties.serviceCode = stringSchema
help.functions.getDeliveryTime = optionsHelp("Estimate delivery date for a product and route; this does not reserve delivery. Dates DD/MM/YYYY. Returns date and provider details.", deliveryProperties, {"senderCountry", "senderPostalCode", "recipientCountry", "recipientPostalCode", "weightKg", "shippingDate", "productCode"}, true, {senderCountry = "FR", senderPostalCode = "75001", recipientCountry = "FR", recipientPostalCode = "69001", weightKg = 1, shippingDate = "11/12/2026", productCode = "01"})
function exports.getDeliveryTime(options: Object): Object
 local args = route(options); args.weight = nil; args.height = nil; args.length = nil; args.width = nil
 args.productCode = text(options.productCode, "productCode"); args.service = options.serviceCode or "0"
 local result = call("rates", "calculateDeliveryTime", args)
 return {date = value(result, "date"), raw = plain(result)}
end
local function points(result: Element): Object
 local found = array(); for _, entry in xml.children(result, "", "listePointRelais") do
  table.insert(found, {id = value(entry, "identifiant"), name = value(entry, "nom"), address = value(entry, "adresse1"), postalCode = value(entry, "codePostal"), city = value(entry, "localite"), countryCode = value(entry, "codePays"), latitude = tonumber(value(entry, "coordGeolocalisationLatitude") or ""), longitude = tonumber(value(entry, "coordGeolocalisationLongitude") or ""), distanceMeters = tonumber(value(entry, "distanceEnMetre") or ""), raw = plain(entry)})
 end; return {points = found, requestId = value(result, "wsRequestId")}
end
help.functions.findPickupPoints = optionsHelp("Find eligible pickup points by address. Weight kg, date DD/MM/YYYY. Limit 1–50 (default 10), radius in km; provider details include opening hours and closures.", {address = stringSchema, postalCode = stringSchema, city = stringSchema, countryCode = stringSchema, productCode = stringSchema, serviceCode = stringSchema, weightKg = {type = "number"}, shippingDate = stringSchema, limit = {type = "integer", minimum = 1, maximum = 50}, radius = {type = "number"}}, {"postalCode", "city", "productCode", "shippingDate"}, true, {postalCode = "75001", city = "Paris", productCode = "86", shippingDate = "11/12/2026"})
function exports.findPickupPoints(options: Object): Object
 local o = object(options, "options", {"address", "postalCode", "city", "countryCode", "productCode", "serviceCode", "weightKg", "shippingDate", "limit", "radius"})
 local limit = o.limit or 10; assert(type(limit) == "number" and limit % 1 == 0 and limit >= 1 and limit <= 50, "limit must be 1–50")
 return points(call("points", "recherchePointChronopostInter", auth({address = o.address or "", zipCode = text(o.postalCode, "postalCode"), city = text(o.city, "city"), countryCode = o.countryCode or "FR", type = "P", productCode = text(o.productCode, "productCode"), service = o.serviceCode or "0", weight = tostring(positive(o.weightKg or 1, "weight")), shippingDate = text(o.shippingDate, "shippingDate"), maxPointChronopost = tostring(limit), maxDistanceSearch = tostring(positive(o.radius or 20, "radius")), holidayTolerant = "0", language = language(), version = "2.0"})))
end
help.functions.getPickupPoint = optionsHelp("Get a pickup point's current address, availability, opening hours and closures before creating its label.", {id = stringSchema, countryCode = stringSchema}, {"id"}, true, {id = "1234P"})
function exports.getPickupPoint(options: Object): Object
 local o = object(options, "options", {"id", "countryCode"})
 return points(call("points", "rechercheDetailPointChronopostInter", auth({identifiant = text(o.id, "id"), countryCode = o.countryCode or "FR", language = language(), version = "2.0"})))
end
help.functions.getPickupConstraints = optionsHelp("Get collection agency cutoff times, activity and collection constraints for an address. Returns agencies[].", {countryCode = stringSchema, postalCode = stringSchema, city = stringSchema}, {"postalCode", "city"}, true, {postalCode = "75001", city = "Paris"})
function exports.getPickupConstraints(options: Object): Object
 local o = object(options, "options", {"countryCode", "postalCode", "city"})
 local result = call("shipping", "rechercherContraintesEnlevementV2", {country = o.countryCode or "FR", zipCode = text(o.postalCode, "postalCode"), city = text(o.city, "city"), bu = "", account = "", password = ""})
 local agencies = array(); for _, entry in xml.children(result, "", "esdContraintesAgence") do table.insert(agencies, plain(entry)) end
 return {agencies = agencies}
end
local addressProperties = {name = stringSchema, companyName = stringSchema, firstName = stringSchema, lastName = stringSchema, name2 = stringSchema, address = stringSchema, address2 = stringSchema, postalCode = stringSchema, city = stringSchema, countryCode = stringSchema, contactName = stringSchema, email = stringSchema, phone = stringSchema, mobilePhone = stringSchema}
local addressSchema = {type = "object", description = "Supply name, companyName or firstName and lastName. companyName is the business address line; the person's name becomes the contact.", properties = addressProperties, required = {"address", "postalCode", "city", "countryCode"}, additionalProperties = false}
local parcelSchema = {type = "object", properties = {weightKg = {type = "number", exclusiveMinimum = 0}, heightCm = {type = "number", exclusiveMinimum = 0}, lengthCm = {type = "number", exclusiveMinimum = 0}, widthCm = {type = "number", exclusiveMinimum = 0}, insuredValue = {type = "number", minimum = 0}, customsValue = {type = "number", minimum = 0}, description = stringSchema, senderReference = stringSchema, customs = wireSchema("customsValue")}, required = {"weightKg", "heightCm", "lengthCm", "widthCm"}, additionalProperties = false}
local shipmentProperties = {sender = addressSchema, recipient = addressSchema, customer = addressSchema, parcels = {type = "array", items = parcelSchema, minItems = 1, maxItems = 50}, productCode = stringSchema, serviceCode = stringSchema, shippingDate = stringSchema, senderReference = stringSchema, recipientReference = stringSchema, pickupPointId = stringSchema, format = {type = "string", enum = {"PDF", "ZPL"}}, path = {type = "string", description = "Session filename for one parcel, or prefix for multiple parcels (-1.pdf, -2.pdf, etc.). Defaults to chronopost-<trackingNumber>.<format>."}, scheduled = wireSchema("scheduledValue"), objectType = {type = "string", enum = {"MAR", "DOC"}}}
local shipmentRequired = {"sender", "recipient", "parcels", "productCode", "shippingDate"}
local shipmentExample = {sender = {name = "Example Store", address = "10 rue de Rivoli", postalCode = "75001", city = "Paris", countryCode = "FR", email = "shipping@example.com", phone = "0140000000"}, recipient = {name = "Alex Martin", address = "8 rue de la République", postalCode = "69001", city = "Lyon", countryCode = "FR", email = "alex@example.com", phone = "0612345678"}, parcels = {{weightKg = 1, heightCm = 10, lengthCm = 20, widthCm = 15}}, productCode = "01", shippingDate = "2026-12-11T12:00:00+01:00", senderReference = "ORDER-1042"}
local function address(input: Object, prefix: string): Object
 local o = object(input, prefix, {"name", "companyName", "firstName", "lastName", "name2", "address", "address2", "postalCode", "city", "countryCode", "contactName", "email", "phone", "mobilePhone"})
 local person = o.name
 if person == nil and (o.firstName ~= nil or o.lastName ~= nil) then
  person = text(o.firstName, prefix .. ".firstName") .. " " .. text(o.lastName, prefix .. ".lastName")
 end
 local name = text(o.companyName or person, prefix .. ".name or companyName or firstName+lastName")
 local r: Object = {}
 r[prefix .. "Name"] = name; r[prefix .. "Name2"] = o.name2 or (if o.companyName then person else nil)
 r[prefix .. "Adress1"] = text(o.address, prefix .. ".address"); r[prefix .. "Adress2"] = o.address2
 r[prefix .. "ZipCode"] = text(o.postalCode, prefix .. ".postalCode"); r[prefix .. "City"] = text(o.city, prefix .. ".city")
 r[prefix .. "Country"] = text(o.countryCode, prefix .. ".countryCode"); r[prefix .. "ContactName"] = o.contactName or person or name
 r[prefix .. "Email"] = o.email; r[prefix .. "Phone"] = o.phone; r[prefix .. "MobilePhone"] = o.mobilePhone; r[prefix .. "PreAlert"] = 0
 if prefix ~= "recipient" then r[prefix .. "Civility"] = "M" end
 return r
end
local function header(): Object return {accountNumber = 0, subAccount = config.sub_account or 0, idEmit = "CHR"} end
local function create(options: Object, returning: boolean): Object
 local o = object(options, "options", {"sender", "recipient", "customer", "parcels", "productCode", "serviceCode", "shippingDate", "senderReference", "recipientReference", "pickupPointId", "format", "path", "scheduled", "objectType"})
 if o.path ~= nil then text(o.path, "path") end
 local date = text(o.shippingDate, "shippingDate")
 assert(string.match(date, "^%d%d%d%d%-%d%d%-%d%dT%d%d:%d%d:%d%d"), "shippingDate must be an ISO 8601 datetime")
 local product = text(o.productCode, "productCode")
 assert(type(o.parcels) == "table" and #o.parcels >= 1 and #o.parcels <= 50, "parcels must contain 1–50 parcels")
 local parcelCount = 0
 for key in o.parcels do
  assert(type(key) == "number" and key % 1 == 0 and key >= 1 and key <= #o.parcels, "parcels must be a dense array")
  parcelCount += 1
 end
 assert(parcelCount == #o.parcels, "parcels must be a dense array")
 local format = o.format or "PDF"; assert(format == "PDF" or format == "ZPL", "format must be PDF or ZPL")
 if returning then
  assert(table.find({"4T", "5Y", "4U"}, product), "supported return productCode values are 4T, 5Y and 4U")
  assert(format == "PDF", "return labels currently support PDF only")
 end
 local service = o.serviceCode or (if returning and product == "5Y" then "6" else "0")
 local parcels, refs, customs = {}, {}, {}
 for i, entry in o.parcels do
  local p = object(entry, "parcel", {"weightKg", "heightCm", "lengthCm", "widthCm", "insuredValue", "customsValue", "description", "senderReference", "customs"})
  parcels[i] = {bulkNumber = tostring(#o.parcels), evtCode = "DC", objectType = o.objectType or "MAR", productCode = product, service = service, shipDate = date, shipHour = tonumber(string.sub(date, 12, 13)), skybillRank = tostring(i), weight = positive(p.weightKg, "weight"), weightUnit = "KGM", height = positive(p.heightCm, "height"), length = positive(p.lengthCm, "length"), width = positive(p.widthCm, "width"), insuredValue = p.insuredValue, insuredCurrency = if p.insuredValue then "EUR" else nil, customsValue = p.customsValue, customsCurrency = if p.customsValue then "EUR" else nil, content1 = p.description, carrier = "1"}
  refs[i] = {shipperRef = p.senderReference or o.senderReference, recipientRef = o.recipientReference, idRelais = o.pickupPointId}
  if p.customs then customs[i] = object(p.customs, "customs") end
 end
 -- Partial per-parcel customs arrays would associate data with the wrong parcel.
 if next(customs) then for i = 1, #o.parcels do assert(customs[i], "provide customs for every parcel or none") end end
 local mode = if returning and product == "4T" and format == "PDF" then "SLT|XML|XML2D|PDF" else format
 local customer = o.customer or (if returning then o.recipient else o.sender)
 local args: Object = {headerValue = header(), shipperValue = {address(o.sender, "shipper")}, customerValue = address(customer, "customer"), recipientValue = {address(o.recipient, "recipient")}, refValue = refs, skybillValue = parcels, skybillParamsValue = {mode = mode, withReservation = 2}, password = "", modeRetour = if returning then "3" else "2", numberOfParcel = #o.parcels, version = "2.0", multiParcel = if #o.parcels == 1 or returning then "N" else "Y", scheduledValue = if o.scheduled then {o.scheduled} else nil, customsValue = if next(customs) then customs else nil}
 local result = call("shipping", "shippingMultiParcelV4", args)
 local shipmentItems, labels = array(), array()
 local seen: {[string]: boolean} = {}
 for _, item in xml.children(result, "", "resultMultiParcelValue") do
  local number = value(item, "skybillNumber")
  if number == nil or number == "" then return failure("createShipment", "Chronopost accepted the request but omitted a tracking number. Check your reference before retrying.") end
  if seen[number] then return failure("createShipment", "Chronopost returned duplicate parcel confirmations. Check your reference before retrying.") end
  seen[number] = true
  local labelData = value(item, "pdfEtiquette")
  local label, labelError = nil, nil
  if labelData and labelData ~= "" then
   local destination = if o.path and #o.parcels > 1 then o.path .. "-" .. tostring(#shipmentItems + 1) .. "." .. string.lower(format) else o.path
   local ok, saved = pcall(function() return save(binaryText(labelData, "label"), number, format, destination) end)
   if ok then label = saved else labelError = "Shipment created; label could not be saved. Use getLabel for this tracking number." end
  end
  if label then table.insert(labels, label) end
  table.insert(shipmentItems, {trackingNumber = number, label = label, labelAvailable = label ~= nil, labelError = labelError})
 end
 if #shipmentItems == 0 then return failure("createShipment", "Chronopost returned no parcel confirmations. Check your reference before retrying.") end
 return {trackingNumber = shipmentItems[1].trackingNumber, shipments = shipmentItems, labels = labels, documents = array(), reservationNumber = value(result, "reservationNumber"), pickupNumber = value(result, "ESDFullNumber") or value(result, "ESDNumber"), pickupDate = value(result, "pickupDate"), complete = #shipmentItems == #o.parcels and #labels == #o.parcels}
end
if houston.allows("shipments:write") then
 help.functions.createShipment = optionsHelp("Create 1–50 parcels and printable PDF/ZPL labels. Each parcel needs weight in kg and dimensions in cm. shippingDate is ISO 8601. Sender/recipient contacts and product eligibility depend on contract. pickupPointId selects a relay. Optional customs uses Chronopost customsValue fields (articlesValue, currency, incoterm, value, eori); scheduled uses scheduledValue fields. Returns trackingNumber, shipments[], labels[], reservationNumber and complete. Missing labels do not undo shipment creation: use getLabel. An interrupted or partial call can already have created parcels; do not blindly retry.", shipmentProperties, shipmentRequired, false, shipmentExample)
 function exports.createShipment(options: Object): Object return create(options, false) end
 local returnExample = table.clone(shipmentExample)
 returnExample.sender = shipmentExample.recipient; returnExample.recipient = shipmentExample.sender; returnExample.productCode = "4T"
 local returnProperties: Object = table.clone(shipmentProperties)
 returnProperties.productCode = {type = "string", enum = {"4T", "5Y", "4U"}}
 returnProperties.format = {type = "string", enum = {"PDF"}}
 help.functions.createReturn = optionsHelp("Create a return shipment and PDF labels for contract-enabled products 4T, 5Y or 4U. Same fields as createShipment, but sender is the person returning goods and recipient is your return address. customer identifies the contract holder and defaults to recipient for returns (sender for outbound shipments); supply it explicitly for a separate returns warehouse. Addresses are not swapped automatically. Product 5Y defaults serviceCode to 6. Returns shipment confirmations and labels; do not blindly retry ambiguous writes.", returnProperties, shipmentRequired, false, returnExample)
 function exports.createReturn(options: Object): Object return create(options, true) end
 help.functions.cancelShipment = idHelp("Cancel a shipment before Chronopost has taken charge. Carrier refusal raises an error. Returns cancelled=true only after errorCode=0, plus the carrier statusCode. This does not guarantee a refund.", "trackingNumber", "XY123456789FR")
 help.functions.cancelShipment.annotations.readOnlyHint = false
 help.functions.cancelShipment.annotations.destructiveHint = true
 function exports.cancelShipment(trackingNumber: string): Object
  local result = call("tracking", "cancelSkybill", auth({language = language(), skybillNumber = text(trackingNumber, "trackingNumber")}))
  return {trackingNumber = trackingNumber, cancelled = true, statusCode = value(result, "statusCode")}
 end
end
if houston.allows("pickups:write") then
 help.functions.bookPickup = optionsHelp("Book a national collection (creerEnlevementNational). retrievalDateTime/closingDateTime are ISO 8601. orderer, address, parcels and options use documented Chronopost donneurDOrdre, adresseEnlevementV3, particularitesEsd and options fields respectively (French names retained). Returns pickupNumber and provider details. May incur collection charges. International collection and recurring collection schedules are not covered.", {retrievalDateTime = stringSchema, closingDateTime = stringSchema, orderer = wireSchema("donneurDOrdre"), address = wireSchema("adresseEnlevementV3"), parcels = wireSchema("particularitesEsd"), senderReference = stringSchema, contents = stringSchema, options = wireSchema("options")}, {"retrievalDateTime", "closingDateTime", "orderer", "address", "parcels", "senderReference"}, false, {retrievalDateTime = "2026-12-11T14:00:00+01:00", closingDateTime = "2026-12-11T17:00:00+01:00", orderer = {raisonSociale = "Example Store", codePostal = "75001", ville = "Paris", codePays = "FR", telephone = "0140000000"}, address = {raisonSociale = "Example Store", numeroVoie = "10 rue de Rivoli", codePostal = "75001", ville = "Paris", codePays = "FR", telephone = "0140000000", porteAPorte = true}, parcels = {nombreEnvois = 1, poids = 1, hauteur = 10, largeur = 15, longueur = 20, etudeDeFaisabilite = false, grosVolume = false}, senderReference = "COLLECT-1042"})
 function exports.bookPickup(options: Object): Object
  local o = object(options, "options", {"retrievalDateTime", "closingDateTime", "orderer", "address", "parcels", "senderReference", "contents", "options"})
  local result = call("shipping", "creerEnlevementNational", {headerValue = header(), password = "", datePassage = text(o.retrievalDateTime, "retrievalDateTime"), datePassageFermeture = text(o.closingDateTime, "closingDateTime"), donneurDOrdre = object(o.orderer, "orderer"), adresseEnlevement = object(o.address, "address"), particulartiesEsd = object(o.parcels, "parcels"), referenceEsdClient = text(o.senderReference, "reference"), contenu = o.contents, options = o.options or {aviserSurRealisation = false, chezUnTiers = false, envoyerLtParMail = false, LTaImprimerParChronopost = false}, locale = language()})
  local info = field(result, "infoEnlevement"); local number = value(info, "numeroUniqueESD")
  if not number or number == "" then return failure("bookPickup", "Chronopost omitted the collection confirmation; check before retrying") end
  return {pickupNumber = number, raw = if info then plain(info) else {}}
 end
 help.functions.cancelPickup = idHelp("Cancel a collection by its ESD number. Each carrier result is inspected; a rejected cancellation raises an error. Does not cancel shipment labels.", "pickupNumber", "12345678")
 help.functions.cancelPickup.annotations.readOnlyHint = false; help.functions.cancelPickup.annotations.destructiveHint = true
 function exports.cancelPickup(pickupNumber: string): Object
  local result = call("shipping", "annulerEnlevementsV2", auth({locale = language(), esdNumber = {text(pickupNumber, "pickupNumber")}, version = "2.0"}))
  local statuses = xml.children(result, "", "statut")
  if #statuses ~= 1 or value(statuses[1], "numeroESD") ~= pickupNumber or value(statuses[1], "codeErreur") ~= "0" then return failure("cancelPickup", "Chronopost did not confirm this collection cancellation") end
  return {pickupNumber = pickupNumber, cancelled = true}
 end
end
return exports
