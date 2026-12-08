import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:floosy/app/composition_root.dart';
import 'package:floosy/data/local/database/app_database.dart' as db;
import 'package:floosy/data/services/sms_parser_service.dart';
import 'package:floosy/data/services/sms_settlement_review_service.dart';
import 'package:floosy/domain/entities/transaction_model.dart';
import 'package:floosy/domain/entities/money_model.dart';
import 'package:floosy/domain/entities/user_model.dart';
import 'package:floosy/domain/repositories/settlement_review_repository.dart';
import 'package:floosy/features/analytics/presentation/cubit/analytics_cubit.dart';

const purchase66 =
    'تمت عملية بمبلغ66.00 EGPببطاقة1234** في02/12/26-14:31 عند TEST RAILWAY Downtown EG  للإستفسار 19851';
const debit66 =
    'تم خصم 66.00 EGP \nمن ح\n0000*****000\nفى06/12/2026 09:51:58 AM رصيدك الحالى 5000.00 EGP';
const purchase629 =
    'تمت عملية بمبلغ629.00 EGPببطاقة1234** في29/11/26-16:52 عند TEST BAKERY  للإستفسار 19851';
const debit629 =
    'تم خصم 629.00 EGP \nمن ح\n0000*****000\nفى02/12/2026 08:53:20 AM رصيدك الحالى 7000.00 EGP';
