import '../../domain/entities/transaction_model.dart';
import '../../domain/entities/money_model.dart';
import '../../domain/repositories/settlement_review_repository.dart';
import '../local/datasources/private_record_store.dart';
import '../local/datasources/money_local_datasource.dart';
import '../local/datasources/sms_message_local_datasource.dart';
import '../local/datasources/transaction_local_datasource.dart';
import '../repositories/transaction_repository.dart';
import 'sms_parser_service.dart';

/// Evidence and decisions live beside the encrypted ledger and are backed up
/// with it. A matching amount alone never classifies a second charge.
class SmsSettlementReviewService implements SettlementReviewRepository {
  static const evidenceKind = 'sms_settlement_evidence';
  static const reviewKind = 'sms_settlement_review';
  static const linkKind = 'sms_settlement_link';
  static const repairVersion = 'sms-settlement-review-v1';
  final PrivateRecordStore store;
  final TransactionRepository transactions;
  final TransactionLocalDataSource local;
  final SmsMessageLocalDataSource sms;
  MoneyLocalDataSource get money => MoneyLocalDataSource(store.database);
  SmsSettlementReviewService(
    this.store,
    this.transactions,
    this.local,
    this.sms,
  );

  void _user(String user) {
    if (store.owner != user) throw StateError('Account changed');
  }

