# Floosy: Clean Architecture + Cubit

المشروع مبني على طبقات منفصلة، وإدارة الحالة باستخدام `flutter_bloc`. الملف ده يوضح مسؤولية كل طبقة، وطريقة إضافة ميزة واختبارها.

## Dependency direction

```mermaid
flowchart TD
  UI[Presentation: Screens and Widgets] --> C[Cubits and immutable states]
  C --> U[Domain: Use Cases]
  C --> R[Domain: Repository Contracts]
  U --> R
  U --> E[Domain: Entities and Rules]
  D[Data: Repository Implementations] -. implements .-> R
  D --> L[Encrypted Drift / Device key store / Native services]
  D --> S[Supabase Auth / Profiles / Reference catalog]
  A[App: Composition Root] --> D
  A --> C
```

Domain imports Dart, its own types, and value annotations. It has no dependency on Flutter, Supabase, Drift, Data, or Presentation. Freezed/JSON entities retain the existing serialization contract.

## Project structure

```text
lib/
  app/
    composition_root.dart        # Constructs concrete infrastructure
    app_repositories.dart        # Explicit bundle of domain contracts
    app_runtime.dart             # Owns Cubits and coordinates app events
    app_scope.dart               # BlocProvider / RepositoryProvider and lifetime
  domain/
    entities/                    # Financial values, items, cards, profiles, auth
    repositories/                # Repository and service contracts
    services/                    # Card ownership and balance rules
    usecases/                    # Application scenarios
  data/
    repositories/                # Contract implementations
    local/                       # Drift database and local data sources
    remote/                      # Supabase data sources
    services/                    # SMS ingestion, verified legacy import, local images
  features/<feature>/presentation/
    cubit/                       # Feature state and commands
    screens/                     # Feature UI
    widgets/                     # Feature view components
  core/
    state/                       # LoadState, AsyncCubit, refresh coordination
    services/                    # App lock and platform services
    localization/                # Locale, theme, and selected-card Cubits
    theme/                       # Colors, icons, and appearance mapping
    widgets/                     # Shared UI components
  routing/
    app_routes.dart              # Route names without screen dependencies
    app_router.dart              # GoRouter configuration and access guards
```

## Use cases

| Use case | Responsibility |
| --- | --- |
| `LoadFinances` | Resolve a unique bank-qualified card and load its financial figures |
| `LoadItems` | Load items, confirmed usage quantities, and high-frequency indicators |
| `SaveItem` | Save details, upload newly selected local images, and record price changes |
| `SaveTransactionEdit` | Persist edits, learn card identity, and verify committed rows |
| `CreateManualTransaction` | Create a manual record with an explicit ID, source, and time |
| `DeleteTransaction` | Move a record to Trash, restore it, or permanently delete a trashed record, and recompute card counts |
| `ConfigureCard` | Apply card settings while preserving balances on eligibility-only changes |
| `UpdateProfile` | Update the name and phone while retaining existing profile preferences |
| `LoadBudgets` | Combine budgets with actual category spending |
| `AssistantTools` | Calculate local assistant statistics and validate confirmed item, transaction and reminder writes |

Simple commands can call a domain repository contract directly from a Cubit. Multi-step scenarios and business decisions have explicit use cases. Repository implementations own atomic persistence, synchronization, and retries. `TransactionMovementReconciler` in Data rebuilds derived ledger movements after edits; the composition root only wires it into the repository.

## Transaction recovery and card learning

Transaction options open with a long press. The header has icon buttons for the date filter, Trash and adding a transaction. Trash is a separate account-protected route at `/transactions/trash` and shows every deleted transaction for the current account, independent of the list's display filters.

Schema 8 adds nullable `transactions.deleted_at`. Moving a transaction to Trash preserves its original status, amount, card, SMS evidence, expenses, item usage and derived movements. Normal ledger queries and linked expense/movement queries exclude trashed transactions, so all balances and statistics update immediately. Restoring only clears the deletion date, reusing the original links without posting another movement. Permanent deletion is allowed from Trash only and atomically removes the transaction and its dependent expense, usage and movement rows, retaining SMS deduplication records. A pre-existing backup can still restore its own historical snapshot; there is no recovery button for permanently deleted rows. Older records deleted before this feature are not reconstructed.

Encrypted backups include the Trash state and links. Schema 6 and 7 backups remain accepted with the new optional column initialized to null. Account resets include trashed transactions. A duplicate card cannot be removed while a restorable transaction references it.

Selecting a card while completing an SMS transaction now enters the same learning and propagation path as typing its last four digits. The selected card ID is retained even with legacy duplicate card records. Propagation respects the issuing bank, transaction type, SMS identity, existing assignments and Trash state. Bank codes and full bank names use the same catalog identity for subsequent incoming SMS, and conflicting confirmations remain unresolved rather than selecting an arbitrary card.

## State ownership

