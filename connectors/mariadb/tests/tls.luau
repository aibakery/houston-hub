-- The TLS mode and CA certificate settings reach the database connection, and guidance follows the mode.
local CA = [[-----BEGIN CERTIFICATE-----
MIIBizCCATGgAwIBAgIUUZi7NGCxGbSs3OHB4dQS1a9pUi0wCgYIKoZIzj0EAwIw
GjEYMBYGA1UEAwwPRXhhbXBsZSBEZW1vIENBMCAXDTI2MTEwMzA2MDY0MFoYDzIx
MjYxMDEwMDYwNjQwWjAaMRgwFgYDVQQDDA9FeGFtcGxlIERlbW8gQ0EwWTATBgcq
hkjOPQIBBggqhkjOPQMBBwNCAATI/yE1WYWuNPmmIUj261YB2ev1y5LpGyLo/gaN
a29K66kUvWKNSDZsHkDrrEXHNHpYPk5h4QP8G8hMP/4BZIEuo1MwUTAdBgNVHQ4E
FgQU5s3Uplu6j/FgCEkbvbrWWgHDF8MwHwYDVR0jBBgwFoAU5s3Uplu6j/FgCEkb
vbrWWgHDF8MwDwYDVR0TAQH/BAUwAwEB/zAKBggqhkjOPQQDAgNIADBFAiBj6IfJ
VlQ/taNheI/sn4McmVv1/0P924pHrGmKDe0/8QIhAKbtQpz1q8WUpaglTkdSdvXx
Q89QH7BqdNjwVmDoqTu8
-----END CERTIFICATE-----
]]
return {
	contract = function(m)
		for _, mode in {"verify-full", "verify-ca", "require", "verify-full"} do
			local draft, err = m.draft(nil, {tls_mode = mode}, nil, "")
			assert(draft and not err, tostring(err))
			local visible = {}
			for _, field in draft.ConnectionFields do
				visible[field.name] = true
			end
			assert((visible.ca_certificate == true) == (mode ~= "require"))
			assert((visible.tls_full_help == true) == (mode == "verify-full"))
			assert((visible.tls_ca_help == true) == (mode == "verify-ca"))
			assert((visible.tls_require_help == true) == (mode == "require"))
		end

		local config = {host = "db.example.com", database = "app", username = "reader", password = "fixture-secret"}
		local connection, err = m.resolve(nil, config, nil, "")
		assert(connection and not err, tostring(err))
		local target, problem = m.database(connection)
		assert(target and not problem, tostring(problem))
		assert(target.TLSMode == "verify-full" and target.TLSCA == "", "existing connections keep full verification")

		config.tls_mode = "verify-ca"
		config.ca_certificate = CA
		connection, err = m.resolve(nil, config, nil, "")
		assert(connection and not err, tostring(err))
		target, problem = m.database(connection)
		assert(target and not problem, tostring(problem))
		assert(target.TLSMode == "verify-ca" and target.TLSCA == CA)

		config.tls_mode = "require"
		config.ca_certificate = "unused certificate"
		connection, err = m.resolve(nil, config, nil, "")
		assert(connection and not err, tostring(err))
		target, problem = m.database(connection)
		assert(target and not problem, tostring(problem))
		assert(target.TLSMode == "require" and target.TLSCA == "")

		config.tls_mode = "verify-full"
		connection, err = m.resolve(nil, config, nil, "")
		assert(err and string.find(err, "config.ca_certificate", 1, true), "active CA certificates must be validated")
	end,
}
