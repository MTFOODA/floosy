# Flexible salary detection

Open the detected debit card’s balance/salary settings to configure the expected monthly amount and either a fixed payday or an inclusive payment window. The start day also remains the budget-cycle start day. For a window from day 25 through day 5, the end belongs to the next month. Calendar calculations clamp month-end days in February and leap years.

A fixed payday defaults to accepting payment up to three calendar days early. This covers a preceding Thursday when payday falls on Friday or Saturday. Users can allow 0–14 early days for their employer’s holiday policy. Floosy does not claim to know an official public-holiday calendar or change the contractual payday automatically. A date-range policy uses its exact inclusive bounds instead of extending them with the fixed-day early allowance.

The default amount tolerance is ±5 EGP, stored and compared in integer minor units. Users can change it or set zero for exact matching. Detection requires a confirmed incoming income/transfer on the configured card, in EGP, within the configured dates and amount range. Refunds, outgoing transactions, pending movements and other cards do not qualify. Bank SMS can match even without a salary keyword. Salary text provides stronger evidence when several deposits otherwise qualify. If several equally strong candidates remain, the summary asks for review instead of counting all of them as salary. Users can add an explicit salary description to the correct transaction.

Early salary evidence belongs to the upcoming nominal cycle, not the previous month’s cycle. The original transaction and account balance keep their actual date and amount: detection never creates or duplicates an income movement. A uniquely detected salary supplies the actual received amount to that cycle’s salary allocation. Otherwise the summary retains the configured expected amount.

Existing plans receive compatible defaults. Detection settings round-trip through the existing encrypted plan/history records and backups. Updating an existing salary through the assistant preserves the custom detection policy. Historical cycles retain the policy effective for their cycle.

Tests cover year/month boundaries, inclusive end dates, Friday/Saturday advances, a configurable holiday allowance, exact and approximate amounts, ambiguous deposits, card/status/currency/refund filtering, existing-plan compatibility, historical settings, no duplicate ledger writes, and Arabic/English narrow-screen form validation.
