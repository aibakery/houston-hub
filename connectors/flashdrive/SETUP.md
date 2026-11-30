# Connect FlashDrive

1. Open the [FlashDrive Console](https://app.flashdrive.space) and select your
   workspace. Create an [API key](https://docs.flashdrive.space/platform/api-keys)
   with **Read** (`search`) or **Read-write** (`read_write`) access.
2. Copy the ID of the drive to connect. Enter it in **Drive ID**, then paste the
   key into **FlashDrive API key**.
3. Choose **Read** or **Write** for **Files**. Leave **Path access JSON** unchanged
   for the entire drive, or specify the paths Houston may use.
4. Save the connection. Add another connection for another drive or a different
   access policy.

## Limit access to paths

For example, allow reading handbooks and writing incoming files:

```json
{
  "/Handbooks": "read-only",
  "/Incoming": "read-write"
}
```

Use current folder paths and filenames, starting with `/`. Unlisted paths are
denied; a more specific rule overrides its parent. A writable path also needs
**Write** for **Files** and a read-write API key. These restrictions apply through
Houston; they do not modify the key's access in other FlashDrive clients.

FlashDrive's MCP browser authorization is separate. Use a workspace API key here,
not an MCP token. You do not need to install FlashDrive's CLI or mount a drive.
