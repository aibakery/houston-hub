# Connect Redis

Use a TLS-enabled server reachable over the internet or a workspace private
network. For a private certificate authority, set **CA certificate** under
**Advanced**.

The Redis user needs `COMMAND INFO` and, for a database other than 0, `SELECT`,
in addition to access to the keys and commands you want to share.