const banks = [Bank(id: 'faisal', name: 'Faisal Islamic Bank', code: 'FAIB')];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDependencies deps;
  late SupabaseClient client;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    client = SupabaseClient(
      'https://floosy.supabase.co',
      'key',
      httpClient: MockClient(
        (_) async => throw StateError('No financial network'),
      ),
    );
    deps = AppDependencies(
      client: client,
      database: db.AppDatabase(NativeDatabase.memory()),
    );
    deps.currentUserId = () => 'u';
    await deps.prepareUser('u');
    await deps.moneyLocalDataSource.insertBankAccount(
      const UserBankAccount(
        id: 'account',
        userId: 'u',
        name: 'Account',
        bankId: 'faisal',
        openingBalanceMinor: 1000000,
      ),
    );
  });
  tearDown(() async {
    await deps.close();
    await client.dispose();
  });

  Future<bool> process(String body, {String sender = 'Faisal'}) =>
      deps.smsTransactionProcessor.process(
        userId: 'u',
        smsContent: body,
        sender: sender,
        knownBanks: banks,
        receivedAt: DateTime(2026, 12, 8),
      );
  Future<List<Transaction>> rows() =>
      deps.transactionRepository.getTransactions(userId: 'u');
  Future<SettlementReview> review() async =>
      (await deps.settlementReviews.reviews('u')).values.single;
  Future<int> balance() =>
      deps.moneyLocalDataSource.getBankAccountBalance('account');

  test(
    'real examples debit once, retain both SMS, and same-purchase review is durable and idempotent',
    () async {
      final parsed = await SMSParser.parse(
        smsContent: debit66,
        sender: 'Faisal',
        knownBanks: banks,
      );
      expect(parsed.cardLast4, isNull);
      expect(parsed.amountMinor, 6600);
      expect(await process(purchase66), isTrue);
      expect(await balance(), 993400);
      expect(await process(debit66), isTrue);
      final r = await review();
      expect(r.decision, SettlementDecision.pending);
      expect(await balance(), 993400);
      expect(
        (await rows())
            .where((t) => t.status == TransactionStatus.pending)
            .length,
        1,
      );
      final d = await deps.settlementReviews.details('u', r.transactionId);
      expect(d.messages.values, containsAll([purchase66, debit66]));
      expect(
        (await deps.detectedCardRepository.getCards('u')).map((c) => c.last4),
        ['1234'],
      );
      await Future.wait([
        deps.settlementReviews.resolve(
          'u',
          r.transactionId,
          samePurchase: true,
          purchaseId: r.candidateIds.single,
        ),
        deps.settlementReviews.resolve(
          'u',
          r.transactionId,
          samePurchase: true,
          purchaseId: r.candidateIds.single,
        ),
      ]);
      expect(await balance(), 993400);
      expect((await review()).decision, SettlementDecision.samePurchase);
      expect(await process(debit66), isFalse);
      expect((await rows()).length, 2);
      expect(
        (await deps.smsMessageLocalDataSource.linkedMessages('u')).length,
        2,
      );
      final restarted = SmsSettlementReviewService(
        deps.privateRecords,
        deps.transactionRepository,
        deps.transactionLocalDataSource,
        deps.smsMessageLocalDataSource,
      );
      expect(
        (await restarted.reviews('u')).values.single.decision,
        SettlementDecision.samePurchase,
      );
      expect(await process(purchase629), isTrue);
      expect(await process(debit629), isTrue);
      expect((await deps.settlementReviews.reviews('u')).length, 2);
      expect(await balance(), 930500);
    },
  );

  test(
    'independent decision restores exactly one debit, movements and analytics',
    () async {
      await process(purchase66);
      await process(debit66);
      final r = await review();
      await deps.settlementReviews.resolve(
        'u',
        r.transactionId,
        samePurchase: false,
      );
      await deps.settlementReviews.resolve(
        'u',
        r.transactionId,
        samePurchase: false,
      );
      expect(await balance(), 986800);
      expect(
        (await rows()).every((t) => t.status == TransactionStatus.confirmed),
        isTrue,
      );
      expect((await deps.moneyLocalDataSource.getBankMovements('u')).length, 2);
      await process(purchase66.replaceFirst('14:31', '15:31'));
      expect((await review()).decision, SettlementDecision.independent);
      expect(await balance(), 980200);
    },
  );

  test(
    'newest-first history import finds older purchase and removes the second movement atomically',
    () async {
      await process(debit66);
      expect(await balance(), 993400);
      expect(await deps.settlementReviews.reviews('u'), isEmpty);
      await process(purchase66);
      expect((await review()).decision, SettlementDecision.pending);
      expect(await balance(), 993400);
      expect((await deps.moneyLocalDataSource.getBankMovements('u')).length, 1);
    },
  );

  test(
    '2 and 5 calendar days inclusive, outside the window excluded',
    () async {
      for (final day in [3, 4, 7, 8]) {
        await process(purchase66.replaceFirst('66.00', '$day.00'));
        await process(
          debit66
              .replaceFirst('66.00', '$day.00')
              .replaceFirst('06/12', '${day.toString().padLeft(2, '0')}/12'),
        );
      }
      final all = await deps.settlementReviews.reviews('u');
      expect(all.length, 2); // Dec 4 and Dec 7 only.
      expect(
        (await rows())
            .where((t) => t.status == TransactionStatus.pending)
            .map((t) => t.amountMinor)
            .toSet(),
        {400, 700},
      );
    },
  );

  test(
    'same-value purchases remain distinct and multiple candidates require a choice',
    () async {
      await process(purchase66);
      await process(purchase66.replaceFirst('14:31', '18:15'));
      await process(debit66);
      final r = await review();
      expect(r.candidateIds.length, 2);
      await expectLater(
        deps.settlementReviews.resolve(
          'u',
          r.transactionId,
          samePurchase: true,
        ),
        throwsStateError,
      );
      expect(await balance(), 986800);
      await deps.settlementReviews.resolve(
        'u',
        r.transactionId,
        samePurchase: true,
        purchaseId: r.candidateIds.last,
      );
      expect((await review()).purchaseId, r.candidateIds.last);
      expect(await balance(), 986800);
    },
  );

  test(
    'another bank, currency, amount, fees, transfers, and unknown multi-card account are never suppressed',
    () async {
      await process(purchase66);
      for (final body in [
        debit66.replaceFirst('66.00', '67.00'),
        debit66.replaceAll('EGP', 'USD'),
        debit66.replaceFirst('تم خصم', 'تم خصم رسوم'),
        debit66.replaceFirst('تم خصم', 'تم خصم تحويل'),
      ]) {
        await process(body);
      }
      await process(debit66, sender: 'CIB');
      expect(await deps.settlementReviews.reviews('u'), isEmpty);
      await process(
        purchase66.replaceFirst('1234', '5678').replaceFirst('14:31', '12:30'),
      );
      await process(debit66);
      expect(await deps.settlementReviews.reviews('u'), isEmpty);
    },
  );

  test(
    'account ending with four digits is never mistaken for a second card',
    () async {
      await process(purchase66);
      await process(debit66.replaceFirst('0000*****000', '0000*****5500'));
      expect((await review()).candidateIds.length, 1);
      expect(
        (await deps.detectedCardRepository.getCards('u')).map((c) => c.last4),
        ['1234'],
      );
    },
  );

  test(
    'review failure rolls back the debit and retry records it exactly once',
    () async {
      await process(purchase66);
      await deps.appDatabase.customStatement(
        "CREATE TRIGGER fail_review BEFORE INSERT ON private_records WHEN NEW.kind='sms_settlement_review' BEGIN SELECT RAISE(ABORT, 'test'); END",
      );
      await expectLater(process(debit66), throwsA(anything));
      expect((await rows()).length, 1);
      expect(await balance(), 993400);
      expect(await deps.settlementReviews.reviews('u'), isEmpty);
      await deps.appDatabase.customStatement('DROP TRIGGER fail_review');
      await process(debit66);
      expect((await rows()).length, 2);
      expect((await review()).decision, SettlementDecision.pending);
      expect(await balance(), 993400);
    },
  );

  test(
    'one purchase cannot resolve two debits and changed purchase needs a fresh choice',
    () async {
      await process(purchase66);
      await process(debit66);
      final r = await review();
      await process(debit66.replaceFirst('09:51:58', '10:51:58'));
      final other = (await deps.settlementReviews.reviews(
        'u',
      )).values.firstWhere((e) => e.transactionId != r.transactionId);
      await deps.settlementReviews.resolve(
        'u',
        r.transactionId,
        samePurchase: true,
        purchaseId: r.candidateIds.single,
      );
      expect(
        (await deps.settlementReviews.details(
          'u',
          other.transactionId,
        )).purchases,
        isEmpty,
      );
      await expectLater(
        deps.settlementReviews.resolve(
          'u',
          other.transactionId,
          samePurchase: true,
          purchaseId: r.candidateIds.single,
        ),
        throwsStateError,
      );
      await deps.settlementReviews.resolve(
        'u',
        other.transactionId,
        samePurchase: false,
      );
      expect(await balance(), 986800);
    },
  );

  test(
    'explicit second account is restored rather than the first account at that bank',
    () async {
      await deps.moneyLocalDataSource.insertBankAccount(
        const UserBankAccount(
          id: 'second',
          userId: 'u',
          name: 'Second',
          bankId: 'faisal',
          openingBalanceMinor: 500000,
        ),
      );
      await process(purchase66);
      await deps.smsTransactionProcessor.process(
        userId: 'u',
        smsContent: debit66,
        sender: 'Faisal',
        knownBanks: banks,
        overrideAccountId: 'second',
      );
      final r = await review();
      await deps.settlementReviews.resolve(
        'u',
        r.transactionId,
        samePurchase: false,
      );
      expect(await balance(), 993400);
      expect(
        await deps.moneyLocalDataSource.getBankAccountBalance('second'),
        493400,
      );
    },
  );

  test(
    'adding a later purchase does not shrink an earlier review candidate list',
    () async {
      await process(purchase66.replaceFirst('02/12', '01/12'));
      await process(debit66);
      final r = await review();
      await process(purchase66.replaceFirst('02/12', '10/12'));
      expect((await review()).candidateIds, r.candidateIds);
    },
  );

  test(
    'analytics exclude pending settlements and count confirmed independent decisions',
    () async {
      await process(purchase66);
      await process(debit66);
      final analytics = AnalyticsCubit(deps.transactionRepository, () => 'u');
      addTearDown(analytics.close);
      await analytics.reload();
      expect(analytics.state.value?.length, 1);
      final r = await review();
      await deps.settlementReviews.resolve(
        'u',
        r.transactionId,
        samePurchase: false,
      );
      await analytics.reload();
      expect(analytics.state.value?.length, 2);
    },
  );

  test(
    'concurrent scans retain SMS links and create only one review and one debit',
    () async {
      final first = await Future.wait([
        process(purchase66),
        process(purchase66),
      ]);
      expect(first.where((v) => v).length, 1);
      final second = await Future.wait([process(debit66), process(debit66)]);
      expect(second.where((v) => v).length, 1);
      expect((await rows()).length, 2);
      expect(
        (await deps.smsMessageLocalDataSource.linkedMessages('u')).length,
        2,
      );
      expect((await review()).decision, SettlementDecision.pending);
      expect(await balance(), 993400);
    },
  );

  test(
    'messages without embedded dates use received time even with subsecond precision',
    () async {
      await deps.smsTransactionProcessor.process(
        userId: 'u',
        sender: 'Faisal',
        knownBanks: banks,
        smsContent: purchase66.replaceFirst('في02/12/26-14:31', ''),
        receivedAt: DateTime(2026, 12, 2, 14, 31, 0, 123),
      );
      await process(debit66);
      expect((await review()).decision, SettlementDecision.pending);
      expect(await balance(), 993400);
    },
  );

  test(
    'edited purchase cannot be linked using stale review evidence',
    () async {
      await process(purchase66);
      await process(debit66);
      final r = await review();
      final purchase = (await rows()).firstWhere(
        (t) => t.id == r.candidateIds.single,
      );
      await deps.transactionRepository.updateTransaction(
        transaction: purchase.copyWith(amountMinor: 6700),
      );
      expect(
        (await deps.settlementReviews.details('u', r.transactionId)).purchases,
        isEmpty,
      );
      await expectLater(
        deps.settlementReviews.resolve(
          'u',
          r.transactionId,
          samePurchase: true,
          purchaseId: purchase.id,
        ),
        throwsStateError,
      );
      expect(await balance(), 993300);
    },
  );

  test(
    'existing imports repaired once; user decisions and account isolation preserved',
    () async {
      // Simulate the pre-feature importer by removing only the test evidence.
      await process(purchase66);
      await process(debit66);
      final r = await review();
      await deps.privateRecords.delete(
        SmsSettlementReviewService.reviewKind,
        r.transactionId,
      );
      for (final tx in await rows()) {
        await deps.privateRecords.delete(
          SmsSettlementReviewService.evidenceKind,
          tx.id,
        );
        await deps.transactionRepository.updateTransaction(
          transaction: tx.copyWith(status: TransactionStatus.confirmed),
        );
      }
      expect(await balance(), 986800);
      await deps.privateRecords.delete(
        'preferences',
        SmsSettlementReviewService.repairVersion,
      );
      await deps.settlementReviews.repair('u');
      expect((await review()).decision, SettlementDecision.pending);
      expect(await balance(), 993400);
      await deps.settlementReviews.resolve(
        'u',
        r.transactionId,
        samePurchase: false,
      );
      await deps.settlementReviews.repair('u');
      expect(await balance(), 986800);
      deps.currentUserId = () => 'other';
      expect(await deps.settlementReviews.reviews('other'), isEmpty);
      await expectLater(
        deps.settlementReviews.details('u', r.transactionId),
        throwsStateError,
      );
      await expectLater(
        deps.settlementReviews.resolve(
          'other',
          r.transactionId,
          samePurchase: false,
        ),
        throwsStateError,
      );
    },
  );
}
