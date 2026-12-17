import 'dart:async';
import 'dart:math' as math;
import 'package:uuid/uuid.dart';
import '../../domain/entities/credit_repayment.dart';
import '../../domain/entities/detected_card_model.dart';
import '../../domain/entities/transaction_model.dart';
import '../../domain/repositories/credit_repayment_repository.dart';
import '../../domain/repositories/detected_card_repository.dart';
import '../../domain/repositories/money_repository.dart';
import '../../domain/repositories/transaction_repository.dart';
import '../local/datasources/private_record_store.dart';

/// متابعة السداد داخل الخزنة؛ القيود المالية والربط والتكرار ضمن معاملة ذرية واحدة.
class LocalCreditRepaymentRepository implements CreditRepaymentRepository {
  static const settingsKind = 'credit_tracking_settings';
  static const acknowledgementKind = 'credit_tracking_ack';
  static const questionKind = 'credit_payment_questions';
  static const paymentKind = 'credit_payment_links';
  static const receiptKind = 'credit_bank_receipts';
  final PrivateRecordStore store;
  final TransactionRepository transactions;
  final DetectedCardRepository cards;
  final MoneyRepository money;
  final CreditNotifications notifications;
  final DateTime Function() now;
  final Future<Transaction?> Function(String user, String id)? findTransaction;
  Future<void> _notificationTail = Future.value();
  LocalCreditRepaymentRepository({
    required this.store,
    required this.transactions,
    required this.cards,
    required this.money,
    required this.notifications,
    DateTime Function()? now,
    this.findTransaction,
  }) : now = now ?? DateTime.now;

  Future<Transaction?> _transaction(String id) async {
    final user = store.owner;
    if (findTransaction != null) {
      final result = await findTransaction!(user, id);
      _owner(user);
      return result?.userId == user ? result : null;
    }
    final rows = await transactions.getTransactions(
      userId: user,
      syncWithRemote: false,
    );
    _owner(user);
    return rows.where((t) => t.id == id && t.userId == user).firstOrNull;
  }

  void _owner(String user) {
    if (store.activeUser() != user) throw StateError('Account changed');
  }

  @override
  Stream<CreditNotificationAction> get actions => notifications.creditActions;
  @override
  CreditNotificationAction? takeLaunchAction() =>
      notifications.takeCreditLaunchAction();
  @override
  Future<bool> requestPermission() => notifications.requestPermission();
  @override
  Future<CreditRepaymentSettings?> settings(
    String userId,
    String cardId,
  ) async {
    _owner(userId);
    final row = await store.get(settingsKind, cardId);
    _owner(userId);
    return row == null ? null : CreditRepaymentSettings.fromJson(row);
  }

  /// حفظ الإعداد لا يضيف رصيدًا أو حركة مالية، ولا يغيّر وقت العمليات الأصلية.
  @override
  Future<void> configure(String userId, CreditRepaymentSettings value) =>
      store.database.transaction(() async {
        _owner(userId);
        value.validate();
        final all = await cards.getCards(userId);
        final target = all.where((c) => c.id == value.cardId).firstOrNull;
        if (target == null ||
            target.userId != userId ||
            value.enabled && !target.isCreditCard ||
            value.fundingCardId != null &&
                !all.any(
                  (c) => c.id == value.fundingCardId && c.userId == userId,
                )) {
          throw StateError('Invalid card selection');
        }
        final old = await store.get(settingsKind, value.cardId);
        await store.put(settingsKind, {
          ...value.toJson(),
          'watch_from': old?['watch_from'] ?? now().toUtc().toIso8601String(),
        });
        _owner(userId);
      });

  /// إعداد البطاقة والمتابعة إما يثبتان معًا أو يتم التراجع عنهما معًا.
  @override
  Future<void> configureWithCard(
    String userId,
    CreditRepaymentSettings? value,
    Future<void> Function() applyCard,
  ) => store.database.transaction(() async {
    _owner(userId);
    await applyCard();
    if (value != null) await configure(userId, value);
    _owner(userId);
  });

