import 'dart:async';
import 'package:uuid/uuid.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:timezone/data/latest.dart' as tzdata;
import '../../domain/entities/investment.dart';
import '../../domain/entities/transaction_model.dart';
import '../../domain/repositories/investment_repository.dart';
import '../../domain/repositories/detected_card_repository.dart';
import '../../domain/repositories/transaction_repository.dart';
import '../../domain/repositories/money_repository.dart';
import '../local/datasources/private_record_store.dart';

class LocalInvestmentRepository implements InvestmentRepository {
  static const planKind = 'investment_plans',
      returnKind = 'investment_returns',
      receiptKind = 'investment_bank_receipts',
      milestoneKind = 'investment_milestones';
  final PrivateRecordStore store;
  final DetectedCardRepository cards;
  final TransactionRepository transactions;
  final MoneyRepository money;
  final InvestmentNotifications notifications;
  final Future<Transaction?> Function(String user, String id)? findTransaction;
  final DateTime Function() now;
  Future<void> _notifying = Future.value();
  LocalInvestmentRepository({
    required this.store,
    required this.cards,
    required this.transactions,
    required this.money,
    required this.notifications,
    this.findTransaction,
    DateTime Function()? now,
  }) : now = now ?? DateTime.now {
    try {
      tz.getLocation('Africa/Cairo');
    } catch (_) {
      tzdata.initializeTimeZones();
    }
  }
  void _owner(String user) {
    if (store.owner != user) throw StateError('Account changed');
  }

  Future<Transaction?> _tx(String user, String id) async {
    final result = findTransaction == null
        ? (await transactions.getTransactions(
            userId: user,
            syncWithRemote: false,
          )).where((t) => t.id == id).firstOrNull
        : await findTransaction!(user, id);
    _owner(user);
    return result?.userId == user ? result : null;
  }

  Future<List<InvestmentReturn>> _returns() async =>
      (await store.list(returnKind)).map(InvestmentReturn.fromJson).toList();
  bool _incoming(Transaction t) =>
      t.status == TransactionStatus.confirmed &&
      t.amountMinor > 0 &&
      [TransactionType.income, TransactionType.transfer_in].contains(t.type);
  @override
  Future<bool> requestPermission() =>
      notifications.requestInvestmentPermission();
  @override
  Future<void> save(String user, InvestmentPlan plan) =>
      store.database.transaction(() async {
        _owner(user);
        plan.validate();
        if (plan.userId != user ||
            await cards.getCardById(user, plan.cardId) == null) {
          throw StateError('Card unavailable');
        }
        final old = await store.get(planKind, plan.id);
        if (old != null && old['user_id'] != user) {
          throw StateError('Account changed');
        }
        await store.put(planKind, plan.toJson());
        _owner(user);
      });
  @override
  Future<void> setActive(String user, String id, bool active) =>
      store.database.transaction(() async {
        _owner(user);
        final old = await store.get(planKind, id);
        if (old == null || old['user_id'] != user) {
          throw StateError('Investment unavailable');
        }
        await store.patch(planKind, id, {
          'active': active,
          'revision': const Uuid().v4(),
        });
        _owner(user);
      });
  Future<List<Transaction>> _candidates(
    String user,
    InvestmentReturn payment,
  ) async {
    final linked = (await _returns())
        .where((p) => p.status == 'credited')
        .map((p) => p.transactionId)
        .toSet();
    final values = await transactions.getTransactionsByRange(
      userId: user,
      startDateTime: payment.due.subtract(const Duration(days: 7)),
      endDateTime: payment.due.add(const Duration(days: 8)),
      limit: 10000,
      syncWithRemote: false,
    );
    return values
        .where(
          (t) =>
              t.userId == user &&
              t.cardId == payment.cardId &&
              t.currency == 'EGP' &&
              _incoming(t) &&
              !linked.contains(t.id) &&
              !t.fingerprint.startsWith('investment-return-'),
        )
        .toList()
      ..sort((a, b) => a.id.compareTo(b.id));
  }

  Future<InvestmentReturnReview> _review(String user, String id) async {
    _owner(user);
    final raw = await store.get(returnKind, id);
    if (raw == null) throw StateError('Return unavailable');
    final payment = InvestmentReturn.fromJson(raw);
    final result = InvestmentReturnReview(
      payment,
      await _candidates(user, payment),
    );
    _owner(user);
    return result;
  }

