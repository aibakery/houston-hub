-- Bump's provider protocol stays behind the account's domain operations.
local mcp = require("lib/mcp.luau")
type Object = {[string]: any}

local function object(value: any, label: string): Object
	assert(type(value) == "table", label .. " must be an object")
	for key in value do assert(type(key) == "string", label .. " must have named fields") end
	assert(next(value) ~= nil or json.encode(value) == "{}", label .. " must be an object, not an array")
	return value
end

local person = {type = "string", minLength = 1, description = "Friend name or decimal user ID. Omit for yourself unless the operation describes a broader default."}
local uid = {type = "string", pattern = "^[0-9]+$", description = "Exact user_uid from a previous result; keep IDs as strings."}
local text = {type = "string", minLength = 1}
local query = {type = "string"}
local boolean = {type = "boolean"}
local offset = {type = "integer", minimum = 0, maximum = 4294967295}
local positive = {type = "integer", minimum = 1, maximum = 4294967295}
local limit20 = {type = "integer", minimum = 1, maximum = 20}
local limit50 = {type = "integer", minimum = 1, maximum = 50}
local date = {type = "string", pattern = "^[0-9][0-9][0-9][0-9][-][0-9][0-9][-][0-9][0-9]$"}
local target = {person = person, user_uid = uid}
local dataSchema = {type = "object", additionalProperties = true}
local readOnly = {readOnlyHint = true, destructiveHint = false, idempotentHint = true, openWorldHint = true}

local function input(properties: Object, example: Object): Object
	return {type = "object", properties = {options = {type = "object", properties = properties, additionalProperties = false}}, additionalProperties = false, examples = {{options = example}}}
end

