return {
 scenario = {config = {language = "fr_FR", sub_account = 0}, auth_method = "contract", auth_config = {account_number = "12345678", password = "fixture-password"}},
 access = {shipments = "read", pickups = "read"},
 configure = function()
  http = {request = function() error("discovery must not call the provider") end}
 end,
 run = function(c)
  assert(c.createShipment == nil and c.createReturn == nil and c.cancelShipment == nil, "read-only shipment access must not expose writes")
  assert(c.bookPickup == nil and c.cancelPickup == nil, "read-only collection access must not expose writes")
  assert(type(c.trackShipment) == "function" and type(c.getLabel) == "function" and type(c.getRates) == "function", "read operations remain available")
 end,
}
