import 'dart:async';
import 'package:crypto/crypto.dart';
import 'dart:convert';
import 'package:timezone/timezone.dart' as tz;
import '../../core/services/item_notification_service.dart';
import '../../domain/entities/recurring_item.dart';
import '../../domain/entities/transaction_model.dart';
import '../../domain/entities/item_model.dart';
import '../../domain/repositories/recurring_item_repository.dart';
import '../../domain/repositories/item_repository.dart';
import '../../domain/repositories/detected_card_repository.dart';
import '../../domain/repositories/money_repository.dart';
import '../local/datasources/private_record_store.dart';
import '../local/datasources/expense_local_datasource.dart';
import '../local/datasources/money_local_datasource.dart';

class LocalRecurringItemRepository implements RecurringItemRepository {
  static const scheduleKind = 'recurring_items';
  static const occurrenceKind = 'item_occurrences';
  final PrivateRecordStore store;
  final ItemRepository items;
  final DetectedCardRepository cards;
  final MoneyRepository money;
  final ExpenseLocalDataSource expenses;
  final MoneyLocalDataSource moneyLocal;
  final ItemNotifications notifications;
  final DateTime Function() now;
  final Future<void> Function(String userId)? authorizeAction;
  Future<void> _tail = Future.value();
  LocalRecurringItemRepository({
    required this.store,
    required this.items,
    required this.cards,
    required this.money,
    required this.expenses,
    required this.moneyLocal,
    required this.notifications,
    DateTime Function()? now,
    this.authorizeAction,
  }) : now = now ?? DateTime.now;

