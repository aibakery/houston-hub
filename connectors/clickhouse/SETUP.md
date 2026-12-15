# Connect ClickHouse

You need a ClickHouse database user and an HTTPS endpoint reachable from Houston:
from the internet, after your administrator allows Houston through the service’s
network access rules, or through one of your workspace's private networks (see
below). By default the endpoint must use a certificate issued by a public
certificate authority for its host name. Under **Advanced**, **TLS mode** and
**CA certificate** let Houston trust your own authority or a self-signed server.
Keep the default for ClickHouse Cloud, whose endpoints have public certificates;
the other modes are for self-managed servers. Unencrypted connections are not
supported.

## Private network

To reach a server that is not on the internet, a workspace admin adds a Tailscale
private network under **Connections → Private networks**, then chooses it under
**Network** on this connection's page once it exists. Private networks are
included with the Pro, Max, Ultra and Enterprise plans. Use the server's MagicDNS
name or Tailscale address as the host, or its private address behind a subnet
router, and let the network's tag reach this port in your tailnet's access
rules. Internal servers often use a private certificate: paste its authority under
**CA certificate**.
