---
description: Read, organize and send email through your mail provider.
---

# Email (IMAP/SMTP)

Search your inbox, prepare drafts and send messages through your mail provider.
Sending is off unless you enable it.

## Advanced

### Access and settings

Reading leaves unread messages unread. Draft access also prepares and edits drafts;
Write also organizes messages and folders. Sending is a separate permission.
IMAP is enough for reading, organizing and drafts.

Turning off **Custom server settings** restores the default ports, verified TLS,
shared mailbox login and Sent copies.

OAuth and IMAP STARTTLS on port 143 are not supported. SMTP supports TLS and
STARTTLS and always verifies the certificate and host name.

Private servers can use a custom CA certificate. The server certificate must
cover its host name or IP address. Weaker IMAP verification modes are intended
for test mailboxes.

### Rate limits

Mailbox activity and send attempts have separate, optional limits.
Your provider’s limits still apply.
Providers may also limit traffic by source IP, so several Houston connections can
share a provider quota.

### Sending and drafts

Houston can save a copy in Sent; turn this off if your provider already does so.
Sending a draft moves it to Trash after the provider accepts it. Draft editing
also moves the previous version to Trash. Providers may empty Trash automatically.

A send interrupted before confirmation may already have succeeded. Check with
your provider before repeating it. A Sent-copy or draft-cleanup problem after
confirmation does not mean delivery failed.

Moving messages or removing sent drafts requires the server’s MOVE or UIDPLUS
extension.