  bool _debit(Transaction tx) =>
      tx.amountMinor > 0 &&
      tx.status == TransactionStatus.confirmed &&
      [
        TransactionType.purchase,
        TransactionType.atm_withdrawal,
        TransactionType.transfer_out,
      ].contains(tx.type);
  bool _credit(Transaction tx) =>
      tx.amountMinor > 0 &&
      tx.status == TransactionStatus.confirmed &&
      [TransactionType.income, TransactionType.transfer_in].contains(tx.type);
  bool _explicitReceipt(String body) =>
      RegExp(
        r'سداد|تسديد|مديون|repayment|payment\s+(?:received|credited|of\s+(?:your\s+)?credit)|credit\s+card\s+payment',
        caseSensitive: false,
      ).hasMatch(body) &&
      !RegExp(
        r'استرداد|مرتجع|refund|reversal',
        caseSensitive: false,
      ).hasMatch(body);

  /// يدخل في نفس معاملة استيراد SMS؛ تأكيد البنك اللاحق لا يضيف إيداعًا ثانيًا.
  Future<bool> recordSms({
    required String userId,
    required Transaction transaction,
    required String body,
    required Future<bool> Function(Transaction) persist,
  }) => store.database.transaction(() async {
    _owner(userId);
    final receipt =
        _explicitReceipt(body) &&
        [
          TransactionType.income,
          TransactionType.transfer_in,
        ].contains(transaction.type);
    if (!receipt) return persist(transaction);
    final card = (await cards.getCards(
      userId,
    )).where((c) => c.id == transaction.cardId && c.isCreditCard).firstOrNull;
    var saved = transaction;
    final links = card == null
        ? <Map<String, dynamic>>[]
        : await _matchingLinks(transaction, card.id);
    final clean = links
        .where((link) => (link['receipt_ids'] as List? ?? []).isEmpty)
        .toList();
    if (links.length == 1 &&
        clean.length == 1 &&
        _near(
          transaction.transactionDate,
          DateTime.parse(links.single['date'] as String),
        )) {
      saved = transaction.copyWith(status: TransactionStatus.cancelled);
    } else if (links.isNotEmpty) {
      saved = transaction.copyWith(status: TransactionStatus.pending);
    } else if (card != null) {
      saved = transaction.copyWith(type: TransactionType.transfer_in);
    }
    final inserted = await persist(saved);
    if (!inserted) return false;
    await store.put(receiptKind, {
      'id': saved.id,
      'state': saved.status == TransactionStatus.cancelled
          ? 'linked'
          : links.isNotEmpty
          ? 'review'
          : 'unmatched',
      'possible': links.map((link) => link['id']).toList(),
      'amount': transaction.amountMinor,
      'currency': transaction.currency,
      'date': transaction.transactionDate.toUtc().toIso8601String(),
      'card_id': transaction.cardId,
    });
    if (saved.status == TransactionStatus.cancelled) {
      await _attachReceipt(links.single, saved.id);
    }
    _owner(userId);
    return true;
  });

  Future<List<Map<String, dynamic>>> _matchingLinks(
    Transaction tx,
    String target,
  ) async {
    final links = await store.list(paymentKind);
    final result = <Map<String, dynamic>>[];
    for (final link in links) {
      if (link['card_id'] != target ||
          link['amount'] != tx.amountMinor ||
          link['currency'] != tx.currency) {
        continue;
      }
      final credited = await _transaction(link['repayment_id'] as String);
      if (credited != null &&
          _credit(credited) &&
          credited.cardId == target &&
          credited.amountMinor == tx.amountMinor &&
          credited.currency == tx.currency) {
        result.add(link);
      }
    }
    return result;
  }

  bool _near(DateTime a, DateTime b) =>
      a.difference(b).abs() <= const Duration(days: 3);
  Future<void> _attachReceipt(Map<String, dynamic> link, String id) =>
      store.patch(paymentKind, link['id'] as String, {
        'receipt_ids': {
          ...((link['receipt_ids'] as List?)?.cast<String>() ?? []),
          id,
        }.toList(),
      });

