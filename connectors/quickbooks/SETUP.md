# Connect QuickBooks

You need to be the primary admin or a company admin of the company in QuickBooks
Online, or the owner of the accountant firm that manages it.

1. Choose **Read**, **Write** or **Full** for **Access**.
2. Select **Connect to QuickBooks** and sign in with your Intuit account.
3. If you have several companies, pick the one to connect, then select **Connect**.

Changing **Access** later asks you to sign in again.

Each connection reaches one company: add another connection for each additional
company. When you set up a connection again, pick the same company; another one
needs a new connection.

Houston keeps the connection signed in. If requests fail with error 3200, the
sign-in ended or an admin disconnected Houston in QuickBooks: select **Set up
again** and sign in.

## Advanced

### Read budget

**QuickBooks reads** caps the requests a connection makes in its window, shared by
everyone using it. Intuit meters reads across every company connected to the same
Intuit app, so raise the budget only as far as you need. A connection using your
own Intuit app counts against that app's quota instead.

### Use your own Intuit app

Turn on **Use your own Intuit app** to connect through an app you create on the
[Intuit Developer Portal](https://developer.intuit.com/app/developer/dashboard).

1. Create an app with the **com.intuit.quickbooks.accounting** scope.
2. Under **Keys and credentials**, add Houston's displayed callback URL as a
   redirect URI, for development or production keys or both.
3. Copy the app's client ID and secret into **Intuit app client ID** and **Intuit
   app client secret** in Houston.
4. Under **Connect using**, choose **Connect a sandbox company** with development
   keys, or **Connect with your Intuit app** with production keys, then select
   **Connect to QuickBooks**.

Development keys reach only the sandbox companies listed on the portal's
**Sandboxes** page. Intuit grants production keys once you complete its app
assessment.

### Troubleshooting

- **3100** or **403**: the person who connected is no longer a QuickBooks admin, or
  the app lacks the accounting scope. Set up again as an admin.
- **6190**: the company's QuickBooks subscription has ended or is suspended.
- **429**: Intuit is throttling requests (about 500 a minute per company) or the
  monthly read quota is used up. Wait and try again.
