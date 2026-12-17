import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:floosy/app/composition_root.dart';
import 'package:floosy/data/local/database/app_database.dart' as db;
import 'package:floosy/data/local/datasources/transaction_local_datasource.dart';
import 'package:floosy/data/local/datasources/processed_sms_local_datasource.dart';
import 'package:floosy/domain/entities/transaction_model.dart';
import 'package:floosy/domain/entities/money_model.dart';
import 'package:floosy/domain/entities/item_model.dart' as items;
import 'package:floosy/domain/usecases/delete_transaction.dart';
import 'package:floosy/domain/usecases/remove_empty_duplicate_card.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDependencies deps;
  late SupabaseClient client;
  late DeleteTransaction trash;
  String owner = 'u';
  final today = DateTime.now();
  final date = DateTime(today.year, today.month, today.day, 10);
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    owner = 'u';
    client = SupabaseClient(
      'https://floosy.supabase.co',
      'key',
      httpClient: MockClient(
        (_) async => throw StateError('No financial HTTP'),
      ),
    );
    deps = AppDependencies(
      client: client,
      database: db.AppDatabase(NativeDatabase.memory()),
    );
    deps.currentUserId = () => owner;
    await deps.prepareUser(owner);
    trash = DeleteTransaction(
      deps.transactionRepository,
      deps.detectedCardRepository,
    );
  });
  tearDown(() async {
    await deps.close();
    await client.dispose();
  });

  Transaction transaction(
    String id, {
    TransactionType type = TransactionType.purchase,
    int amount = 1000,
    String? cardId,
  }) => Transaction(
    id: id,
    userId: owner,
    type: type,
    source: TransactionSource.sms,
    amountMinor: amount,
    transactionDate: date,
    fingerprint: id,
    cardId: cardId,
    cardLast4: '1234',
    merchantName: 'Test shop',
    notes: 'Original note',
    notesAr: 'ملاحظة',
  );

  Future<void> seedCashPurchase() async {
    final card = await deps.detectedCardRepository.upsertCard(
      userId: 'u',
      last4: '1234',
      bankName: 'CIB',
    );
    for (final row in [
      transaction(
        'income',
        type: TransactionType.income,
        amount: 100000,
        cardId: card.id,
      ),
      transaction(
        'atm',
        type: TransactionType.atm_withdrawal,
        amount: 20000,
        cardId: card.id,
      ),
    ]) {
      await deps.moneyRepository.recordSmsTransaction(
        userId: 'u',
        transaction: row,
      );
    }
    final item = await deps.itemRepository.createItem(
      userId: 'u',
      name: 'Test coffee',
      nameAr: 'قهوة اختبار',
      priceMinor: 3000,
      currency: 'EGP',
    );
    await deps.moneyRepository.purchaseItemWithCash(
      userId: 'u',
      item: item,
      cardLast4: card.last4,
      bankName: card.bankName,
      purchaseId: 'item-purchase',
    );
  }

  test(
    'cash purchase leaves all totals in Trash and restores its original links once',
    () async {
      await seedCashPurchase();
      final original = (await deps.transactionRepository.getTransactions(
        userId: 'u',
      )).firstWhere((t) => t.id == 'item-purchase');
      final wallet = (await deps.moneyLocalDataSource.getWallet('u'))!;
      final expense = (await deps.expenseLocalDataSource.getExpenses(
        'u',
      )).single;
      final usage = (await deps.moneyLocalDataSource.getItemUsages('u')).single;
      final before = await deps.moneyRepository.getCardBalance(
        'u',
        '1234',
        bankName: 'CIB',
      );
      expect(before.pocketCashMinor, 17000);
      expect(
        (await deps.moneyLocalDataSource.getConfirmedItemUsageCounts(
          'u',
          date.year,
          date.month,
        )).values.single,
        1,
      );
      await trash(userId: 'u', transactionId: original.id);
      expect(
        (await deps.transactionRepository.getTransactions(
          userId: 'u',
        )).map((t) => t.id),
        isNot(contains(original.id)),
      );
      expect(
        await deps.transactionRepository.getTransactionsByRange(
          userId: 'u',
          startDateTime: date.subtract(const Duration(days: 1)),
          endDateTime: date.add(const Duration(days: 1)),
        ),
        hasLength(2),
      );
      expect(await deps.expenseLocalDataSource.getExpenses('u'), isEmpty);
      expect(await deps.moneyLocalDataSource.getItemUsages('u'), isEmpty);
      expect(
        await deps.moneyLocalDataSource.getConfirmedItemUsageCounts(
          'u',
          date.year,
          date.month,
        ),
        isEmpty,
      );
      expect(await deps.moneyLocalDataSource.getCashBalance('u'), 20000);
      expect(
        await deps.moneyLocalDataSource.getCashMovements(wallet.id),
        hasLength(1),
      );
      expect(
        await deps.moneyLocalDataSource.getDeductedForMonth(
          'u',
          date.year,
          date.month,
        ),
        0,
      );
      expect(
        await deps.moneyLocalDataSource.getDeductedForCard(
          'u',
          '1234',
          date.year,
          date.month,
          cardId: original.cardId,
        ),
        0,
      );
      final deleted = (await deps.transactionRepository.getTrashedTransactions(
        'u',
      )).single;
      expect(
        deleted.transaction.copyWith(updatedAt: original.updatedAt).toJson(),
        original.toJson(),
      );
      expect(
        deleted.deletedAt.difference(DateTime.now()).abs(),
        lessThan(const Duration(seconds: 5)),
      );
      expect(
        await deps.transactionRepository.isDuplicateTransaction(
          userId: 'u',
          fingerprint: original.fingerprint,
        ),
        true,
      );
      final hiddenBalance = await deps.moneyRepository.getCardBalance(
        'u',
        '1234',
        bankName: 'CIB',
      );
      expect(hiddenBalance.myBalanceMinor, before.myBalanceMinor);
      expect(hiddenBalance.pocketCashMinor, 20000);
      expect(hiddenBalance.deductedMinor, 0);
      await trash.restore(userId: 'u', transactionId: original.id);
      await expectLater(
        trash.restore(userId: 'u', transactionId: original.id),
        throwsStateError,
      );
      expect(
        await deps.transactionRepository.getTrashedTransactions('u'),
        isEmpty,
      );
      expect(
        (await deps.expenseLocalDataSource.getExpenses('u')).single.id,
        expense.id,
      );
      expect(
        (await deps.moneyLocalDataSource.getItemUsages('u')).single.id,
        usage.id,
      );
      expect(await deps.moneyLocalDataSource.getCashBalance('u'), 17000);
      expect(
        await deps.moneyLocalDataSource.getCashMovements(wallet.id),
        hasLength(2),
      );
      final restored = await deps.moneyRepository.getCardBalance(
        'u',
        '1234',
        bankName: 'CIB',
      );
      expect(
        [
          restored.myBalanceMinor,
          restored.deductedMinor,
          restored.pocketCashMinor,
        ],
        [before.myBalanceMinor, before.deductedMinor, before.pocketCashMinor],
      );
    },
  );

  test(
    'bank and cash ledgers exclude trashed ATM and restore without new movements',
    () async {
      const account = UserBankAccount(
        id: 'account',
        userId: 'u',
        name: 'Test bank',
        openingBalanceMinor: 100000,
      );
      await deps.moneyLocalDataSource.insertBankAccount(account);
      await deps.moneyRepository.recordSmsTransaction(
        userId: 'u',
        accountId: account.id,
        transaction: transaction(
          'atm',
          type: TransactionType.atm_withdrawal,
          amount: 20000,
        ),
      );
      expect(
        await deps.moneyLocalDataSource.getBankAccountBalance(account.id),
        80000,
      );
      expect(await deps.moneyLocalDataSource.getCashBalance('u'), 20000);
      await trash(userId: 'u', transactionId: 'atm');
      expect(
        await deps.moneyLocalDataSource.getBankAccountBalance(account.id),
        100000,
      );
      expect(await deps.moneyLocalDataSource.getCashBalance('u'), 0);
      expect(
        await deps.moneyLocalDataSource.getMovementsForAccount(account.id),
        isEmpty,
      );
      expect(await deps.moneyLocalDataSource.getBankMovements('u'), isEmpty);
      expect(
        await deps.moneyLocalDataSource.getAtmWithdrawalsForCard(
          'u',
          '1234',
          date.year,
          date.month,
        ),
        0,
      );
      await trash.restore(userId: 'u', transactionId: 'atm');
      expect(
        await deps.moneyLocalDataSource.getBankAccountBalance(account.id),
        80000,
      );
      expect(await deps.moneyLocalDataSource.getCashBalance('u'), 20000);
      expect(
        await deps.moneyLocalDataSource.getMovementsForAccount(account.id),
        hasLength(1),
      );
    },
  );

  test(
    'permanent deletion requires Trash, removes dependent rows and retains SMS dedupe',
    () async {
      await seedCashPurchase();
      await deps.smsMessageLocalDataSource.upsert(
        SMSMessage(
          id: 'sms',
          userId: 'u',
          receivedAt: date,
          messageHash: 'sms-hash',
          transactionId: 'item-purchase',
          messageBody: 'Test source',
        ),
      );
      await deps.processedSmsLocalDataSource.markProcessed(
        ProcessedSmsRecord(
          id: 'processed',
          userId: 'u',
          messageHash: 'sms-hash',
          receivedAt: date,
          transactionId: 'item-purchase',
          processedAt: date,
        ),
      );
      await expectLater(
        trash.deletePermanently(userId: 'u', transactionId: 'item-purchase'),
        throwsStateError,
      );
      await trash(userId: 'u', transactionId: 'item-purchase');
      await trash.deletePermanently(
        userId: 'u',
        transactionId: 'item-purchase',
      );
      await expectLater(
        trash.restore(userId: 'u', transactionId: 'item-purchase'),
        throwsStateError,
      );
      expect(
        await deps.transactionRepository.getTrashedTransactions('u'),
        isEmpty,
      );
      for (final table in ['expenses', 'expense_items', 'item_usages']) {
        expect(
          await deps.appDatabase.customSelect('SELECT * FROM $table').get(),
          isEmpty,
        );
      }
      expect(
        await deps.processedSmsLocalDataSource.isProcessed('u', 'sms-hash'),
        true,
      );
      final source =
          (await deps.appDatabase
                  .customSelect("SELECT * FROM sms_messages WHERE id='sms'")
                  .get())
              .single;
      expect(source.data['transaction_id'], isNull);
      expect(
        await deps.smsMessageLocalDataSource.bodyFor('u', 'sms-hash'),
        'Test source',
      );
      expect(await deps.moneyLocalDataSource.getCashBalance('u'), 20000);
      expect(
        await deps.appDatabase
            .customSelect(
              "SELECT id FROM cash_movements WHERE reference_id='item-purchase'",
            )
            .get(),
        isEmpty,
      );
    },
  );

  test(
    'legacy expense-linked movements stay hidden then are removed permanently',
    () async {
      await seedCashPurchase();
      final expense = (await deps.expenseLocalDataSource.getExpenses(
        'u',
      )).single;
      final wallet = (await deps.moneyLocalDataSource.getWallet('u'))!;
      await deps.moneyLocalDataSource.deleteMovementsForTransaction(
        'item-purchase',
      );
      await deps.moneyLocalDataSource.insertCashMovement(
        items.CashMovement(
          id: 'legacy',
          userId: 'u',
          walletId: wallet.id,
          type: 'cash_expense',
          amountMinor: 3000,
          movementDate: date,
          referenceType: 'expense',
          referenceId: expense.id,
        ),
      );
      expect(await deps.moneyLocalDataSource.getCashBalance('u'), 17000);
      await trash(userId: 'u', transactionId: 'item-purchase');
      expect(await deps.moneyLocalDataSource.getCashBalance('u'), 20000);
      await trash.restore(userId: 'u', transactionId: 'item-purchase');
      expect(await deps.moneyLocalDataSource.getCashBalance('u'), 17000);
      await trash(userId: 'u', transactionId: 'item-purchase');
      await trash.deletePermanently(
        userId: 'u',
        transactionId: 'item-purchase',
      );
      expect(await deps.moneyLocalDataSource.getCashBalance('u'), 20000);
    },
  );

  test(
    'Trash is isolated by account and failures roll back the full change',
    () async {
      await deps.transactionRepository.insertLocally(transaction('one'));
      await trash(userId: 'u', transactionId: 'one');
      owner = 'other';
      await deps.prepareUser(owner);
      expect(
        await deps.transactionRepository.getTrashedTransactions(owner),
        isEmpty,
      );
      for (final action in [
        () => deps.transactionRepository.getTrashedTransactions('u'),
        () => deps.transactionRepository.restoreFromTrash('u', 'one'),
        () => deps.transactionRepository.permanentlyDeleteTrashed('u', 'one'),
        () => deps.transactionRepository.moveToTrash(owner, 'one'),
      ]) {
        await expectLater(action(), throwsStateError);
      }
      owner = 'u';
      await deps.prepareUser(owner);
      await deps.appDatabase.customStatement(
        "CREATE TRIGGER block_trash_delete BEFORE DELETE ON transactions BEGIN SELECT RAISE(ABORT, 'test rollback'); END",
      );
      await expectLater(
        trash.deletePermanently(userId: 'u', transactionId: 'one'),
        throwsA(isA<Exception>()),
      );
      expect(
        (await deps.transactionRepository.getTrashedTransactions(
          'u',
        )).single.transaction.id,
        'one',
      );
    },
  );

  test(
    'duplicate card cannot be removed while a restorable transaction uses it',
    () async {
      final card = await deps.detectedCardRepository.upsertCard(
        userId: 'u',
        last4: '1234',
        bankName: 'CIB',
      );
      final duplicate = card.copyWith(
        id: 'duplicate',
        createdAt: card.createdAt.add(const Duration(minutes: 1)),
      );
      await deps.detectedCardLocalDataSource.saveCards('u', [card, duplicate]);
      await deps.transactionRepository.insertLocally(
        transaction('one', cardId: duplicate.id),
      );
      await trash(userId: 'u', transactionId: 'one');
      final remove = RemoveEmptyDuplicateCard(
        deps.detectedCardRepository,
        deps.transactionRepository,
        deps.salaryRepository,
      );
      expect(await remove('u', duplicate.id), false);
      await trash.deletePermanently(userId: 'u', transactionId: 'one');
      expect(await remove('u', duplicate.id), true);
    },
  );

  test(
    'version 7 ledger upgrades without losing transactions or their status',
    () async {
      final raw = sqlite3.openInMemory();
      var database = db.AppDatabase(
        NativeDatabase.opened(raw, closeUnderlyingOnClose: false),
      );
      final original = transaction(
        'migration',
      ).copyWith(status: TransactionStatus.pending);
      await TransactionLocalDataSource(database).insertTransaction(original);
      await database.close();
      raw.execute('ALTER TABLE transactions DROP COLUMN deleted_at');
      raw.execute('PRAGMA user_version=7');
      database = db.AppDatabase(NativeDatabase.opened(raw));
      addTearDown(database.close);
      final local = TransactionLocalDataSource(database);
      final migrated = (await local.getTransactionsByUserId('u')).single;
      expect(migrated.id, original.id);
      expect(migrated.status, TransactionStatus.pending);
      expect(migrated.notesAr, original.notesAr);
      expect(migrated.amountMinor, original.amountMinor);
      expect(await local.getTrashedTransactions('u'), isEmpty);
    },
  );
}