  @override
  Future<InvestmentReturnReview> review(String user, String id) =>
      store.database.transaction(() => _review(user, id));
  @override
  Future<void> confirm(
    String user,
    InvestmentReturnReview expected, {
    required int amountMinor,
    String? existingTransactionId,
    bool separateDeposit = false,
    DateTime? receivedAt,
  }) => store.database.transaction(() async {
    _owner(user);
    final current = await _review(user, expected.payment.id),
        payment = current.payment;
    if (payment.status == 'credited') {
      final prior = payment.transactionId == null
          ? null
          : await _tx(user, payment.transactionId!);
      if (prior == null ||
          !_incoming(prior) ||
          prior.cardId != payment.cardId ||
          prior.amountMinor != payment.actualMinor ||
          amountMinor != payment.actualMinor) {
        throw StateError('Credited return changed');
      }
      return;
    }
    if (payment.status != 'pending' ||
        payment.due.isAfter(now()) ||
        current.stamp != expected.stamp ||
        amountMinor <= 0 ||
        amountMinor >= 100000000000000) {
      throw StateError('Return changed; review again');
    }
    final card = await cards.getCardById(user, payment.cardId);
    if (card == null || card.userId != user) {
      throw StateError('Card unavailable');
    }
    Transaction? deposit;
    if (existingTransactionId != null) {
      deposit = current.candidates
          .where(
            (t) =>
                t.id == existingTransactionId && t.amountMinor == amountMinor,
          )
          .firstOrNull;
      if (deposit == null) throw StateError('Bank deposit changed');
    } else {
      if (!separateDeposit &&
          current.candidates.any((t) => t.amountMinor == amountMinor)) {
        throw StateError('Review existing deposit first');
      }
      final date = receivedAt ?? now();
      if (date.isAfter(now().add(const Duration(minutes: 1))) ||
          date.isBefore(payment.due.subtract(const Duration(days: 31)))) {
        throw ArgumentError('Invalid deposit date');
      }
      if (card.isCreditCard) {
        final max = await money.getMaxAddableForCard(
          user,
          card.last4,
          bankName: card.bankName,
        );
        if (max == null || amountMinor > max) {
          throw StateError('Credit balance limit');
        }
      }
      deposit = Transaction(
        id: const Uuid().v4(),
        userId: user,
        cardId: card.id,
        cardLast4: card.last4,
        type: TransactionType.income,
        source: TransactionSource.system,
        amountMinor: amountMinor,
        currency: 'EGP',
        transactionDate: date,
        fingerprint: 'investment-return-${payment.id}',
        notes: 'Investment return: ${payment.name}',
        notesAr: 'عائد شهادة أو وديعة: ${payment.nameAr ?? payment.name}',
      );
      if (!await money.recordSmsTransaction(
        userId: user,
        transaction: deposit,
      )) {
        throw StateError('Return already recorded');
      }
    }
    await store.patch(returnKind, payment.id, {
      'status': 'credited',
      'actual_minor': amountMinor,
      'transaction_id': deposit.id,
      'received_at': deposit.transactionDate.toUtc().toIso8601String(),
      'receipt_ids': existingTransactionId == null
          ? <String>[]
          : [existingTransactionId],
    });
    if (existingTransactionId != null &&
        await store.get(receiptKind, existingTransactionId) != null) {
      await store.patch(receiptKind, existingTransactionId, {
        'state': 'linked',
      });
    } else if (separateDeposit) {
      // Respect the reviewed choice on subsequent synchronizations too.
      for (final candidate in current.candidates.where(
        (t) => t.amountMinor == amountMinor,
      )) {
        final evidence = await store.get(receiptKind, candidate.id);
        if (evidence?['state'] == 'unmatched') {
          await store.patch(receiptKind, candidate.id, {
            'state': 'independent',
          });
        }
      }
    }
    _owner(user);
  });
  @override
  Future<void> skip(String user, String id) =>
      store.database.transaction(() async {
        _owner(user);
        final row = await store.get(returnKind, id);
        if (row == null || row['status'] != 'pending') {
          throw StateError('Return changed');
        }
        await store.patch(returnKind, id, {'status': 'skipped'});
        _owner(user);
      });
  Future<List<InvestmentReturn>> _matching(
    String user,
    Transaction receipt,
  ) async {
    final result = <InvestmentReturn>[];
    for (final row in await store.list(returnKind)) {
      final p = InvestmentReturn.fromJson(row);
      if (p.status != 'credited' ||
          p.transactionId == receipt.id ||
          p.cardId != receipt.cardId ||
          p.actualMinor != receipt.amountMinor ||
          receipt.currency != 'EGP') {
        continue;
      }
      final credited = p.transactionId == null
          ? null
          : await _tx(user, p.transactionId!);
      if (credited == null ||
          !_incoming(credited) ||
          credited.cardId != p.cardId ||
          credited.amountMinor != p.actualMinor) {
        continue;
      }
      final hasReceipt = (row['receipt_ids'] as List? ?? []).isNotEmpty;
      if (!hasReceipt ||
          credited.transactionDate.difference(receipt.transactionDate).abs() <=
              const Duration(days: 3)) {
        result.add(p);
      }
    }
    return result;
  }