  /// يعالج الرسائل التي اكتملت هويتها لاحقًا؛ لا يخمّن مستفيدًا عند تعدد المطابقات.
  Future<void> _normalizeReceipts(String user, List<DetectedCard> all) async {
    for (final evidence in await store.list(receiptKind)) {
      if (evidence['state'] != 'unmatched') continue;
      final tx = await _transaction(evidence['id'] as String);
      if (tx == null || !_credit(tx)) continue;
      final card = all
          .where((c) => c.id == tx.cardId && c.isCreditCard)
          .firstOrNull;
      if (card == null) continue;
      final links = await _matchingLinks(tx, card.id);
      if (links.length == 1 &&
          _near(
            tx.transactionDate,
            DateTime.parse(links.single['date'] as String),
          ) &&
          (links.single['receipt_ids'] as List? ?? []).isEmpty) {
        await transactions.updateTransaction(
          transaction: tx.copyWith(status: TransactionStatus.cancelled),
          syncRemote: false,
        );
        await _attachReceipt(links.single, tx.id);
        await store.patch(receiptKind, tx.id, {'state': 'linked'});
      } else if (links.isNotEmpty) {
        await transactions.updateTransaction(
          transaction: tx.copyWith(status: TransactionStatus.pending),
          syncRemote: false,
        );
        await store.patch(receiptKind, tx.id, {
          'state': 'review',
          'possible': links.map((link) => link['id']).toList(),
        });
      } else if (tx.type != TransactionType.transfer_in) {
        await transactions.updateTransaction(
          transaction: tx.copyWith(type: TransactionType.transfer_in),
          syncRemote: false,
        );
      }
      _owner(user);
    }
  }

  /// الإقرار يوقف التذكير فقط، حتى لو كانت المديونية الفعلية لم تتغير.
  @override
  Future<void> acknowledge(
    String userId,
    String transactionId, {
    bool acknowledged = true,
  }) => store.database.transaction(() async {
    _owner(userId);
    final tx = await _transaction(transactionId);
    if (tx == null || tx.userId != userId || !_debit(tx)) {
      throw StateError('Debit changed');
    }
    final card = (await cards.getCards(
      userId,
    )).where((c) => c.id == tx.cardId && c.isCreditCard).firstOrNull;
    if (card == null) throw StateError('Credit card not found');
    if (acknowledged) {
      await store.put(acknowledgementKind, {
        'id': tx.id,
        'stamp': creditTransactionStamp(tx),
      });
    } else {
      await store.delete(acknowledgementKind, tx.id);
    }
    _owner(userId);
  });
  @override
  Future<void> decline(String userId, String transactionId) =>
      store.database.transaction(() async {
        _owner(userId);
        final tx = await _transaction(transactionId);
        if (tx == null || tx.userId != userId || !_debit(tx)) {
          throw StateError('Debit changed');
        }
        final existing = await store.get(questionKind, transactionId);
        if (existing?['decision'] == 'confirmed') {
          throw StateError('Payment already confirmed');
        }
        await store.put(questionKind, {
          'id': tx.id,
          'stamp': creditTransactionStamp(tx),
          'decision': 'declined',
        });
      });