local function call(name: string, options: Object?, contract: Object): Object
	local params: Object = if options == nil then {} else object(options, "options")
	for key, value in params do
		local field = contract.inputSchema.properties.options.properties[key]
		assert(field ~= nil, "Unknown Bump option: " .. key)
		if field.type == "integer" or field.type == "number" then
			assert(type(value) == "number" and value == value and math.abs(value) < math.huge, key .. " must be a finite number")
			assert(field.type ~= "integer" or value == math.floor(value), key .. " must be an integer")
			assert(field.minimum == nil or value >= field.minimum, key .. " is below its minimum")
			assert(field.maximum == nil or value <= field.maximum, key .. " exceeds its maximum")
		else
			assert(type(value) == field.type, key .. " must be a " .. field.type)
			if field.type == "string" then
				assert(field.minLength == nil or #value >= field.minLength, key .. " must not be empty")
				assert(field.pattern == nil or string.match(value, field.pattern) ~= nil, key .. " has an invalid format")
			end
		end
	end
	return mcp.withSession("https://mcp-beta.amo.co/mcp", function(client)
		local result = object(client.request("tools/call", {name = name, arguments = params}), "Bump response")
		assert(result.isError == nil or type(result.isError) == "boolean", "Invalid Bump error status")
		if result.isError then
			local detail = "Request rejected"
			if type(result.content) == "table" then
				for _, block in result.content do
					if type(block) == "table" and block.type == "text" and type(block.text) == "string" then detail = string.sub(block.text, 1, 1024); break end
				end
			end
			error("Bump: " .. detail)
		end
		if result.structuredContent ~= nil then return object(result.structuredContent, "Bump data") end
		-- Older provider responses encode the same data as one JSON text block.
		assert(type(result.content) == "table" and #result.content == 1, "Bump returned no structured data")
		local block = result.content[1]
		assert(type(block) == "table" and block.type == "text" and type(block.text) == "string", "Bump returned unsupported data")
		return object(json.decode(block.text), "Bump data")
	end)
end

local help = {
	text = [[Read your and your friends' location information, profiles, places, and activity from Bump. Use listFriends to find user_uid values, getProfile for background, and getLiveStatus for current location. All operations are read-only and return completed data without await. Bump's sharing rules determine what is visible; missing or stale locations must not be treated as current positions. Keep user_uid values as strings. Result fields retain Bump's names; optional values may be null. Provider failures raise errors.]],
	functions = {} :: {[string]: any},
}
local exports: {[string]: any} = {help = help}

help.functions.listFriends = {
	description = [[Lists your direct friends with display_name and user_uid. Returns {friends, returned_count, total_friend_count}. Filter query by name substring, best_friends_only by interaction score, or include_self to include yourself. limit defaults to 100, maximum 500. Bump provides no offset for this directory; returned_count can be less than total_friend_count.]],
	args = {"options"}, inputSchema = input({query = query, best_friends_only = boolean, include_self = boolean, limit = {type = "integer", minimum = 1, maximum = 500}}, {limit = 20}),
	outputSchema = {type = "object", properties = {friends = {type = "array", items = dataSchema}, returned_count = {type = "integer"}, total_friend_count = {type = "integer"}}, required = {"friends", "returned_count", "total_friend_count"}, additionalProperties = true}, annotations = readOnly,
}
function exports.listFriends(options: Object?): Object
	local result = call("bump_friends_friends", options, help.functions.listFriends)
	assert(type(result.friends) == "table" and (#result.friends > 0 or json.encode(result.friends) == "[]"), "Bump friends must be an array")
	for key, friend in result.friends do
		assert(type(key) == "number" and key >= 1 and key <= #result.friends and key == math.floor(key), "Bump friends must be a dense array")
		assert(type(object(friend, "Bump friend").user_uid) == "string", "Bump friend is missing user_uid")
	end
	assert(type(result.returned_count) == "number" and result.returned_count == #result.friends, "Bump friend count does not match results")
	assert(type(result.total_friend_count) == "number" and result.total_friend_count >= 0 and result.total_friend_count == math.floor(result.total_friend_count), "Invalid Bump total friend count")
	return result
end

help.functions.getProfile = {
	description = [[Gets your profile, or a friend's using person or user_uid. Returns person (including user_uid and display_name), avatar_url, home/city/country and travel/work/school context when available. Ambiguous names return candidates instead of a resolved person; select an exact user_uid before continuing. Use getLiveStatus for current location.]],
	args = {"options"}, inputSchema = input(target, {}), outputSchema = dataSchema, annotations = readOnly,
}
function exports.getProfile(options: Object?): Object
	return call("bump_friends_friend_info", options, help.functions.getProfile)
end

help.functions.getLiveStatus = {
	description = [[Gets your latest location and activity, or a friend's using person or user_uid. Returns person, coordinates (latitude, longitude, radius_meters), city, place, activity, battery_level, music and freshness fields such as received_at and position_updated_ago_seconds when available. Respect location sharing and freshness; music may remain visible while location is hidden.]],
	args = {"options"}, inputSchema = input(target, {}), outputSchema = dataSchema, annotations = readOnly,
}
function exports.getLiveStatus(options: Object?): Object
	return call("bump_friends_live_status", options, help.functions.getLiveStatus)
end

help.functions.listGatherings = {
	description = [[Lists live friend clusters, including centers and member coordinates when shared. Pass person/user_uid to find nearby friends; add other_person/other_user_uid to check whether a pair seems together. Nearby radius_meters is 50–10000 (default 500); limit is 1–20 (default 10). Returns Bump's gatherings or pair/nearby result and summary; proximity is an estimate.]],
	args = {"options"}, inputSchema = input({person = person, user_uid = uid, other_person = person, other_user_uid = uid, radius_meters = {type = "number", minimum = 50, maximum = 10000}, limit = limit20}, {limit = 5}), outputSchema = dataSchema, annotations = readOnly,
}
function exports.listGatherings(options: Object?): Object
	return call("bump_friends_gatherings", options, help.functions.listGatherings)
end

help.functions.listMapStories = {
	description = [[Lists recent travel, visits and encounters, newest first. Omit person/user_uid for the whole visible feed. In page mode limit is 1–100 (default 20); pass next_offset from the result as offset only when older stories are needed. oldest_story_at describes coverage. days (1–30) requests a capped digest for that trailing window and ignores offset/limit; a capped digest is highlights, not an exhaustive history. Returns the feed and its summary/pagination fields.]],
	args = {"options"}, inputSchema = input({person = person, user_uid = uid, offset = offset, limit = {type = "integer", minimum = 1, maximum = 100}, days = {type = "integer", minimum = 1, maximum = 30}}, {days = 7}), outputSchema = dataSchema, annotations = readOnly,
}
function exports.listMapStories(options: Object?): Object
	return call("bump_friends_map_stories", options, help.functions.listMapStories)
end

help.functions.listPlaces = {
	description = [[Lists visited and wishlisted places for yourself or a friend (person/user_uid), including Bump's place records and summary. query filters names. limit is 1–50 (default 10); offset defaults to 0. Request pages explicitly, advancing offset by the number returned and stopping on a short page. Use getPlaceVisits for visit timestamps.]],
	args = {"options"}, inputSchema = input({person = person, user_uid = uid, query = query, offset = offset, limit = limit50}, {limit = 10}), outputSchema = dataSchema, annotations = readOnly,
}
function exports.listPlaces(options: Object?): Object
	return call("bump_friends_places", options, help.functions.listPlaces)
end

help.functions.searchPlaces = {
	description = [[Searches places by query, category and location with friends' visits and wishlist signals. Omit location to search near yourself, or pass person/user_uid to search near a friend. Omit query for popular places. Set place to a name or PP-… ID for one place's full details in result.detail. radius defaults to 5000 meters; limit is 1–20 (default 10). Returns Bump's search results or detail object.]],
	args = {"options"}, inputSchema = input({person = person, user_uid = uid, query = query, category = text, location = text, place = text, radius = positive, limit = limit20}, {query = "cafe", location = "Paris", limit = 5}), outputSchema = dataSchema, annotations = readOnly,
}
function exports.searchPlaces(options: Object?): Object
	return call("bump_friends_place_search", options, help.functions.searchPlaces)
end

help.functions.getPlaceVisits = {
	description = [[Gets visit timestamps, total visit count and time spent for place, optionally for person/user_uid. Without place, returns your own untagged visits from the last seven days and candidate places; this mode ignores person. limit is 1–50 (default 10), offset defaults to 0. Page explicitly by advancing offset by returned visits, stopping on a short page.]],
	args = {"options"}, inputSchema = input({person = person, user_uid = uid, place = text, offset = offset, limit = limit50}, {limit = 10}), outputSchema = dataSchema, annotations = readOnly,
}
function exports.getPlaceVisits(options: Object?): Object
	return call("bump_friends_place_visits", options, help.functions.getPlaceVisits)
end

help.functions.getPlaceRecommendations = {
	description = [[Returns places you have not visited, ranked from friends' visits and social signals. Supports person/user_uid, category and free-text location. limit is 1–20 (default 10). Returns Bump's recommendations with their social context; results are suggestions, not a complete place directory.]],
	args = {"options"}, inputSchema = input({person = person, user_uid = uid, category = text, location = text, limit = limit20}, {limit = 5}), outputSchema = dataSchema, annotations = readOnly,
}
function exports.getPlaceRecommendations(options: Object?): Object
	return call("bump_friends_place_recommendations", options, help.functions.getPlaceRecommendations)
end

help.functions.getRoutines = {
	description = [[Summarizes habitual places from frequent and recent visits for yourself or person/user_uid. limit bounds returned places. Returns Bump's routine/place summary, which describes observed visits and is not a guaranteed schedule.]],
	args = {"options"}, inputSchema = input({person = person, user_uid = uid, limit = positive}, {limit = 5}), outputSchema = dataSchema, annotations = readOnly,
}
function exports.getRoutines(options: Object?): Object
	return call("bump_friends_routines", options, help.functions.getRoutines)
end

help.functions.getSleep = {
	description = [[Gets estimated sleep states across visible friends, or a specific person/user_uid (use your ID for yourself). nights (1–90) requests history_entries and per-person stats; include_nights=false keeps stats only. start_date/end_date filter history using YYYY-MM-DD; limit bounds real-time entries. Exclude records marked excluded_from_comparison from comparisons. Sleep is inferred, not medical data.]],
	args = {"options"}, inputSchema = input({person = person, user_uid = uid, limit = positive, nights = {type = "integer", minimum = 1, maximum = 90}, include_nights = boolean, start_date = date, end_date = date}, {limit = 5}), outputSchema = dataSchema, annotations = readOnly,
}
function exports.getSleep(options: Object?): Object
	return call("bump_friends_sleep", options, help.functions.getSleep)
end

help.functions.getTimeTogether = {
	description = [[Analyzes overlapping place visits. Omit people to rank friends by time together; pass person/user_uid to compare against yourself, or add other_person/other_user_uid for a pair. days is 1–90 (default 30); ranking limit is 1–20 (default 5). Pair results also contain shared_saved_places independent of the time window. Returns estimated time-together analysis.]],
	args = {"options"}, inputSchema = input({person = person, user_uid = uid, other_person = person, other_user_uid = uid, days = {type = "integer", minimum = 1, maximum = 90}, limit = limit20}, {days = 7, limit = 5}), outputSchema = dataSchema, annotations = readOnly,
}
function exports.getTimeTogether(options: Object?): Object
	return call("bump_friends_time_together", options, help.functions.getTimeTogether)
end

help.functions.listExploredZones = {
	description = [[Lists countries and regions explored on the scratchmap by yourself or person/user_uid. Returns Bump's explored-zone records. limit bounds a page and offset skips zones; request additional pages explicitly and stop on a short page.]],
	args = {"options"}, inputSchema = input({person = person, user_uid = uid, limit = positive, offset = offset}, {limit = 10, offset = 0}), outputSchema = dataSchema, annotations = readOnly,
}
function exports.listExploredZones(options: Object?): Object
	return call("bump_friends_footprint_explored", options, help.functions.listExploredZones)
end

help.functions.getZoneStatus = {
	description = [[Gets scratchmap progress and friend leaderboard for zone, with optional city/country disambiguation and person/user_uid. Omit zone and provide scope (city/region) to list available zone names, optionally filtered by query. Returns visited/total cells, percentage and leaderboard in zone mode, or zone listings. limit bounds leaderboard entries; start is its zero-based rank offset.]],
	args = {"options"}, inputSchema = {
		type = "object", required = {"options"}, additionalProperties = false,
		properties = {options = {
			type = "object", additionalProperties = false,
			properties = {person = person, user_uid = uid, zone = text, scope = text, city = text, country = text, query = query, limit = positive, start = offset},
			anyOf = {{required = {"zone"}}, {required = {"scope"}}},
		}}, examples = {{options = {scope = "Paris", limit = 10}}},
	}, outputSchema = dataSchema, annotations = readOnly,
}
function exports.getZoneStatus(options: Object): Object
	object(options, "options")
	assert(options.zone ~= nil or options.scope ~= nil, "zone or scope is required")
	return call("bump_friends_footprint_zone_status", options, help.functions.getZoneStatus)
end

return exports
