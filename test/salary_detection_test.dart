import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:floosy/app/composition_root.dart';
import 'package:floosy/data/local/database/app_database.dart' as db;
import 'package:floosy/domain/entities/detected_card_model.dart';
import 'package:floosy/domain/entities/salary_plan.dart';
import 'package:floosy/domain/entities/transaction_model.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDependencies deps;
  late SupabaseClient client;
  late DetectedCard card;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    client = SupabaseClient(
      'https://test.supabase.co',
      'test',
      httpClient: MockClient((_) async => throw StateError('No network')),
    );
    deps = AppDependencies(
      client: client,
      database: db.AppDatabase(NativeDatabase.memory()),
    )..currentUserId = () => 'u';
    card = await deps.detectedCardRepository.upsertCard(
      userId: 'u',
      last4: '1234',
      bankName: 'CIB',
    );
  });
  tearDown(() async {
    await deps.close();
    await client.dispose();
  });
  Future<void> configure({
    int day = 25,
    SalaryDetectionSettings? detection,
    bool detect = true,
    DateTime? effective,
  }) => deps.salaryRepository.configure(
    'u',
    cardId: card.id,
    cardLast4: card.last4,
    bankName: card.bankName,
    monthlySalaryMinor: 200031,
    cycleStartDay: day,
    startingBalanceMinor: 0,
    autoDetectSalary: detect,
    effectiveFrom: effective ?? DateTime(2026, 12, 25),
    detection: detection,
  );
  Future<Transaction> add(
    String id,
    DateTime date, {
    int amount = 200031,
    String? notes,
    TransactionType type = TransactionType.transfer_in,
    TransactionStatus status = TransactionStatus.confirmed,
    String currency = 'EGP',
    String? cardId,
  }) async {
    final value = Transaction(
      id: id,
      userId: 'u',
      cardId: cardId ?? card.id,
      cardLast4: card.last4,
      type: type,
      source: TransactionSource.sms,
      amountMinor: amount,
      currency: currency,
      transactionDate: date,
      fingerprint: id,
      status: status,
      notes: notes,
    );
    await deps.moneyRepository.recordSmsTransaction(
      userId: 'u',
      transaction: value,
    );
    return value;
  }

  Future<SalaryCycleSummary> summary([DateTime? date]) =>
      deps.salaryRepository.summaryFor(
        'u',
        cardId: card.id,
        reference: date ?? DateTime(2026, 12, 28),
      );

  test(
    'fixed Friday or Saturday payday accepts the preceding Thursday and keeps the correct cycle',
    () async {
      for (final day in [25, 26]) {
        await configure(day: day);
        final plan = (await deps.salaryRepository.getPlan(
          'u',
          cardId: card.id,
        ))!;
        final tx = Transaction(
          id: 't',
          userId: 'u',
          cardId: card.id,
          type: TransactionType.income,
          source: TransactionSource.sms,
          amountMinor: 199900,
          transactionDate: DateTime(2026, 12, 24),
          fingerprint: 't',
        );
        expect(plan.matchesSalaryPayment(tx, DateTime(2026, 12, day)), true);
        expect(plan.matchesSalaryPayment(tx, DateTime(2026, 11, day)), false);
      }
    },
  );
  test(
    'early salary is evidence for its nominal cycle without moving or duplicating the ledger',
    () async {
      await configure(effective: DateTime(2026, 11, 25));
      await add('early', DateTime(2026, 12, 24), amount: 199900);
      final before = await deps.moneyRepository.getMyBalanceForCard(
        'u',
        card.last4,
        bankName: card.bankName,
      );
      final current = await summary();
      expect(current.salaryMessageCount, 1);
      expect(current.salaryMinor, 199900);
      expect(current.start, DateTime(2026, 12, 25));
      expect((await summary(DateTime(2026, 12, 24))).hasSalaryEvidence, false);
      expect(
        await deps.transactionRepository.getTransactions(userId: 'u'),
        hasLength(1),
      );
      expect(
        await deps.moneyRepository.getMyBalanceForCard(
          'u',
          card.last4,
          bankName: card.bankName,
        ),
        before,
      );
    },
  );
  test(
    '25 through 5 crosses the year and includes the entire last day',
    () async {
      await configure(
        detection: const SalaryDetectionSettings(paymentWindowEndDay: 5),
      );
      final plan = (await deps.salaryRepository.getPlan('u', cardId: card.id))!;
      final anchor = DateTime(2026, 12, 25);
      final tx = await add(
        'range',
        DateTime(2027, 1, 5, 23, 59, 59),
        amount: 200100,
      );
      expect(plan.matchesSalaryPayment(tx, anchor), true);
      expect(
        plan.matchesSalaryPayment(
          tx.copyWith(transactionDate: DateTime(2027, 1, 6)),
          anchor,
        ),
        false,
      );
      expect(
        plan.matchesSalaryPayment(
          tx.copyWith(transactionDate: DateTime(2026, 12, 24)),
          anchor,
        ),
        false,
      );
      final current = await summary(DateTime(2027, 1, 6));
      expect(current.salaryMinor, 200100);
      expect(current.salaryMessageCount, 1);
    },
  );
  test(
    'tax differences use inclusive integer-minor boundaries and zero tolerance is exact',
    () async {
      await configure();
      final plan = (await deps.salaryRepository.getPlan('u', cardId: card.id))!;
      final tx = await add('t', DateTime(2026, 12, 25));
      for (final amount in [199900, 200100, 199531, 200531]) {
        expect(
          plan.matchesSalaryPayment(
            tx.copyWith(amountMinor: amount),
            DateTime(2026, 12, 25),
          ),
          true,
        );
      }
      for (final amount in [199530, 200532]) {
        expect(
          plan.matchesSalaryPayment(
            tx.copyWith(amountMinor: amount),
            DateTime(2026, 12, 25),
          ),
          false,
        );
      }
      await configure(
        detection: const SalaryDetectionSettings(amountToleranceMinor: 0),
      );
      final exact = (await deps.salaryRepository.getPlan(
        'u',
        cardId: card.id,
      ))!;
      expect(exact.matchesSalaryPayment(tx, DateTime(2026, 12, 25)), true);
      expect(
        exact.matchesSalaryPayment(
          tx.copyWith(amountMinor: 200030),
          DateTime(2026, 12, 25),
        ),
        false,
      );
    },
  );
  test(
    'holiday advance is configurable including zero and month boundaries',
    () async {
      await configure(
        day: 1,
        detection: const SalaryDetectionSettings(earlyPaymentDays: 7),
        effective: DateTime(2027, 1, 1),
      );
      await add('holiday', DateTime(2026, 12, 28));
      expect((await summary(DateTime(2027, 1, 2))).hasSalaryEvidence, true);
      await configure(
        day: 1,
        detection: const SalaryDetectionSettings(earlyPaymentDays: 0),
        effective: DateTime(2027, 1, 1),
      );
      expect((await summary(DateTime(2027, 1, 2))).hasSalaryEvidence, false);
    },
  );
  test('month-end schedule clamps safely in February and leap years', () async {
    await configure(
      day: 31,
      detection: const SalaryDetectionSettings(paymentWindowEndDay: 5),
      effective: DateTime(2026, 2, 28),
    );
    final plan = (await deps.salaryRepository.getPlan('u', cardId: card.id))!;
    expect(
      plan.paymentWindowEndExclusive(DateTime(2026, 2, 28)),
      DateTime(2026, 3, 6),
    );
    expect(
      plan.paymentWindowEndExclusive(DateTime(2028, 2, 29)),
      DateTime(2028, 3, 6),
    );
  });
  test(
    'ambiguous matching deposits stay unclassified until one has explicit salary evidence',
    () async {
      await configure();
      await add('one', DateTime(2026, 12, 25));
      final other = await add('two', DateTime(2026, 12, 25), amount: 200100);
      final ambiguous = await summary();
      expect(ambiguous.hasSalaryEvidence, false);
      expect(ambiguous.salaryCandidateCount, 2);
      await deps.transactionRepository.updateTransaction(
        transaction: other.copyWith(notes: 'Payroll'),
        syncRemote: false,
      );
      final selected = await summary();
      expect(selected.salaryMessageCount, 1);
      expect(selected.salaryMinor, 200100);
    },
  );
  test(
    'refunds, unrelated cards, wrong currency, pending and outgoing movements are excluded',
    () async {
      await configure();
      final plan = (await deps.salaryRepository.getPlan('u', cardId: card.id))!;
      final tx = await add('t', DateTime(2026, 12, 25));
      for (final value in [
        tx.copyWith(cardId: 'other'),
        tx.copyWith(currency: 'USD'),
        tx.copyWith(status: TransactionStatus.pending),
        tx.copyWith(type: TransactionType.purchase),
        tx.copyWith(type: TransactionType.refund),
        tx.copyWith(notes: 'Refund credited'),
      ]) {
        expect(plan.matchesSalaryPayment(value, DateTime(2026, 12, 25)), false);
      }
      await configure(detect: false);
      expect((await summary()).hasSalaryEvidence, false);
    },
  );
  test(
    'existing edits preserve detection policy and older cycles retain their policy',
    () async {
      const first = SalaryDetectionSettings(
        paymentWindowEndDay: 5,
        amountToleranceMinor: 200,
        earlyPaymentDays: 6,
      );
      await configure(detection: first, effective: DateTime(2026, 11, 25));
      await configure(
        detection: const SalaryDetectionSettings(amountToleranceMinor: 700),
      );
      final past = (await summary(DateTime(2026, 11, 28))).plan!;
      expect(past.detection.toJson(), first.toJson());
      await configure();
      expect(
        (await deps.salaryRepository.getPlan(
          'u',
          cardId: card.id,
        ))!.detection.amountToleranceMinor,
        700,
      );
    },
  );
  test(
    'legacy plans get compatible defaults and custom policy round trips',
    () async {
      await configure(
        detection: const SalaryDetectionSettings(
          paymentWindowEndDay: 5,
          amountToleranceMinor: 123,
        ),
      );
      final plan = (await deps.salaryRepository.getPlan('u', cardId: card.id))!;
      expect(
        SalaryPlan.fromJson(plan.toJson('test')).detection.toJson(),
        plan.detection.toJson(),
      );
      final legacy = plan.toJson('test')..remove('detection');
      final restored = SalaryPlan.fromJson(legacy);
      expect(restored.detection.amountToleranceMinor, 500);
      expect(restored.detection.earlyPaymentDays, 3);
    },
  );
  test(
    'invalid configuration is rejected without replacing the current plan',
    () async {
      await configure();
      for (final invalid in [
        const SalaryDetectionSettings(paymentWindowEndDay: 0),
        const SalaryDetectionSettings(earlyPaymentDays: 15),
        const SalaryDetectionSettings(amountToleranceMinor: -1),
      ]) {
        await expectLater(configure(detection: invalid), throwsArgumentError);
      }
      expect(
        (await deps.salaryRepository.getPlan(
          'u',
          cardId: card.id,
        ))!.detection.amountToleranceMinor,
        500,
      );
    },
  );
}
