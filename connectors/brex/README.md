---
description: Give your AI access to your Brex spending and financial workflows.
---

# Brex

Your AI can review your spending and manage the Brex workflows you enable.
Choose access for each area, then create an API token with the scopes shown in the form.
Enabling payment writes lets your AI move money.

## Advanced

Access depends on your Brex role, token scopes and enabled products. Some accounting
operations require a supported integration or are in alpha. Webhook groups
require partner access. Reading webhooks includes their signing secrets.

Card numbers have a separate access setting. Emailing card details also requires
Brex to enable that endpoint for your account.

Tokens expire after 90 days without use and stop working when their owner becomes
inactive. Create a replacement in Brex if this happens, or if you need more scopes.

The connector covers the published account, transaction, expense, budget, card,
team, vendor, payment, field, travel, accounting and webhook APIs. The partner
onboarding/referral API requires separate client credentials and is unavailable
with this API-token connection.

[Brex API documentation](https://developer.brex.com/) ·
[Token setup](https://developer.brex.com/guides/authentication) ·
[Scopes and roles](https://developer.brex.com/guides/roles_permissions_scopes)
