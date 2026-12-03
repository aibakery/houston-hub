# Connect your Microsoft account

1. Choose a level for each row of **Access**:
   - **Messages**: **Read** lets agents search and read your mail, attachments
     and folders. **Organize** also lets them mark messages read or unread,
     flag, categorize and move them, create and rename folders, and delete
     empty folders.
   - **Drafts**: **Create** lets agents write new drafts. You review and send
     them yourself in Outlook. **Manage** also lets them read, edit and delete
     your drafts.
   - **Sending**: **Send** lets agents send new mail, replies and forwards from
     your address.

   Leave a row on **None** to turn it off. Outlook stores drafts as messages,
   so Messages at Read can also show your drafts.
2. Select **Continue with Microsoft**, sign in with your Outlook.com, work or
   school account, and select **Accept** on the permissions Microsoft lists.

Microsoft has no permission limited to drafts or to organizing mail. For
**Organize**, **Create** or **Manage**, its screen asks to read and write your
mail; Houston then holds agents to the levels you chose. With only **Sending**
turned on, Microsoft is asked for nothing about your mail but sending. Houston
never deletes messages or moves them to Deleted Items or Junk Email, and it
never sends a draft.

Most work and school organizations require an administrator to approve mail
access for new apps. If Microsoft shows **Need admin approval**, send the
request or ask your administrator to approve Houston, then connect again.

Houston keeps your Microsoft authorization on its server; agent scripts never
see it. An Outlook connection only reaches your mail, even if you also
connect other Microsoft services.

## Advanced: changing access and troubleshooting

- To change **Access**, edit the connection and connect with Microsoft again.
  Microsoft asks only for permissions you have not granted yet, and keeps
  earlier ones; Houston enforces the levels you choose.
- Agents send from your account's own address. To reply to or forward a
  message, they need Messages at Read or above.
- To revoke every permission you granted Houston, remove Houston from
  [your Microsoft account's apps](https://account.live.com/consent/Manage) (personal
  accounts) or [My Apps](https://myapps.microsoft.com) (work or school accounts).
  This disconnects all your Microsoft connections in Houston. To stop using
  only Outlook, remove its connection in Houston.
- A work or school account without an Exchange Online mailbox connects, but
  reading mail then fails: Microsoft reports that the mailbox is not enabled for
  this access.
