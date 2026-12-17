# Connect Supabase

1. Create a database role limited to the data and operations agents may use.
2. Copy the database connection details from your Supabase project.
3. In Houston, enter **Host**, **Port**, **Database**, **Username** and
   **Password** separately. Use the database password, not an API key.
4. Choose **Read** for **Access**, or **Write** to allow changes, then select
   **Add connection**.

> Houston requires TLS with a trusted certificate matching the database host.

## Private network

To reach a self-hosted database that is not on the internet, a workspace admin
adds a Tailscale private network under **Connections → Private networks**, then
you choose it before **Host** when you add or edit this connection. Private
networks are included with the Pro, Max, Ultra and Enterprise plans. Use the
server's MagicDNS name or Tailscale address as the host, or its private address
behind a subnet router, and let the network's tag reach this port in your
tailnet's access rules.
