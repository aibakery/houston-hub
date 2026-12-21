---
description: Give your AI access to a Google Drive volume, with file and folder access control.
---
# Google Drive

Browse, read and organize files in Google Drive alongside your other connected storage.
Connect your Google account and choose the root directory in My Drive to make available.

**Read** is selected by default for browsing and downloads. Choose **Write** to
allow changes, or **Custom** to grant individual files and folders `read-only` or
`read-write` access. Write access can replace and delete files.

Paths start at your configured root. Folder rules include descendants; the most
specific rule wins and unmatched paths are blocked. A read-only child also
prevents moving or deleting its parent folder.

## Advanced

This volume reads and writes ordinary uploaded files. Google Docs, Sheets,
Slides and shortcuts do not have ordinary file bytes and cannot be transferred
through this connection; use their dedicated connectors for document operations.

You can create and move folders, but deleting folders is not supported.

Files are limited to 256 MiB; directory listings to 10,000 entries and 4 MiB of
metadata. Interrupted changes may have completed; inspect the destination before
retrying. Provider permissions also apply.
