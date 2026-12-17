import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:floosy/core/localization/app_localizations.dart';
import 'package:floosy/data/local/database/app_database.dart' as db;
import 'package:floosy/data/local/datasources/transaction_local_datasource.dart';
import 'package:floosy/domain/entities/assistant_reply.dart';
import 'package:floosy/domain/entities/detected_card_model.dart';
import 'package:floosy/domain/entities/transaction_model.dart';
import 'package:floosy/features/ai/presentation/cubit/ai_chat_cubit.dart';
import 'package:floosy/features/ai/presentation/widgets/assistant_cards.dart';
import 'package:floosy/features/transactions/presentation/widgets/transaction_widgets.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final language in ['ar', 'en']) {
    testWidgets(
      'card change previews show target, values and confirmation in $language',
      (tester) async {
        tester.view.physicalSize = const Size(320, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final ar = AppLocalizations(const Locale('ar'));
        final en = AppLocalizations(const Locale('en'));
        await tester.runAsync(() async {
          await ar.load();
          await en.load();
        });
        final l = language == 'ar' ? ar : en;
        var confirmations = 0;
        for (final entry in <String, Map<String, dynamic>>{
          'update_card_appearance': {
            'color_a': '#0000FF',
            'color_b': '#00FF00',
          },
          'configure_card_credit': {
            'is_credit_card': true,
            'credit_limit_minor': 500000,
            'cash_withdrawal_enabled': true,
          },
          'add_card_balance': {'amount_minor': 20000},
          'set_card_balance': {'balance_minor': 70000},
          'configure_salary': {
            'monthly_salary_minor': 1500000,
            'cycle_start_day': 25,
            'auto_detect_salary': false,
          },
        }.entries) {
          await tester.pumpWidget(
            MaterialApp(
              locale: Locale(language),
              supportedLocales: supportedLocales,
              localizationsDelegates: [
                _LoadedTranslations(ar, en),
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              home: Scaffold(
                body: SingleChildScrollView(
                  child: AssistantActionCard(
                    message: ChatMessage(
                      text: 'Review',
                      isUser: false,
                      card: DetectedCard(
                        id: 'cib',
                        userId: 'u',
                        bankName: 'CIB',
                        last4: '1234',
                      ),
                      action: AssistantOperation(entry.key, {
                        'bank_name': 'CIB',
                        'card_last4': '1234',
                        ...entry.value,
                      }),
                      actionStatus: ChatActionStatus.pending,
                    ),
                    busy: false,
                    confirm: () => confirmations++,
                    reject: () {},
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text(l['aiReviewCardChange']), findsOneWidget);
          expect(find.textContaining('1234'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.tap(find.text(l['aiConfirmAction']));
          await tester.pumpAndSettle();
        }
        expect(confirmations, 5);
      },
    );
  }
  final expense = Transaction(
    id: 'expense',
    userId: 'u',
    type: TransactionType.cash_expense,
    source: TransactionSource.ai_assisted,
    amountMinor: 5000,
    transactionDate: DateTime(2026, 12, 11),
    fingerprint: 'expense',
    notes: 'Coffee',
    notesAr: 'قهوة',
  );

  test('version 6 upgrades without losing existing transactions', () async {
    final raw = sqlite3.openInMemory();
    var database = db.AppDatabase(
      NativeDatabase.opened(raw, closeUnderlyingOnClose: false),
    );
    await TransactionLocalDataSource(database).insertTransaction(expense);
    await database.close();
    raw.execute('ALTER TABLE transactions DROP COLUMN notes_ar');
    raw.execute('ALTER TABLE transactions DROP COLUMN deleted_at');
    raw.execute('PRAGMA user_version=6');
    database = db.AppDatabase(NativeDatabase.opened(raw));
    addTearDown(database.close);
    final source = TransactionLocalDataSource(database);
    final restored = (await source.getTransactionsByUserId('u')).single;
    expect(restored.notes, 'Coffee');
    expect(restored.amountMinor, 5000);
    expect(restored.notesAr, isNull);
    await source.updateTransaction(restored.copyWith(notesAr: 'قهوة'));
    expect((await source.getTransactionsByUserId('u')).single.notesAr, 'قهوة');
  });

  for (final language in ['ar', 'en']) {
    testWidgets(
      'transaction review shows the exact date and local time in $language',
      (tester) async {
        final ar = AppLocalizations(const Locale('ar'));
        final en = AppLocalizations(const Locale('en'));
        await tester.runAsync(() async {
          await ar.load();
          await en.load();
        });
        await tester.pumpWidget(
          MaterialApp(
            locale: Locale(language),
            supportedLocales: supportedLocales,
            localizationsDelegates: [
              _LoadedTranslations(ar, en),
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: Scaffold(
              body: SingleChildScrollView(
                child: AssistantActionCard(
                  message: ChatMessage(
                    text: 'Review',
                    isUser: false,
                    action: AssistantOperation('create_transaction', {
                      'type': 'cash_expense',
                      'amount_minor': 5000,
                      'note': 'Coffee',
                      'note_ar': 'قهوة',
                      'date': '2026-12-15',
                      'time': '15:30',
                      'payment_source': 'none',
                    }),
                    actionStatus: ChatActionStatus.pending,
                  ),
                  busy: false,
                  confirm: () {},
                  reject: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('2026-12-15 15:30'), findsOneWidget);
        expect(find.text(language == 'ar' ? 'قهوة' : 'Coffee'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'saved expenses and proposals update when app language switches',
    (tester) async {
      final locale = ValueNotifier(const Locale('en'));
      addTearDown(locale.dispose);
      final ar = AppLocalizations(const Locale('ar'));
      final en = AppLocalizations(const Locale('en'));
      await tester.runAsync(() async {
        await ar.load();
        await en.load();
      });
      await tester.pumpWidget(
        ValueListenableBuilder<Locale>(
          valueListenable: locale,
          builder: (_, value, __) => MaterialApp(
            locale: value,
            supportedLocales: supportedLocales,
            localizationsDelegates: [
              _LoadedTranslations(ar, en),
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: Scaffold(
              body: SingleChildScrollView(
                child: Column(
                  children: [
                    TransactionCard(
                      transaction: expense,
                      isCredit: false,
                      icon: Icons.coffee,
                    ),
                    AssistantActionCard(
                      message: ChatMessage(
                        text: 'Review',
                        isUser: false,
                        action: AssistantOperation('create_item', {
                          'name': 'Internet',
                          'name_ar': 'إنترنت',
                          'price_minor': 5000,
                        }),
                        actionStatus: ChatActionStatus.pending,
                      ),
                      busy: false,
                      confirm: () {},
                      reject: () {},
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Coffee'), findsOneWidget);
      expect(find.text('Internet'), findsOneWidget);
      expect(find.text('قهوة'), findsNothing);
      locale.value = const Locale('ar');
      await tester.pumpAndSettle();
      expect(find.text('قهوة'), findsOneWidget);
      expect(find.text('إنترنت'), findsOneWidget);
      expect(find.text('Coffee'), findsNothing);
      expect(find.text('Internet'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}

class _LoadedTranslations extends LocalizationsDelegate<AppLocalizations> {
  final AppLocalizations ar, en;
  const _LoadedTranslations(this.ar, this.en);
  @override
  bool isSupported(Locale locale) => true;
  @override
  Future<AppLocalizations> load(Locale locale) async =>
      locale.languageCode == 'ar' ? ar : en;
  @override
  bool shouldReload(_LoadedTranslations old) => false;
}
