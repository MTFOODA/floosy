# Certificates and deposits

The Home expandable action button opens Items, Certificates, or Deposits. Certificates and deposits also have one management page in Settings. Home lists only active products belonging to the exact selected card ID, including its bank identity, in a horizontal strip above the existing items.

## Contract setup

- Select the receiving card, name, principal, return amount per payment, payment frequency, start date, and first return date.
- A term is required. Certificates support 3–84 calendar months (or 1–7 years). Deposits additionally support terms in days, up to seven years.
- Maturity is calculated from the start and term, clamping month-end dates. Monthly payment dates retain their original day anchor.
- Optionally enter the bank's minimum holding period before early redemption, in days, months, or years. It must end before maturity. This is a reminder of the entered contract terms; eligibility, penalties, and payout remain subject to the bank.
- Set the maturity advance warning in days (default seven). Enable notifications for return dates, approaching maturity, and the entered early redemption date.

Saving a product records its contract only. It does not change principal or card balances. Products can be edited or archived; archival cancels future alerts and preserves recorded history. Changes to amount or receiving card affect future returns, while past returns retain their original card and amount.

## Return deposits and duplicate prevention

Open a due return and review its actual amount and receipt date. Either link an existing confirmed incoming EGP transaction on the same card, or explicitly record a separate new deposit. An existing bank deposit changes no balance when linked. A new confirmed return creates exactly one income transaction and updates the linked card through the normal ledger. Skipping a return changes no balance.

Reviews are revalidated transactionally before saving. Changed candidates, account changes, unavailable cards, future payments, and duplicate confirmations cannot create a partial or duplicate deposit. One bank transaction cannot pay two return records.

Explicit bank interest/coupon messages arriving after a manually confirmed return are held for review when their card and amount match. Link to the recorded return to avoid another credit, or confirm that it is independent. Ordinary salary, refund, and unrelated transfers do not use this interest receipt rule. Messages without explicit interest wording can still be selected manually from the return review.

## Storage and alerts

Plans, returns, receipt review links, and maturity/early redemption milestones use the existing private local record store and encrypted backup. No new server table or key is required. Milestones never become income transactions.

Tapping an investment notification opens its foreground review page; background notification handling never changes money. Investment, item, and credit reminders share one serialized notification scheduler and separate ID ranges. On iOS, the shared pending-notification budget is respected; opening the app refreshes upcoming notices. Denied notification permission does not block saving; the management page reports the limitation.

## Verification

`flutter test --no-pub` includes repository tests for balances, receipt reuse, late SMS, stale reviews, monthly anchors, duration limits, archives, and ownership; notification tests for shared budgets and payload routing; and Arabic/English widget tests for terms, early redemption, the expandable menu, navigation back, card scoping, and return confirmation.

The device fixture `integration_test/investments_device_test.dart` uses an in-memory database and synthetic cards only. Always run device fixtures with `--no-uninstall`, then reinstall the normal debug APK with `adb install -r -t`. Never clear app storage or uninstall the app to run a fixture.
