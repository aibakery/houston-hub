return {
	contract = function(m)
		local trackingFunctions = {"trackShipment", "findPickupPoints", "findPostalCodes", "getStatusDescription"}
		local shippingFunctions = {"createShipment", "createReturn", "downloadLabel"}
		for _, tracking in {false, true} do
			for _, shipping in {false, true} do
				local access = {tracking = if tracking then "read" else "none", shipments = if shipping then "write" else "none"}
				local config, auth = {}, {}
				if tracking then config.api1_customer = "TEST1234"; auth.api1_key = "fixture-key" end
				if shipping then config.api2_customer = "CUSTOMER"; auth.api2_login = "fixture-login"; auth.api2_password = "fixture-password" end
				local draft, draftErr = m.draft({}, {}, {}, "carrier", access)
				assert(draft and not draftErr, tostring(draftErr))
				local fields = {}
				for _, field in draft.ConnectionFields do fields[field.name] = true end
				for _, name in {"api1_customer", "api1_key", "api1_help", "language", "tracking_help"} do
					assert((fields[name] == true) == tracking, name .. " visibility must follow tracking access")
				end
				for _, name in {"api2_customer", "api2_login", "api2_password", "api2_help", "environment", "culture", "shipping_help"} do
					assert((fields[name] == true) == shipping, name .. " visibility must follow shipment access")
				end
				local connection, err = m.resolve({}, config, auth, "carrier", access)
				if not tracking and not shipping then
					assert(err ~= nil, "a connection with no enabled capability must not be saved")
					continue
				end
				assert(connection and not err, tostring(err))
				for name in auth do
					local missing = table.clone(auth)
					missing[name] = nil
					local _, missingErr = m.resolve({}, config, missing, "carrier", access)
					assert(missingErr ~= nil, name .. " is required when its capability is enabled")
				end
				for name in config do
					local missing = table.clone(config)
					missing[name] = nil
					local _, missingErr = m.resolve({}, missing, auth, "carrier", access)
					assert(missingErr ~= nil, name .. " is required when its capability is enabled")
				end
				-- Saved inputs for a capability that is turned off must leave the resolved context.
				local reduced, reducedErr = m.resolve({}, {api1_customer = "TEST1234", api2_customer = "CUSTOMER"}, {api1_key = "fixture-key", api2_login = "fixture-login", api2_password = "fixture-password"}, "carrier", access)
				assert(reduced and not reducedErr, tostring(reducedErr))
				assert((reduced.Context.Config.api1_customer ~= nil) == tracking)
				assert((reduced.Context.Auth.carrier.api1_key ~= nil) == tracking)
				assert((reduced.Context.Config.api2_customer ~= nil) == shipping)
				assert((reduced.Context.Auth.carrier.api2_login ~= nil) == shipping)
				assert((reduced.Context.Auth.carrier.api2_password ~= nil) == shipping)
				for _, method in {"WSI2_TracingColisDetaille", "WSI4_PointRelais_Recherche", "WSI2_RechercheCP", "WSI2_STAT_Label"} do
					local _, denied = m.recipe(connection, "POST", "https://api.mondialrelay.com/WebService.asmx", {SOAPAction = {"http://www.mondialrelay.fr/webservice/" .. method}})
					assert((denied == nil) == tracking, method .. " must follow tracking access")
				end
				local _, shipmentDenied = m.recipe(connection, "POST", "https://connect-api.mondialrelay.com/api/shipment")
				local _, labelDenied = m.recipe(connection, "GET", "https://connect.mondialrelay.com/TEST/etiquette/GetStickersExpeditionsAnonyme?crc=synthetic")
				assert((shipmentDenied == nil) == shipping and (labelDenied == nil) == shipping)
				local result, exportErr = m.exports(connection.PublicConfig, "carrier", nil, nil, access)
				assert(result and not exportErr and result.type == "result", tostring(exportErr or (result and result.error)))
				local expected = m.concat(if tracking then trackingFunctions else {}, if shipping then shippingFunctions else {})
				m.sortedEqual(expected, result.exports)
			end
		end
	end,
}
