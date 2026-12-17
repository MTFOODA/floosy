import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:floosy/app/app_repositories.dart';
import 'package:floosy/app/app_runtime.dart';
import 'package:floosy/app/app_scope.dart';
import 'package:floosy/app/composition_root.dart';
import 'package:floosy/core/localization/app_localizations.dart';
import 'package:floosy/core/widgets/common/bottom_navigation.dart';
import 'package:floosy/data/local/database/app_database.dart' as db;
import 'package:floosy/domain/entities/auth_session.dart';
import 'package:floosy/domain/entities/sms_ingestion_result.dart';
import 'package:floosy/domain/entities/transaction_model.dart';
import 'package:floosy/domain/entities/user_model.dart';
import 'package:floosy/domain/entities/recurring_item.dart';
import 'package:floosy/features/items/presentation/widgets/item_editor_dialog.dart';
import 'package:floosy/features/items/presentation/widgets/item_occurrence_dialog.dart';
import 'package:floosy/features/settings/presentation/widgets/change_password_dialog.dart';
import 'package:floosy/features/settings/presentation/widgets/credit_card_config_dialog.dart';
import 'package:floosy/features/settings/presentation/widgets/backup_actions.dart';
import 'package:floosy/features/settings/presentation/widgets/local_privacy_dialog.dart';
import 'package:floosy/features/dashboard/presentation/widgets/salary_setup_dialog.dart';
import 'package:floosy/features/transactions/presentation/widgets/transaction_filter_sheet.dart';
import 'package:floosy/domain/repositories/auth_repository.dart';
import 'package:floosy/domain/repositories/sms_repository.dart';
import 'package:floosy/features/dashboard/presentation/screens/dashboard_screen.dart';
import 'package:floosy/features/transactions/presentation/screens/transactions_screen.dart';
import 'package:floosy/features/transactions/presentation/screens/transaction_trash_screen.dart';
import 'package:floosy/features/transactions/presentation/screens/add_transaction_screen.dart';
import 'package:floosy/features/analytics/presentation/screens/analytics_screen.dart';
import 'package:floosy/features/ai/presentation/screens/ai_chat_screen.dart';
import 'package:floosy/features/settings/presentation/screens/settings_screen.dart';
import 'package:floosy/features/settings/presentation/screens/profile_screen.dart';
import 'package:floosy/features/settings/presentation/screens/detected_cards_screen.dart';
import 'package:floosy/features/settings/presentation/screens/ios_bank_messages_screen.dart';
import 'package:floosy/features/items/presentation/screens/items_screen.dart';
import 'package:floosy/features/notifications/presentation/screens/notifications_screen.dart';
import 'package:floosy/features/pocket_cash/presentation/screens/pocket_cash_screen.dart';
import 'package:floosy/features/budgets/presentation/screens/budgets_screen.dart';
import 'package:floosy/features/auth/presentation/screens/login_screen.dart';
import 'package:floosy/features/auth/presentation/screens/register_screen.dart';
import 'package:floosy/features/auth/presentation/screens/forgot_password_screen.dart';
import 'package:floosy/features/onboarding/presentation/screens/onboarding_screen.dart';
import 'package:floosy/theme/app_theme.dart';

class _Account extends Fake implements AccountRepository {
  @override
  AccountSession get session => const AccountSession(
    AccountUser(id: 'review', email: 'review@example.com'),
  );
  @override
  Stream<AccountUpdate> get changes => const Stream.empty();
}

class _Sms extends Fake implements SmsRepository {
  @override
  void start() {}
  @override
  void stop() {}
  @override
  Future<SmsIngestionResult> scanNow({bool fullScan = false}) async =>
      const SmsIngestionResult(
        scanned: 0,
        transactionsCreated: 0,
        duplicatesOrSkipped: 0,
        errors: 0,
      );
}

final _locales = <String, AppLocalizations>{};

class _Delegate extends LocalizationsDelegate<AppLocalizations> {
  const _Delegate();
  @override
  bool isSupported(Locale locale) => _locales.containsKey(locale.languageCode);
  @override
  Future<AppLocalizations> load(Locale locale) =>
      SynchronousFuture(_locales[locale.languageCode]!);
  @override
  bool shouldReload(_Delegate old) => false;
}

