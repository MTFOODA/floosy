# Bank message automation on iPhone

[دليل التفعيل والتجربة بالعربية](ios-bank-messages-ar.md)

## One app, system-specific instructions

The same signed Floosy app targets iPhone 15 through iPhone 18 families. Do not create a separate IPA per hardware model. Select setup instructions by the installed OS. Compatibility remains subject to a successful Xcode build, signing and physical-device tests; no pass on these hardware families is claimed.

| Hardware family | Setup profile |
| --- | --- |
| iPhone 15 | Installed iOS 17–26: Automation tab; iOS 27+: shortcut editor |
| iPhone 16 | Select by installed iOS, using the same app |
| iPhone 17 | Select by installed iOS, using the same app |
| iPhone 18 | Select by installed iOS, using the same app |

The app action requires iOS 16+. Unattended Message automation requires iOS 17+; do not promise automatic Message delivery on iOS 16. Floosy cannot read the Messages database or create and enable personal automations on the user's behalf.

This uses the public setup pattern documented by [MoneyLoop](https://docs.moneyloop.co/en/tracking/ios-shortcuts/): a currency condition supplies the complete message and sender to an app action. It does not copy proprietary internals. Apple describes [communication triggers](https://support.apple.com/guide/shortcuts/apdd711f9dff/ios), [automatic execution](https://support.apple.com/guide/shortcuts/apd602971e63/ios), and the [iOS 27 editor changes](https://developer.apple.com/videos/play/wwdc2026/310/).

## Configure iOS 17–26

1. Install a signed physical-device IPA using the [installation guide](iphone-installation.md). A simulator cannot receive cellular SMS. Sign in and enable **Settings → Bank messages on iPhone → Enable bank message import**.
2. Open **Shortcuts → Automation → + → Message**.
3. Set **Message Contains** to the currency spelling in the bank's actual text, such as EGP. Choose **Run Immediately**, then Next.
4. Choose **New Blank Automation / Create New Shortcut**, search Floosy and add **Import Bank SMS**.
5. Set **Message text** to **Shortcut Input → Content**, containing the full original body. If shown as a Message object, select Content rather than sender or subject.
6. Set **Bank sender** to **Shortcut Input → Sender**. If Sender cannot be converted to text, restrict the trigger to one exact bank sender and enter that name. Never hardcode a bank on an automation accepting all banks.
7. Leave **Received at** empty for new messages, close the keyboard, save and approve initial prompts while unlocked.
8. Repeat for other currency spellings: EGP, ج.م, L.E, etc. Overlapping triggers must not cause a second financial entry.

## Configure iOS 27+

1. Enable import in Floosy as above. Create a shortcut in Shortcuts.
2. In the shortcut editor open **Automation**, add a **Message** trigger and set its currency condition. Enable immediate execution / running while locked where offered.
3. Add **Floosy → Import Bank SMS**, with the complete received message's Content and Sender as above; leave Received at empty.
4. Save, enable the automation, approve initial permissions and repeat for other currency spellings.

The implemented transport is the Message trigger. iOS 27 notification triggers require a separate bank-notification integration and are not configured or tested here. Shared shortcuts do not silently enable automations. No fabricated signed shortcut download or iCloud share link is supplied; these instructions configure the actions exposed by the installed app.

## Local filtering and processing

1. The native intent validates the bound account, import enablement, input and storage availability.
2. BankMessageFilter.swift screens OTP/security codes, obvious promotions and unrelated text **before storing the body**. It handles Arabic diacritics and digits, and common Arabic/English currency names. Unknown but plausible financial formats remain candidates for the existing parser and review flow.
3. Queue duplicates are matched on account, sender and full body. Candidates enter an encrypted, backup-excluded app-local queue, with a device-only Keychain key. No message content enters URLs, logs or a new server endpoint.
4. When Floosy is open and signed in, the repository drains up to 50 pending messages per scan through the existing SMSTransactionProcessor. Existing bank mapping, card learning, amounts, dates, directions and financial deduplication determine ledger writes. Screening alone never creates a transaction.
5. Successful / previously processed messages leave the queue via a processing acknowledgment. A failed processor or acknowledgment leaves the message pending. Unknown financial formats remain visible for review, retry or removal.

Receipt can run in the background when iOS permits the automation. **Financial processing currently runs when Floosy is open**; this is not an always-running Flutter ledger. The queue is account-bound, limited to 1,000 messages, and rejects overflow explicitly. Old queue data remains readable without diagnostics. New screening applies to new input, not retroactively to old pending records.

## Connection test and diagnostics

Run **Floosy → Test Bank SMS Connection** in a shortcut while unlocked. Return to the import screen and pull to refresh. **Last Shortcuts test** must change. This tests action execution and secure storage without importing a message or changing money. Opening Shortcuts from Floosy does not itself run the test.

Then receive a genuine matching bank SMS. The receipt time should change, followed by the processing time when Floosy processes a recognized message. Filtered and duplicate counters help distinguish ignored input from a failed trigger. These are per-account counters, not transaction totals; processing acknowledgments include previously processed messages.

This test does not prove Message-trigger delivery, variable selection, parsing, locked execution or reboot recovery. Those need physical-device checks. To test an old message, paste its body, actual sender and original receipt date in Floosy; this uses the real financial pipeline and can update balances.

## Physical-device acceptance matrix

Record the exact hardware model, iOS patch version, app build and signing method. All rows are **pending physical-device validation** for each target family; no hardware pass is inferred from a Dart test.

| Check | Expected result |
| --- | --- |
| Action discovery + connection test | Both actions appear; test date changes; money unchanged |
| Real debit / credit / withdrawal, Arabic and English | Amount, currency, date, direction and bank/card correct |
| Unknown bank / incomplete financial message | Remains for review; no invented transaction |
| OTP + promotion | Filter count increases; body not persisted; money unchanged |
| Same SMS from overlapping currency rules | One financial effect |
| Internal transfer with two bank notifications | Existing transfer reconciliation remains correct |
| Locked screen / app not foregrounded | Queued when iOS permits; processed after opening Floosy |
| Reboot | Unlock once; delivery resumes without losing queued input |
| Offline | Local queue retained; sync retried when connected |
| Disable import / logout / account switch | Intake rejected or bound to current enabled owner; no cross-account import |
| Processing failure / repeated retry | Pending message retained; no double financial write |

Disable the Shortcuts automation as well as Floosy's switch to stop tracking. After reboot unlock once for protected storage access. Sideloaded signing expiry can stop execution. Old SMS history is not read automatically.

## Automated checks and build boundary

Committed Flutter tests cover bridge diagnostics, legacy payloads, queue consumption, account isolation, processing/acknowledgment failure, deduplication, and narrow Arabic/English setup cards with enlarged text.

Run **flutter analyze --no-pub** and **flutter test --no-pub**.

Both Codemagic iOS workflows compile and execute the **actual native filter** against 30 synthetic fixtures before building the app:

~~~sh
swiftc ios/Runner/BankMessageFilter.swift tool/ios-bank-filter/main.swift -o /tmp/floosy-bank-filter-test
/tmp/floosy-bank-filter-test test/fixtures/ios_bank_message_filter.json
~~~

On 12 December 2026, the [GitHub iPhone build](https://github.com/MTFOODA/floosy/actions/runs/48977113664) passed all 30 native filter fixtures, compiled the release with Xcode, and packaged and validated an arm64 physical-device IPA from commit 131f1c50379ff8104e51796acfeb099c7397a70b. The downloaded archive's CRC and SHA-256 also passed local verification. The artifact contains both bank-message App Intents and is unsigned for Sideloadly; no signed/TestFlight release is published. Physical installation, Shortcuts discovery and cellular delivery still require the device acceptance matrix above.
