# Financial assistant

Floosy now uses a real hosted language model, Gemini 3.1 Flash-Lite, through the
`financial-assistant` Supabase Edge Function. Flutter contains no provider API key.
The function does not read or write financial tables. The device calculates
statistics and validates and executes user-confirmed writes against its local ledger.

## Activation

The function is deployed and active on **Floosy** project `nyynpeancrulycunizzs`,
with JWT verification enabled. The local Supabase CLI successfully used the
owner's existing project login even though the connector had a different scope.
Live preflight returned 204; unsigned and invalid-session requests returned 401.
The regular app was reinstalled and verified to launch on the connected Android
phone. The owner authorized dummy records in this test environment after an earlier
integration cleanup removed the app. Always pass `--no-uninstall` for signed-in
phone tests and restore the regular app entry point after an integration build.

The owner added `GEMINI_API_KEY`, `CLOUDFLARE_ACCOUNT_ID` and
`CLOUDFLARE_AI_TOKEN` on December 11, 2026. The authenticated device status now
reports both providers configured. Live Gemini proposals created labeled dummy
cash transactions and Cloudflare generated a real item photo saved to the local
encrypted vault; switching the app locale changed the proposal's display name.
Configuration presence alone is not a provider health guarantee.

1. Open [Google AI Studio API keys](https://aistudio.google.com/apikey) using the
   owner's Google account and create a key on a project using the free API tier.
   Do not enable billing if zero provider spend is required.
2. In [Floosy Edge Function secrets](https://supabase.com/dashboard/project/nyynpeancrulycunizzs/functions/secrets),
   save that key as `GEMINI_API_KEY`. Do not put it in Flutter, source control,
   chat messages, screenshots, or a tracked `.env` file.
3. The source files from `supabase/functions/financial-assistant/` are deployed as a function
   named **financial-assistant**, with `index.ts` as the entry point. Keep JWT
   verification enabled as configured in `supabase/config.toml`. The Supabase
   runtime supplies `SUPABASE_URL` and `SUPABASE_ANON_KEY`; no service-role key
   or financial database migration is needed.
4. Sign in to Floosy and open the assistant. Read the cloud disclosure and enable
   it once for this account on the device. An unauthenticated request must return 401; an authenticated
   request without the provider secret returns 503.

The model is fixed on the server; users cannot select a paid fallback. Google's
free tier has request/token quotas and is not an unlimited production allowance.
Keep the Google project on the free tier; check both Gemini and Supabase usage.
Quota exhaustion returns a clear message without changing any ledger data. The
gateway also applies a best-effort per-isolate burst guard of eight requests per
minute per user. Each chat turn can make up to three model requests when gathering
statistics. This guard is not a distributed global quota.

## Voice requests and card changes

The assistant header uses “Hello, I’m Floosy” / “أهلًا، أنا فلوسي”, with history,
new conversation and cloud-disable controls in the same row. The microphone uses
`speech_to_text` 7.5.0 and the phone's speech recognition service, in Arabic or
English. Audio is handled by the platform service, which may use its network;
Floosy stores no audio files. The microphone sits before the input box in reading
order. Hold it to speak, release to finish and send; dragging upward locks recording
so the user can lift their finger, continue speaking and finish with Send. A cancel
control discards the voice addition and restores any typed draft. Recognition uses
the app language, with no separate language button or review-text helper.

The OS recognizer has short-session limits: a hold requests a longer pause, restarts
after completed segments or silence, and combines their words into one request.
Brief gaps during a platform restart remain possible; this is not a raw audio
recorder or a guarantee of uninterrupted dictation. Silence alone never submits a
held or locked recording. Release waits for final words, with a bounded stop window
for recognizers that fail to respond. Cancellation, backgrounding, permission errors
and network errors stop the recording without submitting it. Requests over the
chat's 2,000-character limit are rejected rather than silently truncated. Duplicate
completion callbacks cannot send twice. Clarifications use the existing chat and
changes still require confirmation before saving.
Stable intermediate utterances inside a single OS recognition session are retained
separately from the current partial phrase. Pauses, empty recognition events and a
later final-result echo no longer erase or duplicate preceding stable words. The
input grows upward to several lines according to available height, then scrolls
without discarding text; Arabic and English layouts are both covered by UI tests.

## Transaction occurrence time

New AI transaction requests require a local `time` in `HH:mm` format alongside the
date and other required details. Missing or invalid time produces a localized
question before any review or write; ambiguous AM/PM is clarified by the model.
No default midnight/current time is inserted. Explicit “now” can use the device's
`now_local` context. The app validates the clock range and local date/time round
trip, persists the actual hour/minute, and shows them in the review and saved
receipt. Card transactions still require explicit bank and last-four identity;
cash expenses do not ask for a card. The server adds the required time schema only
for clients advertising `transaction_time_required`, preserving older clients.

Verification on December 15, 2026: all 274 Flutter tests and 20 gateway tests passed,
and analysis reported no issues. The regular Android APK including transcript
preservation, expanding input and transaction time is available at
`output/floosy-ai-time-and-voice-debug.apk`. No phone was attached for installation
at this verification, so the updated physical-device flow is not claimed tested.

## Voice verification notes

The hold/lock update passed 27 focused speech, gesture and screen-layout checks in
Arabic and English, including narrow screens with enlarged text. These checks use
mock recognizer events; hardware transcription was verified in the earlier live
check below, and the new physical hold/slide gesture still needs a user trial.
No additional provider API key is needed. Android needs
microphone permission and an installed recognition service; iOS needs microphone
and speech-recognition permission. Mocked speech callbacks cover language choice,
automatic submission, final-result ordering, permission failure and background cancellation.

The connected Android phone reproduced the Arabic startup failure: its recognizer
reported 31 on-device locales with no Arabic, despite accepting `ar_EG` and entering
the listening state when requested directly. The app therefore skips Android
locale enumeration and lets the selected recognition service validate the tag.
On other platforms, optional locale discovery has a three-second limit. Startup
waits for the actual listening callback, with bounded timeouts; no-match/silence,
permission, language, audio, busy and network errors have separate localized text.
The diagnostic recorded no spoken content and changed no financial records.
The owner then confirmed actual Arabic speech appeared in the assistant input on
the updated regular app. USB touch injection is disabled on this phone, so the
owner performed the microphone tap and speech while the agent checked the UI.
After the owner sent the transcript, the agent verified the live app displayed
an item review for coffee at 50 EGP with its confirmation button. The input was
cleared after sending. No confirmation or record creation was performed during
this microphone-to-model check.

Supported new proposals: two card colors, credit/debit type and credit limit,
cash-withdrawal setting, adding a deposit/repayment, setting a debit balance, and
monthly salary/cycle-day/detection settings. Salary configuration does not create
income; actual received salary uses an income transaction. Each card-bound write,
including transactions and reminders, requires an explicitly supplied bank and
four ending digits. The device resolves the exact account-owned card independently
of the selected dashboard card and rejects ambiguous matches. Names, descriptions
and proposals continue to respect app/conversation languages separately.

Card changes use a preview and explicit confirmation. A snapshot of card settings,
balance and salary prevents executing a stale proposal; writes and verification
run in a local database transaction. Missing details produce a localized question.
Successful execution produces a receipt from actual saved values, including the
target card and amounts. The model cannot claim a successful write on its own.

Verification on December 14, 2026: all 254 Flutter tests and 19 gateway tests passed;
`flutter analyze --no-pub` reported no issues. The updated Android debug APK builds
successfully at `output/floosy-ai-voice-debug.apk` and was installed on the connected
phone with `adb install -r`, preserving app data. The gateway instruction update was
deployed with JWT verification still enabled: Floosy translates record names itself
and discusses amounts in pounds rather than asking users for internal minor units.
A new iOS build is not claimed by these checks.

## Item pictures

Gemini's image-generation models do not currently offer a free API tier, so
pictures use Cloudflare Workers AI `@cf/black-forest-labs/flux-1-schnell`.
Use a **Workers Free** account to enforce free-only operation: Cloudflare currently
provides 10,000 neurons/day, then rejects further requests. A paid account can
incur usage fees beyond that allowance; do not enable a paid plan for this setup.
There is no automatic paid-provider fallback.

In [Cloudflare dashboard](https://dash.cloudflare.com/), select the intended
account, open **Workers AI**, then **Use REST API**:

1. Under **Get Account ID**, copy **Account ID** (not a Zone ID).
2. Select **Create a Workers AI API Token**, review its account scope, then
   **Create API Token** and **Copy API Token**. A custom token instead needs
   both **Workers AI Read** and **Workers AI Edit**, restricted to this account.
3. Open [Floosy secrets](https://supabase.com/dashboard/project/nyynpeancrulycunizzs/functions/secrets).
   Add `CLOUDFLARE_ACCOUNT_ID` with the account ID and `CLOUDFLARE_AI_TOKEN`
   with the token, and press **Save**. Enter the token itself without `Bearer `.
4. Also save `GEMINI_API_KEY` from AI Studio for the conversation model.
   Keep Workers Free and the Gemini free tier for this setup. Provider availability
   and quotas still need a live request after saving credentials.

No Cloudflare Worker, domain, R2 bucket or paid plan is needed. Supabase functions
read new secrets immediately; a secret-only change requires no redeployment.
Neither credential is included in Flutter.
The gateway's authenticated `{"mode":"status"}` request reports only availability
booleans, never secret values.

Setup references: [Cloudflare REST API](https://developers.cloudflare.com/workers-ai/get-started/rest-api/),
[Workers AI pricing](https://developers.cloudflare.com/workers-ai/platform/pricing/),
[Supabase secrets](https://supabase.com/docs/guides/functions/secrets),
[Google API keys](https://aistudio.google.com/docs/api-key).

## Language behavior

Chat replies follow the user's message language independently of the app locale;
number-only follow-ups retain the conversation language. Switching the app locale
does not rewrite past chat messages. Confirmation cards use the current app locale.
The gateway requires English and Arabic descriptions for new AI-created items
(`name`/`name_ar`) and transactions (`note`/`note_ar`). Items use their existing
Arabic-name field. Local SQLite version 7 adds nullable `notes_ar` for transactions,
preserving existing records and accepting version 6 encrypted backups. Existing
untranslated records fall back to their original text. Both descriptions are
searchable; money, source evidence and proper merchant names are preserved.

Ask “ضيف عنصر قهوة بسعر 50 جنيه وولّد له صورة” or “ولّد صورة لعنصر القهوة”.
Every AI-created item includes an automatically generated picture. The assistant
proposes `create_item` with an `image_prompt`, or
`generate_item_image` for an existing item. It generates and decodes a bounded
PNG/JPEG preview before displaying the confirmation. If the model omits the image
description, the app derives it from the item name. The AI creation path refuses
to save without its preview; provider failure leaves no partial item. Manual item
creation remains available. For a saved item, a picture change uses its existing ID
and preserves its name, price and links. A revised unsaved proposal replaces the
previous proposal and can create only one item. Only the object description
is sent to Cloudflare; financial context and the user's JWT are not forwarded.

Confirming saves the bitmap in `private_media` inside the encrypted local vault.
The image store returns the committed item after its database transaction finishes.
The assistant publishes that exact item (including its versioned image reference)
to `ItemsCubit` before emitting the successful-save reply. Home and Items consume
that same snapshot. Publishing invalidates reads started before the commit so an
old background reload cannot temporarily remove the new item or restore its old
picture. Usage/frequency metadata for existing items is retained, and the regular
background refresh can finish separately. Manual item creation/editing uses the
same immediate publication rule.

Picture generation and confirmed saving have separate localized progress labels.
No ETA is invented: picture generation still depends on the provider, and a success
reply is reserved for a committed result that has already reached the item list.
Creating an item and saving its picture are one local transaction. Replacing an
existing photo checks the original reference again so a newer photo is not
overwritten by an older preview. Cancellation or generation failure leaves the
item unchanged. Generated pictures are labeled as illustrations, not evidence of
the actual purchased product. The old image bytes remain available locally when
the reference changes; no cloud image bucket is created.

## Supported requests

- “قارن صرف الشهر ده بالشهر اللي فات” — calculates a period and currency-specific
  breakdown from all confirmed local transactions, with merchant bars.
- “صرفت كام على القهوة في يناير 2026؟” — queries the requested period and an
  optional merchant/notes substring, and displays local evidence.
- “سجّل مصروف كاش 50 جنيه قهوة النهارده” — prepares an EGP transaction and asks
  for confirmation. Cash movements use the existing atomic ledger path.
- “ضيف عنصر قهوة بسعر 50 جنيه” — creates a reusable item after confirmation;
  this alone does not spend money.
- “فكّرني بالإنترنت كل شهر يوم 15 الساعة 9 الصبح بداية من 2027-01-15 وادفع بالكارت” —
  schedules an **existing** item against the selected card, after reviewing the
  item, amount, start date, time, repeat and payment source. Notification permission
  is required. Each occurrence still requires confirmation; there is no automatic
  charge or bank payment. Existing reminders are edited from Items.
- “راجع معاملات Netflix آخر سنة واقترح أوفّر إزاي” — searches the local period,
  reports repeated merchant activity as a possible pattern, and suggests savings
  based on observed totals. It does not prove a subscription exists.

For a new recurring item, create and confirm the item first, then ask to schedule
it. Writes support EGP; statistics keep currencies separate. A new message cancels
any outstanding unconfirmed proposal. Double taps cannot execute one proposal
twice. Failed proposals require checking the ledger before requesting another
write, because an error could have happened after a commit.

## Reliability

An initial log window (December 11, 15:15–16:10 UTC) contained 25 successful
assistant responses and seven HTTP 502 responses; the longest failed invocation
lasted about 30 seconds. The original gateway collapsed provider HTTP errors,
timeouts and invalid output into generic failures, and the app rendered most as
"Could not reach the assistant". This did not establish a phone network failure.

The gateway now constrains the model with an explicit JSON Schema, including both
translations and exact operation fields. It allows one bounded generation retry
for transient provider 5xx, transport/timeouts or incomplete output. It does not
retry provider quota, credentials or safety rejection, and never writes financial
records. Chat has a 30-second first attempt and 20-second second attempt; the
client waits up to 75 seconds to cover authentication and network overhead.
No paid model fallback is used. Image generation is not automatically retried.

Live diagnostics also exposed a separate statistics loop: the provider repeatedly
returned the same read tool despite receiving its result. Once statistics have
run, the server constrains the next response to `operation:null`. The device
also stops repeated reads and keeps the evidence card if the explanation fails.
No write is retried by either mechanism. Confirmation remains the only commit.

The client distinguishes provider busy, timeout, invalid output, quota, image
failure and blocked response. A rotated access token in the same Auth session no
longer discards a successful response; an account/session change still does.
Diagnostics contain only provider, attempt, outcome/status, finish reason, token
count and elapsed milliseconds; prompts, financial context and keys are not logged.

## Privacy and data scope

### Conversation history and presentation

The header has history and new-conversation buttons. Chat headers and generated
image attachments are stored locally in the encrypted vault, scoped by account;
listing history reads only small headers. Pictures are separate records so the
history list does not load all bitmaps. Existing encrypted backups include these
records. History starts with conversations made after this feature is installed;
the earlier memory-only chat cannot be recovered.

Opening a saved conversation allows follow-up questions, while old pending write
proposals become cancelled and cannot commit. Deleting a conversation removes its
chat messages and chat images, but leaves saved ledger entries, items and reminders
intact. Ending cloud consent clears the active view and disables model calls; it
does not delete local history. Viewing history never silently enables cloud AI.

Floosy's AI identity is a circular F avatar in the header, navigation and assistant
message rows. Message text direction follows message language. Replies support
selectable paragraphs, short headings, bullets and bold amounts; no HTML or remote
links are interpreted. The model is instructed to separate totals, breakdowns and
suggestions, avoiding dense paragraphs and Markdown tables. The header adapts to
the keyboard and compact screens.

Validation for this update: 35 targeted Flutter tests passed (history persistence,
image round-trip, account isolation, expired proposals, deleting history without
deleting ledger entries, Unicode Arabic labels, and compact/keyboard UI checks).
The full analyzer is clean and all 18 gateway tests pass. A read-only physical
Android test also passed: a real Gemini reply used headings, bullets and bold
amounts, the conversation was saved and reopened from the history icon, and
transaction/item counts stayed unchanged. The regular APK was restored afterward.
Evidence: `output/floosy-history-device-report.json`,
`output/floosy-history-conversation.png`, `output/floosy-history-list.png`.

The user explicitly enables cloud AI once per account on this device. That choice
is persisted locally and restored after account preparation, including app restart
and signing back into the same account. Each account agrees separately. The cloud
disable button revokes the saved choice, while logout only clears the active view.
Late preference reads/writes cannot enable a different account. It sends the latest
16 chat messages, current/previous-month aggregates, merchant labels, current
balance totals, selected-card salary-cycle totals and up to 60 active item summaries
through Supabase to Google. Additional requested period results are aggregated
locally before transmission. The active chat view is cleared on account change
or when disabling cloud AI; saved history remains in the account's local vault.

Full SMS bodies, card numbers, transaction IDs, raw references and complete ledger
rows are not automatically uploaded. SMS notes are not used as merchant labels.
User-entered messages and manual notes can contain sensitive information, so the
disclosure asks users not to type it. Google may use free-tier content to improve
its products. The gateway does not log/store prompts or responses; hosting and
provider policies still apply.

The default-deny `FinancialNetworkBoundary` remains unchanged. A separate HTTP
client handles only the fixed assistant endpoint after the opt-in guard. There is
no background AI upload and no financial cloud synchronization. Authentication
uses the actual session JWT, and the function verifies it with Supabase Auth.

Statistics use complete local range queries, not the recent-transaction UI limit.
Purchases and cash expenses are consumption; ATM withdrawals, transfers and refunds
are displayed separately. Different currencies are never added together. Item usage
quantities come from confirmed usage; current prices are not substituted for
historical spending. Merchant matching is a case-insensitive substring match;
recurring candidates require at least three distinct dates and remain inferences.
Combined bank/cash and salary-cycle totals are withheld for mixed-currency ledgers
instead of labeling sums of unrelated currencies as EGP.

## Validation

```text
flutter analyze --no-pub
flutter test --no-pub
node --test supabase/functions/financial-assistant/index.test.mjs
```

Node 24+ can run the gateway tests using its native TypeScript support, without
provider credentials or third-party test dependencies. With Deno installed,
`deno check supabase/functions/financial-assistant/index.ts` also checks the runtime
types. Real inference and deployment checks remain necessary after live activation.

Local verification completed: Flutter analyzer clean, all 183 Flutter tests and
all 18 gateway tests passed, including independent conversation language,
bilingual record display, SQLite 6-to-7 migration and version 6 backup restore.
An Android arm64 debug APK built successfully and was installed with `-r`.
An earlier readiness test reached the live gateway with HTTP 200. Its status
reported `chat_available: false` and `image_available: false`, and the missing
image-service request returned the expected `imageNotConfigured` outcome.
The real text request displayed the unavailable message without changing the
ledger. These checks verify the deployed connection, not provider inference.
The final physical-device integration test also passed. Its explicitly simulated
tool phase saved an EGP 12.34 cash transaction, an EGP 50 coffee item with the
generated image in the encrypted vault, and a matching one-record EGP 12.34
statistic. The regular app was reinstalled with `-r` and launched afterward;
the integration-test entrypoint was not left as the phone's normal app.

Evidence is saved in `output/floosy-assistant-device-report.json`,
`output/floosy-device-item.png`, and `output/floosy-device-statistics.png`.
The normal installable APK is `output/floosy-normal-debug.apk`.

The subsequent real-provider test is
`integration_test/financial_assistant_live_test.dart`; it passed with no simulated
model or image response. It saved a labeled EGP 12.34 cash expense, created an
EGP 50 item with a 188,514-byte Cloudflare picture, showed the exact one-record
EGP 12.34 statistic and a Gemini explanation of saving EGP 1.23 at 10%, and saved
a selected-card reminder for Sunday through Thursday at 09:00. Each write was
confirmed through the app UI. Statistics did not count item creation as spending,
and scheduling did not create another transaction. The screenshot and database
checks verified that the reminder excludes Friday/Saturday.

Arabic requests in an English app returned Arabic; an English statistics request
in the Arabic app returned English. Switching the proposal to Arabic updated its
item name before confirmation. All four chat turns completed without a manual
retry, in approximately 2.45, 3.67, 9.60 and 1.98 seconds. This is a verified short
scenario, not a guarantee against future provider outages or free-tier limits.
The regular app was restored with `install -r` afterward and its process verified.
This test leaves clearly labeled dummy records and the test reminder in the
owner-approved disposable environment.

Current real-provider evidence: `output/floosy-live-report.json`,
`output/floosy-live-item.png`, `output/floosy-live-statistics.png`, and
`output/floosy-live-reminder.png`. The older readiness/simulator report above is
historical evidence and must not be used as the current provider status.

The phone scenario is `integration_test/financial_assistant_device_test.dart`.
It uses Flutter's official integration-test harness when the phone disallows ADB
input injection. First it checks the real signed-in session against the deployed
status endpoint, submits a spending question, attempts an image preview, and
verifies that the readiness test created no transactions or items. Missing provider
keys are reported explicitly; that outcome is not proof of successful inference.

For the owner's explicitly approved disposable test environment, a second phase
uses an **explicit local model simulator**, compiled only into the test entrypoint,
to exercise the real app's tools and confirmation UI. It creates one labeled cash
expense of EGP 12.34, one coffee item priced at EGP 50 with a real, previously
AI-generated picture, and a filtered statistic that must total EGP 12.34. The image
is generated by the built-in imagegen tool; it does not prove that Cloudflare's live
image service is configured. This phase leaves the labeled test data in the app.
Copy `output/imagegen/coffee-item-test.png` into the app's private support directory
as `floosy-ai-test-coffee.png` before running. No simulator is installed in the
regular application entrypoint.

The built-in imagegen prompt used for that fixture was:

> Use case: product-mockup. Asset type: a square thumbnail for the Coffee item in
> the Floosy personal expense app, used only as a test fixture. Primary request:
> photorealistic studio product photo of a single white ceramic cup filled with
> coffee on a small saucer. Centered object fully visible, simple warm off-white
> background, soft shadows, clean catalog photography. No people, text, logos,
> branding, watermark, money, or financial data.

```text
flutter test --no-pub --no-uninstall integration_test/financial_assistant_device_test.dart -d <device-id>
```

Do not run this on a user's only device data without a verified backup. The first
attempt omitted `--no-uninstall`; its automatic cleanup removed the application.

Provider references checked December 11, 2026:
[Gemini pricing](https://aistudio.google.com/docs/pricing#gemini-3.1-flash-lite),
[model](https://aistudio.google.com/docs/models/gemini-3.1-flash-lite),
[structured output](https://aistudio.google.com/docs/structured-output),
[Supabase authentication](https://supabase.com/docs/guides/functions/auth-headers).
[Cloudflare free allocation](https://developers.cloudflare.com/workers-ai/platform/pricing/),
[Flux API](https://developers.cloudflare.com/workers-ai/models/flux-1-schnell/).
