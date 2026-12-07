# Prepare your mailbox

Enable IMAP with your provider and create an app password if required. Have your
IMAP server name and mailbox credentials ready. No developer application is
needed. IMAP uses implicit TLS, usually port **993**.

To allow sending, also find your provider’s SMTP server. SMTP supports verified
TLS, usually port **465**, or required STARTTLS, usually port **587**. It can use
the same credentials as IMAP or separate credentials.

Use the dedicated Gmail or Fastmail connector for those services. This connector
uses password authentication; it cannot connect to a mailbox that requires OAuth.

## Advanced

For a private server, provide its issuing authority’s PEM certificate (or the
server’s own self-signed certificate). Never paste a private key. The certificate
must cover the server’s host name, or its IP address when connecting by IP.

Keep IMAP certificate and host-name verification enabled for production mail.
The weaker IMAP verification modes are intended for disposable test mailboxes.
SMTP always verifies the certificate and host name. IMAP STARTTLS on port 143 is
not supported.

Moving messages or removing sent drafts requires the server’s MOVE or UIDPLUS
extension. Sending does not require either extension when no draft is removed.
