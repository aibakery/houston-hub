---
description: Give your AI access to a Microsoft OneDrive volume, with file and folder access control.
---
# Microsoft OneDrive

Browse, read and organize files in Microsoft OneDrive alongside your other connected storage.
Connect your personal, work or school Microsoft account and choose the root directory to make available.

**Read** is selected by default for browsing and downloads. Choose **Write** to
allow changes, or **Custom** to grant individual files and folders `read-only` or
`read-write` access. Write access can replace and delete files.

Paths start at your configured root. Folder rules include descendants; the most
specific rule wins and unmatched paths are blocked. A read-only child also
prevents moving or deleting its parent folder.

## Advanced

You can create and move folders, but deleting folders is not supported. Shared
shortcuts cannot be traversed through this volume.

Files are limited to 256 MiB; directory listings to 10,000 entries and 4 MiB of
metadata. Interrupted changes may have completed; inspect the destination before
retrying. Provider permissions also apply.
