# FlashDrive

Find, read, edit and transfer files in a FlashDrive drive alongside your other
Houston connections. Search runs on FlashDrive, including keyword, phrase and
regular-expression searches. Read just the text range you need, apply exact text
edits on the server, or stream original files through Houston session storage.
Files can then pass between connectors without putting their contents in agent
messages or encoding entire files as JSON.

## Access

Each connection is bound to one drive. **Files** defaults to **Read**; **Write**
also enables uploads, edits, moves, renames and deletion. The FlashDrive API key
must independently allow the requested action.

**Path access JSON** adds Houston permissions within that drive:

```json
{
  "/Handbooks": "read-only",
  "/Incoming": "read-write",
  "/Incoming/Approved": "read-only"
}
```

Unlisted paths are denied. The most specific rule wins. Paths are case-sensitive
and use the file's current folder and filename, not its stable external ID.
Moving a folder cannot carry a read-only subtree with it. Folder deletion is
limited to empty folders. Use `{"/":"read-write"}` to allow the entire drive;
the Files setting can still make the connection read-only.

Houston enforces these rules on connector operations. They do not change access
in FlashDrive's own clients. FlashDrive does not atomically lock folder locations
while a file operation runs: avoid concurrent external folder moves when relying
on a path boundary. A separate workspace and its workspace API key give an
additional provider-enforced boundary; workspace API keys can access the drives
in their workspace.

## File handling

Listings and searches return one bounded page, with continuation tokens bound to
the connection and query. Text reads are bounded; original file transfers stream
through native readers. Revision checks protect edits and replacements from
overwriting a newer file. Keep upload receipts: receiving bytes, saving a file,
and making it searchable are separate stages. A conflict may preserve a recovery
copy instead of changing the original.

Houston's current session-transfer limit is 256 MiB, below FlashDrive's provider
limit. Larger originals can use an explicitly requested temporary download link,
as with FlashDrive's MCP. Anyone holding that link can read the selected revision
until it expires; changing Houston path rules does not revoke an issued link.
Runtime execution deadlines also apply. This connector does not
mount drives: Houston exposes session files and HTTP streams, not FUSE/NFS mounts
or persistent CLI processes. The REST API supports server-side search and edits
without downloading whole files.

## Authentication

Connect using a FlashDrive workspace API key. FlashDrive documents OAuth for its
MCP connection, but does not document that grant as authorization for this REST
integration; MCP tokens must not be reused as API keys.

Provider references: [authentication](https://docs.flashdrive.space/reference/authentication),
[files](https://docs.flashdrive.space/reference/content-api),
[uploads](https://docs.flashdrive.space/reference/uploads-api), and
[mounting](https://docs.flashdrive.space/cli/mount-and-sync).
