---
description: Give your AI access to your FlashDrive folders, with fine-grained access control.
---
# FlashDrive

Give your AI access to your FlashDrive folders, with fine-grained access control.
Search and read files, apply text edits, and transfer originals between your
connected services.

Choose **Read** for the whole drive, **Write** to also allow changes, or
**Custom** to assign access by folder. The API key must allow the requested
operations.

## Advanced

### Folder permissions

Custom rules use case-sensitive current folder paths and filenames. Each rule
covers that path and its contents; a more specific matching path overrides it.
Paths outside those rules are denied. Moving a folder cannot carry a read-only
subtree with it. Folder deletion is limited to empty folders.

These rules apply through this connection, without changing access in other
FlashDrive clients. Avoid concurrent external folder moves when relying on a
path boundary: FlashDrive does not atomically lock folder locations during file
operations. Workspace API keys can access all drives in their workspace.

### Transfers and authentication

Original file transfers stream up to 256 MiB. Larger downloads can use temporary
links, which remain readable until expiry even if path rules change. Revision
checks protect edits and replacements. Upload receipts distinguish saved drafts
from committed files; conflicts may preserve a recovery copy.

The connector uses the REST API with a workspace API key. FlashDrive's MCP OAuth
authorization is separate. No CLI installation or drive mount is needed.

Provider references: [authentication](https://docs.flashdrive.space/reference/authentication),
[files](https://docs.flashdrive.space/reference/content-api), and
[uploads](https://docs.flashdrive.space/reference/uploads-api).
