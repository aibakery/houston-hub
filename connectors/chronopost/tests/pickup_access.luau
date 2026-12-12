return {
 scenario = {config = {}, auth_method = "contract", auth_config = {account_number = "12345678", password = "fixture-password"}},
 access = {shipments = "read", pickups = "write"},
 configure = function()
  http = {request = function() error("discovery must not call the provider") end}
 end,
 run = function(c)
  assert(type(c.bookPickup) == "function" and type(c.cancelPickup) == "function")
  assert(c.createShipment == nil and c.createReturn == nil and c.cancelShipment == nil)
  assert(type(c.trackShipment) == "function" and type(c.getLabel) == "function")
 end,
}
