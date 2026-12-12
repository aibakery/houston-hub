return {
	scenario = {publisher = {}, config = {}, auth_method = "api_key", auth_config = {token = "fixture-colissimo-key"}},
	access = {shipments = "read"},
	configure = function()
		http = {request = function() error("Read-only discovery must not make HTTP calls") end}
	end,
	run = function(c)
		for _, name in {"createShipment", "createReturn", "generateReturnCode", "createManifest", "generateCustomsDocument", "bookPickup"} do assert(c[name] == nil) end
		for _, name in {"validateShipment", "getLabel", "getDeliveryOptions", "getPickupDates", "findPickupPoints", "getPickupPoint", "trackShipment"} do assert(type(c[name]) == "function") end
	end,
}
