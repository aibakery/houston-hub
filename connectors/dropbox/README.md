---
description: Give your AI access to a Dropbox volume, with file and folder access control.
---
# Dropbox

Browse, read and organize files in Dropbox alongside your other connected storage.
Connect your Dropbox account and choose the root directory to make available.

The account root is selected automatically to match Dropbox's **All files**
hierarchy. For a team-space account it includes your personal folder and the
team folders you can access. For a personal account it is your usual Dropbox
folder. There is no personal/team toggle. The Dropbox app must have **Full
Dropbox** access; an App Folder app cannot expose this hierarchy.

Shared folders appear once they are added to your Dropbox. Accepting an ordinary
shared folder does not change the account root. Pending invitations and unmounted
shares shown in Dropbox's **Shared** view are not part of this filesystem.

Choose **Read** for browsing and downloads, **Write** to allow changes, or
**Custom** to grant individual files and folders `read-only` or `read-write`
access. Write access can replace and delete files.

Paths start at your configured root. Folder rules include descendants; the most
specific rule wins and unmatched paths are blocked. A read-only child also
prevents moving or deleting its parent folder.

## Advanced

Use `fs.mount`, then `fs.open` or `fs.copy` to read and download files. These
filesystem operations do not take `session_path`.

If Dropbox changes your root when joining, leaving or moving teams, existing
mounts stop with `root_changed` instead of applying saved paths to a different
hierarchy. Reconnect a whole-account connection to adopt the new root. For a
connection with a subfolder root or custom folder rules, create a new connection
and review those paths against the new hierarchy. Connections created before
automatic account-root support need the same reconnect or recreation step.

You can create and move folders, but deleting folders is not supported.

Files are limited to 256 MiB; directory listings to 10,000 entries and 4 MiB of
metadata. Interrupted changes may have completed; inspect the destination before
retrying. Provider permissions also apply.
