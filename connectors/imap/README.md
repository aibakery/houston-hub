---
description: Read, organize and send email through your mail provider.
---

# Email (IMAP/SMTP)

Search your inbox, prepare drafts and send messages through your mail provider.
Choose access below, then enter your IMAP server and mailbox login.
Sending is off unless you enable it; enabling it adds the SMTP server field.

## Advanced

### Access and settings

Reading leaves unread messages unread. Draft access also prepares and edits drafts;
Write also organizes messages and folders. Sending is a separate permission.
IMAP is enough for reading, organizing and drafts.

Enable **Custom server settings** to change ports, encryption, certificates,
SMTP credentials or Sent-copy handling. Turning it off restores standard settings.

### Rate limits

Mailbox activity and send attempts have separate limits. Defaults are **600
mailbox operations and 100 send attempts per connection per hour**, with **300
mailbox operations and 25 send attempts per user per hour**. You can change the
amounts and periods, or turn either limit off. Your provider’s limits still apply.
Providers may also limit traffic by source IP, so several Houston connections can
share a provider quota.

### Sending and drafts

Houston can save a copy in Sent; turn this off if your provider already does so.
Sending a draft moves it to Trash after the provider accepts it. Draft editing
also moves the previous version to Trash. Providers may empty Trash automatically.

A send interrupted before confirmation may already have succeeded. Check with
your provider before repeating it. A Sent-copy or draft-cleanup problem after
confirmation does not mean delivery failed.

[Prepare your mailbox](SETUP.md).
