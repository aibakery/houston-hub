---
description: Give your AI access to files on SFTP, FTPS, SMB and NFS servers.
---

# Storage

Browse, read and organize files on your server.
Choose your protocol, enter the server details and credentials, then set file access.
Write access can replace and delete files.

Choose **Read** for browsing and downloads, **Write** to allow changes, or
**Custom** to grant individual files and folders `read-only` or `read-write`
access. FTPS remains read-only in every mode.

Custom paths start at your configured root. If the root is `/srv/team`,
`/Reports` means `/srv/team/Reports`; `/` means `/srv/team` itself.
Folder rules include descendants. The most specific rule wins and unmatched
paths are blocked. For example:

```json
{
  "/Reports": "read-only",
  "/Incoming": "read-write",
  "/Incoming/approved.csv": "read-only"
}
```

Use exact path spelling and at most 64 rules. Paths must begin with `/` and
cannot contain `.` or `..` segments, repeated slashes, backslashes or a trailing
slash. A read-only child also prevents moving or deleting its parent folder.

## Advanced

### Server requirements

SFTP writes require the server's `posix-rename@openssh.com` extension. FTPS reads
are sequential. Explicit TLS normally uses port 21; implicit TLS uses 990.

SMB requires version 3.1.1 with encryption. NFS requires NFSv4 with mutual
RPC-with-TLS (TLS 1.3, `sunrpc` ALPN); its root is a path in the server's NFSv4
namespace. Plain FTP, SMB1, guest sessions, cross-server referrals, NFSv3,
plaintext NFS, portmapper and Kerberos are not supported.

### Credentials

Houston generates a unique SSH key for each SFTP connection by default. Install
its displayed public key in the server account’s authorized_keys file; Houston
keeps the private key private. Ed25519 is the default. Other supported algorithms,
an existing SSH private key and password authentication are also available.

The optional advanced SSH host key verifies the server, independently of your
authentication method. Without one, Houston trusts and pins the first server key
and rejects later changes. Set a fingerprint or public-key line obtained through
a trusted channel to verify the first connection too. Update the pin when the
server rotates its key. SSH agents and interactive authentication are unsupported.

### Limits

Files are limited to 256 MiB; directory listings to 10,000 entries and 4 MiB of
metadata. An interrupted write may have completed or left a temporary file;
inspect the destination before retrying.
