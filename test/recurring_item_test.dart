import 'dart:async';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:hijri/hijri_calendar.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:floosy/app/composition_root.dart';
import 'package:floosy/core/services/item_notification_service.dart';
import 'package:floosy/data/local/database/app_database.dart' as db;
import 'package:floosy/data/repositories/recurring_item_repository.dart';
import 'package:floosy/domain/entities/recurring_item.dart';
import 'package:floosy/domain/entities/transaction_model.dart';
import 'package:floosy/data/services/item_notification_action_processor.dart';
import 'package:floosy/data/services/notification_session_store.dart';

class FakeItemNotifications implements ItemNotifications {
  List<ItemOccurrence> scheduled = [];
  final controller = StreamController<ItemNotificationAction>.broadcast();
  @override
  Stream<ItemNotificationAction> get actions => controller.stream;
  @override
  ItemNotificationAction? takeLaunchAction() => null;
  @override
  Future<String> deviceTimeZone() async => 'Africa/Cairo';
  @override
  Future<bool> requestPermission() async => true;
  @override
  Future<void> reconcile(
    List<ItemOccurrence> occurrences, {
    required bool arabic,
  }) async => scheduled = occurrences;
  @override
  Future<void> cancel(int id) async =>
      scheduled.removeWhere((o) => o.notificationId == id);
  @override
  Future<void> cancelAll() async => scheduled.clear();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(tzdata.initializeTimeZones);
  RecurringItem plan({
    ItemRepeat repeat = ItemRepeat.weekdays,
    ItemCalendar calendar = ItemCalendar.gregorian,
    DateTime? start,
    Set<int> weekdays = const {1, 2, 3, 4, 5, 6, 7},
    String zone = 'UTC',
  }) => RecurringItem(
    itemId: 'item',
    revision: 'v1',
    timeZone: zone,
    cardId: 'card',
    startDate: start ?? DateTime(2026, 1, 31),
    hour: 8,
    minute: 30,
    repeat: repeat,
    calendar: calendar,
    weekdays: weekdays,
  );

  test(
    'selected weekdays respect start date and exclude the just-finished occurrence',
    () {
      final p = plan(start: DateTime(2026, 12, 7), weekdays: {1, 3});
      expect(
        p.nextAfter(DateTime.utc(2026, 12, 1)),
        DateTime.utc(2026, 12, 7, 8, 30),
      );
      expect(
        p.nextAfter(DateTime.utc(2026, 12, 7, 8, 30)),
        DateTime.utc(2026, 12, 9, 8, 30),
      );
      expect(
        p.nextAfter(DateTime.utc(2026, 12, 9, 8, 30)),
        DateTime.utc(2026, 12, 14, 8, 30),
      );
    },
  );
  test('month end clamps once without drifting the following month', () {
    final p = plan(repeat: ItemRepeat.monthly);
    final feb = p.nextAfter(DateTime.utc(2026, 1, 31, 8, 30));
    expect(feb, DateTime.utc(2026, 2, 28, 8, 30));
    expect(p.nextAfter(feb), DateTime.utc(2026, 3, 31, 8, 30));
    expect(
      plan(
        repeat: ItemRepeat.quarterly,
      ).nextAfter(DateTime.utc(2026, 1, 31, 8, 30)),
      DateTime.utc(2026, 4, 30, 8, 30),
    );
    final leap = plan(repeat: ItemRepeat.yearly, start: DateTime(2024, 2, 29));
    expect(
      leap.nextAfter(DateTime.utc(2024, 2, 29, 8, 30)),
      DateTime.utc(2025, 2, 28, 8, 30),
    );
    expect(
      leap.nextAfter(DateTime.utc(2027, 3)),
      DateTime.utc(2028, 2, 29, 8, 30),
    );
  });
  test(
    'Hijri recurrence advances Hijri months and years rather than Gregorian ones',
    () {
      final h = HijriCalendar();
      final start = h.hijriToGregorian(1448, 9, 15);
      for (final entry in {
        ItemRepeat.monthly: (1448, 10),
        ItemRepeat.quarterly: (1448, 12),
        ItemRepeat.yearly: (1449, 9),
      }.entries) {
        final p = plan(
          repeat: entry.key,
          calendar: ItemCalendar.hijri,
          start: start,
        );
        final next = p.nextAfter(
          DateTime.utc(start.year, start.month, start.day, 8, 30),
        );
        final actual = HijriCalendar.fromDate(next);
        expect(
          (actual.hYear, actual.hMonth, actual.hDay),
          (entry.value.$1, entry.value.$2, 15),
        );
      }
    },
  );
  test('wall-clock reminder time follows Cairo daylight-saving changes', () {
    final p = plan(start: DateTime(2026, 4, 23), zone: 'Africa/Cairo');
    final before = p.nextAfter(DateTime.utc(2026, 4, 23));
    final after = p.nextAfter(before);
    final local = tz.TZDateTime.from(after, tz.getLocation('Africa/Cairo'));
    expect((local.hour, local.minute), (8, 30));
    expect(after.difference(before), const Duration(hours: 23));
  });
  test(
    'schedule round trip preserves weekdays, payment choice and calendar',
    () {
      final p = plan(calendar: ItemCalendar.hijri, weekdays: {2, 5});
      final restored = RecurringItem.fromJson(p.toJson());
      expect(restored.toJson(), p.toJson());
      expect(plan(weekdays: {}).validate, throwsArgumentError);
    },
  );

