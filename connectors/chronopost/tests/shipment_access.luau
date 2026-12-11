return {
 scenario = {config = {}, auth_method = "contract", auth_config = {account_number = "12345678", password = "fixture-password"}},
 access = {shipments = "write", pickups = "read"},
 configure = function()
  calls = 0
  http = {request = function() calls += 1; error("collection must not be booked through shipment permission") end}
 end,
 run = function(c)
  assert(type(c.createShipment) == "function" and c.bookPickup == nil and c.cancelPickup == nil)
  local address = {name = "Store", address = "10 rue de Rivoli", postalCode = "75001", city = "Paris", countryCode = "FR"}
  local options = {sender = address, recipient = address, parcels = {{weightKg = 1, heightCm = 10, widthCm = 10, lengthCm = 10}}, productCode = "01", shippingDate = "2026-12-11T12:00:00+01:00", pickup = {retrievalDateTime = "2026-12-11T14:00:00+01:00"}}
  assert(not pcall(c.createShipment, options), "collection requires independent authorization")
  assert(calls == 0, "unauthorized collection must be rejected before HTTP")
 end,
}
