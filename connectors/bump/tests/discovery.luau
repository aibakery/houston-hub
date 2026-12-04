return {
	scenario = {publisher = {client_id = "fixture-client"}, config = {}, auth_method = "oauth", auth_config = {}},
	access = {tools = "discover"},
	configure = function()
		http = {request = function() error("export discovery must not contact Bump") end}
	end,
	run = function(bump)
		assert(type(bump.listTools) == "function")
		assert(bump.callTool == nil, "Discover must not expose tool execution")
	end,
}