  group('encrypted local recurring item ledger', () {
    late AppDependencies dependencies;
    late SupabaseClient client;
    late LocalRecurringItemRepository recurring;
    late FakeItemNotifications notifications;
    late DateTime clock;
    late String cardId, itemId;
    var user = 'u';
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      user = 'u';
      clock = DateTime.utc(2026, 12, 7, 7);
      client = SupabaseClient(
        'https://floosy.supabase.co',
        'test-key',
        httpClient: MockClient(
          (_) async => throw StateError('Financial networking is forbidden'),
        ),
      );
      dependencies = AppDependencies(
        client: client,
        database: db.AppDatabase(NativeDatabase.memory()),
      );
      dependencies.currentUserId = () => user;
      notifications = FakeItemNotifications();
      recurring = LocalRecurringItemRepository(
        store: dependencies.privateRecords,
        items: dependencies.itemRepository,
        cards: dependencies.detectedCardRepository,
        money: dependencies.moneyRepository,
        expenses: dependencies.expenseLocalDataSource,
        moneyLocal: dependencies.moneyLocalDataSource,
        notifications: notifications,
        now: () => clock,
      );
      final card = await dependencies.detectedCardRepository.upsertCard(
        userId: user,
        last4: '1234',
        bankName: 'CIB',
      );
      cardId = card.id;
      itemId = (await dependencies.itemRepository.createItem(
        userId: user,
        name: 'Transport',
        nameAr: 'مواصلات',
        priceMinor: 2000,
        currency: 'EGP',
      )).id;
      for (final entry in {
        TransactionType.income: 100000,
        TransactionType.atm_withdrawal: 10000,
      }.entries) {
        await dependencies.moneyRepository.recordSmsTransaction(
          userId: user,
          transaction: Transaction(
            id: entry.key.name,
            userId: user,
            type: entry.key,
            source: TransactionSource.manual,
            amountMinor: entry.value,
            cardId: cardId,
            cardLast4: '1234',
            transactionDate: clock,
            fingerprint: entry.key.name,
          ),
        );
      }
    });
    tearDown(() async {
      await notifications.controller.close();
      await dependencies.close();
      await client.dispose();
    });
    Future<void> schedule({bool cash = true}) async {
      await recurring.save(
        RecurringItem(
          itemId: itemId,
          revision: 'v1',
          timeZone: 'UTC',
          cardId: cardId,
          startDate: DateTime(2026, 12, 7),
          hour: 8,
          minute: 0,
          payWithCash: cash,
        ),
      );
      await recurring.synchronize(arabic: true);
      expect(notifications.scheduled.length, 60);
      clock = DateTime.utc(2026, 12, 7, 9);
      final reminder = (await recurring.pending()).single;
      expect(reminder.displayName(false), 'Transport');
      expect(reminder.displayName(true), 'مواصلات');
    }

