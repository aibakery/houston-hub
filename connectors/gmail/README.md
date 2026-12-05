---
description: Search, read and answer Gmail, with attachments and drafts.
---
# Gmail

Give agents the context they need from your Gmail inbox. You choose what they
may do in three separate areas:

- **Messages**
  - **Read**: search mail with Gmail's own search syntax, read whole
    conversations, download attachments and see your labels.
  - **Organize**: also archive, mark read or unread, apply labels, and create,
    rename and delete labels.
- **Drafts**
  - **Create**: prepare new drafts, replies and forwards (with attachments) for
    you to review and send from Gmail.
  - **Manage**: also read, edit and delete your drafts.
- **Sending**
  - **Send**: send new mail, replies and forwards (with attachments) from your
    address.

With Sending set to Send, the optional **Rate limits** card controls send attempts
per 24 hours for the whole connection (100 by default) and independently for each
Houston user (25 by default). Both budgets must have room. New messages, replies and forwards count; drafts do
not. Failed attempts also count because Google may have accepted a message before
a timeout. This safety budget is separate from Google's own quotas.

> Each area can be set to **None**. Agents can never delete mail or move it to
> Trash or Spam. Deleted drafts are removed permanently. Gmail stores drafts as
> messages, so Messages at Read can also show your drafts. Replying to or forwarding
> a message needs Messages at Read or above, so the agent can read that message.
