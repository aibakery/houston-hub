---
description: Read, organize and send email through your mail provider.
---

# Email (IMAP/SMTP)

Let your AI search your mail, prepare drafts and send messages through your mail provider.
Sending is off unless you enable it.

For iCloud Mail, use the iCloud connector instead: its servers and sign-in are already set up.

## Advanced

### Search

Search across your mailbox or selected folders by sender, recipient, subject,
message text, dates, size and read or flagged state. Combine alternatives and
exclusions to narrow a search. Results include subjects, addresses, dates and
folders so your AI can choose which messages to read.

Account searches leave out identified junk and trash folders by default, and
report the folders they excluded. Your AI can include those folders or explicitly
select any searchable folder. All Mail and other aggregate folders are included
to find archived mail; these can also expose copies from excluded folders.
Searches continue in bounded pages
and report folders still pending or unavailable. Results are grouped by folder,
with recently added messages first within each folder; they are not a global
date or relevance ranking. Copies in different folders can appear separately.
If the selected folder inventory changes during pagination, start a fresh search.

Matching is performed by your mail server, so word matching and accented-letter
handling can differ between providers. Attachment contents, fuzzy search and
conversation-wide matching are not supported. Searching and reading do not mark
messages as read.

### Access and settings

Each level adds access: Read leaves unread messages unread; Draft prepares and
edits drafts; Organize manages messages and folders; Send sends mail.
IMAP is enough for reading, organizing and drafts.

**Advanced** contains custom ports, certificate settings, SMTP credentials and
Sent-copy preferences.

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

Each account-search page reserves five mailbox operations. A search of explicitly
selected folders reserves their count, capped at five. A reservation is not
refunded when fewer folders need searching. Other read operations count once.

### Sending and drafts

Houston can save a copy in Sent; turn this off if your provider already does so.
Sending a draft moves it to Trash after the provider accepts it. Draft editing
also moves the previous version to Trash. Providers may empty Trash automatically.

A send interrupted before confirmation may already have succeeded. Check with
your provider before repeating it. A Sent-copy or draft-cleanup problem after
confirmation does not mean delivery failed.

Moving messages or removing sent drafts requires the server’s MOVE or UIDPLUS
extension.