    test(
      'schedule edits reuse the due slot and refresh its snapshot without duplicate history',
      () async {
        await schedule();
        final original = (await recurring.pending()).single;
        clock = DateTime.utc(2026, 12, 7, 7);
        final plan = (await recurring.schedules()).single;
        await recurring.save(
          RecurringItem.fromJson({...plan.toJson(), 'revision': 'v2'}),
        );
        await recurring.synchronize(arabic: true);
        expect(
          notifications.scheduled.where((o) => o.due == original.due).single.id,
          original.id,
        );
        clock = DateTime.utc(2026, 12, 7, 9);
        await recurring.resolve(original.id, skip: true);
        // A pre-upgrade cancelled copy should not appear as a second reminder.
        await dependencies.privateRecords
            .put(LocalRecurringItemRepository.occurrenceKind, {
              ...original.toJson(),
              'id': 'old-copy',
              'notification_id': 999,
              'status': 'cancelled',
              'superseded_by': original.id,
            });
        expect((await recurring.history()).single.status, 'skipped');
      },
    );
    test(
      'history keeps completed and pending reminders while excluding legacy cancelled scheduling jobs',
      () async {
        await schedule();
        final original = (await recurring.pending()).single;
        await dependencies.privateRecords
            .put(LocalRecurringItemRepository.occurrenceKind, {
              ...original.toJson(),
              'id': 'cancelled-event',
              'status': 'cancelled',
              'notification_id': 991,
            });
        await dependencies.privateRecords
            .put(LocalRecurringItemRepository.occurrenceKind, {
              ...original.toJson(),
              'id': 'finished-event',
              'status': 'skipped',
              'notification_id': 992,
              'due': original.due
                  .subtract(const Duration(minutes: 30))
                  .toIso8601String(),
            });
        final before = await recurring.history();
        expect(
          before.map((o) => o.id),
          containsAll([original.id, 'finished-event']),
        );
        expect(before.map((o) => o.id), isNot(contains('cancelled-event')));
        await recurring.resolve(original.id, extraMinor: 500);
        final after = await recurring.history();
        expect(after.map((o) => o.id), before.map((o) => o.id));
        expect(after.firstWhere((o) => o.id == original.id).totalMinor, 2500);
        expect(after.firstWhere((o) => o.id == original.id).status, 'paid');
      },
    );
    test(
      'the reported eight rows become three real reminders even when the old breakfast has a different item ID',
      () async {
        clock = DateTime.utc(2026, 12, 8, 10);
        final base = ItemOccurrence(
          id: 'breakfast-paid',
          userId: user,
          itemId: itemId,
          revision: 'current',
          name: 'Breakfast',
          currency: 'EGP',
          cardId: cardId,
          due: DateTime.utc(2026, 12, 8, 9),
          amountMinor: 2000,
          notificationId: 100,
          payWithCash: true,
          status: 'paid',
          totalMinor: 2000,
        );
        final rows = [
          base.toJson(),
          for (var i = 0; i < 2; i++)
            {
              ...base.toJson(),
              'id': 'breakfast-cancel-$i',
              'item_id': 'old-breakfast',
              'name': 'فطار',
              'revision': 'old-$i',
              'status': 'cancelled',
              'total_minor': null,
              'notification_id': 101 + i,
            },
          {
            ...base.toJson(),
            'id': 'outbound-paid',
            'item_id': 'outbound',
            'notification_id': 103,
            'due': DateTime.utc(2026, 12, 8, 8, 40).toIso8601String(),
          },
          for (var i = 0; i < 2; i++)
            {
              ...base.toJson(),
              'id': 'outbound-cancel-$i',
              'item_id': 'outbound',
              'revision': 'old-$i',
              'status': 'cancelled',
              'due': DateTime.utc(2026, 12, 8, 8, 40).toIso8601String(),
              'notification_id': 104 + i,
            },
          {
            ...base.toJson(),
            'id': 'return-skipped',
            'item_id': 'return',
            'status': 'skipped',
            'due': DateTime.utc(2026, 12, 7, 17).toIso8601String(),
            'notification_id': 106,
          },
          {
            ...base.toJson(),
            'id': 'return-cancel',
            'item_id': 'return',
            'status': 'cancelled',
            'due': DateTime.utc(2026, 12, 7, 17).toIso8601String(),
            'notification_id': 107,
          },
        ];
        for (final row in rows) {
          await dependencies.privateRecords.put(
            LocalRecurringItemRepository.occurrenceKind,
            row,
          );
        }
        expect((await recurring.history()).map((o) => o.id), [
          'breakfast-paid',
          'outbound-paid',
          'return-skipped',
        ]);
        expect(
          await dependencies.privateRecords.list(
            LocalRecurringItemRepository.occurrenceKind,
          ),
          hasLength(8),
        );
        expect(
          await dependencies.transactionRepository.getTransactions(
            userId: user,
          ),
          hasLength(2),
        );
      },
    );
    test(
      'different legacy IDs for one due slot cannot charge twice even before refresh',
      () async {
        await schedule();
        final original = (await recurring.pending()).single;
        await dependencies.privateRecords
            .put(LocalRecurringItemRepository.occurrenceKind, {
              ...original.toJson(),
              'id': 'legacy-copy',
              'revision': 'v0',
              'notification_id': 999,
            });
        await Future.wait([
          recurring.resolve(original.id),
          recurring.resolve('legacy-copy'),
        ]);
        expect((await recurring.history()).single.totalMinor, 2000);
        expect(
          (await dependencies.transactionRepository.getTransactions(
            userId: user,
          )).length,
          3,
        );
        expect(await recurring.pending(), isEmpty);
      },
    );
    test(
      'a headless action uses Arabic inline input, records one final total and retains its inbox outcome',
      () async {
        await schedule();
        final occurrence = (await recurring.pending()).single;
        final session = NotificationSessionStore(dependencies.appDatabase);
        await session.bind(user);
        final background = LocalRecurringItemRepository(
          store: dependencies.privateRecords,
          items: dependencies.itemRepository,
          cards: dependencies.detectedCardRepository,
          money: dependencies.moneyRepository,
          expenses: dependencies.expenseLocalDataSource,
          moneyLocal: dependencies.moneyLocalDataSource,
          notifications: notifications,
          authorizeAction: session.authorize,
          now: () => clock,
        );
        final processor = ItemNotificationActionProcessor(background);
        await Future.wait([
          processor(occurrence.id, 'add', input: '٥٫٢٥'),
          processor(occurrence.id, 'deduct'),
        ]);
        final result = (await background.history()).single;
        expect(result.status, 'paid');
        expect(result.totalMinor, 2525);
        expect(result.extraMinor, 525);
        expect(result.resolvedAt, clock);
        expect(
          (await dependencies.transactionRepository.getTransactions(
            userId: user,
          )).where((t) => t.id == occurrence.id).length,
          1,
        );
      },
    );
    test(
      'inline invalid input never charges and a revoked account cannot use old action buttons',
      () async {
        await schedule();
        final id = (await recurring.pending()).single.id;
        final session = NotificationSessionStore(dependencies.appDatabase);
        await session.bind(user);
        final background = LocalRecurringItemRepository(
          store: dependencies.privateRecords,
          items: dependencies.itemRepository,
          cards: dependencies.detectedCardRepository,
          money: dependencies.moneyRepository,
          expenses: dependencies.expenseLocalDataSource,
          moneyLocal: dependencies.moneyLocalDataSource,
          notifications: notifications,
          authorizeAction: session.authorize,
          now: () => clock,
        );
        final processor = ItemNotificationActionProcessor(background);
        for (final text in ['', '0', '-5', 'abc', '1.234', 'Infinity']) {
          await expectLater(
            processor(id, 'add', input: text),
            throwsFormatException,
          );
        }
        await session.bind(null);
        await expectLater(processor(id, 'deduct'), throwsStateError);
        await session.bind('another-user');
        await expectLater(processor(id, 'skip'), throwsStateError);
        expect((await recurring.pending()).single.id, id);
        expect(
          (await dependencies.transactionRepository.getTransactions(
            userId: user,
          )).length,
          2,
        );
      },
    );