const _screens = <String, Widget>{
  '/dashboard': DashboardScreen(),
  '/transactions': TransactionsScreen(),
  '/transactions/trash': TransactionTrashScreen(),
  '/analytics': AnalyticsScreen(),
  '/ai': TickerMode(enabled: false, child: AIChatScreen()),
  '/settings': SettingsScreen(),
  '/settings/profile': ProfileScreen(),
  '/settings/detected-cards': DetectedCardsScreen(),
  '/items': ItemsScreen(),
  '/notifications': NotificationsScreen(),
  '/pocket-cash': PocketCashScreen(),
  '/budgets': BudgetsScreen(),
  '/transactions/add': AddTransactionScreen(),
  '/onboarding': OnboardingScreen(),
  '/login': LoginScreen(),
  '/register': RegisterScreen(),
  '/forgot-password': ForgotPasswordScreen(),
  '/ios-messages': IosBankMessagesScreen(),
};
const _tabs = {'/dashboard', '/transactions', '/analytics', '/ai', '/settings'};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    if (const bool.fromEnvironment('UI_PREVIEW')) {
      for (final entry in {
        'Review UI': 'C:/Windows/Fonts/tahoma.ttf',
        'MaterialIcons':
            'C:/flutter/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
      }.entries) {
        final loader = FontLoader(entry.key)
          ..addFont(
            File(
              entry.value,
            ).readAsBytes().then((b) => ByteData.sublistView(b)),
          );
        await loader.load();
      }
    }
    for (final code in ['ar', 'en']) {
      final l = AppLocalizations(Locale(code));
      await l.load();
      _locales[code] = l;
    }
  });
  for (final language in ['ar', 'en']) {
    for (final size in [const Size(320, 740), const Size(390, 844)]) {
      testWidgets('$language app screens at ${size.width} with enlarged text', (
        tester,
      ) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        SharedPreferences.setMockInitialValues({});
        late SupabaseClient client;
        late AppDependencies dependencies;
        late AppRuntime runtime;
        await tester.runAsync(() async {
          client = SupabaseClient(
            'https://local.invalid',
            'local-only',
            httpClient: MockClient(
              (_) async => throw StateError('UI review must stay offline'),
            ),
          );
          dependencies = AppDependencies(
            client: client,
            database: db.AppDatabase(NativeDatabase.memory()),
          )..currentUserId = () => 'review';
          final r = dependencies.repositories();
          runtime = AppRuntime(
            AppRepositories(
              auth: _Account(),
              sms: _Sms(),
              preferences: r.preferences,
              biometrics: r.biometrics,
              money: r.money,
              items: r.items,
              cards: r.cards,
              profile: r.profile,
              budgets: r.budgets,
              transactions: r.transactions,
              cash: r.cash,
              queries: r.queries,
              mappings: r.mappings,
              salary: r.salary,
              recurringItems: r.recurringItems,
              bindNotificationUser: r.bindNotificationUser,
              prepareUser: dependencies.prepareUser,
            ),
          );
          await runtime.retryPreparation().timeout(const Duration(seconds: 20));
          final card = await dependencies.detectedCardRepository.upsertCard(
            userId: 'review',
            last4: '1234',
            bankName: 'CIB',
          );
          await dependencies.moneyRepository.recordSmsTransaction(
            userId: 'review',
            transaction: Transaction(
              id: 'income',
              userId: 'review',
              type: TransactionType.income,
              source: TransactionSource.manual,
              amountMinor: 123456789,
              currency: 'EGP',
              cardId: card.id,
              cardLast4: '1234',
              transactionDate: DateTime.now(),
              fingerprint: 'review-income',
            ),
          );
          await dependencies.itemRepository.createItem(
            userId: 'review',
            name: 'Everyday transportation and breakfast',
            nameAr: 'مواصلات وفطار ومصاريف يومية',
            priceMinor: 2500,
            currency: 'EGP',
          );
          await runtime.locale.setLocale(Locale(language));
          await runtime.selection.setSelectedCard('1234', bankName: 'CIB');
          await runtime.reload();
          runtime.profile.clear(
            const UserProfile(id: 'review', fullName: 'محمد أحمد عبد الرحمن'),
          );
        });
        final boundaryKey = GlobalKey();
        final router = GoRouter(
          initialLocation: '/dashboard',
          routes: [
            for (final entry in _screens.entries)
              GoRoute(
                path: entry.key,
                builder: (_, __) => _tabs.contains(entry.key)
                    ? FloosyBottomNav(child: entry.value)
                    : entry.value,
              ),
          ],
        );
        final errors = <String>[];
        final failures = <String>[];
        final oldError = FlutterError.onError;
        FlutterError.onError = (details) {
          errors.add(details.toString());
        };
        try {
          await tester.pumpWidget(
            AppScope(
              runtime: runtime,
              child: MaterialApp.router(
                routerConfig: router,
                locale: Locale(language),
                supportedLocales: supportedLocales,
                theme: const bool.fromEnvironment('UI_PREVIEW')
                    ? AppTheme.darkTheme.copyWith(
                        textTheme: AppTheme.darkTheme.textTheme.apply(
                          fontFamily: 'Review UI',
                        ),
                        primaryTextTheme: AppTheme.darkTheme.primaryTextTheme
                            .apply(fontFamily: 'Review UI'),
                      )
                    : AppTheme.darkTheme,
                localizationsDelegates: const [
                  _Delegate(),
                  GlobalMaterialLocalizations.delegate,
                  GlobalWidgetsLocalizations.delegate,
                  GlobalCupertinoLocalizations.delegate,
                ],
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: TextScaler.linear(size.width == 320 ? 1.4 : 1),
                  ),
                  child: RepaintBoundary(key: boundaryKey, child: child!),
                ),
              ),
            ),
          );
          for (final route in _screens.keys) {
            router.go(route);
            await tester.pumpAndSettle();
            final firstErrors = errors.toList();
            errors.clear();
            for (final error in firstErrors) {
              debugPrint('UI_REVIEW $language ${size.width} $route $error');
            }
            failures.addAll(firstErrors.map((e) => '$language $route: $e'));
            if ({
              '/ai',
              '/login',
              '/register',
              '/transactions/add',
              '/settings/profile',
            }.contains(route)) {
              tester.view.viewInsets = const FakeViewPadding(bottom: 280);
              await tester.pumpAndSettle();
              final inputErrors = errors.toList();
              errors.clear();
              failures.addAll(
                inputErrors.map((e) => '$language keyboard $route: $e'),
              );
              tester.view.resetViewInsets();
              await tester.pumpAndSettle();
            }
            if (const bool.fromEnvironment('UI_PREVIEW') && size.width == 390) {
              await tester.runAsync(() async {
                final boundary =
                    boundaryKey.currentContext!.findRenderObject()
                        as RenderRepaintBoundary;
                final image = await boundary.toImage(pixelRatio: 1);
                final bytes = await image.toByteData(
                  format: ui.ImageByteFormat.png,
                );
                final path = route.replaceAll('/', '_');
                await File(
                  'output/ui-review-$language$path.png',
                ).writeAsBytes(bytes!.buffer.asUint8List());
                image.dispose();
              });
            }
            final scroll = find.byType(Scrollable);
            if (scroll.evaluate().isNotEmpty) {
              await tester.drag(scroll.first, const Offset(0, -550));
              await tester.pumpAndSettle();
              final lowerErrors = errors.toList();
              errors.clear();
              for (final error in lowerErrors) {
                debugPrint(
                  'UI_REVIEW_LOWER $language ${size.width} $route $error',
                );
              }
              failures.addAll(
                lowerErrors.map((e) => '$language lower $route: $e'),
              );
            }
          }
          router.go('/items');
          await tester.pumpAndSettle();
          final dialogContext = tester.element(find.byType(ItemsScreen));
          final dialogs = <String, Widget>{
            'item': ItemEditorDialog(
              requestReminderPermission: () async => true,
            ),
            'extra': ItemOccurrenceDialog(
              addExtra: true,
              occurrence: ItemOccurrence(
                id: 'review',
                userId: 'review',
                itemId: 'item',
                revision: 'v',
                name: 'Breakfast',
                nameEn: 'Breakfast',
                nameAr: 'الفطار',
                currency: 'EGP',
                cardId: 'card',
                due: DateTime(2026),
                amountMinor: 2500,
                notificationId: 1,
                payWithCash: true,
              ),
            ),
            'password': const ChangePasswordDialog(),
            'credit': const CreditCardConfigDialog(cardId: 'review'),
            'backup': const BackupPasswordDialog(creating: true),
            'filter': const TransactionFilterSheet(),
          };
          for (final entry in dialogs.entries) {
            showDialog<void>(
              context: dialogContext,
              builder: (_) => entry.value,
            );
            await tester.pumpAndSettle();
            final dialogErrors = errors.toList();
            errors.clear();
            failures.addAll(
              dialogErrors.map((e) => '$language dialog ${entry.key}: $e'),
            );
            for (final error in dialogErrors) {
              debugPrint('UI_DIALOG ${entry.key} $language $error');
            }
            if (find.byType(TextField).evaluate().isNotEmpty ||
                find.byType(TextFormField).evaluate().isNotEmpty) {
              tester.view.viewInsets = const FakeViewPadding(bottom: 280);
              await tester.pumpAndSettle();
              final keyboardErrors = errors.toList();
              errors.clear();
              failures.addAll(
                keyboardErrors.map(
                  (e) => '$language keyboard ${entry.key}: $e',
                ),
              );
              for (final error in keyboardErrors) {
                debugPrint('UI_KEYBOARD ${entry.key} $language $error');
              }
              tester.view.resetViewInsets();
            }
            Navigator.of(dialogContext, rootNavigator: true).pop();
            await tester.pumpAndSettle();
          }
          showLocalPrivacyDialog(dialogContext);
          await tester.pumpAndSettle();
          failures.addAll(errors);
          errors.clear();
          Navigator.of(dialogContext, rootNavigator: true).pop();
          await tester.pumpAndSettle();
          showSalarySetupDialog(
            dialogContext,
            currentBalanceMinor: 123456789,
            onSave: (_, __, ___, ____, _____) async {},
          );
          await tester.pumpAndSettle();
          failures.addAll(errors);
          errors.clear();
          Navigator.of(dialogContext, rootNavigator: true).pop();
          await tester.pumpAndSettle();
          expect(failures, isEmpty);
        } finally {
          FlutterError.onError = oldError;
          await tester.pumpWidget(const SizedBox.shrink());
          router.dispose();
          await tester.runAsync(() async {
            await runtime.close();
            await dependencies.close();
            await client.dispose();
          });
        }
      });
    }
  }
}