  Future<T> _serial<T>(Future<T> Function() action) {
    final user = store.owner;
    final result = _tail.then((_) {
      if (store.owner != user) throw StateError('Account changed');
      return action();
    });
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  @override
  Stream<ItemNotificationAction> get actions => notifications.actions;
  @override
  ItemNotificationAction? takeLaunchAction() =>
      notifications.takeLaunchAction();
  @override
  Future<String> deviceTimeZone() => notifications.deviceTimeZone();
  @override
  Future<bool> requestPermission() => notifications.requestPermission();
  @override
  Future<List<RecurringItem>> schedules() async =>
      (await store.list(scheduleKind)).map(RecurringItem.fromJson).toList();
  Future<List<ItemOccurrence>> _occurrences() async =>
      (await store.list(occurrenceKind)).map(ItemOccurrence.fromJson).toList();
  @override
  Future<List<ItemOccurrence>> history() async {
    final all = await _occurrences();
    // "cancelled" is an invalidated scheduling job, not a delivered reminder.
    // Old versions retained these jobs across edits, translations and replaced
    // items. They must never appear as extra notifications in the inbox.
    final visible = <String, ItemOccurrence>{};
    final additionalPayments = <ItemOccurrence>[];
    int rank(ItemOccurrence o) => switch (o.status) {
      'paid' => 5,
      'skipped' => 4,
      'muted' || 'stopped' => 3,
      _ => 2,
    };
    for (final o in all) {
      if (o.due.isAfter(now()) || o.status == 'cancelled') continue;
      final previous = visible[o.slot];
      if (previous == null) {
        visible[o.slot] = o;
      } else if (o.status == 'paid' && previous.status == 'paid') {
        // Never conceal a real ledger entry, even in a legacy/imported vault.
        additionalPayments.add(o);
      } else if (rank(o) > rank(previous)) {
        visible[o.slot] = o;
      }
    }
    final result = <ItemOccurrence>[];
    final snapshotItems = <String, Item?>{};
    for (var o in [...visible.values, ...additionalPayments]) {
      if (o.imageUrl == null || o.nameEn == null) {
        try {
          if (!snapshotItems.containsKey(o.itemId)) {
            snapshotItems[o.itemId] = await items.getItem(o.itemId);
          }
          final item = snapshotItems[o.itemId];
          o = ItemOccurrence.fromJson({
            ...o.toJson(),
            'image_url': o.imageUrl ?? item?.imageUrl,
            'name_en': o.nameEn ?? item?.name,
            'name_ar': o.nameAr ?? item?.nameAr,
          });
        } catch (_) {
          /* A photo lookup must never hide the stored history. */
        }
      }
      result.add(o);
    }
    return result..sort(compareNotificationOrder);
  }

  Future<ItemOccurrence?> occurrence(String id) async {
    final value = await store.get(occurrenceKind, id);
    if (value == null) return null;
    if (value['image_url'] == null) {
      value['image_url'] = (await items.getItem(
        value['item_id'] as String,
      ))?.imageUrl;
    }
    return ItemOccurrence.fromJson(value);
  }

  Future<void> recordActionError(String id, String error) => _serial(
    () => store.database.transaction(() async {
      await authorizeAction?.call(store.owner);
      final o = await occurrence(id);
      if (o?.status == 'pending') {
        await store.patch(occurrenceKind, id, {'action_error': error});
      }
    }),
  );
  @override
  Future<List<ItemOccurrence>> pending() async =>
      (await _occurrences())
          .where((o) => o.status == 'pending' && !o.due.isAfter(now()))
          .toList()
        ..sort((a, b) => a.due.compareTo(b.due));
  @override
  Future<void> save(RecurringItem schedule) => _serial(() async {
    schedule.validate();
    final item = await items.getItem(schedule.itemId);
    if (item?.userId != store.owner ||
        item!.isArchived ||
        ((schedule.enabled || schedule.cardId.isNotEmpty) &&
            await cards.getCardById(store.owner, schedule.cardId) == null)) {
      throw StateError('Item or payment source is unavailable');
    }
    await store.put(scheduleKind, schedule.toJson());
  });
  @override
  Future<void> muteToday(String itemId) => _serial(() async {
    final row = await store.get(scheduleKind, itemId);
    if (row == null) throw StateError('No schedule for this item');
    final plan = RecurringItem.fromJson(row);
    final location = tz.getLocation(plan.timeZone);
    final local = tz.TZDateTime.from(now(), location);
    final until = tz.TZDateTime(
      location,
      local.year,
      local.month,
      local.day + 1,
    ).toUtc();
    final muted = RecurringItem.fromJson({
      ...row,
      'muted_until': until.toIso8601String(),
    });
    await store.database.transaction(() async {
      await store.put(scheduleKind, muted.toJson());
      for (final o in await _occurrences()) {
        if (o.itemId == itemId &&
            o.status == 'pending' &&
            muted.suppresses(o.due)) {
          await store.patch(occurrenceKind, o.id, {'status': 'muted'});
        }
      }
    });
    for (final o in await _occurrences()) {
      if (o.itemId == itemId && muted.suppresses(o.due)) {
        await notifications.cancel(o.notificationId);
      }
    }
  });
  @override
  Future<void> remove(String itemId) => _serial(() async {
    await store.delete(scheduleKind, itemId);
    await _cancelItem(itemId);
  });
  Future<void> _cancelItem(String itemId) async {
    for (final o in await _occurrences()) {
      if (o.itemId == itemId && o.status == 'pending') {
        await store.patch(occurrenceKind, o.id, {
          'status': o.due.isAfter(now()) ? 'cancelled' : 'stopped',
        });
        await notifications.cancel(o.notificationId);
      }
    }
  }

  @override
  Future<void> synchronize({required bool arabic}) => _serial(() async {
    // A rolling global window stays below iOS's 64 pending notification limit.
    // Reopening the app or resolving a reminder replenishes the window.
    final user = store.owner;
    final clock = now();
    final active = {
      for (final i in await items.getActiveItems(user))
        if (!i.isArchived) i.id: i,
    };
    final plans = await schedules();
    final all = await _occurrences();
    final known = {for (final o in all) o.id: o};
    // A schedule edit changes its snapshot, not the identity of a due slot.
    // Retire duplicate pending records from older app versions as well.
    final slots = <String, ItemOccurrence>{};
    int rank(ItemOccurrence o) => switch (o.status) {
      'paid' => 5,
      'skipped' => 4,
      'muted' || 'stopped' => 3,
      'pending' => 2,
      _ => 1,
    };
    for (final o in all) {
      if (o.status == 'cancelled' &&
          o.supersededBy != null &&
          known.containsKey(o.supersededBy)) {
        continue;
      }
      final previous = slots[o.slot];
      final revision = plans
          .where((p) => p.itemId == o.itemId)
          .firstOrNull
          ?.revision;
      if (previous == null ||
          rank(o) > rank(previous) ||
          (rank(o) == rank(previous) &&
              o.revision == revision &&
              previous.revision != revision)) {
        slots[o.slot] = o;
      }
    }
    final cardIds = (await cards.getCards(user)).map((c) => c.id).toSet();
    final valid = {
      for (final p in plans)
        if (p.enabled &&
            active.containsKey(p.itemId) &&
            cardIds.contains(p.cardId))
          p.itemId: p,
    };
    for (final o in all) {
      if (o.status != 'pending') continue;
      if (slots[o.slot]?.id != o.id) {
        await store.patch(occurrenceKind, o.id, {
          'status': 'cancelled',
          'superseded_by': slots[o.slot]!.id,
        });
        await notifications.cancel(o.notificationId);
        continue;
      }
      final plan = valid[o.itemId];
      if (plan != null && plan.suppresses(o.due)) {
        await store.patch(occurrenceKind, o.id, {'status': 'muted'});
        await notifications.cancel(o.notificationId);
      } else if (plan == null ||
          (o.due.isAfter(clock) && plan.revision != o.revision)) {
        await store.patch(occurrenceKind, o.id, {
          'status': o.due.isAfter(clock) ? 'cancelled' : 'stopped',
        });
        await notifications.cancel(o.notificationId);
      }
    }
    final cursors = <String, DateTime>{};
    void advance(RecurringItem p, DateTime after) {
      try {
        cursors[p.itemId] = p.nextAfter(after);
      } on ItemCalendarRangeException {
        cursors.remove(p.itemId);
      }
    }

    for (final p in valid.values) {
      advance(
        p,
        p.isMuted(clock)
            ? p.mutedUntil!.subtract(const Duration(microseconds: 1))
            : clock,
      );
    }
    final future = <ItemOccurrence>[];
    for (var n = 0; n < 60 && cursors.isNotEmpty; n++) {
      final ids = cursors.keys.toList()
        ..sort((a, b) => cursors[a]!.compareTo(cursors[b]!));
      final id = ids.first;
      final p = valid[id]!;
      final item = active[id]!;
      final due = cursors[id]!;
      final key =
          'recurring-${sha256.convert(utf8.encode('$user|$id|${due.toUtc().toIso8601String()}'))}';
      var occurrence =
          slots['$user|$id|${due.toUtc().toIso8601String()}'] ?? known[key];
      if (occurrence != null &&
          (occurrence.status == 'cancelled' ||
              (occurrence.status == 'pending' &&
                  (occurrence.revision != p.revision ||
                      occurrence.imageUrl != item.imageUrl)))) {
        await notifications.cancel(occurrence.notificationId);
        occurrence = ItemOccurrence.fromJson({
          ...occurrence.toJson(),
          'status': 'pending',
          'superseded_by': null,
          'revision': p.revision,
          'amount_minor': item.priceMinor,
          'card_id': p.cardId,
          'pay_with_cash': p.payWithCash,
          'name': arabic ? item.nameAr ?? item.name : item.name,
          'name_en': item.name,
          'name_ar': item.nameAr,
          'image_url': item.imageUrl,
        });
        await store.put(occurrenceKind, occurrence.toJson());
        known[key] = occurrence;
      }
      if (occurrence == null) {
        final digest = sha256.convert(utf8.encode(key)).bytes;
        var notificationId =
            ((digest[0] << 24) |
                (digest[1] << 16) |
                (digest[2] << 8) |
                digest[3]) &
            0x7fffffff;
        final used = known.values.map((o) => o.notificationId).toSet();
        while (used.contains(notificationId)) {
          notificationId = (notificationId + 1) & 0x7fffffff;
        }
        occurrence = ItemOccurrence(
          id: key,
          userId: user,
          itemId: id,
          revision: p.revision,
          name: arabic ? item.nameAr ?? item.name : item.name,
          currency: item.currency,
          cardId: p.cardId,
          due: due,
          amountMinor: item.priceMinor,
          notificationId: notificationId,
          payWithCash: p.payWithCash,
          imageUrl: item.imageUrl,
          nameEn: item.name,
          nameAr: item.nameAr,
        );
        await store.put(occurrenceKind, occurrence.toJson());
        known[key] = occurrence;
      }
      if (occurrence.status == 'pending') future.add(occurrence);
      advance(p, due);
    }
    await notifications.reconcile(future, arabic: arabic);
  });

  @override
  Future<void> resolve(
    String occurrenceId, {
    bool skip = false,
    int extraMinor = 0,
  }) => _serial(() async {
    if (extraMinor < 0) throw ArgumentError('Extra amount cannot be negative');
    int? notificationId;
    await store.database.transaction(() async {
      await authorizeAction?.call(store.owner);
      final row = await store.get(occurrenceKind, occurrenceId);
      if (row == null) throw StateError('Reminder is unavailable');
      final o = ItemOccurrence.fromJson(row);
      notificationId = o.notificationId;
      if (o.status != 'pending') return; // Repeated taps never debit twice.
      final completed = (await _occurrences())
          .where(
            (other) =>
                other.id != o.id &&
                other.slot == o.slot &&
                {'paid', 'skipped', 'muted', 'stopped'}.contains(other.status),
          )
          .firstOrNull;
      if (completed != null) {
        await store.patch(occurrenceKind, o.id, {
          'status': 'cancelled',
          'superseded_by': completed.id,
        });
        return;
      }
      if (o.due.isAfter(now())) throw StateError('Reminder is not due');
      final planRow = await store.get(scheduleKind, o.itemId);
      final plan = planRow == null ? null : RecurringItem.fromJson(planRow);
      if (plan == null || !plan.enabled || plan.suppresses(o.due)) {
        throw StateError('Reminder is paused');
      }
      final item = await items.getItem(o.itemId);
      if (item?.userId != store.owner || item!.isArchived || !item.isActive) {
        throw StateError('Item is unavailable');
      }
      if (!skip) {
        final card = await cards.getCardById(store.owner, o.cardId);
        if (card == null) throw StateError('Payment source is unavailable');
        final total = o.amountMinor + extraMinor;
        if (o.payWithCash) {
          await money.purchaseItemWithCash(
            userId: store.owner,
            item: item.copyWith(priceMinor: total),
            cardLast4: card.last4,
            bankName: card.bankName,
            purchaseId: o.id,
          );
        } else {
          final transaction = Transaction(
            id: o.id,
            userId: store.owner,
            type: TransactionType.purchase,
            source: TransactionSource.system,
            amountMinor: total,
            currency: o.currency,
            cardId: card.id,
            cardLast4: card.last4,
            categoryId: item.categoryId,
            transactionDate: now().toUtc(),
            merchantName: o.name,
            fingerprint: o.id,
            notes: item.name,
          );
          await money.recordSmsTransaction(
            userId: store.owner,
            transaction: transaction,
          );
          await expenses.insertExpense(
            Expense(
              id: o.id,
              userId: store.owner,
              transactionId: o.id,
              amountMinor: total,
              currency: o.currency,
              expenseDate: transaction.transactionDate,
              paymentMethod: PaymentMethod.card,
            ),
          );
          await expenses.insertExpenseItem(
            ExpenseItem(
              id: o.id,
              expenseId: o.id,
              itemId: o.itemId,
              quantity: 1,
              unitPriceMinor: total,
              totalPriceMinor: total,
            ),
          );
          await moneyLocal.insertItemUsage(
            ItemUsage(
              id: o.id,
              userId: store.owner,
              itemId: o.itemId,
              expenseId: o.id,
              quantity: 1,
              totalAmountMinor: total,
              usageDate: transaction.transactionDate,
            ),
          );
        }
        await store.patch(occurrenceKind, o.id, {
          'status': 'paid',
          'total_minor': total,
          'extra_minor': extraMinor,
          'transaction_id': o.id,
          'resolved_at': now().toUtc().toIso8601String(),
          'action_error': null,
        });
      } else {
        await store.patch(occurrenceKind, o.id, {
          'status': 'skipped',
          'resolved_at': now().toUtc().toIso8601String(),
          'action_error': null,
        });
      }
    });
    // The ledger commit is authoritative even if the platform cancellation fails.
    if (notificationId != null) {
      try {
        await notifications.cancel(notificationId!);
      } catch (_) {}
    }
  });
  @override
  Future<void> cancelNotifications() async {
    await _tail;
    await notifications.cancelAll();
  }
}