- `AuthCubit` owns the session and pending authentication operations, including Google. Opening a browser is not a successful login; the real auth event completes the operation.
- `AppLockCubit` owns biometric preference loading, verification, and background relocking. Only a fresh sign-in event unlocks a session; refresh events and stream errors cannot replay an earlier sign-in.
- `FinanceCubit`, `CardsCubit`, and `ItemsCubit` own the shared financial, card, and item snapshots.
- `TransactionCommandsCubit` owns write-operation state. `TransactionsListCubit` owns local list loading, retained errors, and single-flight pull-to-refresh.
- `TransactionFilterCubit` controls display filtering independently of SMS ingestion.
- `ProfileCubit`, `BudgetsCubit`, `AnalyticsCubit`, `PocketCashCubit`, and `AIChatCubit` own their feature state.
- `ItemImageCubit` resolves a stored image reference to a display URL; its widget lifetime follows the image reference.
- `LocaleCubit`, `ThemeModeCubit`, and `SelectedCardCubit` persist preferences. Card selection emits the bank qualifier and last four digits together.

`LoadState<T>` represents loading, success, and failure while retaining displayed values during refresh. `AsyncCubit<T>` rejects obsolete results and ignores completion after closure.

`AppRuntime` coordinates streams outside widgets; Cubits do not subscribe directly to each other. `RefreshCubit` coalesces related write notifications. An account change clears the previous account's view state before new reads begin. Appearance and eye changes refresh card presentation without recalculating financial values.

The bottom navigation remembers root-tab visits back to Home. A system back
gesture first closes a detail route or dialog normally, then walks root-tab
history. Selecting Home clears that history. At Home, one back shows a localized
exit hint; a second within two seconds calls `SystemNavigator.pop`. The timer is
cancelled when the user changes tabs or the shell is disposed.

Item cards share a compact photo grid across Home and Items. Until a real photo
is selected or generated, a name-based icon is shown, including a live preview
while editing. `itemIconForName` matches Arabic/English names to stable icon keys;
creation persists the key through the shared item repository for both manual and
AI flows. Generic legacy items infer an icon at display time without rewriting
records. Explicit icon choices and real pictures take precedence.

Widgets retain transient form controllers, password visibility, and dialogs. Shared data, asynchronous command state, and business rules live in Cubits and Domain.

## Injection and lifecycle

`main.dart` initializes Supabase, creates `AppDependencies` and `AppRuntime`, and installs `AppScope`. Screens use `context.watch`, `BlocBuilder`, and `BlocListener` with explicitly imported feature Cubits.

The production scope owns its Runtime and closes subscriptions/Cubits before disposing infrastructure. Tests inject externally owned runtimes and close them explicitly. One SMS polling service lives for the application lifetime.

`SupabaseAccountRepository` translates SDK objects and failures into domain values. Session tokens and Google client secrets never enter presentation state. Existing database schemas, RLS, preference keys, and callback values remain compatible.

## Preserved behavior

- Cash item purchases retain the atomic Drift write for the transaction, expense, item usage, cash movement, and sync queue. State refresh follows the committed command.
- Usage percentage is the item's confirmed quantity divided by the total confirmed quantities across all items for the month.
- Cards sharing the same last four digits remain qualified by bank. Ambiguous legacy selection requires a user choice.
- Editing a stored image reference never treats it as a newly picked local file. A failed replacement upload preserves the old image.
- SMS parsing, duplicate protection, currency handling, and transaction timestamps continue through the existing Data services and regression tests.
- Google callbacks, biometric login, and saved locale/theme preferences keep their existing configuration.

## Adding a feature

1. Define domain values and a repository contract. Add a use case for scenarios with rules or multiple steps.
2. Implement the contract in Data, keeping SDK and storage details behind it.
3. Add a feature Cubit and immutable state; inject contracts/use cases through its constructor.
4. Register concrete dependencies in the composition root and choose the appropriate Cubit lifetime.
5. Let screens render state and invoke commands without importing Data implementations or SDKs.
6. Test rules and state transitions, plus UI/integration behavior where their wiring matters.

## Verification

```sh
flutter pub get
flutter analyze
flutter test
flutter build apk --debug --no-pub --target-platform android-arm64
```

The tests in `test/` cover the encrypted vault, financial migration, production
composition without financial HTTP, account changes during preparation, Arabic
layout, card appearance, sender rejection and passwords. Financial regressions
exercise real in-memory Drift databases; file encryption tests use SQLite3MC.

After changing Freezed entities or Drift definitions:

```sh
dart run build_runner build --delete-conflicting-outputs
```

Freezed/JSON generated files live beside their entities in `domain/entities`.
The encrypted local-first update uses schema version 6. The active vault is
generation v2 after the owner-authorized test-data reset in release 1.0.1+7;
startup initializes locally and does not invoke the historical cloud importer.
Financial adapters are bound to local
storage in `composition_root.dart`; their legacy `RemoteDataSource` base types
are transitional contracts, not active network synchronization. Normal Supabase
traffic has a default-deny financial boundary. The explicitly enabled
[cloud financial assistant](financial-assistant.md) uses a separate authenticated
gateway for aggregated context; calculations and confirmed writes remain local. See
[the local-first rollout and validation details](local-first-migration.md),
including production changes awaiting approval and platform limits.
