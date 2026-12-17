import 'dart:convert';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:integration_test/integration_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:floosy/app/composition_root.dart';
import 'package:floosy/core/localization/app_localizations.dart';
import 'package:floosy/data/local/database/app_database.dart' as db;
import 'package:floosy/data/repositories/credit_repayment_repository.dart';
import 'package:floosy/domain/entities/credit_repayment.dart';
import 'package:floosy/domain/entities/transaction_model.dart';
import 'package:floosy/domain/repositories/credit_repayment_repository.dart';
import 'package:floosy/features/credit/presentation/cubit/credit_repayments_cubit.dart';
import 'package:floosy/features/credit/presentation/screens/credit_repayments_screen.dart';

class _Notifications implements CreditNotifications {
  List<CreditNotificationSpec> desired = [];
  @override
  Stream<CreditNotificationAction> get creditActions => const Stream.empty();
  @override
  CreditNotificationAction? takeCreditLaunchAction() => null;
  @override
  Future<bool> requestPermission() async => true;
  @override
  Future<bool> reconcileCredit(
    List<CreditNotificationSpec> value, {
    required bool arabic,
  }) async {
    desired = value;
    return false;
  }

  @override
  Future<void> cancelCreditNotifications() async {}
}

/// Run with --no-uninstall and restore the normal APK afterwards.
/// Financial fixtures live only in an in-memory database. Never prepareUser:
/// its one-time legacy cleanup is intentionally outside this fixture.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'credit tracking UI, partial/full repayment and native scheduling on Android',
    (tester) async {
      final client = SupabaseClient(
        'https://local.invalid',
        'test',
        httpClient: MockClient((_) async => throw StateError('No network')),
      );
      final dependencies = AppDependencies(
        client: client,
        database: db.AppDatabase(NativeDatabase.memory()),
      )..currentUserId = () => 'isolated-credit-device-test';
      const user = 'isolated-credit-device-test';
      const notificationId = -1999999999;
      final plugin = FlutterLocalNotificationsPlugin();
      CreditRepaymentsCubit? cubit;
      final notifications = _Notifications();
      final clock = DateTime.now();
      final report = <String, dynamic>{'passed': false};
      try {
        final source = await dependencies.detectedCardRepository.upsertCard(
          userId: user,
          last4: '5143',
          bankName: 'CIB',
        );
        final credit = await dependencies.detectedCardRepository.upsertCard(
          userId: user,
          last4: '2325',
          bankName: 'CIB',
        );
        await dependencies.detectedCardRepository.setCreditCardConfig(
          userId: user,
          cardId: credit.id,
          isCreditCard: true,
          creditLimitMinor: 1000000,
        );
        final repo = LocalCreditRepaymentRepository(
          store: dependencies.privateRecords,
          transactions: dependencies.transactionRepository,
          cards: dependencies.detectedCardRepository,
          money: dependencies.moneyRepository,
          notifications: notifications,
          now: () => clock,
          findTransaction:
              dependencies.transactionLocalDataSource.getTransactionById,
        );
        await repo.configure(
          user,
          CreditRepaymentSettings(cardId: credit.id, fundingCardId: source.id),
        );
        Future<void> add(String id, int amount, {bool funding = false}) async {
          await dependencies.moneyRepository.recordSmsTransaction(
            userId: user,
            transaction: Transaction(
              id: id,
              userId: user,
              cardId: funding ? source.id : credit.id,
              cardLast4: funding ? source.last4 : credit.last4,
              type: TransactionType.purchase,
              source: TransactionSource.manual,
              amountMinor: amount,
              transactionDate: funding
                  ? clock
                  : clock.subtract(const Duration(days: 10)),
              fingerprint: id,
              notesAr: 'حركة اختبار',
              notes: 'Test movement',
            ),
          );
        }

        await add('purchase-a', 50000);
        await add('purchase-b', 60000);
        await add('purchase-c', 40000);
        await add('source-partial', 50000, funding: true);
        cubit = CreditRepaymentsCubit(repo, () => user, () => true, () {});
        await tester.pumpWidget(
          BlocProvider.value(
            value: cubit,
            child: MaterialApp(
              locale: const Locale('ar'),
              supportedLocales: supportedLocales,
              localizationsDelegates: const [
                AppLocalizations.delegate,
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              theme: ThemeData.dark(useMaterial3: true),
              home: const CreditRepaymentsScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final l = AppLocalizations.s(
          tester.element(find.byType(CreditRepaymentsScreen)),
        );
        expect(cubit.state.snapshot.debits, hasLength(3));
        await tester.ensureVisible(
          find.byKey(const ValueKey('credit-paid-purchase-a')),
        );
        await tester.tap(find.byKey(const ValueKey('credit-paid-purchase-a')));
        await tester.pumpAndSettle();
        expect(
          cubit.state.snapshot.debits.where((d) => d.needsReminder),
          hasLength(2),
        );
        expect(
          (await dependencies.transactionRepository.getTransactions(
            userId: user,
          )),
          hasLength(4),
        );
        await tester.ensureVisible(find.text(l['creditYesReview']));
        await tester.tap(find.text(l['creditYesReview']));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('confirm-credit-repayment')),
        );
        await tester.pumpAndSettle();
        expect(
          cubit.state.snapshot.debits.every(
            (d) => d.cardOutstandingMinor == 100000,
          ),
          true,
        );
        expect(
          cubit.state.snapshot.debits.where((d) => d.needsReminder),
          hasLength(2),
        );
        await add('source-rest', 100000, funding: true);
        await cubit.reload();
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text(l['creditYesReview']));
        await tester.tap(find.text(l['creditYesReview']));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('confirm-credit-repayment')),
        );
        await tester.pumpAndSettle();
        expect(cubit.state.snapshot.debits.every((d) => d.covered), true);
        expect(
          notifications.desired.where((n) => n.kind == 'reminder'),
          isEmpty,
        );
        final rows = await dependencies.transactionRepository.getTransactions(
          userId: user,
        );
        expect(
          rows.where((t) => t.type == TransactionType.transfer_in),
          hasLength(2),
        );
        report['partial_and_full_repayment'] = true;
        report['mark_paid_without_deposit'] = true;

        await plugin.initialize(
          const InitializationSettings(
            android: AndroidInitializationSettings('ic_stat_floosy'),
          ),
        );
        await plugin.periodicallyShowWithDuration(
          notificationId,
          'Floosy test',
          'Credit repayment fixture',
          const Duration(days: 5),
          const NotificationDetails(
            android: AndroidNotificationDetails(
              'credit_repayments',
              'Credit repayment tracking',
              icon: 'ic_stat_floosy',
              actions: [AndroidNotificationAction('credit_paid', 'Mark paid')],
              visibility: NotificationVisibility.private,
            ),
          ),
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          payload: jsonEncode({
            'credit_tracking': true,
            'record': 'isolated-fixture',
          }),
        );
        expect(
          (await plugin.pendingNotificationRequests()).any(
            (n) => n.id == notificationId,
          ),
          true,
        );
        await plugin.cancel(notificationId);
        expect(
          (await plugin.pendingNotificationRequests()).any(
            (n) => n.id == notificationId,
          ),
          false,
        );
        report['native_5_day_schedule_and_cancel'] = true;
        report['passed'] = true;
        debugPrint('FLOOSY_CREDIT_DEVICE_REPORT ${jsonEncode(report)}');
      } finally {
        await plugin.cancel(notificationId);
        await tester.pumpWidget(const SizedBox.shrink());
        await cubit?.close();
        await dependencies.close();
        await client.dispose();
      }
    },
  );
}
