import 'dart:async';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:floosy/app/composition_root.dart';
import 'package:floosy/data/local/database/app_database.dart' as db;
import 'package:floosy/data/repositories/credit_repayment_repository.dart';
import 'package:floosy/domain/entities/credit_repayment.dart';
import 'package:floosy/domain/entities/detected_card_model.dart';
import 'package:floosy/domain/entities/transaction_model.dart';
import 'package:floosy/domain/entities/money_model.dart';
import 'package:floosy/domain/entities/user_model.dart';
import 'package:floosy/domain/repositories/credit_repayment_repository.dart';

class _Notifications implements CreditNotifications {
  List<CreditNotificationSpec> desired = [];
  bool fail = false;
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
    if (fail) throw StateError('permission denied');
    desired = value;
    return false;
  }

  @override
  Future<void> cancelCreditNotifications() async {
    desired = [];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDependencies dependencies;
  late SupabaseClient client;
  late LocalCreditRepaymentRepository repo;
  late _Notifications notifications;
  late DetectedCard source, credit;
  late DateTime clock;
  String? owner;

  Future<Transaction> add(
    String id,
    int amount, {
    String? cardId,
    TransactionType type = TransactionType.purchase,
    DateTime? date,
    TransactionStatus status = TransactionStatus.confirmed,
    String currency = 'EGP',
  }) async {
    final target = cardId ?? credit.id;
    final card = (await dependencies.detectedCardRepository.getCards(
      'u',
    )).singleWhere((c) => c.id == target);
    final tx = Transaction(
      id: id,
      userId: 'u',
      cardId: card.id,
      cardLast4: card.last4,
      type: type,
      source: TransactionSource.manual,
      amountMinor: amount,
      currency: currency,
      transactionDate: date ?? clock.subtract(const Duration(days: 10)),
      fingerprint: id,
      status: status,
      notes: 'Test movement',
      notesAr: 'حركة اختبار',
    );
    await dependencies.moneyRepository.recordSmsTransaction(
      userId: 'u',
      transaction: tx,
    );
    return tx;
  }

  Future<List<Transaction>> rows() =>
      dependencies.transactionRepository.getTransactions(userId: 'u');
  Future<CreditRepaymentSnapshot> sync() => repo.synchronize('u', arabic: true);
  Future<void> confirm(Transaction tx, {String? cardId, String? receipt}) =>
      repo
          .confirm(
            'u',
            tx.id,
            cardId ?? credit.id,
            expectedStamp: creditTransactionStamp(tx),
            existingReceiptId: receipt,
          )
          .then((_) {});
  Future<Transaction> bankReceipt(
    String id,
    int amount, {
    DateTime? date,
    String? cardId,
  }) async {
    final card = (await dependencies.detectedCardRepository.getCards(
      'u',
    )).singleWhere((c) => c.id == (cardId ?? credit.id));
    final tx = Transaction(
      id: id,
      userId: 'u',
      cardId: card.id,
      cardLast4: card.last4,
      type: TransactionType.income,
      source: TransactionSource.sms,
      amountMinor: amount,
      transactionDate: date ?? clock,
      fingerprint: id,
      notes: 'Credit repayment received',
    );
    await repo.recordSms(
      userId: 'u',
      transaction: tx,
      body: 'تم استلام سداد البطاقة ${card.last4}',
      persist: (value) => dependencies.moneyRepository.recordSmsTransaction(
        userId: 'u',
        transaction: value,
      ),
    );
    return (await rows()).singleWhere((r) => r.id == id);
  }

  Future<int> balance(DetectedCard card) => dependencies.moneyRepository
      .getMyBalanceForCard('u', card.last4, bankName: card.bankName);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    owner = 'u';
    clock = DateTime(2026, 12, 17, 10);
    client = SupabaseClient(
      'https://test.supabase.co',
      'test',
      httpClient: MockClient(
        (_) async => throw StateError('Unexpected network'),
      ),
    );
    dependencies = AppDependencies(
      client: client,
      database: db.AppDatabase(NativeDatabase.memory()),
    );
    dependencies.currentUserId = () => owner;
    await dependencies.prepareUser('u');
    source = await dependencies.detectedCardRepository.upsertCard(
      userId: 'u',
      last4: '5143',
      bankName: 'CIB',
    );
    credit = await dependencies.detectedCardRepository.upsertCard(
      userId: 'u',
      last4: '2325',
      bankName: 'CIB',
    );
    await dependencies.detectedCardRepository.setCreditCardConfig(
      userId: 'u',
      cardId: credit.id,
      isCreditCard: true,
      creditLimitMinor: 1000000,
    );
    credit = (await dependencies.detectedCardRepository.getCardById(
      'u',
      credit.id,
    ))!;
    notifications = _Notifications();
    repo = LocalCreditRepaymentRepository(
      store: dependencies.privateRecords,
      transactions: dependencies.transactionRepository,
      cards: dependencies.detectedCardRepository,
      money: dependencies.moneyRepository,
      notifications: notifications,
      now: () => clock,
    );
    await repo.configure(
      'u',
      CreditRepaymentSettings(cardId: credit.id, fundingCardId: source.id),
    );
  });
  tearDown(() async {
    await dependencies.close();
    await client.dispose();
  });

  test(
    'three debits have independent reminders; mark paid changes no balance or ledger',
    () async {
      await add('a', 50000);
      await add('b', 60000);
      await add('c', 40000);
      final before = await balance(credit);
      expect((await sync()).debits, hasLength(3));
      expect(
        notifications.desired.where((n) => n.kind == 'reminder'),
        hasLength(3),
      );
      expect(notifications.desired.every((n) => n.intervalDays == 5), true);
      await repo.acknowledge('u', 'b');
      expect(
        (await sync()).debits
            .where((d) => d.needsReminder)
            .map((d) => d.transaction.id)
            .toSet(),
        {'a', 'c'},
      );
      expect(await rows(), hasLength(3));
      expect(await balance(credit), before);
      await repo.acknowledge('u', 'b', acknowledged: false);
      expect((await sync()).debits.where((d) => d.needsReminder), hasLength(3));
    },
  );
  test(
    'partial repayment preserves per-debit reminders until individually acknowledged or fully covered',
    () async {
      await add('a', 50000);
      await add('b', 60000);
      await add('c', 40000);
      final funding = await add(
        'funding',
        100000,
        cardId: source.id,
        date: clock,
      );
      final beforeSource = await balance(source),
          beforeCredit = await balance(credit);
      await sync();
      await confirm(funding);
      var snapshot = await sync();
      expect(
        snapshot.debits.every(
          (d) => d.cardOutstandingMinor == 50000 && !d.covered,
        ),
        true,
      );
      expect(snapshot.debits.where((d) => d.needsReminder), hasLength(3));
      expect(await balance(source), beforeSource);
      expect(await balance(credit), beforeCredit + 100000);
      expect(
        (await rows()).where((r) => r.type == TransactionType.transfer_in),
        hasLength(1),
      );
      await repo.acknowledge('u', 'a');
      await repo.acknowledge('u', 'b');
      expect(
        (await sync()).debits
            .where((d) => d.needsReminder)
            .single
            .transaction
            .id,
        'c',
      );
      final rest = await add(
        'rest',
        50000,
        cardId: source.id,
        date: clock.add(const Duration(hours: 1)),
      );
      await confirm(rest);
      snapshot = await sync();
      expect(
        snapshot.debits.every((d) => d.covered && d.cardOutstandingMinor == 0),
        true,
      );
      expect(notifications.desired.where((n) => n.kind == 'reminder'), isEmpty);
    },
  );
  test(
    'one 1500 payment covers the actual 1500 debt once; duplicate taps cannot credit twice',
    () async {
      await add('a', 50000);
      await add('b', 60000);
      await add('c', 40000);
      final tx = await add('funding', 150000, cardId: source.id, date: clock);
      final before = await balance(credit);
      await Future.wait([confirm(tx), confirm(tx)]);
      expect(await rows(), hasLength(5));
      expect(await balance(credit), before + 150000);
      expect((await sync()).debits.every((d) => d.covered), true);
      final additional = await add(
        'new-purchase',
        10000,
        date: clock.add(const Duration(days: 1)),
      );
      expect(
        (await sync()).debits
            .where((d) => d.needsReminder)
            .single
            .transaction
            .id,
        additional.id,
      );
    },
  );
  test(
    'matching two amounts does not stop debt reminders without confirmation; No leaves source debit intact',
    () async {
      await add('a', 102999);
      final tx = await add('funding', 102999, cardId: source.id, date: clock);
      final before = await balance(source);
      expect((await sync()).questions.single.decision, 'pending');
      expect((await sync()).debits.single.needsReminder, true);
      await repo.decline('u', tx.id);
      expect((await sync()).questions.single.decision, 'declined');
      expect(await rows(), hasLength(2));
      expect(await balance(source), before);
      expect((await sync()).debits.single.needsReminder, true);
    },
  );
  test(
    'unrelated incoming credit does not count as confirmed repayment',
    () async {
      await add('purchase', 50000);
      await add(
        'unrelated-income',
        50000,
        type: TransactionType.income,
        date: clock,
      );
      expect((await sync()).debits.single.needsReminder, true);
      expect((await sync()).debits.single.cardOutstandingMinor, 50000);
    },
  );
  test(
    'reconfirming a deleted repayment fails without silently recreating or double crediting it',
    () async {
      await add('purchase', 50000);
      final tx = await add('funding', 50000, cardId: source.id, date: clock);
      await confirm(tx);
      final repayment = (await rows()).singleWhere(
        (r) => r.type == TransactionType.transfer_in,
      );
      await dependencies.transactionRepository.moveToTrash('u', repayment.id);
      await expectLater(confirm(tx), throwsStateError);
      expect(
        (await rows()).where((r) => r.type == TransactionType.transfer_in),
        isEmpty,
      );
      expect((await sync()).debits.single.needsReminder, true);
    },
  );
  test(
    '55 days is an estimate; overdue reminders continue and remain independently stoppable',
    () async {
      final tx = await add(
        'old',
        12000,
        date: clock.subtract(const Duration(days: 70)),
      );
      final row = (await sync()).debits.single;
      expect(row.overdue(clock), true);
      expect(row.daysRemaining(clock), -15);
      expect(notifications.desired.single.estimatedDue, row.estimatedDue);
      clock = clock.add(const Duration(days: 100));
      expect((await sync()).debits.single.needsReminder, true);
      await repo.acknowledge('u', tx.id);
      expect(notifications.desired, isNotEmpty);
      await sync();
      expect(notifications.desired, isEmpty);
    },
  );
  test(
    'changing a marked debit invalidates acknowledgement and reopens only that reminder',
    () async {
      final tx = await add('a', 12000);
      await repo.acknowledge('u', tx.id);
      await dependencies.transactionRepository.updateTransaction(
        transaction: tx.copyWith(amountMinor: 13000),
        syncRemote: false,
      );
      expect((await sync()).debits.single.needsReminder, true);
    },
  );
  test(
    'shared funding card requires chosen beneficiary and credits that card only',
    () async {
      var other = await dependencies.detectedCardRepository.upsertCard(
        userId: 'u',
        last4: '5555',
        bankName: 'CIB',
      );
      await dependencies.detectedCardRepository.setCreditCardConfig(
        userId: 'u',
        cardId: other.id,
        isCreditCard: true,
        creditLimitMinor: 1000000,
      );
      other = (await dependencies.detectedCardRepository.getCardById(
        'u',
        other.id,
      ))!;
      await repo.configure(
        'u',
        CreditRepaymentSettings(cardId: other.id, fundingCardId: source.id),
      );
      await add('a', 50000);
      await add('b', 50000, cardId: other.id);
      final tx = await add('funding', 50000, cardId: source.id, date: clock);
      expect((await sync()).questions.single.beneficiaries, hasLength(2));
      final before = await balance(credit), otherBefore = await balance(other);
      await confirm(tx, cardId: other.id);
      expect(await balance(credit), before);
      expect(await balance(other), otherBefore + 50000);
      expect(
        (await sync()).debits
            .singleWhere((d) => d.card.id == credit.id)
            .needsReminder,
        true,
      );
      expect(
        (await sync()).debits.singleWhere((d) => d.card.id == other.id).covered,
        true,
      );
    },
  );
  test(
    'later explicit bank repayment is linked to an already confirmed deposit, not credited twice',
    () async {
      await add('a', 102999);
      final tx = await add('funding', 102999, cardId: source.id, date: clock);
      await confirm(tx);
      final before = await balance(credit);
      final receipt = await bankReceipt(
        'receipt',
        102999,
        date: clock.add(const Duration(minutes: 8)),
      );
      expect(receipt.status, TransactionStatus.cancelled);
      expect(await balance(credit), before);
      expect((await sync()).debits.single.covered, true);
      await bankReceipt('receipt', 102999);
      expect(await rows(), hasLength(4));
      expect(await balance(credit), before);
    },
  );
  test(
    'bank message arriving before source confirmation is reused without a second deposit',
    () async {
      await add('a', 80000);
      final tx = await add('funding', 80000, cardId: source.id, date: clock);
      final receipt = await bankReceipt('receipt', 80000);
      final before = await balance(credit);
      expect(
        (await sync()).questions.single.existingReceipts.single.id,
        receipt.id,
      );
      await confirm(tx, receipt: receipt.id);
      expect(await rows(), hasLength(3));
      expect(await balance(credit), before);
    },
  );
  test(
    'bank receipt dated a week later stays pending for review rather than double crediting',
    () async {
      await add('a', 50000);
      final tx = await add('funding', 50000, cardId: source.id, date: clock);
      await confirm(tx);
      final before = await balance(credit);
      final receipt = await bankReceipt(
        'late-receipt',
        50000,
        date: clock.add(const Duration(days: 7)),
      );
      expect(receipt.status, TransactionStatus.pending);
      expect(await balance(credit), before);
      expect((await sync()).receipts.single.possibleRepaymentIds, [tx.id]);
      await repo.resolveReceipt('u', receipt.id, previousRepaymentId: tx.id);
      expect(await balance(credit), before);
      expect((await sync()).receipts, isEmpty);
    },
  );
  test(
    'ambiguous second bank receipt stays pending until explicitly classified as independent',
    () async {
      await add('a', 100000);
      final tx = await add('funding', 50000, cardId: source.id, date: clock);
      await confirm(tx);
      await bankReceipt('receipt-1', 50000);
      final before = await balance(credit);
      final receipt = await bankReceipt('receipt-2', 50000);
      expect(receipt.status, TransactionStatus.pending);
      expect(await balance(credit), before);
      expect((await sync()).receipts, hasLength(1));
      await repo.resolveReceipt('u', receipt.id);
      expect((await sync()).receipts, isEmpty);
      expect(await balance(credit), before + 50000);
      expect((await sync()).receipts, isEmpty);
    },
  );
  test(
    'stale amount, wrong destination, mixed currency and changed owner roll back completely',
    () async {
      await add('a', 50000);
      final tx = await add('funding', 50000, cardId: source.id, date: clock);
      await dependencies.transactionRepository.updateTransaction(
        transaction: tx.copyWith(amountMinor: 60000),
        syncRemote: false,
      );
      await expectLater(confirm(tx), throwsStateError);
      await expectLater(confirm(tx, cardId: source.id), throwsStateError);
      expect(await rows(), hasLength(2));
      owner = 'other';
      await expectLater(confirm(tx), throwsStateError);
      owner = 'u';
      final usd = await add(
        'usd',
        100,
        cardId: source.id,
        date: clock,
        currency: 'USD',
      );
      await expectLater(confirm(usd), throwsStateError);
      expect(
        (await rows()).where((r) => r.type == TransactionType.transfer_in),
        isEmpty,
      );
    },
  );
  test(
    'cancelled, pending and trashed debits cannot close debt or trigger funding questions',
    () async {
      await add('pending', 50000, status: TransactionStatus.pending);
      await add('cancelled', 50000, status: TransactionStatus.cancelled);
      await add('a', 50000);
      await dependencies.transactionRepository.moveToTrash('u', 'a');
      final result = await sync();
      expect(result.debits, isEmpty);
      expect(result.questions, isEmpty);
    },
  );
  test(
    'notification scheduling failure does not hide persisted debt',
    () async {
      await add('a', 50000);
      notifications.fail = true;
      final snapshot = await sync();
      expect(snapshot.debits, hasLength(1));
      expect(snapshot.notificationsLimited, true);
    },
  );
  test(
    'confirming repayment preserves the original ledger account when a bank has two accounts',
    () async {
      for (final id in ['first-account', 'actual-source']) {
        await dependencies.moneyLocalDataSource.insertBankAccount(
          UserBankAccount(
            id: id,
            userId: 'u',
            name: id,
            bankId: 'cib',
            openingBalanceMinor: 1000000,
          ),
        );
      }
      await add('a', 50000);
      var tx = await add('funding', 50000, cardId: source.id, date: clock);
      tx = tx.copyWith(bankId: 'cib');
      await dependencies.transactionRepository.updateTransaction(
        transaction: tx,
        syncRemote: false,
      );
      await dependencies.moneyLocalDataSource.deleteMovementsForTransaction(
        tx.id,
      );
      await dependencies.moneyLocalDataSource.insertBankMovement(
        BankAccountMovement(
          id: 'original-movement',
          accountId: 'actual-source',
          userId: 'u',
          type: 'out',
          amountMinor: tx.amountMinor,
          referenceType: 'transaction',
          referenceId: tx.id,
          movementDate: clock,
        ),
      );
      await confirm(tx);
      final movements =
          (await dependencies.moneyLocalDataSource.getBankMovements(
            'u',
          )).where((m) => m.referenceId == tx.id);
      expect(movements.single.accountId, 'actual-source');
      expect(movements.single.amountMinor, 50000);
      expect(
        await dependencies.moneyLocalDataSource.getBankAccountBalance(
          'first-account',
        ),
        1000000,
      );
      expect(
        await dependencies.moneyLocalDataSource.getBankAccountBalance(
          'actual-source',
        ),
        950000,
      );
    },
  );
  test(
    'actual SMS parsing links an explicit repayment to the existing credit deposit',
    () async {
      await add('a', 50000);
      final tx = await add('funding', 50000, cardId: source.id, date: clock);
      await confirm(tx);
      final before = await balance(credit);
      final result = await dependencies.smsTransactionProcessor.process(
        userId: 'u',
        sender: 'CIB',
        knownBanks: const [Bank(id: 'cib', name: 'CIB', code: 'CIB')],
        receivedAt: clock,
        smsContent:
            'تم إيداع مبلغ 500.00 جم سداد مديونية البطاقة 2325 يوم 17/12/2026 10:08.',
      );
      expect(result, true);
      final receipt = (await rows()).singleWhere(
        (r) => r.source == TransactionSource.sms,
      );
      expect(receipt.cardId, credit.id);
      expect(receipt.status, TransactionStatus.cancelled);
      expect(await balance(credit), before);
    },
  );
  test(
    'settings and card configuration roll back together on invalid funding selection',
    () async {
      await expectLater(
        repo.configureWithCard(
          'u',
          CreditRepaymentSettings(cardId: credit.id, fundingCardId: 'missing'),
          () async {
            await dependencies.detectedCardRepository.setCashWithdrawalEnabled(
              'u',
              credit.id,
              true,
            );
          },
        ),
        throwsStateError,
      );
      expect(
        (await dependencies.detectedCardRepository.getCardById(
          'u',
          credit.id,
        ))!.cashWithdrawalEnabled,
        false,
      );
    },
  );
}
