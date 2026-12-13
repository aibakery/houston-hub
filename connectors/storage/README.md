---
description: Give your AI access to files on your storage server.
---

# Storage

Browse, read and organize files on your server.
Choose access below, then enter your server details and credentials.
Write access can replace and delete files.

## Advanced

### Server requirements

SFTP writes require the server's `posix-rename@openssh.com` extension. FTPS reads
are sequential. Explicit TLS normally uses port 21; implicit TLS uses 990.

SMB requires version 3.1.1 with encryption. NFS requires NFSv4 with mutual
RPC-with-TLS (TLS 1.3, `sunrpc` ALPN); its root is a path in the server's NFSv4
namespace. Plain FTP, SMB1, guest sessions, cross-server referrals, NFSv3,
plaintext NFS, portmapper and Kerberos are not supported.

### Credentials

SSH agents and interactive authentication are not supported. Update the saved
host key when the server rotates it.

### Limits

Files are limited to 256 MiB; directory listings to 10,000 entries and 4 MiB of
metadata. An interrupted write may have completed or left a temporary file;
inspect the destination before retrying.