  Future<bool> recordSms({
    required String userId,
    required Transaction transaction,
    required String body,
    required Future<bool> Function(Transaction) persist,
  }) => store.database.transaction(() async {
    _owner(userId);
    if (!isReturnMessage(transaction, body)) return persist(transaction);
    final matches = await _matching(userId, transaction);
    final saved = matches.isEmpty
        ? transaction
        : transaction.copyWith(status: TransactionStatus.pending);
    if (!await persist(saved)) return false;
    await store.put(receiptKind, {
      'id': saved.id,
      'state': matches.isEmpty ? 'unmatched' : 'review',
      'possible': matches.map((p) => p.id).toList(),
    });
    _owner(userId);
    return true;
  });
  @override
  Future<void> resolveReceipt(
    String user,
    String id, {
    String? previousReturnId,
  }) => store.database.transaction(() async {
    _owner(user);
    final evidence = await store.get(receiptKind, id),
        receipt = await _tx(user, id);
    if (evidence?['state'] != 'review' ||
        receipt?.status != TransactionStatus.pending) {
      throw StateError('Receipt changed');
    }
    if (previousReturnId != null) {
      final match = (await _matching(
        user,
        receipt!,
      )).where((p) => p.id == previousReturnId).firstOrNull;
      if (match == null) throw StateError('Previous return changed');
      final raw = (await store.get(returnKind, match.id))!;
      await store.patch(returnKind, match.id, {
        'receipt_ids': {...(raw['receipt_ids'] as List? ?? []), id}.toList(),
      });
      await transactions.updateTransaction(
        transaction: receipt.copyWith(status: TransactionStatus.cancelled),
        syncRemote: false,
      );
    } else {
      await transactions.updateTransaction(
        transaction: receipt!.copyWith(status: TransactionStatus.confirmed),
        syncRemote: false,
      );
    }
    await store.patch(receiptKind, id, {
      'state': previousReturnId == null ? 'independent' : 'linked',
    });
    _owner(user);
  });
  Future<InvestmentSnapshot> _snapshot(String user) async {
    _owner(user);
    final plans = (await store.list(
      planKind,
    )).map(InvestmentPlan.fromJson).where((p) => p.userId == user).toList();
    final clock = now();
    final horizon = DateTime(clock.year, clock.month + 6, clock.day);
    final knownCards = (await cards.getCards(user)).map((c) => c.id).toSet();
    final planMap = {for (final p in plans) p.id: p};
    final milestones = <InvestmentMilestone>[];
    for (final p in plans.where(
      (p) => p.active && knownCards.contains(p.cardId),
    )) {
      final location = tz.getLocation(p.timeZone);
      var warning = DateTime(
        p.maturityDate.year,
        p.maturityDate.month,
        p.maturityDate.day - p.maturityNoticeDays,
      );
      if (warning.isBefore(p.startDate)) warning = p.startDate;
      final dates = <InvestmentNoticeKind, (DateTime, DateTime)>{
        InvestmentNoticeKind.maturity: (warning, p.maturityDate),
        if (p.breakAvailableDate != null && clock.isBefore(p.maturityDate))
          InvestmentNoticeKind.breakAvailable: (
            p.breakAvailableDate!,
            p.breakAvailableDate!,
          ),
      };
      for (final entry in dates.entries) {
        final date = entry.value.$1,
            target = entry.value.$2,
            id = 'milestone:${p.id}:${entry.key.name}';
        final due = tz.TZDateTime(
          location,
          date.year,
          date.month,
          date.day,
          9,
        ).toUtc();
        final prior = await store.get(milestoneKind, id);
        final notified =
            prior?['due'] == due.toIso8601String() &&
            prior?['card_id'] == p.cardId &&
            prior?['notified'] == true;
        final milestone = InvestmentMilestone(
          id: id,
          planId: p.id,
          cardId: p.cardId,
          name: p.name,
          nameAr: p.nameAr,
          kind: entry.key,
          due: due,
          targetDate: target,
          notified: notified,
        );
        await store.put(milestoneKind, milestone.toJson());
        milestones.add(milestone);
      }
    }
    for (final row in await store.list(returnKind)) {
      final r = InvestmentReturn.fromJson(row), p = planMap[row['plan_id']];
      if (r.status == 'pending' &&
          r.due.isAfter(clock) &&
          (p == null || !p.active || r.revision != p.revision)) {
        await store.delete(returnKind, r.id);
      }
    }
    for (final p in plans.where(
      (p) => p.active && knownCards.contains(p.cardId),
    )) {
      p.validate();
      for (final due in p.returnDates(horizon, includeNext: true)) {
        final id = '${p.id}:${due.toIso8601String()}';
        if (await store.get(returnKind, id) != null) continue;
        await store.put(
          returnKind,
          InvestmentReturn(
            id: id,
            planId: p.id,
            revision: p.revision,
            cardId: p.cardId,
            name: p.name,
            nameAr: p.nameAr,
            due: due,
            amountMinor: p.returnMinor,
          ).toJson(),
        );
      }
    }
    final receipts = <InvestmentReceiptReview>[];
    for (final e in await store.list(receiptKind)) {
      final tx = await _tx(user, e['id'] as String);
      if (tx == null) continue;
      if (e['state'] == 'unmatched' && _incoming(tx)) {
        final matches = await _matching(user, tx);
        if (matches.isNotEmpty) {
          await transactions.updateTransaction(
            transaction: tx.copyWith(status: TransactionStatus.pending),
            syncRemote: false,
          );
          await store.patch(receiptKind, tx.id, {
            'state': 'review',
            'possible': matches.map((p) => p.id).toList(),
          });
          receipts.add(
            InvestmentReceiptReview(
              tx.copyWith(status: TransactionStatus.pending),
              matches,
            ),
          );
        }
      } else if (e['state'] == 'review' &&
          tx.status == TransactionStatus.pending) {
        receipts.add(InvestmentReceiptReview(tx, await _matching(user, tx)));
      }
    }
    final returns = (await _returns())..sort((a, b) => a.due.compareTo(b.due));
    _owner(user);
    return InvestmentSnapshot(
      plans: plans,
      returns: returns,
      receipts: receipts,
      milestones: milestones,
    );
  }

