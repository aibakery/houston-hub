# Connect MariaDB

1. Create a MariaDB user for Houston with only the privileges agents need. For
   read-only access, for example:

   ```sql
   CREATE USER 'houston'@'%' IDENTIFIED BY 'choose-a-strong-password' REQUIRE SSL;
   GRANT SELECT ON app.* TO 'houston'@'%';
   ```

   With **Read** access, Houston accepts only reading statements, such as
   SELECT and SHOW, in a read-only session. An account with only read
   privileges keeps that true for any stored function a query calls.

2. Make the server reachable from Houston over TLS: from the internet, or
   through one of your workspace's private networks (see below). By default
   Houston verifies that the certificate is issued by a public certificate
   authority for the host name you enter. Under **Advanced**, **TLS mode** and
   **CA certificate** let it trust your own authority or a self-signed server.
   Houston never connects without TLS.
3. In Houston, choose the access level, then enter the host, port, database,
   username, and password, and select **Add connection**.

## Private network

To reach a server that is not on the internet, a workspace admin adds a Tailscale
private network under **Connections → Private networks**, then chooses it under
**Network** on this connection's page once it exists. Private networks are
included with the Pro, Max, Ultra and Enterprise plans. Use the server's MagicDNS
name or Tailscale address as the host, or its private address behind a subnet
router, and let the network's tag reach this port in your tailnet's access
rules. Internal servers often use a private certificate: paste its authority under
**CA certificate**.