  /// يربط الخصم الأصلي بإيداع واحد؛ تكرار الضغط أو وصول رسالة أخرى لا يكرر الرصيد.
  @override
  Future<String> confirm(
    String userId,
    String transactionId,
    String creditCardId, {
    required String expectedStamp,
    String? existingReceiptId,
  }) => store.database.transaction(() async {
    _owner(userId);
    final previous = await store.get(paymentKind, transactionId);
    if (previous != null) {
      if (previous['card_id'] != creditCardId) {
        throw StateError('Payment already linked to another card');
      }
      final credited = await _transaction(previous['repayment_id'] as String);
      if (credited == null ||
          !_credit(credited) ||
          credited.cardId != creditCardId ||
          credited.amountMinor != previous['amount'] ||
          credited.currency != previous['currency']) {
        throw StateError('Previously linked repayment changed');
      }
      return previous['repayment_id'] as String;
    }
    final debit = await _transaction(transactionId);
    if (debit == null ||
        debit.userId != userId ||
        !_debit(debit) ||
        creditTransactionStamp(debit) != expectedStamp) {
      throw StateError('Debit changed');
    }
    final config = await settings(userId, creditCardId);
    final all = await cards.getCards(userId);
    final card = all
        .where((c) => c.id == creditCardId && c.isCreditCard)
        .firstOrNull;
    if (card == null ||
        config == null ||
        !config.enabled ||
        config.fundingCardId != debit.cardId ||
        debit.cardId == card.id ||
        debit.currency != 'EGP') {
      throw StateError('Invalid repayment destination');
    }
    final linkedCreditIds = (await store.list(
      paymentKind,
    )).map((link) => link['repayment_id']).toSet();
    final receipts = <Transaction>[];
    for (final e in await store.list(receiptKind)) {
      if (e['state'] != 'unmatched' || linkedCreditIds.contains(e['id'])) {
        continue;
      }
      final t = await _transaction(e['id'] as String);
      if (t != null &&
          _credit(t) &&
          t.cardId == card.id &&
          t.amountMinor == debit.amountMinor &&
          t.currency == debit.currency &&
          _near(t.transactionDate, debit.transactionDate)) {
        receipts.add(t);
      }
    }
    if (existingReceiptId != null &&
            !receipts.any((t) => t.id == existingReceiptId) ||
        existingReceiptId == null && receipts.length > 1) {
      throw StateError('Choose the existing bank receipt');
    }
    Transaction repayment;
    if (receipts.isNotEmpty) {
      repayment = existingReceiptId == null
          ? receipts.single
          : receipts.singleWhere((t) => t.id == existingReceiptId);
    } else {
      if (existingReceiptId != null) throw StateError('Bank receipt changed');
      final maximum = await money.getMaxAddableForCard(
        userId,
        card.last4,
        bankName: card.bankName,
      );
      if (maximum == null || debit.amountMinor > maximum) {
        throw StateError('Repayment exceeds credit debt');
      }
      final id = const Uuid().v4();
      repayment = Transaction(
        id: id,
        userId: userId,
        cardId: card.id,
        cardLast4: card.last4,
        type: TransactionType.transfer_in,
        source: TransactionSource.system,
        amountMinor: debit.amountMinor,
        currency: debit.currency,
        transactionDate: debit.transactionDate,
        fingerprint: 'credit-repayment-$transactionId',
        notes: 'Credit repayment deposit from ••••${debit.cardLast4 ?? ''}',
        notesAr: 'إيداع سداد كريدت من ••••${debit.cardLast4 ?? ''}',
      );
      if (!await money.recordSmsTransaction(
        userId: userId,
        transaction: repayment,
      )) {
        throw StateError('Repayment already exists');
      }
    }
    // نفس المبلغ ونفس المصدر؛ تغيير التصنيف لا ينشئ خصمًا جديدًا.
    final source = debit.copyWith(type: TransactionType.transfer_out);
    await transactions.updateTransaction(
      transaction: source,
      syncRemote: false,
    );
    await store.put(paymentKind, {
      'id': debit.id,
      'card_id': card.id,
      'source_card_id': debit.cardId,
      'repayment_id': repayment.id,
      'amount': debit.amountMinor,
      'currency': debit.currency,
      'date': debit.transactionDate.toUtc().toIso8601String(),
      'source_stamp': creditTransactionStamp(source),
      'receipt_ids': receipts.isEmpty ? <String>[] : [repayment.id],
    });
    await store.put(questionKind, {
      'id': debit.id,
      'stamp': creditTransactionStamp(source),
      'decision': 'confirmed',
      'credit_card_id': card.id,
      'repayment_id': repayment.id,
    });
    if (receipts.isNotEmpty) {
      await store.patch(receiptKind, repayment.id, {
        'state': 'credited_linked',
      });
    }
    _owner(userId);
    return repayment.id;
  });

  /// حسم رسالة سداد معلقة: تأكيد سابق أو إيداع جديد باختيار صريح فقط.
  @override
  Future<void> resolveReceipt(
    String userId,
    String receiptId, {
    String? previousRepaymentId,
  }) => store.database.transaction(() async {
    _owner(userId);
    final row = await store.get(receiptKind, receiptId);
    if (row?['state'] != 'review') return;
    final receipt = await _transaction(receiptId);
    if (receipt == null ||
        receipt.userId != userId ||
        receipt.status != TransactionStatus.pending) {
      throw StateError('Receipt changed');
    }
    if (previousRepaymentId != null) {
      final links = await _matchingLinks(receipt, receipt.cardId ?? '');
      final link = links
          .where((link) => link['id'] == previousRepaymentId)
          .firstOrNull;
      if (link == null) throw StateError('Previous repayment changed');
      await transactions.updateTransaction(
        transaction: receipt.copyWith(status: TransactionStatus.cancelled),
        syncRemote: false,
      );
      await _attachReceipt(link, receiptId);
    } else {
      await transactions.updateTransaction(
        transaction: receipt.copyWith(
          type: TransactionType.transfer_in,
          status: TransactionStatus.confirmed,
        ),
        syncRemote: false,
      );
    }
    await store.patch(receiptKind, receiptId, {
      'state': previousRepaymentId == null ? 'independent' : 'linked',
    });
    _owner(userId);
  });

