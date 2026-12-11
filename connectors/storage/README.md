# Storage

Let your AI browse and transfer files on your SFTP, FTPS, SMB or NFS server.

Read access lists directories, inspects files, and streams their contents.
Write access also creates or replaces files, creates directories, removes files
or empty directories, and renames entries through Houston's filesystem API.

Choose a public internet server, an existing root directory and an account
confined to that directory or share. SFTP supports passwords or SSH private keys
and requires a trusted host-key fingerprint. FTPS verifies TLS certificates; SMB
requires SMB 3.1.1 encryption. NFS requires NFSv4 with mutual RPC-with-TLS, a client
certificate and a server policy restricting that certificate to its export and
user/group IDs. Setup fields explain the protocol-specific values.

Transfers are limited to 256 MiB per file; listings to 10,000 entries and 4 MiB of
metadata. Writes use a temporary sibling file and require atomic replacement.
SFTP writes require the server's `posix-rename@openssh.com` extension. Houston
keeps FTPS read-only because it cannot guarantee atomic file replacement with
this protocol, even though FTPS supports uploads and renames. FTPS reading is
sequential. An interrupted write may have completed or left a temporary file;
inspect the destination before retrying.

Your AI can mount the connection with `await(fs.mount(connection))` for a single
run and use Houston's file, JSON and ZIP helpers directly. Mounts use native file
access; credentials stay in Houston. Current access is checked when opening files
and publishing writes, and revoked access closes the native session. To share a
mounted file, copy it into workspace storage. Call the connection's `help()` for
filesystem guidance; this connector does not expose separate operation wrappers.

Use `fs.list(path, {details=true})` to retrieve directory entries and metadata in
one request. `fs.mkdir`, `fs.remove` and `fs.rename` operate within a mount;
`fs.copy` streams between mounts or workspace storage and returns the byte count.
Native rename checks for an existing destination, but concurrent outside changes
can race that check on protocols without atomic no-replace rename.

Private networking, plain FTP, SMB1, NFSv3, plaintext NFS, and FTP servers without
MLST/MLSD metadata are not supported.
