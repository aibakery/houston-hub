---
description: Let your AI explore your ClickHouse data and answer analytics questions.
---
# ClickHouse

Connect your AI to ClickHouse to analyze events and metrics, with table and column
documentation to help it understand your data.

**Read** access uses ClickHouse’s read-only setting to block changes to persistent
tables. Use a dedicated database user with only SELECT grants on the data you
want to share. **Write** also lets your AI change or delete data and tables,
within that user’s permissions.

The selected database is the starting point. Your database user’s grants determine
which databases and tables your AI can access.
