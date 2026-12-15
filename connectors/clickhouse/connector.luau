-- ClickHouse over Houston's HTTPS connection, in the configured TLS mode. Credentials stay on Houston.
type Params = {[string]: string | number | boolean}
type Result = {columns: {string}, rows: {{[string]: any}}, truncated: boolean}
type Cursor = {table: string, column: number}
type SchemaOptions = {table: string?, after: Cursor?, limit: number?}
type Column = {name: string, type: string, comment: string, position: number, commentTruncated: boolean, typeTruncated: boolean}
type SchemaTable = {name: string, comment: string, commentTruncated: boolean, columns: {Column}}
type SchemaResult = {tables: {SchemaTable}, truncated: boolean, next: Cursor?}

local MAX_ROWS = 10000

local help = {
	text = [[clickhouse: SQL and schema documentation on the configured database; your database grants and settings profiles apply.
Start with clickhouse.schema({limit = 100}) to read table and column comments together, or clickhouse.schema({table = "events"}) for one table. Calls return completed values; do not await them.]],
	functions = {} :: {[string]: any},
}
local exports: {[string]: any} = {help = help}
local parameterSchema = {type = "object", additionalProperties = {type = {"string", "number", "boolean"}}}
local cursorSchema = {
	type = "object",
	properties = {table = {type = "string", minLength = 1}, column = {type = "integer", minimum = 0, maximum = 9007199254740991}},
	required = {"table", "column"},
	additionalProperties = false,
}