  /// يعيد احتساب الديون زمنيًا. لا يوزّع السداد الجزئي تلقائيًا على معاملات بعينها.
  Future<CreditRepaymentSnapshot> _snapshot(String user) async {
    _owner(user);
    final all = await cards.getCards(user);
    await _normalizeReceipts(user, all);
    final plans = {
      for (final row in await store.list(settingsKind))
        row['id'] as String: CreditRepaymentSettings.fromJson(row),
    };
    final rows =
        (await transactions.getTransactions(
          userId: user,
          syncWithRemote: false,
        )).where((t) => t.userId == user).toList()..sort((a, b) {
          final d = a.transactionDate.compareTo(b.transactionDate);
          return d != 0
              ? d
              : _debit(a) == _debit(b)
              ? a.id.compareTo(b.id)
              : (_debit(a) ? -1 : 1);
        });
    final acknowledgements = {
      for (final row in await store.list(acknowledgementKind))
        row['id']: row['stamp'],
    };
    final decisions = {
      for (final row in await store.list(questionKind))
        row['id'] as String: row,
    };
    final confirmedPayments = {
      for (final link in await store.list(paymentKind)) link['repayment_id'],
      for (final receipt in await store.list(receiptKind))
        if ([
          'unmatched',
          'independent',
          'credited_linked',
        ].contains(receipt['state']))
          receipt['id'],
    };
    final tracked = <CreditTrackedDebit>[];
    for (final card in all.where(
      (c) => c.isCreditCard && plans[c.id]?.enabled == true,
    )) {
      final plan = plans[card.id]!;
      final cardRows = rows.where((r) => r.cardId == card.id);
      for (final currency in cardRows.map((r) => r.currency).toSet()) {
        final active = <String, Transaction>{};
        final covered = <String>{};
        var payments = 0;
        for (final tx in cardRows.where((r) => r.currency == currency)) {
          if (_debit(tx)) {
            active[tx.id] = tx;
          } else if (_credit(tx) &&
              confirmedPayments.contains(tx.id) &&
              active.isNotEmpty) {
            final total = active.values.fold(
              0,
              (sum, t) => sum + t.amountMinor,
            );
            payments += math.min(tx.amountMinor, math.max(0, total - payments));
            if (payments >= total) {
              covered.addAll(active.keys);
              active.clear();
              payments = 0;
            }
          }
        }
        final outstanding = math.max(
          0,
          active.values.fold(0, (sum, t) => sum + t.amountMinor) - payments,
        );
        for (final tx in cardRows.where(
          (r) => r.currency == currency && _debit(r),
        )) {
          tracked.add(
            CreditTrackedDebit(
              transaction: tx,
              card: card,
              settings: plan,
              acknowledged:
                  acknowledgements[tx.id] == creditTransactionStamp(tx),
              covered: covered.contains(tx.id),
              cardOutstandingMinor: outstanding,
            ),
          );
        }
      }
    }
    final questions = <CreditPaymentQuestion>[];
    final bankReceipts = {
      for (final e in await store.list(receiptKind))
        if (e['state'] == 'unmatched') e['id'],
    };
    for (final tx in rows.where(_debit)) {
      final targets = all
          .where(
            (c) =>
                c.isCreditCard &&
                plans[c.id]?.enabled == true &&
                plans[c.id]?.fundingCardId == tx.cardId &&
                c.id != tx.cardId,
          )
          .toList();
      if (targets.isEmpty || tx.cardId == null) continue;
      final source = all.where((c) => c.id == tx.cardId).firstOrNull;
      if (source == null) continue;
      final old = decisions[tx.id];
      final recent = !tx.transactionDate.isBefore(
        now().subtract(
          Duration(
            days: targets
                .map((c) => plans[c.id]!.estimatedDays)
                .reduce(math.max),
          ),
        ),
      );
      if (!recent && old == null) continue;
      final unchanged =
          old?['stamp'] == creditTransactionStamp(tx) ||
          old?['decision'] == 'confirmed';
      if (old == null || !unchanged) {
        await store.put(questionKind, {
          'id': tx.id,
          'stamp': creditTransactionStamp(tx),
          'decision': 'pending',
        });
      }
      questions.add(
        CreditPaymentQuestion(
          debit: tx,
          source: source,
          beneficiaries: targets,
          existingReceipts: rows
              .where(
                (r) =>
                    bankReceipts.contains(r.id) &&
                    _credit(r) &&
                    targets.any((c) => c.id == r.cardId) &&
                    r.amountMinor == tx.amountMinor &&
                    r.currency == tx.currency &&
                    _near(r.transactionDate, tx.transactionDate),
              )
              .toList(),
          decision: unchanged ? old!['decision'] as String : 'pending',
          creditedCardId: unchanged
              ? (old?['credit_card_id'] as String?)
              : null,
          repaymentId: unchanged ? (old?['repayment_id'] as String?) : null,
        ),
      );
    }
    final receiptReviews = <CreditReceiptReview>[];
    for (final row in await store.list(receiptKind)) {
      if (row['state'] != 'review') continue;
      final tx = rows
          .where(
            (r) => r.id == row['id'] && r.status == TransactionStatus.pending,
          )
          .firstOrNull;
      if (tx != null) {
        receiptReviews.add(
          CreditReceiptReview(
            tx,
            (row['possible'] as List).cast<String>(),
            previousDebits: rows
                .where((r) => (row['possible'] as List).contains(r.id))
                .toList(),
          ),
        );
      }
    }
    _owner(user);
    return CreditRepaymentSnapshot(
      debits: List.unmodifiable(tracked),
      questions: List.unmodifiable(questions),
      receipts: List.unmodifiable(receiptReviews),
    );
  }

