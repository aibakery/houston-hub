---
description: Give your AI access to a SharePoint document-library volume, sites, lists and pages.
---
# Microsoft SharePoint

Browse, read and organize a SharePoint document library alongside your other
connected storage. Your AI can also find sites, read pages and work with generic
lists. Connect a work or school account with access to the library.

**Read** is selected by default for browsing and downloads. Choose **Write** to
allow changes, or **Custom** to grant individual files and folders `read-only` or
`read-write` access. Write access can replace and delete files.

Paths start at your configured root. Folder rules include descendants; the most
specific rule wins and unmatched paths are blocked. A read-only child also
prevents moving or deleting its parent folder.

**Sites and lists** access is separate: Read allows browsing sites, lists and
pages; Write also allows changing generic list items. Document-library files
always use the configured volume and its file permissions.

## Advanced

You can create and move folders, but deleting folders is not supported. Shared
shortcuts cannot be traversed through this volume.

Files are limited to 256 MiB; directory listings to 10,000 entries and 4 MiB of
metadata. Interrupted changes may have completed; inspect the destination before
retrying. Your organization may require administrator approval.