help.functions.schema = {
	description = [[Reads table names/comments and columns (name, type, comment, position) together,
  only in the configured database and subject to the user's metadata grants.
  An omitted table lists visible tables; table selects an exact name, safely bound.
  Missing or inaccessible tables return an empty tables array, unless the server
  denies metadata access with an error. No table data is read or changed.
  limit counts column rows, not tables: default 100, maximum 1,000. Tables with no
  visible columns count as one row. Results are ordered by table name and column
  position, with table documentation grouped once per page. Pass next as after
  with the same table selection to continue; a table may continue on later pages.
  Paging is not a snapshot; schema changes between calls may alter the results.
  truncated means more rows or excerpted documentation. next exists only when
  more rows remain (including the 4 MiB transport limit). Comments and types are
  capped at 4,096 Unicode characters, with commentTruncated/typeTruncated flags.
  Narrow table selection for smaller responses. For a flagged table comment,
  query("SELECT substringUTF8(comment, {start:UInt64}, 4096) AS comment FROM system.tables WHERE database = currentDatabase() AND name = {table:String}", {table = "events", start = 4097})
  reads the next excerpt; advance start by 4096 until the excerpt is shorter.
  For flagged column comments/types, use the same bounded substringUTF8 query
  on system.columns, filtering table = {table:String} AND name = {column:String},
  and select comment or type. Creation SQL is omitted to avoid repeating comments.]],
	args = {"options"},
	inputSchema = {
		type = "object",
		properties = {options = {
			type = "object",
			properties = {
				table = {type = "string", minLength = 1, description = "Exact table name in the configured database."},
				after = cursorSchema,
				limit = {type = "integer", minimum = 1, maximum = 1000, default = 100},
			},
			additionalProperties = false,
		}},
		additionalProperties = false,
		examples = {{options = {limit = 100}}, {options = {table = "events"}}} :: {{options: SchemaOptions}},
	},
	annotations = {readOnlyHint = true, openWorldHint = true},
}
function exports.schema(options: SchemaOptions?): SchemaResult
	local opts: SchemaOptions = if options == nil then {} else options
	if type(opts) ~= "table" then
		error("schema options must be an object")
	end
	for key in pairs(opts) do
		if key ~= "table" and key ~= "after" and key ~= "limit" then
			error("unsupported schema option: " .. tostring(key))
		end
	end
	if opts.table ~= nil and (type(opts.table) ~= "string" or opts.table == "") then
		error("schema table must be a nonempty string")
	end
	local limit = if opts.limit == nil then 100 else opts.limit
	if type(limit) ~= "number" or limit % 1 ~= 0 or limit < 1 or limit > 1000 then
		error("schema limit must be an integer from 1 to 1000")
	end
	local after = opts.after
	if after ~= nil then
		if type(after) ~= "table" or type(after.table) ~= "string" or after.table == ""
			or type(after.column) ~= "number" or after.column % 1 ~= 0 or after.column < 0 or after.column > 9007199254740991 then
			error("schema after must contain a nonempty table and a nonnegative integer column")
		end
		for key in pairs(after) do
			if key ~= "table" and key ~= "column" then
				error("unsupported schema cursor field: " .. tostring(key))
			end
		end
		if opts.table ~= nil and after.table ~= opts.table then
			error("schema after.table must match the selected table")
		end
	end
	local result: Result = await(clickhouse.query({
		sql = [[SELECT t.name AS table_name,
    substringUTF8(t.comment, 1, 4096) AS table_comment,
    lengthUTF8(t.comment) > 4096 AS table_comment_truncated,
    ifNull(c.position, 0) AS column_position,
    ifNull(c.name, '') AS column_name,
    substringUTF8(ifNull(c.type, ''), 1, 4096) AS column_type,
    lengthUTF8(ifNull(c.type, '')) > 4096 AS column_type_truncated,
    substringUTF8(ifNull(c.comment, ''), 1, 4096) AS column_comment,
    lengthUTF8(ifNull(c.comment, '')) > 4096 AS column_comment_truncated
FROM system.tables AS t
LEFT JOIN system.columns AS c ON c.database = t.database AND c.table = t.name
WHERE t.database = currentDatabase()
  AND ({table:String} = '' OR t.name = {table:String})
  AND ({after_table:String} = '' OR t.name > {after_table:String}
       OR (t.name = {after_table:String} AND ifNull(c.position, 0) > {after_column:UInt64}))
ORDER BY t.name, column_position
LIMIT {limit:UInt64}]],
		params = {table = opts.table or "", after_table = if after then after.table else "", after_column = if after then after.column else 0, limit = limit + 1},
		maxRows = limit + 1,
		readOnly = true,
	}))
	local more = result.truncated or #result.rows > limit
	local output: SchemaResult = {tables = json.decode("[]"), truncated = more}
	local current: SchemaTable? = nil
	for index = 1, math.min(limit, #result.rows) do
		local row = result.rows[index]
		for _, key in ipairs({"table_name", "table_comment", "column_name", "column_type", "column_comment"}) do
			if type(row[key]) ~= "string" then
				error("invalid schema metadata: " .. key .. " must be a string")
			end
		end
		if type(row.column_position) ~= "number" or row.column_position < 0 or row.column_position % 1 ~= 0 then
			error("invalid schema metadata: column_position must be a nonnegative integer")
		end
		for _, key in ipairs({"table_comment_truncated", "column_comment_truncated", "column_type_truncated"}) do
			if row[key] ~= 0 and row[key] ~= 1 then
				error("invalid schema metadata: " .. key .. " must be 0 or 1")
			end
		end
		if current == nil or current.name ~= row.table_name then
			local nextTable: SchemaTable = {name = row.table_name, comment = row.table_comment, commentTruncated = row.table_comment_truncated == 1, columns = json.decode("[]")}
			table.insert(output.tables, nextTable)
			current = nextTable
		end
		assert(current)
		if row.column_position > 0 then
			table.insert(current.columns, {name = row.column_name, type = row.column_type, comment = row.column_comment, position = row.column_position,
				commentTruncated = row.column_comment_truncated == 1, typeTruncated = row.column_type_truncated == 1})
		end
		output.truncated = output.truncated or row.table_comment_truncated == 1 or row.column_comment_truncated == 1 or row.column_type_truncated == 1
		if more then
			output.next = {table = row.table_name, column = row.column_position}
		end
	end
	if more and output.next == nil then
		error("schema metadata exceeds the transport budget before the first row; use query with smaller metadata fields")
	end
	return output
end

help.functions.query = {
	description = [[Runs one query with readonly=1. Bind values with ClickHouse placeholders such
  as {day:Date} in sql and pass them by name in params (strings, numbers,
  booleans); ClickHouse binds them on the server, so they are never quoted into
  the SQL. rows are objects keyed by column name, in columns order; NULL columns
  are absent. Numbers, booleans, arrays, tuples and maps become Lua values;
  integers beyond 2^53 and Decimal values become strings, and dates and times
  keep ClickHouse's text form, such as '2026-01-31 09:30:00'. Select hex(column)
  for binary strings.
  At most 10,000 rows or 4 MiB are returned; truncated tells when more exist,
  so add LIMIT, filters or aggregation. Give duplicate column names an alias.
  readonly=1 blocks changes to persistent tables; it is not a substitute for
  narrow database grants. For example, ClickHouse still permits BACKUP when the
  user has that privilege. Use a dedicated user with SELECT-only grants.]],
	args = {"sql", "params"},
	inputSchema = {
		type = "object",
		properties = {sql = {type = "string", minLength = 1}, params = parameterSchema},
		required = {"sql"},
		additionalProperties = false,
		examples = {{sql = "SELECT count() AS n FROM events WHERE day = {day:Date}", params = {day = "2026-01-31"}}},
	},
	annotations = {readOnlyHint = true, openWorldHint = true},
}
function exports.query(sql: string, params: Params?): Result
	return await(clickhouse.query({sql = sql, params = params, maxRows = MAX_ROWS, readOnly = true}))
end

if houston.allows("data:write") then
	help.functions.execute = {
		description = [[Runs one statement that may change data or schema, such as INSERT, ALTER or
	  CREATE, with the same parameters as query. ClickHouse reports no affected-row
	  count. A failed or interrupted call may already have applied its change, so
	  check before running it again.]],
		args = {"sql", "params"},
		inputSchema = {
			type = "object",
			properties = {sql = {type = "string", minLength = 1}, params = parameterSchema},
			required = {"sql"},
			additionalProperties = false,
			examples = {{sql = "INSERT INTO events (day, event) VALUES ({day:Date}, {event:String})", params = {day = "2026-01-31", event = "signup"}}},
		},
		annotations = {readOnlyHint = false, openWorldHint = true},
	}
	function exports.execute(sql: string, params: Params?): Result
		return await(clickhouse.query({sql = sql, params = params, readOnly = false}))
	end
end

return exports
