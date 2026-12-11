import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:floosy/core/localization/app_localizations.dart';
import 'package:floosy/data/local/database/app_database.dart' as db;
import 'package:floosy/data/local/datasources/transaction_local_datasource.dart';
import 'package:floosy/domain/entities/assistant_reply.dart';
import 'package:floosy/domain/entities/transaction_model.dart';
import 'package:floosy/features/ai/presentation/cubit/ai_chat_cubit.dart';
import 'package:floosy/features/ai/presentation/widgets/assistant_cards.dart';
import 'package:floosy/features/transactions/presentation/widgets/transaction_widgets.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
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
