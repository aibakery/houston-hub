# Prepare your mailbox

Enable IMAP with your mail provider. Use an app password if required.

For Gmail or Fastmail, use their dedicated connector.

## Advanced

This connector uses password authentication; it cannot connect to a mailbox
that requires OAuth.

Standard settings use verified TLS: IMAP on port **993**, SMTP on port **465**,
the same login for both, and a copy saved in Sent. Enable **Custom server
settings** to change these. Turning it off restores these standard settings.
For SMTP STARTTLS, choose **STARTTLS** and leave the custom SMTP port empty to
use **587**. Enable **Use different SMTP credentials** only for a separate login.

For a private server, provide its issuing authority’s PEM certificate (or the
server’s own self-signed certificate). Never paste a private key. The certificate
must cover the server’s host name, or its IP address when connecting by IP.

Keep IMAP certificate and host-name verification enabled for production mail.
The weaker IMAP verification modes are intended for disposable test mailboxes.
SMTP always verifies the certificate and host name. IMAP STARTTLS on port 143 is
not supported.

Moving messages or removing sent drafts requires the server’s MOVE or UIDPLUS
extension. Sending does not require either extension when no draft is removed.
