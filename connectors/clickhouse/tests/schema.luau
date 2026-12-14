local function metadata(tableName, position, columnName, comment)
	return {
		table_name = tableName, table_comment = comment or "Documented measure", table_comment_truncated = 0,
		column_position = position, column_name = columnName, column_type = if position == 0 then "" else "UInt64",
		column_type_truncated = 0, column_comment = if position == 0 then "" else "Counted items", column_comment_truncated = 0,
	}
end

return {
	scenario = {publisher = {}, auth_method = "", auth_config = {}, config = {host = "db.example.com", database = "app", username = "reader", password = "fixture-password"}},
	access = {data = "read"},
	configure = function()
		requests = {}
		response = {columns = {}, rows = {}, truncated = false}
		clickhouse = {query = function(request)
			table.insert(requests, request)
			return fixture.operation(response)
		end}
	end,
	run = function(exports)
		assert(exports.execute == nil)
		response.rows = {metadata("events", 1, "visits"), metadata("events", 2, "users"), metadata("other", 1, "id", "")}
		local result = fixture.example("schema")
		assert(#result.tables == 2 and not result.truncated and result.next == nil)
		assert(result.tables[1].name == "events" and result.tables[1].comment == "Documented measure")
		assert(#result.tables[1].columns == 2 and result.tables[1].columns[2].position == 2)
		assert(result.tables[1].columns[1].name == "visits" and result.tables[1].columns[1].type == "UInt64")
		assert(result.tables[1].columns[1].comment == "Counted items" and not result.tables[1].commentTruncated)
		assert(result.tables[2].comment == "" and requests[1].readOnly == true and requests[1].maxRows == 101)

		result = exports.schema({limit = 1})
		assert(result.truncated and #result.tables == 1 and #result.tables[1].columns == 1)
		assert(result.next.table == "events" and result.next.column == 1)
		local cursor = result.next
		response.rows = {metadata("events", 3, "users")}
		result = exports.schema({after = cursor, limit = 1})
		assert(not result.truncated and result.next == nil and result.tables[1].columns[1].position == 3)
		assert(requests[3].params.after_table == "events" and requests[3].params.after_column == 1)
		assert(requests[3].maxRows == 2 and requests[3].params.limit == 2)

		-- A native byte-budget cutoff must retain a usable cursor even below limit.
		response.truncated = true
		result = exports.schema({limit = 10})
		assert(result.truncated and result.next.table == "events" and result.next.column == 3)
		response.truncated = false

		local unusual = "a'\\雪;--"
		response.rows = {metadata(unusual, 0, "", "No visible columns")}
		result = exports.schema({table = unusual})
		assert(result.tables[1].name == unusual and #result.tables[1].columns == 0)
		assert(json.encode(result.tables[1].columns) == "[]")
		assert(requests[5].params.table == unusual and requests[5].readOnly == true)

		response.rows = {}
		result = exports.schema({table = "missing"})
		assert(#result.tables == 0 and json.encode(result.tables) == "[]" and not result.truncated)

		-- Documentation excerpts remain explicit even when no row page remains.
		local excerpt = metadata("events", 1, "visits")
		excerpt.table_comment_truncated = 1
		excerpt.column_comment_truncated = 1
		excerpt.column_type_truncated = 1
		response.rows = {excerpt}
		result = exports.schema()
		assert(result.truncated and result.next == nil and result.tables[1].commentTruncated)
		assert(result.tables[1].columns[1].commentTruncated and result.tables[1].columns[1].typeTruncated)

		local callCount = #requests
		for _, options in ipairs({{limit = 0}, {limit = 1001}, {limit = 1.5}, {limit = false}, {table = ""}, {database = "other"},
			{after = {table = "events", column = -1}}, {after = {table = "events", column = 0.5}},
			{after = {table = "events", column = 1, extra = true}}, {table = "other", after = {table = "events", column = 1}}}) do
			assert(not pcall(exports.schema, options), "invalid schema arguments must fail")
		end
		assert(not pcall(exports.schema, false))
		assert(#requests == callCount, "invalid schema arguments must not call the provider")

		excerpt.column_position = "invalid"
		assert(not pcall(exports.schema), "malformed provider metadata must fail")
		response.rows = {}
		response.truncated = true
		local ok, err = pcall(exports.schema)
		assert(not ok and string.find(tostring(err), "before the first row", 1, true))
	end,
}
