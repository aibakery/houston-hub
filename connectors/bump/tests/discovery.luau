return {
	scenario = {publisher = {client_id = "fixture-client"}, config = {}, auth_method = "oauth", auth_config = {}},
	configure = function()
		http = {request = function() error("export discovery must not contact Bump") end}
	end,
	run = function(bump)
		assert(type(bump.listTools) == "function")
		assert(type(bump.callTool) == "function")
	end,
}
