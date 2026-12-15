# API coverage

The connector covers all 129 operations in Brex's nine published account API
specifications retrieved on 2026-12-15, plus a receipt download helper.

| Specification | Operations |
| --- | ---: |
| [Transactions](https://developer.brex.com/_bundle/openapi/transactions_api.json) | 8 |
| [Expenses](https://developer.brex.com/_bundle/openapi/expenses_api.json) | 7 |
| [Budgets](https://developer.brex.com/_bundle/openapi/budgets_api.json) | 17 |
| [Team](https://developer.brex.com/_bundle/openapi/team_api.json) | 36 |
| [Payments](https://developer.brex.com/_bundle/openapi/payments_api.json) | 10 |
| [Fields](https://developer.brex.com/_bundle/openapi/fields_api.json) | 10 |
| [Travel](https://developer.brex.com/_bundle/openapi/travel_api.json) | 4 |
| [Accounting](https://developer.brex.com/_bundle/openapi/accounting_api.json) | 24 |
| [Webhooks](https://developer.brex.com/_bundle/openapi/webhooks_api.json) | 13 |

`lib/endpoints.luau` keeps each operation's route, access, help and schemas together.
`lib/schemas.luau` deduplicates request shapes and response envelopes. Request
schemas retain nested fields, required values, enums and bounds; nullable values
use JSON Schema `anyOf`. Recursive discriminator parent references are removed
while variant tags are retained. Response validation checks three levels and
permits additional provider fields; results preserve the full Brex payload.

Lists fetch one page. Expense lists cap `limit` at 100. Accounting lists default
to 10 and cap it at 100; other paginated operations default to 100 and cap it at
1000. Receipt upload and match optionally stream session files to the returned
signed S3 URL. `expenses.downloadReceipt` obtains a fresh URL from the expense.

Deprecated routes remain available with their status in help. Accounting alpha
features and the enablement requirement for emailing card numbers are documented
on their operations. The partner Onboarding API requires client credentials and
is outside this API-token authentication method. Brex roles and enabled products
can further restrict the published operations.

Fixtures exercise every published route, access boundaries, pagination, native
JSON shapes, partial accounting results, transfer idempotency and receipt
streaming. Configured-help validation checks the documented examples against
their schemas. These checks use synthetic responses; a live Brex account has not
been exercised.
