import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:floosy/core/localization/app_localizations.dart';
import 'package:floosy/domain/entities/auth_session.dart';
import 'package:floosy/domain/entities/credit_repayment.dart';
import 'package:floosy/domain/entities/detected_card_model.dart';
import 'package:floosy/domain/entities/transaction_model.dart';
import 'package:floosy/domain/repositories/auth_repository.dart';
import 'package:floosy/domain/repositories/credit_repayment_repository.dart';
import 'package:floosy/features/auth/presentation/cubit/auth_cubit.dart';
import 'package:floosy/features/credit/presentation/cubit/credit_repayments_cubit.dart';
import 'package:floosy/features/credit/presentation/screens/credit_repayments_screen.dart';
import 'package:floosy/features/settings/presentation/widgets/credit_card_config_dialog.dart';

class _Account extends Fake implements AccountRepository {
  @override
  AccountSession? get session => const AccountSession(AccountUser(id: 'u'));
  @override
  Stream<AccountUpdate> get changes => const Stream.empty();
}

class _Repo extends Fake implements CreditRepaymentRepository {
  CreditRepaymentSnapshot snapshot = const CreditRepaymentSnapshot();
  String? credited;
  final acknowledged = <String>[];
  int confirmations = 0;
  @override
  Stream<CreditNotificationAction> get actions => const Stream.empty();
  @override
  CreditNotificationAction? takeLaunchAction() => null;
  @override
  Future<CreditRepaymentSnapshot> synchronize(
    String userId, {
    required bool arabic,
  }) async => snapshot;
  @override
  Future<void> acknowledge(
    String userId,
    String id, {
    bool acknowledged = true,
  }) async {
    this.acknowledged.add(id);
  }

  @override
  Future<String> confirm(
    String userId,
    String id,
    String cardId, {
    required String expectedStamp,
    String? existingReceiptId,
  }) async {
    credited = cardId;
    confirmations++;
    return 'repayment';
  }
}

class _Loaded extends LocalizationsDelegate<AppLocalizations> {
  final AppLocalizations value;
  const _Loaded(this.value);
  @override
  bool isSupported(Locale locale) => true;
  @override
  Future<AppLocalizations> load(Locale locale) => SynchronousFuture(value);
  @override
  bool shouldReload(_Loaded old) => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final language in ['ar', 'en']) {
    testWidgets(
      'credit settings preserve decimal limit and independently choose funding card and days in $language',
      (tester) async {
        tester.view.physicalSize = const Size(320, 760);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final l = AppLocalizations(Locale(language));
        await tester.runAsync(l.load);
        final auth = AuthCubit(_Account());
        final source = DetectedCard(
          id: 'source',
          userId: 'u',
          last4: '5143',
          bankName: 'CIB',
        );
        CreditCardConfigResult? saved;
        await tester.pumpWidget(
          BlocProvider.value(
            value: auth,
            child: MaterialApp(
              locale: Locale(language),
              supportedLocales: supportedLocales,
              localizationsDelegates: [
                _Loaded(l),
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              home: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () async {
                      saved = await showDialog<CreditCardConfigResult>(
                        context: context,
                        builder: (_) => CreditCardConfigDialog(
                          cardId: 'credit',
                          fundingCards: [source],
                          currentConfig: const CreditCardConfig(
                            cardId: 'credit',
                            isCreditCard: true,
                            creditLimitMinor: 123456,
                            currentBalanceMinor: 90000,
                            cashWithdrawalEnabled: false,
                          ),
                        ),
                      );
                    },
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        final card = find.byKey(const ValueKey('credit-funding-card'));
        await tester.ensureVisible(card);
        await tester.tap(card);
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('5143').last);
        await tester.pumpAndSettle();
        final interval = find.byKey(const ValueKey('credit-reminder-days'));
        await tester.ensureVisible(interval);
        await tester.enterText(interval, language == 'ar' ? '٥' : '5');
        final days = find.byKey(const ValueKey('credit-estimated-days'));
        await tester.ensureVisible(days);
        await tester.enterText(days, language == 'ar' ? '٥٥' : '55');
        tester.testTextInput.hide();
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ElevatedButton, l['save']));
        await tester.pumpAndSettle();
        expect(saved!.creditLimitMinor, 123456);
        expect(saved!.repaymentSettings!.fundingCardId, 'source');
        expect(saved!.repaymentSettings!.reminderDays, 5);
        expect(saved!.repaymentSettings!.estimatedDays, 55);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(auth.close);
      },
    );

    testWidgets(
      'shared source needs an explicit beneficiary; marking paid never confirms a deposit in $language',
      (tester) async {
        tester.view.physicalSize = const Size(320, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final l = AppLocalizations(Locale(language));
        await tester.runAsync(l.load);
        final repo = _Repo();
        final source = DetectedCard(
          id: 'source',
          userId: 'u',
          last4: '5143',
          bankName: 'CIB',
        );
        final a = DetectedCard(
          id: 'a',
          userId: 'u',
          last4: '2325',
          bankName: 'CIB',
          isCreditCard: true,
        );
        final b = DetectedCard(
          id: 'b',
          userId: 'u',
          last4: '6789',
          bankName: 'CIB',
          isCreditCard: true,
        );
        final tx = Transaction(
          id: 'debit',
          userId: 'u',
          cardId: 'source',
          cardLast4: '5143',
          type: TransactionType.purchase,
          source: TransactionSource.sms,
          amountMinor: 50000,
          transactionDate: DateTime.now(),
          fingerprint: 'debit',
        );
        final purchase = tx.copyWith(
          id: 'purchase',
          cardId: 'a',
          cardLast4: '2325',
        );
        repo.snapshot = CreditRepaymentSnapshot(
          debits: [
            CreditTrackedDebit(
              transaction: purchase,
              card: a,
              settings: const CreditRepaymentSettings(cardId: 'a'),
              acknowledged: false,
              covered: false,
              cardOutstandingMinor: 50000,
            ),
          ],
          questions: [
            CreditPaymentQuestion(
              debit: tx,
              source: source,
              beneficiaries: [a, b],
            ),
          ],
        );
        final cubit = CreditRepaymentsCubit(
          repo,
          () => 'u',
          () => language == 'ar',
          () {},
        );
        await tester.pumpWidget(
          BlocProvider.value(
            value: cubit,
            child: MaterialApp(
              locale: Locale(language),
              supportedLocales: supportedLocales,
              localizationsDelegates: [
                _Loaded(l),
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              home: const CreditRepaymentsScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const ValueKey('credit-paid-purchase')),
        );
        await tester.tap(find.byKey(const ValueKey('credit-paid-purchase')));
        await tester.pumpAndSettle();
        expect(repo.acknowledged, ['purchase']);
        expect(repo.confirmations, 0);
        await tester.ensureVisible(find.text(l['creditYesReview']));
        await tester.tap(find.text(l['creditYesReview']));
        await tester.pumpAndSettle();
        final button = find.byKey(const ValueKey('confirm-credit-repayment'));
        expect(tester.widget<FilledButton>(button).onPressed, isNull);
        await tester.tap(find.byKey(const ValueKey('credit-beneficiary')));
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('6789').last);
        await tester.pumpAndSettle();
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(repo.credited, 'b');
        expect(repo.confirmations, 1);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(cubit.close);
      },
    );
  }
}