    test(
      'muting today cancels this day only, survives reload, and tomorrow resumes without a charge today',
      () async {
        await schedule();
        final today = (await recurring.pending()).single;
        await recurring.muteToday(itemId);
        await recurring.synchronize(arabic: true);
        expect(await recurring.pending(), isEmpty);
        final plan = (await recurring.schedules()).single;
        expect(plan.enabled, isTrue);
        expect(plan.mutedUntil, DateTime.utc(2026, 12, 8));
        expect(
          notifications.scheduled.every(
            (o) => !o.due.isBefore(DateTime.utc(2026, 12, 8)),
          ),
          isTrue,
        );
        await recurring.resolve(today.id);
        expect(
          (await dependencies.transactionRepository.getTransactions(
            userId: user,
          )).length,
          2,
        );
        clock = DateTime.utc(2026, 12, 8, 9);
        await recurring.synchronize(arabic: true);
        expect(
          (await recurring.pending()).single.due,
          DateTime.utc(2026, 12, 8, 8),
        );
        await recurring.resolve((await recurring.pending()).single.id);
        expect(
          (await dependencies.transactionRepository.getTransactions(
            userId: user,
          )).length,
          3,
        );
      },
    );
    test(
      'muting an upcoming reminder never recreates it and does not affect a second item',
      () async {
        await schedule();
        clock = DateTime.utc(2026, 12, 7, 7);
        final another = await dependencies.itemRepository.createItem(
          userId: user,
          name: 'Breakfast',
          nameAr: null,
          priceMinor: 1000,
          currency: 'EGP',
        );
        await recurring.save(
          RecurringItem(
            itemId: another.id,
            revision: 'v1',
            timeZone: 'UTC',
            cardId: cardId,
            startDate: DateTime(2026, 12, 7),
            hour: 8,
            minute: 0,
          ),
        );
        await recurring.muteToday(itemId);
        for (var i = 0; i < 2; i++) {
          await recurring.synchronize(arabic: true);
        }
        expect(
          notifications.scheduled.where((o) => o.due.day == 7).single.itemId,
          another.id,
        );
        clock = DateTime.utc(2026, 12, 7, 9);
        expect((await recurring.pending()).single.itemId, another.id);
      },
    );
    test(
      'turning off an alarm preserves its configuration and reenabling schedules future reminders',
      () async {
        await schedule();
        final plan = (await recurring.schedules()).single;
        await recurring.save(
          RecurringItem.fromJson({...plan.toJson(), 'enabled': false}),
        );
        await recurring.synchronize(arabic: true);
        expect(notifications.scheduled, isEmpty);
        expect(await recurring.pending(), isEmpty);
        final restored = (await recurring.schedules()).single;
        expect(restored.enabled, isFalse);
        expect(restored.hour, 8);
        expect(restored.cardId, cardId);
        expect(restored.weekdays, plan.weekdays);
        await recurring.save(
          RecurringItem.fromJson({...restored.toJson(), 'enabled': true}),
        );
        await recurring.synchronize(arabic: true);
        expect(notifications.scheduled.length, 60);
        expect(notifications.scheduled.first.due, DateTime.utc(2026, 12, 8, 8));
      },
    );
    test('an alarm saved off does not require a payment source', () async {
      final plan = RecurringItem(
        itemId: itemId,
        revision: 'off',
        timeZone: 'UTC',
        cardId: '',
        startDate: DateTime(2026, 12, 7),
        hour: 8,
        minute: 0,
        enabled: false,
      );
      await recurring.save(plan);
      await recurring.synchronize(arabic: true);
      expect((await recurring.schedules()).single.enabled, isFalse);
      expect(notifications.scheduled, isEmpty);
    });