  @override
  Future<InvestmentSnapshot> synchronize(
    String user, {
    required bool arabic,
  }) async {
    final snapshot = await store.database.transaction(() => _snapshot(user));
    _owner(user);
    final cardMap = {for (final c in await cards.getCards(user)) c.id: c};
    final enabled = snapshot.plans
        .where((p) => p.active && p.notify)
        .map((p) => p.id)
        .toSet();
    final desired = snapshot.returns
        .where(
          (p) =>
              p.status == 'pending' &&
              enabled.contains(p.planId) &&
              cardMap.containsKey(p.cardId),
        )
        .toList();
    final notices = [
      ...desired.map((p) => InvestmentNotice(p, cardMap[p.cardId]!.last4)),
      for (final event in snapshot.milestones.where(
        (e) => enabled.contains(e.planId) && cardMap.containsKey(e.cardId),
      ))
        InvestmentNotice(
          event.notification,
          cardMap[event.cardId]!.last4,
          kind: event.kind,
          milestoneDate: event.targetDate,
        ),
    ];
    var limited = false;
    final schedule = _notifying.then((_) async {
      _owner(user);
      final result = await notifications.reconcileInvestments(
        notices,
        arabic: arabic,
      );
      limited = result.limited;
      await store.database.transaction(() async {
        _owner(user);
        for (final id in result.accepted) {
          await store.patch(
            id.startsWith('milestone:') ? milestoneKind : returnKind,
            id,
            {'notified': true},
          );
        }
        _owner(user);
      });
    });
    _notifying = schedule.catchError((Object _) {});
    try {
      await schedule;
    } catch (_) {
      _owner(user);
      limited = true;
    }
    return InvestmentSnapshot(
      plans: snapshot.plans,
      returns: snapshot.returns,
      receipts: snapshot.receipts,
      milestones: snapshot.milestones,
      notificationsLimited: limited,
    );
  }

  @override
  Future<void> cancelNotifications() async {
    await _notifying;
    await notifications.cancelInvestmentNotifications();
  }

  static bool isReturnMessage(Transaction transaction, String body) =>
      transaction.type.isIncoming &&
      transaction.type != TransactionType.refund &&
      RegExp(
        r'عائد|عوائد|فوائد|شهاد|وديع|interest|coupon|yield|certificate|term\s+deposit',
        caseSensitive: false,
      ).hasMatch(body) &&
      !RegExp(
        r'refund|reversal|استرداد|مرتجع',
        caseSensitive: false,
      ).hasMatch(body);
}
