# Connector security

This document records connector-specific security boundaries. Houston provides
credential storage, transport enforcement and connection authorization; see its
[security documentation](https://github.com/aibakery/houston/blob/main/docs/security.md)
for those shared controls.

## Dropbox

New connections default to Read access. The default requests only account,
metadata and file-content read scopes and exposes a non-writable volume.
Write and Custom access remain explicit selections and request Dropbox's
file-content write scope. Custom access additionally restricts paths to the
configured file and folder rules.

## Linear

The Linear connector accepts one required personal API key through the secret
`auth.token.token` field. Native transport injects it as the raw `Authorization`
header only for `api.linear.app/graphql`; connector code never reads the key.
The separate connection-label request sends the key to that same endpoint to
read the current user's email.

Read access is the default. The manifest permits GET queries, and permits POST
only with Write access. The connector exposes issue and comment mutations and
arbitrary GraphQL requests only with that same Write access. Linear also enforces
the key's permissions and team restrictions; choosing Write does not expand the
key's provider permissions.

Existing API-key connections retain the same credential field. When adopting
this release, connections that previously selected OAuth require setup again
with an API key because their selected authentication method is unavailable.
