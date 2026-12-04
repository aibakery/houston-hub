-- Provider names and options follow Bump's authenticated December 2026 contract;
-- every returned person, ID and location below is synthetic.
return {
	scenario = {publisher = {client_id = "fixture-client"}, config = {}, auth_method = "oauth", auth_config = {}},
	configure = function()
		requests = {}
		payload = '{}'
		http = {request = function(req)
			assert(req.url == "https://mcp-beta.amo.co/mcp")
			for key in req.headers do assert(string.lower(key) ~= "authorization", "bearer token belongs in native injection") end
			if req.method == "DELETE" then return fixture.operation({statusCode = 204, headers = {}, body = fixture.reader("")}) end
			local message = json.decode(req.body)
			if message.method == "initialize" then
				return fixture.operation({statusCode = 200, headers = {["content-type"] = {"application/json"}, ["mcp-session-id"] = {"fixture-session"}}, body = fixture.reader(json.encode({jsonrpc = "2.0", id = message.id, result = {protocolVersion = "2025-06-18", capabilities = {tools = {}}, serverInfo = {name = "synthetic", version = "1"}}}))})
			elseif message.method == "notifications/initialized" then
				return fixture.operation({statusCode = 202, headers = {}, body = fixture.reader("")})
			end
			table.insert(requests, message)
			return fixture.operation({statusCode = 200, headers = {["content-type"] = {"application/json"}}, body = fixture.reader(json.encode({jsonrpc = "2.0", id = message.id, result = json.decode(payload)}))})
		end}
	end,
	run = function(bump)
		assert(#requests == 0, "loading and discovering exports must not contact Bump")
		local function data(value)
			payload = json.encode({content = {{type = "text", text = "Provider summary"}}, structuredContent = value, isError = false})
		end
		local function requested(name, args)
			local request = requests[#requests]
			assert(request.method == "tools/call" and request.params.name == name)
			assert(json.encode(request.params.arguments) == json.encode(args))
		end
		data({friends = {{user_uid = "18446744073709551610", display_name = "Fixture Friend"}}, returned_count = 1, total_friend_count = 3})
		local friends = fixture.example("listFriends")
		assert(friends.friends[1].user_uid == "18446744073709551610" and friends.total_friend_count == 3)
		requested("bump_friends_friends", {limit = 20})
		local options = {query = "Fixture", best_friends_only = true, include_self = false, limit = 1}
		bump.listFriends(options)
		requested("bump_friends_friends", options)
		assert(options.query == "Fixture" and options.include_self == false)
		data({friends = json.decode("[]"), returned_count = 0, total_friend_count = 3})
		assert(json.encode(bump.listFriends().friends) == "[]")
		requested("bump_friends_friends", {})

		data({person = {user_uid = "123", display_name = "Synthetic"}, home = json.decode("null"), candidates = json.decode("[]")})
		assert(fixture.example("getProfile").person.user_uid == "123")
		requested("bump_friends_friend_info", {})
		local profile = bump.getProfile({user_uid = "18446744073709551610"})
		requested("bump_friends_friend_info", {user_uid = "18446744073709551610"})
		assert(profile.home == json.decode("null") and json.encode(profile.candidates) == "[]")
		data({candidates = {{user_uid = "123"}, {user_uid = "456"}}})
		assert(#bump.getProfile({person = "Alex"}).candidates == 2, "ambiguous identities must stay unresolved")

		data({person = {user_uid = "123"}, coordinates = {latitude = 1.25, longitude = 2.5}, position_updated_ago_seconds = 600, music = json.decode("null")})
		local status = fixture.example("getLiveStatus")
		assert(status.coordinates.latitude == 1.25 and status.position_updated_ago_seconds == 600)
		requested("bump_friends_live_status", {})
		-- Text-only JSON is supported, and hidden locations stay absent.
		payload = json.encode({content = {{type = "text", text = '{"location_shared":false,"music":null}'}}})
		local hidden = bump.getLiveStatus({person = "Alex"})
		assert(hidden.location_shared == false and hidden.coordinates == nil and hidden.music == json.decode("null"))
		requested("bump_friends_live_status", {person = "Alex"})

		for _, case in {
			{"listGatherings", "bump_friends_gatherings", {limit = 5}},
			{"listMapStories", "bump_friends_map_stories", {days = 7}},
			{"listPlaces", "bump_friends_places", {limit = 10}},
			{"searchPlaces", "bump_friends_place_search", {query = "cafe", location = "Paris", limit = 5}},
			{"getPlaceVisits", "bump_friends_place_visits", {limit = 10}},
			{"getPlaceRecommendations", "bump_friends_place_recommendations", {limit = 5}},
			{"getRoutines", "bump_friends_routines", {limit = 5}},
			{"getSleep", "bump_friends_sleep", {limit = 5}},
			{"getTimeTogether", "bump_friends_time_together", {days = 7, limit = 5}},
			{"listExploredZones", "bump_friends_footprint_explored", {limit = 10, offset = 0}},
			{"getZoneStatus", "bump_friends_footprint_zone_status", {scope = "Paris", limit = 10}},
		} do
			data({summary = "Synthetic result", items = json.decode("[]")})
			local result = fixture.example(case[1])
			requested(case[2], case[3])
			assert(result.summary == "Synthetic result" and json.encode(result.items) == "[]")
		end
		data({next_offset = 40, oldest_story_at = "2026-12-01T00:00:00Z"})
		local before = #requests
		local page = bump.listMapStories({offset = 20, limit = 20, user_uid = "123"})
		assert(page.next_offset == 40 and #requests == before + 1, "paging must remain explicit")
		requested("bump_friends_map_stories", {offset = 20, limit = 20, user_uid = "123"})
		bump.listPlaces({offset = 10, limit = 10})
		requested("bump_friends_places", {offset = 10, limit = 10})
		bump.getSleep({nights = 7, include_nights = false, start_date = "2026-12-01"})
		requested("bump_friends_sleep", {nights = 7, include_nights = false, start_date = "2026-12-01"})

		payload = '{"content":[{"type":"text","text":"Location is not shared"}],"structuredContent":{"coordinates":{"latitude":1}},"isError":true}'
		before = #requests
		local ok, err = pcall(bump.getLiveStatus, {person = "Alex"})
		assert(not ok and string.find(tostring(err), "Location is not shared", 1, true), "provider failures must raise actionable errors")
		assert(#requests == before + 1, "failed requests must not be replayed")
		local function rejects(fn)
			local count = #requests
			assert(not pcall(fn) and #requests == count, "invalid input reached the provider")
		end
		rejects(function() bump.listFriends({cursor = "unsupported"}) end)
		rejects(function() bump.listFriends({limit = 501}) end)
		rejects(function() bump.listFriends({limit = 1.5}) end)
		rejects(function() bump.listFriends({include_self = "yes"}) end)
		rejects(function() bump.getProfile({user_uid = 123}) end)
		rejects(function() bump.getProfile({user_uid = "12x"}) end)
		rejects(function() bump.getProfile({person = ""}) end)
		rejects(function() bump.getProfile(json.decode("[]")) end)
		rejects(function() bump.listGatherings({radius_meters = 0 / 0}) end)
		rejects(function() bump.listMapStories({days = 31}) end)
		rejects(function() bump.listPlaces({offset = -1}) end)
		rejects(function() bump.getSleep({nights = 91}) end)
		rejects(function() bump.getSleep({start_date = "2026/12/01"}) end)
		rejects(function() bump.getZoneStatus({}) end)
		for _, invalid in {'{}', '{"content":{}}', '{"content":[{"type":"image","data":"AQID"}]}', '{"content":[{"type":"text","text":"not JSON"}]}', '{"structuredContent":[]}', '{"structuredContent":{},"isError":"false"}'} do
			payload = invalid
			assert(not pcall(bump.getProfile), "malformed data must not look like success")
		end
		data({friends = {}, returned_count = 0, total_friend_count = 0})
		assert(not pcall(bump.listFriends), "friends must be an array")
		data({friends = {{user_uid = 123}}, returned_count = 1, total_friend_count = 1})
		assert(not pcall(bump.listFriends), "numeric IDs lose precision")
	end,
}
