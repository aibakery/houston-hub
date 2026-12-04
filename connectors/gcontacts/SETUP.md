# Connect Google Contacts

1. Choose a level for each row of **Access**:
   - **Contacts**: **Read** lets your AI list, search and read your contacts
     and contact groups. **Write** also lets it add, change and delete
     contacts, and create, rename and delete groups and change their members.
   - **Other contacts**: **Read** lets your AI list and search the addresses
     Google saves when you exchange mail with people you have not added. Leave
     it on **None** to keep them out of reach.
2. Select **Connect with Google**, choose your account, and approve the
   permissions Google lists. If Google shows a checkbox per permission, tick
   them all: Houston refuses a partial grant. To leave out Other contacts, set
   its row to **None** instead.

Houston calls Google Contacts only when your AI asks it to and never syncs your
contacts in the background. Each Google Contacts connection asks only for the
permissions of the levels you choose, so Google itself refuses anything beyond
them, and it does not grant access to your other Google services. Deleted
contacts cannot be restored from Houston.

## Advanced

- To change **Access**, edit the connection and connect with Google again.
  Google then asks for the new set of permissions.
- To revoke access, remove the connection in Houston, or remove Houston from
  [your Google Account's third-party connections](https://myaccount.google.com/connections).
- Google Workspace administrators can block third-party apps. If Google refuses
  the connection, ask your administrator to allow Houston.
