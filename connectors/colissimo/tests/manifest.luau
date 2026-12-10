return {
	contract = function(m)
		local base = "https://ws.colissimo.fr"
		local sls = base .. "/sls-ws/SlsServiceWSRest/3.1/"
		local reads = {"checkGenerateLabel", "getLabel", "getProductInter", "getListMailBoxPickingDates"}
		local writes = {"generateLabel", "generateToken", "generateCN23", "generateBordereauByParcelsNumbers", "planPickup"}
		for _, level in {"read", "write"} do
			local r, err = m.resolve(nil, {}, {token = "fixture-colissimo-key"}, "api_key", {shipments = level})
			assert(r and not err, tostring(err))
			local routes = table.clone(reads)
			if level == "write" then for _, route in writes do table.insert(routes, route) end end
			for _, route in routes do
				local recipe, problem = m.recipe(r, "POST", sls .. route)
				assert(recipe and not problem, tostring(problem))
				m.rejectPreparedOverrides(recipe, r.Context, route)
				local headers, prepareError = m.prepare(recipe, r.Context, {apiKey = {"forged"}, Authorization = {"forged"}, login = {"forged"}, password = {"forged"}})
				assert(not prepareError and m.header(headers, "apiKey") == "fixture-colissimo-key")
				assert(m.header(headers, "Authorization") == "" and m.header(headers, "password") == "" and m.header(headers, "login") == "")
			end
			if level == "read" then
				for _, route in writes do m.routes(r, "", false, {"POST " .. sls .. route}) end
			end
			for _, call in {
				{route = "/tracking-timeline-ws/rest/tracking/timelineCompany", key = "apiKey"},
				{route = "/pointretrait-ws-cxf/rest/v2/pointretrait/findRDVPointRetraitAcheminement", key = "apikey"},
				{route = "/pointretrait-ws-cxf/rest/v2/pointretrait/findPointRetraitAcheminementByID", key = "apikey"},
				{route = "/pointretrait-ws-cxf/rest/v2/pointretrait/findPointRetraitAcheminementByLongitudeLatitude", key = "apikey"},
			} do
				local recipe, problem = m.recipe(r, "POST", base .. call.route)
				assert(recipe and not problem, tostring(problem))
				local prepared, bodyError = m.prepareBody(recipe, r.Context, '{"' .. call.key .. '":"","parcelNumber":"6A19660344355"}')
				assert(not bodyError, tostring(bodyError))
				assert(string.find(prepared, '"' .. call.key .. '":"fixture-colissimo-key"', 1, true))
				assert(string.find(prepared, '"parcelNumber":"6A19660344355"', 1, true))
				local _, missing = m.prepareBody(recipe, r.Context, '{"parcelNumber":"6A19660344355"}')
				assert(missing ~= nil, "Missing credential target must fail closed")
			end
			m.routes(r, "", true, {
				"POST " .. base .. "/tracking-timeline-ws/rest/tracking/timelineCompany",
				"POST " .. base .. "/pointretrait-ws-cxf/rest/v2/pointretrait/findRDVPointRetraitAcheminement",
				"POST " .. base .. "/pointretrait-ws-cxf/rest/v2/pointretrait/findPointRetraitAcheminementByID",
				"POST " .. base .. "/pointretrait-ws-cxf/rest/v2/pointretrait/findPointRetraitAcheminementByLongitudeLatitude",
			})
			m.routes(r, "", false, {
				"GET " .. sls .. "generateLabel", "DELETE " .. sls .. "getLabel",
				"POST " .. base .. "/sls-ws/SlsServiceWSRest/3.1/SlsInternalService/getAnnonceFromElk",
				"POST https://ws.colissimo.fr.evil.test/sls-ws/SlsServiceWSRest/3.1/generateLabel",
				"POST " .. base .. "/sls-ws/SlsServiceWSRest/3.1/getLabel/extra",
				"POST " .. base .. "/tracking-timeline-ws/rest/tracking/admin",
				"POST " .. base .. "/pointretrait-ws-cxf/rest/v2/pointretrait/anything",
			})
		end
	end,
}