    test(
      '20 plus 5 produces one 25 transaction and preserves the base price; duplicate taps are safe',
      () async {
        await schedule();
        final o = (await recurring.pending()).single;
        expect(
          (await dependencies.transactionRepository.getTransactions(
            userId: user,
          )).length,
          2,
        );
        await Future.wait([
          recurring.resolve(o.id, extraMinor: 500),
          recurring.resolve(o.id, extraMinor: 500),
        ]);
        final rows = await dependencies.transactionRepository.getTransactions(
          userId: user,
        );
        expect(rows.where((r) => r.id == o.id).single.amountMinor, 2500);
        expect(
          (await dependencies.itemRepository.getItem(itemId))!.priceMinor,
          2000,
        );
        expect(
          await dependencies.moneyRepository.getPocketCashForCard(
            user,
            '1234',
            bankName: 'CIB',
          ),
          7500,
        );
        expect(await recurring.pending(), isEmpty);
        expect(
          (await dependencies.queries.getConfirmedItemUsageCounts(
            user,
            DateTime.now().year,
            DateTime.now().month,
          ))[itemId],
          1,
        );
        clock = DateTime.utc(2026, 12, 8, 9);
        final next = (await recurring.pending()).single;
        expect(next.amountMinor, 2000);
        await recurring.resolve(next.id, skip: true);
        expect(
          (await dependencies.transactionRepository.getTransactions(
            userId: user,
          )).length,
          3,
        );
        expect(await recurring.pending(), isEmpty);
      },
    );
    test(
      'card source records final total, linked item usage, and card balance once',
      () async {
        await schedule(cash: false);
        final o = (await recurring.pending()).single;
        await recurring.resolve(o.id, extraMinor: 500);
        final row = (await dependencies.transactionRepository.getTransactions(
          userId: user,
        )).singleWhere((r) => r.id == o.id);
        expect(row.amountMinor, 2500);
        expect(row.cardId, cardId);
        final balance = await dependencies.moneyRepository.getCardBalance(
          user,
          '1234',
          bankName: 'CIB',
        );
        expect(balance.myBalanceMinor, 87500);
        expect(balance.pocketCashMinor, 10000);
        expect(
          (await dependencies.expenseLocalDataSource.getExpenseItems(
            o.id,
          )).single.totalPriceMinor,
          2500,
        );
      },
    );
    test(
      'insufficient cash rolls back payment and leaves the reminder pending',
      () async {
        await schedule();
        final o = (await recurring.pending()).single;
        await expectLater(
          recurring.resolve(o.id, extraMinor: 10000),
          throwsException,
        );
        expect((await recurring.pending()).single.id, o.id);
        expect(
          (await dependencies.transactionRepository.getTransactions(
            userId: user,
          )).length,
          2,
        );
        await recurring.resolve(o.id);
        expect(await recurring.pending(), isEmpty);
      },
    );
    test(
      'removal cancels reminders and account switching cannot resolve an old reminder',
      () async {
        await schedule();
        final o = (await recurring.pending()).single;
        user = 'other-user';
        expect(await recurring.schedules(), isEmpty);
        await expectLater(recurring.resolve(o.id), throwsStateError);
        user = 'u';
        await recurring.remove(itemId);
        expect(notifications.scheduled, isEmpty);
        expect(await recurring.pending(), isEmpty);
        await recurring.resolve(o.id);
        expect(
          (await dependencies.transactionRepository.getTransactions(
            userId: user,
          )).length,
          2,
        );
      },
    );
    test('disabled and archived items stop their notifications', () async {
      await schedule();
      await dependencies.itemRepository.deactivateItem(itemId);
      await recurring.synchronize(arabic: true);
      expect(notifications.scheduled, isEmpty);
      expect(await recurring.pending(), isEmpty);
      final item = (await dependencies.itemRepository.getItem(itemId))!;
      await dependencies.itemRepository.updateItem(
        item.copyWith(isActive: true),
      );
      await recurring.synchronize(arabic: true);
      expect(notifications.scheduled.length, 60);
      expect(await recurring.pending(), isEmpty);
      await dependencies.itemRepository.archiveItem(itemId);
      await recurring.synchronize(arabic: true);
      expect(notifications.scheduled, isEmpty);
    });
    test(
      'yearly Hijri notifications stop cleanly at the calendar data boundary',
      () async {
        final start = HijriCalendar().hijriToGregorian(1448, 9, 15);
        await recurring.save(
          RecurringItem(
            itemId: itemId,
            revision: 'hijri',
            timeZone: 'UTC',
            cardId: cardId,
            startDate: start,
            hour: 8,
            minute: 0,
            repeat: ItemRepeat.yearly,
            calendar: ItemCalendar.hijri,
          ),
        );
        await recurring.synchronize(arabic: true);
        expect(notifications.scheduled.length, inInclusiveRange(1, 60));
        expect(
          HijriCalendar.fromDate(notifications.scheduled.last.due).hYear,
          1499,
        );
      },
    );
    test(
      'editing a schedule keeps due snapshots and replaces future reminders',
      () async {
        await schedule();
        final due = (await recurring.pending()).single;
        final item = (await dependencies.itemRepository.getItem(itemId))!;
        await dependencies.itemRepository.updateItem(
          item.copyWith(priceMinor: 3000),
        );
        await recurring.save(
          RecurringItem(
            itemId: itemId,
            revision: 'v2',
            timeZone: 'UTC',
            cardId: cardId,
            startDate: DateTime(2026, 12, 7),
            hour: 10,
            minute: 0,
          ),
        );
        await recurring.synchronize(arabic: true);
        expect((await recurring.pending()).single.amountMinor, 2000);
        expect(
          notifications.scheduled.every(
            (o) => o.revision == 'v2' && o.amountMinor == 3000,
          ),
          isTrue,
        );
        await recurring.resolve(due.id);
        expect(
          (await dependencies.transactionRepository.getTransactions(
            userId: user,
          )).singleWhere((t) => t.id == due.id).amountMinor,
          2000,
        );
      },
    );
  });
}
