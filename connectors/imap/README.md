---
description: Let your AI read, organize and draft email, with optional sending through your mail provider.
---

# Email (IMAP/SMTP)

Connect your mailbox so your AI can find messages, read conversations and download
attachments. Reading leaves unread messages unread.

- **Read** searches and reads mail.
- **Draft** also prepares and edits drafts for your review.
- **Write** also organizes messages and folders.
- **Sending** separately allows sending messages, replies and saved drafts.

IMAP is enough for reading, organizing and drafts. SMTP settings appear only when
you allow sending. Messages go through your provider’s authenticated outgoing
server using your mailbox credentials.

Mailbox activity and send attempts have separate limits. Defaults are **600
mailbox operations and 100 send attempts per connection per hour**, with **300
mailbox operations and 25 send attempts per user per hour**. You can change the
amounts and periods, or turn either limit off. Your provider’s limits still apply.
Providers may also limit traffic by source IP, so several Houston connections can
share a provider quota.

## Advanced

Houston can save a copy in Sent; turn this off if your provider already does so.
Sending a draft moves it to Trash after the provider accepts it. Draft editing
also moves the previous version to Trash. Providers may empty Trash automatically.

A send interrupted before confirmation may already have succeeded. Check with
your provider before repeating it. A Sent-copy or draft-cleanup problem after
confirmation does not mean delivery failed.

[Prepare your mailbox](SETUP.md).
