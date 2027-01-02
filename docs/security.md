# Connector security

This document records connector-specific security boundaries. Houston provides
credential storage, transport enforcement and connection authorization; see its
[security documentation](https://github.com/aibakery/houston/blob/main/docs/security.md)
for those shared controls.

## Filesystem access defaults

New Dropbox, FlashDrive, Google Drive, OneDrive and SharePoint connections
default to Read file access and expose a non-writable volume. Write and Custom
access remain explicit selections. Custom access additionally restricts paths
to the configured file and folder rules.

Dropbox, Google Drive and OneDrive request read scopes by default and request
file write scopes when Write or Custom is selected. SharePoint defaults both
files and sites/lists to Read, requesting `Sites.Read.All`; selecting Write for
sites/lists requests `Sites.ReadWrite.All` independently of file access. Houston
still enforces the configured volume permissions when the provider grant permits
more. FlashDrive uses an existing API key whose provider permissions may also be
broader than the configured volume access.

Older snapshots of these five connectors without a declared file-access default
are invalid under the updated manifest contract. Publish the corrected release
and configure affected connections against it before use.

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

## Gusto

The default sign-in uses the publication's OAuth client. Optional client ID and
secret fields under Advanced support connection-owned production and demo apps.
Selecting a custom method uses only those connection-owned credentials; it never
falls back to the publisher's app. Each method remains unavailable until its own
client ID and secret are configured. Incomplete custom credentials do not prevent
sign-in through a configured publisher app.

Client secrets remain secret settings and never enter the connector's public
configuration. These setup changes retain the existing OAuth endpoints, callback
ownership, refresh requirements and read/write permission enforcement. Gusto
production access still requires an approved app; this source configuration does
not establish that a publication has been provisioned or approved.
