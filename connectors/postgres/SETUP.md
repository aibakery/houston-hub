# Connect PostgreSQL

Your database must accept connections from Houston with TLS enabled. Ask your
database administrator for its connection details and a dedicated user with
only the permissions your AI needs.

## Advanced

### Create a database user

For read-only access to one existing table, run this as a database administrator
connected to your target database. Replace `app`, `public.orders` and the
password with your own values:

```sql
CREATE ROLE houston LOGIN PASSWORD 'choose-a-strong-password';
GRANT CONNECT ON DATABASE app TO houston;
GRANT USAGE ON SCHEMA public TO houston;
GRANT SELECT ON TABLE public.orders TO houston;
```

Repeat the table grant for each table you want to expose. Future tables need
their own grants. **Write** access also needs the corresponding database
permissions; choosing it in Houston does not add grants to the database user.
See PostgreSQL’s [privilege reference](https://www.postgresql.org/docs/current/sql-grant.html).

### Private certificates

For a self-signed server, the certificate comes from PostgreSQL’s `ssl_cert_file`.
For an IP host, full verification requires that IP in the certificate’s subject
alternative names.

### Troubleshooting

Check the host, port and firewall, and enable `ssl = on` in PostgreSQL. For an
untrusted certificate, supply the right CA and configure the server's intermediate
certificates. For a host mismatch, use the host named by the certificate.

## Private network

To reach a server that is not on the internet, a workspace admin adds a Tailscale
private network under **Connections → Private networks**, then chooses it under
**Network** on this connection's page once it exists. Private networks are
included with the Pro, Max, Ultra and Enterprise plans. Use the server's MagicDNS
name or Tailscale address as the host, or its private address behind a subnet
router, and let the network's tag reach this port in your tailnet's access
rules. Internal servers often use a private certificate: paste its authority under
**CA certificate**.
