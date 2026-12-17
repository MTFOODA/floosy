import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:floosy/core/localization/app_localizations.dart';
import 'package:floosy/domain/entities/auth_session.dart';
import 'package:floosy/domain/entities/transaction_model.dart';
import 'package:floosy/domain/entities/trashed_transaction.dart';
import 'package:floosy/domain/repositories/auth_repository.dart';
import 'package:floosy/domain/repositories/detected_card_repository.dart';
import 'package:floosy/domain/repositories/money_repository.dart';
import 'package:floosy/domain/repositories/transaction_repository.dart';
import 'package:floosy/domain/usecases/create_manual_transaction.dart';
import 'package:floosy/domain/usecases/delete_transaction.dart';
import 'package:floosy/features/auth/presentation/cubit/auth_cubit.dart';
import 'package:floosy/features/settings/presentation/cubit/cards_cubit.dart';
import 'package:floosy/features/transactions/presentation/cubit/transaction_commands_cubit.dart';
import 'package:floosy/features/transactions/presentation/screens/transaction_trash_screen.dart';
import 'package:floosy/features/transactions/presentation/widgets/transaction_widgets.dart';

class _Account extends Fake implements AccountRepository {
  @override
  AccountSession get session => const AccountSession(AccountUser(id: 'u'));
  @override
  Stream<AccountUpdate> get changes => const Stream.empty();
}

class _Transactions extends Fake implements TransactionRepository {}

class _Cards extends Fake implements DetectedCardRepository {}

class _Money extends Fake implements MoneyRepository {}

class _Delete extends Fake implements DeleteTransaction {}

class _Manual extends Fake implements CreateManualTransaction {}

class _Commands extends TransactionCommandsCubit {
  _Commands()
    : super(
        _Transactions(),
        () => 'u',
        () {},
        (_) => throw UnimplementedError(),
        _Delete(),
        _Manual(),
      );
  final rows = <TrashedTransaction>[];
  final restored = <String>[];
  final deleted = <String>[];
  bool fail = false;
  @override
  Future<List<TrashedTransaction>> getTrashedTransactions() async =>
      rows.toList();
  @override
  Future<Map<String, String>> bankNamesForTransactions(String userId) async =>
      {};
  @override
  Future<void> restoreTransaction(String id) async {
    if (fail) throw StateError('Storage unavailable');
    restored.add(id);
    rows.removeWhere((r) => r.transaction.id == id);
  }

  @override
  Future<void> permanentlyDeleteTransaction(String id) async {
    deleted.add(id);
    rows.removeWhere((r) => r.transaction.id == id);
  }
}

final _translations = <String, AppLocalizations>{};

class _Translations extends LocalizationsDelegate<AppLocalizations> {
  const _Translations();
  @override
  bool isSupported(Locale locale) => true;
  @override
  Future<AppLocalizations> load(Locale locale) =>
      SynchronousFuture(_translations[locale.languageCode]!);
  @override
  bool shouldReload(_Translations old) => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final language in ['ar', 'en']) {
      final l = AppLocalizations(Locale(language));
      await l.load();
      _translations[language] = l;
    }
  });
  for (final language in ['ar', 'en']) {
    testWidgets(
      'Trash restores, cancels permanent delete and confirms it in $language',
      (tester) async {
        tester.view.physicalSize = const Size(320, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final auth = AuthCubit(_Account());
        final cards = CardsCubit(_Cards(), _Money(), () => 'u', () {});
        final commands = _Commands();
        final l = _translations[language]!;
        for (final id in ['first', 'second']) {
          commands.rows.add(
            TrashedTransaction(
              Transaction(
                id: id,
                userId: 'u',
                type: TransactionType.purchase,
                source: TransactionSource.sms,
                amountMinor: 12345,
                transactionDate: DateTime(2026, 12, 14),
                fingerprint: id,
                notes: 'Test shop',
              ),
              DateTime(2026, 12, 14, 12),
            ),
          );
        }
        try {
          await tester.pumpWidget(
            MultiBlocProvider(
              providers: [
                BlocProvider.value(value: auth),
                BlocProvider.value(value: cards),
                BlocProvider<TransactionCommandsCubit>.value(value: commands),
              ],
              child: MaterialApp(
                locale: Locale(language),
                supportedLocales: supportedLocales,
                localizationsDelegates: const [
                  _Translations(),
                  GlobalMaterialLocalizations.delegate,
                  GlobalWidgetsLocalizations.delegate,
                  GlobalCupertinoLocalizations.delegate,
                ],
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(textScaler: const TextScaler.linear(1.4)),
                  child: child!,
                ),
                home: const TransactionTrashScreen(),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.byType(TransactionCard), findsNWidgets(2));
          final restore = find
              .widgetWithText(TextButton, l['transactionRestore'])
              .first;
          await tester.ensureVisible(restore);
          commands.fail = true;
          await tester.tap(restore);
          await tester.pumpAndSettle();
          expect(find.text(l['saveFailed']), findsOneWidget);
          expect(commands.rows, hasLength(2));
          await tester.pump(const Duration(seconds: 5));
          await tester.pumpAndSettle();
          commands.fail = false;
          await tester.tap(restore);
          await tester.pumpAndSettle();
          expect(commands.restored, ['first']);
          expect(find.byType(TransactionCard), findsOneWidget);
          final remove = find.widgetWithText(
            TextButton,
            l['transactionDeleteForever'],
          );
          await tester.ensureVisible(remove);
          await tester.tap(remove);
          await tester.pumpAndSettle();
          expect(find.text(l['transactionDeleteForeverTitle']), findsOneWidget);
          await tester.tap(find.widgetWithText(TextButton, l['cancel']));
          await tester.pumpAndSettle();
          expect(commands.deleted, isEmpty);
          await tester.tap(remove);
          await tester.pumpAndSettle();
          await tester.tap(
            find.widgetWithText(FilledButton, l['transactionDeleteForever']),
          );
          await tester.pumpAndSettle();
          expect(commands.deleted, ['second']);
          expect(find.text(l['transactionTrashEmpty']), findsOneWidget);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.runAsync(() async {
            await auth.close();
            await cards.close();
            await commands.close();
          });
        }
      },
    );
  }
}
