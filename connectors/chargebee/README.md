---
description: Give your AI access to your Chargebee customers, subscriptions, invoices and payments, and let it manage them if you choose.
---
# Chargebee

Give your AI access to your Chargebee billing: customers, subscriptions,
invoices and their PDFs, credit notes, payments and refunds, your product
catalog, coupons and the site's change history. It can also preview what an
upcoming renewal, a new subscription or a plan change would cost, without
changing anything.

With **Write** access, your AI can also create and update customers, start,
change, pause, resume and cancel subscriptions, create one-off invoices,
record or collect payments, issue refunds and credit notes, add promotional
credits and comment on records. Choose **Read** to keep the connection
read-only.

Your AI never sees full card or bank numbers: Chargebee returns them masked,
and the connection never sends card or bank details. The connection works
with sites on Chargebee's current product catalog (Product Catalog 2.0).

## Advanced

Changes made with Write access act on your live site as if made in Chargebee:
collecting a payment or refunding charges the customer's payment method, and
Chargebee sends its usual emails and webhooks. Use a test site (its name ends
in **-test**) to try things out first.

Chargebee limits how many requests each site handles per minute, from 150 on
test sites and the Starter plan, and every integration on the site shares that
limit. Invoice and credit note PDF links work for 60 minutes and open without
signing in, so share them carefully.
