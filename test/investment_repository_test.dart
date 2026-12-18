import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:floosy/app/composition_root.dart';
import 'package:floosy/data/local/database/app_database.dart' as db;
import 'package:floosy/data/repositories/investment_repository.dart';
import 'package:floosy/domain/entities/investment.dart';
import 'package:floosy/domain/entities/detected_card_model.dart';
import 'package:floosy/domain/entities/transaction_model.dart';
import 'package:floosy/domain/entities/user_model.dart';
import 'package:floosy/domain/repositories/investment_repository.dart';

class _Notifications implements InvestmentNotifications {
  List<InvestmentNotice> notices = [];
  bool fail = false;
  @override
  Future<bool> requestInvestmentPermission() async => true;
  @override
  Future<InvestmentNoticeResult> reconcileInvestments(
    List<InvestmentNotice> value, {
    required bool arabic,
  }) async {
    if (fail) throw StateError('notifications unavailable');
    notices = value;
    return InvestmentNoticeResult(value.map((p) => p.payment.id).toSet());
  }

  @override
  Future<void> cancelInvestmentNotifications() async {
    notices = [];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDependencies deps;
  late SupabaseClient client;
  late LocalInvestmentRepository repo;
  late _Notifications notifications;
  late DetectedCard a, b;
  late DateTime clock;
  String? owner;
  InvestmentPlan plan({
    String id = 'plan',
    String? cardId,
    int amount = 100000,
    String revision = 'v1',
    InvestmentKind kind = InvestmentKind.certificate,
    InvestmentPeriod period = InvestmentPeriod.monthly,
    DateTime? start,
    DateTime? first,
    int term = 12,
    InvestmentTimeUnit unit = InvestmentTimeUnit.months,
    int? breakLength = 6,
    InvestmentTimeUnit breakUnit = InvestmentTimeUnit.months,
    int reminder = 7,
  }) {
    final beginning = start ?? DateTime(2026, 9, 18);
    final end = InvestmentPlan.dateAfter(beginning, term, unit);
    return InvestmentPlan(
      id: id,
      userId: 'u',
      cardId: cardId ?? a.id,
      name: 'Certificate test',
      nameAr: 'شهادة اختبار',
      kind: kind,
      principalMinor: 10000000,
      returnMinor: amount,
      startDate: beginning,
      firstReturnDate:
          first ??
          (period == InvestmentPeriod.maturity
              ? end
              : InvestmentPlan.dateAfter(
                  beginning,
                  1,
                  InvestmentTimeUnit.months,
                )),
      maturityDate: end,
      termLength: term,
      termUnit: unit,
      breakAfterLength: breakLength,
      breakAfterUnit: breakUnit,
      maturityNoticeDays: reminder,
      revision: revision,
      period: period,
    );
  }

  Future<InvestmentSnapshot> sync() => repo.synchronize('u', arabic: true);
  Future<InvestmentReturn> due() async => (await sync()).returns.singleWhere(
    (r) => r.due.month == 12 && r.due.year == 2026,
  );
  Future<List<Transaction>> rows() =>
      deps.transactionRepository.getTransactions(userId: 'u');
  Future<int> balance(DetectedCard c) => deps.moneyRepository
      .getMyBalanceForCard('u', c.last4, bankName: c.bankName);
  Future<Transaction> bank(
    String id, {
    int amount = 100000,
    DateTime? date,
    String? cardId,
    bool receipt = true,
  }) async {
    final tx = Transaction(
      id: id,
      userId: 'u',
      cardId: cardId ?? a.id,
      cardLast4: '1234',
      type: TransactionType.income,
      source: TransactionSource.sms,
      amountMinor: amount,
      transactionDate: date ?? clock,
      fingerprint: id,
      notes: 'Interest received',
    );
    if (receipt) {
      await repo.recordSms(
        userId: 'u',
        transaction: tx,
        body: 'تم إضافة عائد شهادة',
        persist: (value) => deps.moneyRepository.recordSmsTransaction(
          userId: 'u',
          transaction: value,
        ),
      );
    } else {
      await deps.moneyRepository.recordSmsTransaction(
        userId: 'u',
        transaction: tx,
      );
    }
    return (await rows()).singleWhere((r) => r.id == id);
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    owner = 'u';
    clock = DateTime(2026, 12, 18, 12);
    client = SupabaseClient(
      'https://test.supabase.co',
      'test',
      httpClient: MockClient(
        (_) async => throw StateError('No financial network'),
      ),
    );
    deps = AppDependencies(
      client: client,
      database: db.AppDatabase(NativeDatabase.memory()),
    )..currentUserId = () => owner;
    await deps.prepareUser('u');
    a = await deps.detectedCardRepository.upsertCard(
      userId: 'u',
      last4: '1234',
      bankName: 'CIB',
    );
    b = await deps.detectedCardRepository.upsertCard(
      userId: 'u',
      last4: '1234',
      bankName: 'NBE',
    );
    notifications = _Notifications();
    repo = LocalInvestmentRepository(
      store: deps.privateRecords,
      cards: deps.detectedCardRepository,
      transactions: deps.transactionRepository,
      money: deps.moneyRepository,
      notifications: notifications,
      findTransaction: deps.transactionLocalDataSource.getTransactionById,
      now: () => clock,
    );
  });
  tearDown(() async {
    await deps.close();
    await client.dispose();
  });
  test(
    'creation tracks principal without deducting or depositing money and scopes plans to exact card IDs',
    () async {
      await repo.save('u', plan());
      await repo.save('u', plan(id: 'other', cardId: b.id));
      final result = await sync();
      expect(result.forCard(a.id).single.id, 'plan');
      expect(result.forCard(b.id).single.id, 'other');
      expect(result.forCard(null), isEmpty);
      expect(await rows(), isEmpty);
      expect(await balance(a), 0);
      expect(await balance(b), 0);
      expect(
        result.returns.every(
          (r) =>
              !r.due.isAfter(plan().maturityDate.add(const Duration(days: 1))),
        ),
        true,
      );
    },
  );
  test(
    'confirmation is one income deposit on the bound card; duplicate taps do not duplicate it',
    () async {
      await repo.save('u', plan());
      final payment = await due(),
          review = await repo.review('u', (await due()).id);
      await Future.wait([
        repo.confirm('u', review, amountMinor: 100012),
        repo.confirm('u', review, amountMinor: 100012),
      ]);
      final all = await rows();
      expect(all, hasLength(1));
      expect(all.single.type, TransactionType.income);
      expect(await balance(a), 100012);
      expect(await balance(b), 0);
      final saved = (await sync()).returns.singleWhere(
        (r) => r.id == payment.id,
      );
      expect(saved.status, 'credited');
      expect(saved.actualMinor, 100012);
      await expectLater(
        repo.confirm('u', review, amountMinor: 90000),
        throwsStateError,
      );
    },
  );
  test('skip stops only that payment and changes no balance', () async {
    await repo.save('u', plan());
    final payment = await due();
    await repo.skip('u', payment.id);
    expect(
      (await sync()).returns.singleWhere((r) => r.id == payment.id).status,
      'skipped',
    );
    expect(notifications.notices.any((n) => n.payment.id == payment.id), false);
    expect(await rows(), isEmpty);
    expect(await balance(a), 0);
  });
  test(
    'existing bank deposit is linked and cannot be reused for another return',
    () async {
      await repo.save('u', plan());
      await bank('bank-first', amount: 100012);
      final payment = await due(),
          review = await repo.review('u', (await due()).id);
      expect(review.candidates.single.id, 'bank-first');
      final before = await balance(a);
      await repo.confirm(
        'u',
        review,
        amountMinor: 100012,
        existingTransactionId: 'bank-first',
      );
      expect(await balance(a), before);
      expect(await rows(), hasLength(1));
      await repo.save('u', plan(id: 'another'));
      final other = (await sync()).returns.singleWhere(
        (r) => r.planId == 'another' && r.due.month == 12,
      );
      expect((await repo.review('u', other.id)).candidates, isEmpty);
      expect(
        (await sync()).returns
            .singleWhere((r) => r.id == payment.id)
            .transactionId,
        'bank-first',
      );
    },
  );
  test(
    'a bank message arriving during review invalidates the old proposal before any new deposit',
    () async {
      await repo.save('u', plan());
      final review = await repo.review('u', (await due()).id);
      await bank('arrived-during-review');
      await expectLater(
        repo.confirm('u', review, amountMinor: 100000, separateDeposit: true),
        throwsStateError,
      );
      expect(await rows(), hasLength(1));
      expect(await balance(a), 100000);
    },
  );
  test(
    'matching bank amount requires linking or explicitly confirming a separate deposit',
    () async {
      await repo.save('u', plan());
      await bank('bank');
      final review = await repo.review('u', (await due()).id);
      await expectLater(
        repo.confirm('u', review, amountMinor: 100000),
        throwsStateError,
      );
      await repo.confirm(
        'u',
        review,
        amountMinor: 100000,
        separateDeposit: true,
      );
      expect(await rows(), hasLength(2));
      expect(await balance(a), 200000);
        expect((await sync()).receipts, isEmpty);
        expect(await balance(a), 200000);
    },
  );
  test(
    'a later bank interest receipt remains pending until linked to the already recorded return',
    () async {
      await repo.save('u', plan());
      final payment = await due();
      await repo.confirm(
        'u',
        await repo.review('u', payment.id),
        amountMinor: 100000,
      );
      final receipt = await bank('receipt');
      expect(receipt.status, TransactionStatus.pending);
      expect(await balance(a), 100000);
      expect(
        (await sync()).receipts.single.possibleReturns.single.id,
        payment.id,
      );
      await repo.resolveReceipt('u', receipt.id, previousReturnId: payment.id);
      expect(
        (await rows()).singleWhere((t) => t.id == receipt.id).status,
        TransactionStatus.cancelled,
      );
      expect(await balance(a), 100000);
      expect((await sync()).receipts, isEmpty);
      clock = DateTime(2027, 1, 18, 12);
      expect((await bank('new-month')).status, TransactionStatus.confirmed);
      expect(await balance(a), 200000);
    },
  );
  test(
    'a receipt dated weeks later cannot silently double credit an unconfirmed bank match',
    () async {
      await repo.save('u', plan());
      final payment = await due();
      await repo.confirm(
        'u',
        await repo.review('u', payment.id),
        amountMinor: 100000,
      );
      clock = clock.add(const Duration(days: 22));
      final receipt = await bank('late');
      expect(receipt.status, TransactionStatus.pending);
      expect(await balance(a), 100000);
      await repo.resolveReceipt('u', receipt.id);
      expect(await balance(a), 200000);
      expect((await sync()).receipts, isEmpty);
      expect((await sync()).receipts, isEmpty);
    },
  );
  test(
    'archive cancels future returns and alerts but preserves past returns and credited ledger history',
    () async {
      await repo.save('u', plan());
      final payment = await due();
      await repo.confirm(
        'u',
        await repo.review('u', payment.id),
        amountMinor: 100000,
      );
      await repo.setActive('u', 'plan', false);
      final result = await sync();
      expect(result.forCard(a.id), isEmpty);
      expect(result.returns.any((r) => r.due.isAfter(clock)), false);
      expect(
        result.returns.singleWhere((r) => r.id == payment.id).status,
        'credited',
      );
      expect(notifications.notices, isEmpty);
      expect(await balance(a), 100000);
      await repo.setActive('u', 'plan', true);
      expect((await sync()).forCard(a.id), hasLength(1));
    },
  );
  test(
    'future edits change upcoming card and amount while keeping due history on its original card',
    () async {
      await repo.save('u', plan());
      final old = await due();
      await repo.save('u', plan(cardId: b.id, amount: 50000, revision: 'v2'));
      final result = await sync();
      expect(result.returns.singleWhere((r) => r.id == old.id).cardId, a.id);
      expect(
        result.returns
            .where((r) => r.due.isAfter(clock))
            .every((r) => r.cardId == b.id && r.amountMinor == 50000),
        true,
      );
    },
  );
  test(
    'maturity and early redemption reminders use contract dates and never create deposits',
    () async {
      await repo.save('u', plan(reminder: 14));
      final result = await sync();
      final maturity = result.milestones.singleWhere(
        (e) => e.kind == InvestmentNoticeKind.maturity,
      );
      final early = result.milestones.singleWhere(
        (e) => e.kind == InvestmentNoticeKind.breakAvailable,
      );
      final location = tz.getLocation('Africa/Cairo');
      expect(tz.TZDateTime.from(maturity.due, location).day, 4);
      expect(tz.TZDateTime.from(maturity.due, location).month, 9);
      expect(tz.TZDateTime.from(early.due, location).month, 3);
      expect(tz.TZDateTime.from(early.due, location).day, 18);
      expect(
        notifications.notices.where(
          (n) => n.kind != InvestmentNoticeKind.payout,
        ),
        hasLength(2),
      );
      expect(await rows(), isEmpty);
      expect(await balance(a), 0);
    },
  );
  test(
    'certificate terms enforce 3 to 84 calendar months; deposits support days and early redemption',
    () {
      for (final term in [3, 84]) {
        plan(term: term, breakLength: null).validate();
      }
      for (final term in [2, 85]) {
        expect(
          () => plan(term: term, breakLength: null).validate(),
          throwsArgumentError,
        );
      }
      final short = plan(
        kind: InvestmentKind.deposit,
        period: InvestmentPeriod.maturity,
        term: 7,
        unit: InvestmentTimeUnit.days,
        breakLength: 2,
        breakUnit: InvestmentTimeUnit.days,
      );
      short.validate();
      expect(short.breakAvailableDate, DateTime(2026, 9, 20));
      expect(
        () => plan(term: 3, breakLength: 6).validate(),
        throwsArgumentError,
      );
      expect(InvestmentPlan.fromJson(short.toJson()).toJson(), short.toJson());
    },
  );
  test(
    'monthly coupons keep their original month-end anchor and stop at maturity',
    () {
      final p = plan(
        start: DateTime(2026, 12, 31),
        first: DateTime(2027, 1, 31),
        term: 7,
        breakLength: null,
      );
      final location = tz.getLocation('Africa/Cairo');
      final days = p
          .returnDates(DateTime(2028))
          .map((d) => tz.TZDateTime.from(d, location).day)
          .toList();
      expect(days, [31, 28, 31, 30, 31, 30, 31]);
      expect(
        InvestmentPlan.dateAfter(
          DateTime(2028, 2, 29),
          1,
          InvestmentTimeUnit.years,
        ),
        DateTime(2029, 2, 28),
      );
    },
  );
  test(
    'changed owner, unavailable cards, future deposits and removed receipts cannot create partial money',
    () async {
      await repo.save('u', plan());
      final review = await repo.review('u', (await due()).id);
      owner = 'other';
      await expectLater(
        repo.confirm('u', review, amountMinor: 100000),
        throwsStateError,
      );
      owner = 'u';
      await expectLater(
        repo.save('u', plan(cardId: 'missing')),
        throwsStateError,
      );
      final future = (await sync()).returns.firstWhere(
        (r) => r.due.isAfter(clock),
      );
      await expectLater(
        repo.confirm(
          'u',
          await repo.review('u', future.id),
          amountMinor: 100000,
        ),
        throwsStateError,
      );
      await expectLater(
        repo.confirm(
          'u',
          review,
          amountMinor: 100000,
          receivedAt: clock.add(const Duration(days: 1)),
        ),
        throwsArgumentError,
      );
      expect(await rows(), isEmpty);
    },
  );
  test(
    'notification failures do not hide investments or modify their financial records',
    () async {
      await repo.save('u', plan());
      notifications.fail = true;
      final result = await sync();
      expect(result.notificationsLimited, true);
      expect(result.plans, hasLength(1));
      expect(await rows(), isEmpty);
    },
  );
  test(
    'actual SMS pipeline quarantines a later bank yield rather than adding a duplicate',
    () async {
      await repo.save('u', plan());
      await repo.confirm(
        'u',
        await repo.review('u', (await due()).id),
        amountMinor: 100000,
      );
      expect(
        await deps.smsTransactionProcessor.process(
          userId: 'u',
          sender: 'CIB',
          receivedAt: clock,
          knownBanks: const [Bank(id: 'cib', name: 'CIB', code: 'CIB')],
          smsContent:
              'تم إيداع مبلغ 1000.00 جم عائد شهادة البطاقة 1234 يوم 18/12/2026 12:00.',
        ),
        true,
      );
      final bankTx = (await rows()).singleWhere(
        (t) => t.source == TransactionSource.sms,
      );
      expect(bankTx.status, TransactionStatus.pending);
      expect(await balance(a), 100000);
    },
  );
}
