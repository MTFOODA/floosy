# Floosy

Floosy is a Flutter personal finance app for tracking transactions and expenses, managing cash and budgets, and reviewing spending activity. It supports Arabic and English.

## Key features

- Track transactions and expenses, including bank SMS detection on Android and Shortcuts-based bank message import on iPhone (iOS 16+).
- Manage cash balances and reusable expense items.
- Schedule item reminders by time, weekdays, monthly intervals, or Gregorian/Hijri years. Confirm a deduction, add an extra amount for one occurrence, or skip it.
- Review pending and completed reminders in a grouped notification inbox, with item photos and action times.
- Review possible delayed bank settlement messages without deducting the purchase twice. Repeated deliveries of the same bank SMS are skipped automatically.
- Set budgets and review spending analytics.
- Use a Gemini assistant for spending analysis, savings suggestions, confirmed
  transaction/item additions, recurring item reminders, generated item-picture previews,
  and encrypted local conversation history with readable data summaries. See the
  [assistant setup guide](docs/financial-assistant.md) to activate the free-tier gateway.
- Switch between Arabic and English, including right-to-left Arabic layouts.

## Technology stack

- **Flutter and Dart** for the application.
- **Clean Architecture** with **flutter_bloc (Cubit)** for state management and **GoRouter** for navigation. See [architecture documentation](docs/architecture.md).
- **Supabase** for authentication, profiles, and public reference data.
- **Drift and encrypted SQLite** for financial data stored on the device, with encrypted backup and restore.
- **Gemini via a Supabase Edge Function** for explicitly enabled cloud AI; provider secrets stay on the server.

## Prerequisites and setup

- Flutter and Dart SDK versions compatible with `pubspec.yaml` and the committed `pubspec.lock`.
- Android SDK for building or running the Android app.
- A Supabase project.

```bash
git clone https://github.com/MTFOODA/floosy.git
cd floosy
flutter pub get
```

Configure Supabase as described below, then start the app on a connected device or emulator:

```bash
flutter run
```

For the database schema and backend setup, follow the [Supabase setup guide](supabase/README.md).

## Required configuration

The app reads its Supabase credentials from constants in `lib/config/supabase_config.dart`. Set `url` to your project's URL and `publishableKey` to its publishable (anon) key:

```dart
class SupabaseConfig {
  static const String url = 'https://<project-ref>.supabase.co';
  static const String publishableKey = '<supabase-publishable-or-anon-key>';
}
```

Use only a client-safe publishable/anon key; never put a service-role key in the app. App startup does not load an `.env` file.

## Validation and builds

Check the application source:

```bash
flutter analyze
flutter test
```

Build a release APK for Android:

```bash
flutter build apk --release
```

To install a personal test build on an iPhone from Windows, see the [iPhone installation guide](docs/iphone-installation.md). For real incoming messages on iPhone, enable [Shortcuts message import](docs/ios-bank-messages.md). Direct SMS inbox reading is implemented for Android only.
