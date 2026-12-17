# Connect WordPress

Requires self-hosted WordPress 5.6+ over HTTPS at the domain root.

1. Sign in as a dedicated user with the **Editor** role, or **Author** to manage
   only its own posts. Avoid an administrator account.
2. Open **Profile → Application Passwords**, name a new password `Houston`,
   select **Add New Application Password** and copy it. Displayed spaces can stay.
3. In Houston, enter **Site domain** without `https://` or a path, **Username** and
   **Application password**. Choose **Read** or **Write** for **Access**, then save.

[Official application password guide](https://make.wordpress.org/core/2020/11/05/application-passwords-integration-guide/).

> The password inherits the user's role. Writes can publish immediately and email
> subscribers. Deleted media, categories and tags are permanent; posts, pages and
> comments go to Trash first.

## Private network

To reach a server that is not on the internet, a workspace admin adds a Tailscale
private network under **Connections → Private networks**, then you choose it
before **Site domain** when you add or edit this connection. Private networks are
included with the Pro, Max, Ultra and Enterprise plans. Use the server's MagicDNS
name or Tailscale address, and let the network's tag reach its HTTPS port in your
tailnet's access rules. For a server with an internal certificate, paste its
authority under **CA certificate**.

## Advanced

The API must answer at `/wp-json/wp/v2`. Choose permalinks other than **Plain** and
use the final HTTPS domain; subdirectories and redirects are unsupported.
WordPress.com without plugins is unsupported.

If application passwords are unavailable, check HTTPS detection behind proxies
and security-plugin settings. For authentication failures, check the username,
password and forwarding of the Authorization header. Firewalls may need to allow
Houston's server egress addresses and `Houston (+https://ok-houston.com)` User-Agent.
Connections with **Read** access hide post passwords and personal email/IP fields.