  Map<String, dynamic>? _evidence(
    Transaction tx,
    String body,
    String bank,
    int amount,
    String currency,
  ) {
    if (tx.source != TransactionSource.sms ||
        bank.trim().isEmpty ||
        amount <= 0) {
      return null;
    }
    final account = SMSParser.accountToken(body);
    final debit =
        account != null &&
        RegExp(
          r'تم\s*خصم|خُصم|(?:account.*?debited|debited.*?account|deducted)',
          caseSensitive: false,
          dotAll: true,
        ).hasMatch(body);
    // Transfers, withdrawals, fees, repayments and refunds are separate events.
    final excluded = RegExp(
      r'تحويل|سحب|صراف|رسوم|عمول|سداد|استرداد|مرتجع|transfer|withdraw|\batm\b|fee|repayment|refund|reversal',
      caseSensitive: false,
    ).hasMatch(body);
    final purchase =
        tx.type == TransactionType.purchase &&
        account == null &&
        tx.cardLast4 != null;
    final settlement =
        debit &&
        !excluded &&
        (tx.type == TransactionType.purchase ||
            tx.type == TransactionType.transfer_out);
    if (!purchase && !settlement) return null;
    return {
      'id': tx.id,
      'bank': (BankCatalog.byIdentity(bank)?.code ?? bank)
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9\u0600-\u06ff]'), ''),
      'role': settlement ? 'settlement' : 'purchase',
      'account': account,
      'card':
          settlement &&
              account.endsWith(tx.cardLast4 ?? '----') &&
              !RegExp(r'بطاق|\bcard\b', caseSensitive: false).hasMatch(body)
          ? null
          : tx.cardLast4,
      'amount': amount,
      'currency': currency.toUpperCase(),
      'date': tx.transactionDate.toUtc().toIso8601String(),
      'original_status': tx.status.name,
      'ledger_amount': tx.amountMinor,
      'ledger_currency': tx.currency,
      'bank_id': tx.bankId,
    };
  }

  /// One transaction includes insertion, evidence, quarantine and SMS linkage.
  /// A reverse-order history import also revisits nearby account debits.
  Future<bool> record({
    required String userId,
    required Transaction transaction,
    required String body,
    required String bank,
    required int originalAmount,
    required String originalCurrency,
    String? accountId,
    required Future<bool> Function() persist,
  }) => store.database.transaction(() async {
    _user(userId);
    final saved = await persist();
    _user(userId);
    if (!saved) return false;
    final evidence = _evidence(
      transaction,
      body,
      bank,
      originalAmount,
      originalCurrency,
    );
    if (evidence == null) return true;
    evidence['account_id'] = accountId;
    await store.put(evidenceKind, evidence);
    await _reconcileWindow(
      userId,
      transaction.transactionDate,
      transaction.id,
      purchaseAdded: evidence['role'] == 'purchase',
    );
    return true;
  });

  int _day(DateTime value) {
    final d = value.toLocal();
    return DateTime.utc(d.year, d.month, d.day).millisecondsSinceEpoch ~/
        Duration.millisecondsPerDay;
  }

  bool _unchanged(Transaction tx, Map<String, dynamic> e) =>
      tx.amountMinor == e['ledger_amount'] &&
      tx.currency == e['ledger_currency'] &&
      tx.bankId == e['bank_id'] &&
      tx.transactionDate.millisecondsSinceEpoch ~/ 1000 ==
          DateTime.parse(e['date'] as String).millisecondsSinceEpoch ~/ 1000;

  Future<void> _reconcileWindow(
    String user,
    DateTime date,
    String targetId, {
    bool purchaseAdded = false,
  }) async {
    final rows = await transactions.getTransactionsByRange(
      userId: user,
      startDateTime: date.subtract(const Duration(days: 6)),
      endDateTime: date.add(const Duration(days: 6)),
      syncWithRemote: false,
    );
    final ids = rows.map((r) => r.id);
    final evidence = await store.getMany(evidenceKind, ids);
    final decisions = {
      for (final e in (await store.getMany(reviewKind, ids)).values)
        e['id'] as String: _map(e),
    };
    final used = (await store.getMany(linkKind, ids)).keys.toSet();
    for (final debit in rows) {
      final e = evidence[debit.id];
      if (e?['role'] != 'settlement') continue;
      final gap = _day(debit.transactionDate) - _day(date);
      if (purchaseAdded ? gap < 2 || gap > 5 : debit.id != targetId) continue;
      if (!_unchanged(debit, e!)) continue;
      final previous = decisions[debit.id];
      if (previous != null && previous.decision != SettlementDecision.pending) {
        continue;
      }
      if (previous == null && debit.status != TransactionStatus.confirmed) {
        continue;
      }
      final candidates = rows.where((purchase) {
        final p = evidence[purchase.id];
        if (p?['role'] != 'purchase' ||
            purchase.status != TransactionStatus.confirmed ||
            used.contains(purchase.id) ||
            !_unchanged(purchase, p!)) {
          return false;
        }
        final days =
            _day(debit.transactionDate) - _day(purchase.transactionDate);
        return days >= 2 &&
            days <= 5 &&
            e['bank'] == p['bank'] &&
            e['amount'] == p['amount'] &&
            e['currency'] == p['currency'] &&
            (e['card'] == null || e['card'] == p['card']);
      }).toList();
      // No guessing across different cards when the account SMS omits a card.
      if (candidates.isEmpty ||
          (previous == null &&
              e['card'] == null &&
              candidates.map((p) => evidence[p.id]!['card']).toSet().length !=
                  1)) {
        continue;
      }
      await store.put(reviewKind, {
        'id': debit.id,
        'candidates': candidates.map((p) => p.id).toList(),
        'decision': SettlementDecision.pending.name,
        'original_status': e['original_status'],
      });
      if (debit.status != TransactionStatus.pending) {
        await transactions.updateTransaction(
          transaction: debit.copyWith(status: TransactionStatus.pending),
          syncRemote: false,
        );
      }
    }
  }

  /// Runs once for existing installations, without re-importing or deleting SMS.
  Future<void> repair(String user) async {
    _user(user);
    if (await store.get('preferences', repairVersion) != null) return;
    await store.database.transaction(() async {
      final rows = await local.getTransactionsByUserId(user);
      final byId = {for (final tx in rows) tx.id: tx};
      final existing = await store.getMany(evidenceKind, byId.keys);
      final settlements = <Transaction>[];
      final accounts = {
        for (final movement in await money.getBankMovements(user))
          movement.referenceId: movement.accountId,
      };
      for (final message in await sms.linkedMessages(user)) {
        final tx = byId[message.transactionId];
        if (tx == null ||
            message.messageBody == null ||
            existing.containsKey(tx.id)) {
          continue;
        }
        final parsed = await SMSParser.parse(
          smsContent: message.messageBody!,
          sender: message.sender,
        );
        final e = _evidence(
          tx,
          message.messageBody!,
          message.detectedBankName ?? parsed.bankName ?? '',
          parsed.amountMinor ?? tx.amountMinor,
          parsed.currency,
        );
        if (e == null) continue;
        e['account_id'] = accounts[tx.id];
        await store.put(evidenceKind, e);
        if (e['role'] == 'settlement') settlements.add(tx);
      }
      for (final tx in settlements) {
        await _reconcileWindow(user, tx.transactionDate, tx.id);
      }
      _user(user);
      await store.put('preferences', {'id': repairVersion});
    });
  }

  SettlementReview _map(Map<String, dynamic> row) => SettlementReview(
    transactionId: row['id'] as String,
    candidateIds: List<String>.from(row['candidates'] as List),
    decision: SettlementDecision.values.byName(row['decision'] as String),
    purchaseId: row['purchase_id'] as String?,
  );

  @override
  Future<Map<String, SettlementReview>> reviews(String userId) async {
    _user(userId);
    return {
      for (final row in await store.list(reviewKind, userId: userId))
        row['id'] as String: _map(row),
    };
  }

  @override
  Future<SettlementReviewDetails> details(
    String userId,
    String transactionId,
  ) async {
    _user(userId);
    final row = await store.get(reviewKind, transactionId);
    if (row == null) throw StateError('Review not found');
    final review = _map(row);
    final rows = await local.getTransactionsByUserId(userId);
    final settlement = rows.where((tx) => tx.id == transactionId).firstOrNull;
    if (settlement == null) throw StateError('Transaction not found');
    var purchases = rows
        .where((tx) => review.candidateIds.contains(tx.id))
        .toList();
    if (review.decision == SettlementDecision.pending) {
      final used = (await store.getMany(
        linkKind,
        review.candidateIds,
      )).keys.toSet();
      final evidence = await store.getMany(evidenceKind, review.candidateIds);
      final available = <Transaction>[];
      for (final purchase in purchases) {
        final e = evidence[purchase.id];
        if (!used.contains(purchase.id) &&
            purchase.status == TransactionStatus.confirmed &&
            e != null &&
            _unchanged(purchase, e)) {
          available.add(purchase);
        }
      }
      purchases = available;
    }
    final messages = <String, String>{};
    for (final tx in [settlement, ...purchases]) {
      if (tx.rawReference == null) continue;
      final body = await sms.bodyFor(userId, tx.rawReference!);
      if (body != null) messages[tx.id] = body;
    }
    _user(userId);
    return SettlementReviewDetails(review, settlement, purchases, messages);
  }

  @override
  Future<void> resolve(
    String userId,
    String transactionId, {
    required bool samePurchase,
    String? purchaseId,
  }) => store.database.transaction(() async {
    final d = await details(userId, transactionId);
    if (d.review.decision != SettlementDecision.pending) return;
    Transaction? original;
    if (samePurchase) {
      original = d.purchases
          .where(
            (p) =>
                p.id == purchaseId && p.status == TransactionStatus.confirmed,
          )
          .firstOrNull;
      if (original == null) throw StateError('Choose an available purchase');
      final e = await store.get(evidenceKind, transactionId);
      final p = await store.get(evidenceKind, original.id);
      if (e == null ||
          p == null ||
          !_unchanged(original, p) ||
          !_unchanged(d.settlement, e)) {
        throw StateError('Purchase or debit changed; refresh the review');
      }
      if (await store.get(linkKind, original.id) != null) {
        throw StateError('Purchase already linked');
      }
    }
    _user(userId);
    final evidence = await store.get(evidenceKind, transactionId);
    await transactions.updateTransaction(
      transaction: d.settlement.copyWith(
        status: samePurchase
            ? TransactionStatus.cancelled
            : TransactionStatus.values.byName(
                evidence!['original_status'] as String,
              ),
        cardId: original?.cardId ?? d.settlement.cardId,
        cardLast4: original?.cardLast4 ?? d.settlement.cardLast4,
      ),
      syncRemote: false,
    );
    if (!samePurchase) {
      // Restore the exact account used before quarantine, including when the
      // user has multiple accounts at one bank. Never substitute the first.
      await money.deleteMovementsForTransaction(transactionId);
      final accountId = evidence?['account_id'] as String?;
      final account = accountId == null
          ? null
          : await money.getBankAccount(accountId);
      if (account != null && account.userId == userId) {
        await money.insertBankMovement(
          BankAccountMovement(
            id: 'bank-$transactionId',
            accountId: account.id,
            userId: userId,
            type: 'out',
            amountMinor: d.settlement.amountMinor,
            referenceType: 'transaction',
            referenceId: transactionId,
            movementDate: d.settlement.transactionDate,
          ),
        );
      }
    }
    await store.patch(reviewKind, transactionId, {
      'decision':
          (samePurchase
                  ? SettlementDecision.samePurchase
                  : SettlementDecision.independent)
              .name,
      'purchase_id': original?.id,
      'resolved_at': DateTime.now().toUtc().toIso8601String(),
    });
    if (original != null) {
      await store.put(linkKind, {
        'id': original.id,
        'settlement_id': transactionId,
      });
    }
  });
}