  /// التكرار غير مرتبط بحد 55 يومًا؛ التاريخ التقديري ثابت ويظل صحيحًا بعد تجاوزه.
  @override
  Future<CreditRepaymentSnapshot> synchronize(
    String userId, {
    required bool arabic,
  }) async {
    final snapshot = await store.database.transaction(() => _snapshot(userId));
    _owner(userId);
    final desired = <CreditNotificationSpec>[];
    for (final debit in snapshot.debits.where((d) => d.needsReminder)) {
      final tx = debit.transaction, due = debit.estimatedDue;
      final date =
          '${due.year}/${due.month.toString().padLeft(2, '0')}/${due.day.toString().padLeft(2, '0')}';
      desired.add(
        CreditNotificationSpec(
          id: 'credit-debit-${tx.id}',
          recordId: tx.id,
          kind: 'reminder',
          estimatedDue: debit.estimatedDue,
          intervalDays: debit.settings.reminderDays,
          title: arabic
              ? 'تذكير كريدت ••••${debit.card.last4}'
              : 'Credit reminder ••••${debit.card.last4}',
          body: arabic
              ? 'حركة ${(tx.amountMinor / 100).toStringAsFixed(2)} ${tx.currency} — الموعد التقديري $date. افتح لمراجعة المتبقي أو اضغط تم السداد.'
              : '${(tx.amountMinor / 100).toStringAsFixed(2)} ${tx.currency} — estimated deadline $date. Open to review or mark paid.',
        ),
      );
    }
    final newQuestions = <String>[];
    final planRows = await store.list(settingsKind);
    for (final q in snapshot.questions.where((q) => q.decision == 'pending')) {
      final row = await store.get(questionKind, q.debit.id);
      final starts = planRows
          .where((r) => q.beneficiaries.any((c) => c.id == r['id']))
          .map((r) => DateTime.parse(r['watch_from'] as String))
          .toList();
      final isNew =
          row?['pushed'] != true &&
          starts.any(
            (d) => !q.debit.transactionDate.isBefore(
              d.subtract(const Duration(minutes: 5)),
            ),
          );
      desired.add(
        CreditNotificationSpec(
          id: 'credit-question-${q.debit.id}',
          recordId: q.debit.id,
          kind: 'question',
          notifyNow: isNew,
          title: arabic
              ? 'هل الخصم ده سداد كريدت؟'
              : 'Is this a credit repayment?',
          body:
              '${(q.debit.amountMinor / 100).toStringAsFixed(2)} ${q.debit.currency} ••••${q.source.last4}',
        ),
      );
      if (isNew) newQuestions.add(q.debit.id);
    }
    var limited = false;
    final scheduling = _notificationTail.then((_) async {
      _owner(userId);
      limited = await notifications.reconcileCredit(desired, arabic: arabic);
      await store.database.transaction(() async {
        _owner(userId);
        for (final id in newQuestions) {
          await store.patch(questionKind, id, {'pushed': true});
        }
        _owner(userId);
      });
    });
    _notificationTail = scheduling.catchError((Object _) {});
    try {
      await scheduling;
    } catch (_) {
      _owner(userId);
      limited = true;
    }
    return CreditRepaymentSnapshot(
      debits: snapshot.debits,
      questions: snapshot.questions,
      receipts: snapshot.receipts,
      notificationsLimited: limited,
    );
  }

  @override
  Future<void> cancelNotifications() async {
    await _notificationTail;
    await notifications.cancelCreditNotifications();
  }
}
