# Connect Redis

1. Create a Redis user for Houston with only the commands agents need. For
   read-only access, allow read commands, `COMMAND INFO`, which Houston uses to
   confirm that a command is read-only, and `SELECT`, which opens a database
   number other than 0:

   ```
   ACL SETUSER houston on >choose-a-strong-password ~* +@read +command|info +select
   ```

   Redis servers without users can use the `default` username and the server
   password.
2. Make the server reachable from Houston over TLS: from the internet, or
   through one of your workspace's private networks (see below). By default
   Houston verifies that the certificate is issued by a public certificate
   authority for the host name you enter. Under **Advanced**, **TLS mode** and
   **CA certificate** let it trust your own authority or a self-signed server.
   Houston never connects without TLS.
3. In Houston, choose the access level, then enter the host, port, database
   number, username, and password, and select **Add connection**.

## Private network

To reach a server that is not on the internet, a workspace admin adds a Tailscale
private network under **Connections → Private networks**, then chooses it under
**Network** on this connection's page once it exists. Private networks are
included with the Pro, Max, Ultra and Enterprise plans. Use the server's MagicDNS
name or Tailscale address as the host, or its private address behind a subnet
router, and let the network's tag reach this port in your tailnet's access
rules. Internal servers often use a private certificate: paste its authority under
**CA certificate**.
