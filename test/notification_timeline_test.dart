import 'package:flutter_test/flutter_test.dart';
import 'package:floosy/domain/entities/notification_timeline.dart';
import 'package:floosy/domain/entities/recurring_item.dart';

ItemOccurrence entry(String id, DateTime due, {String status = 'pending'}) =>
    ItemOccurrence(
      id: id,
      userId: 'u',
      itemId: 'i',
      revision: 'v',
      name: 'Transport',
      currency: 'EGP',
      cardId: 'c',
      due: due,
      amountMinor: 2000,
      notificationId: 1,
      payWithCash: true,
      status: status,
    );
List<ItemOccurrence> flatten(NotificationGroup group) => [
  ...group.entries,
  for (final child in group.children) ...flatten(child),
];

void main() {
  test(
    'today stays open, prior days collapse, completed weeks and months nest without losing notifications',
    () {
      final entries = [
        entry('today-early', DateTime(2026, 12, 7, 8)),
        entry('today-late', DateTime(2026, 12, 7, 10), status: 'paid'),
        entry('yesterday', DateTime(2026, 12, 6, 8), status: 'skipped'),
        entry('week', DateTime(2026, 12, 3, 8)),
        entry('last-month', DateTime(2026, 11, 30, 8)),
        entry('last-year', DateTime(2025, 12, 7, 8)),
        entry('future', DateTime(2026, 12, 8, 8)),
      ];
      final groups = groupNotifications(
        entries,
        now: DateTime(2026, 12, 7, 12),
      );
      expect(groups.first.today, isTrue);
      expect(groups.first.entries.map((o) => o.id), [
        'today-late',
        'today-early',
      ]);
      expect(groups[1].kind, NotificationGroupKind.day);
      expect(groups[1].today, isFalse);
      expect(groups[2].kind, NotificationGroupKind.week);
      expect(groups[3].kind, NotificationGroupKind.month);
      expect(
        groups[3].children.single.children.single.entries.single.id,
        'last-month',
      );
      final ids = [
        for (final group in groups) ...flatten(group).map((o) => o.id),
      ];
      expect(ids.toSet().length, 6);
      expect(ids.length, 6);
      expect(ids, isNot(contains('future')));
      expect(groups.fold<int>(0, (n, g) => n + g.count), 6);
    },
  );
  test(
    'new month collapses the previous month even across a week boundary',
    () {
      final groups = groupNotifications([
        entry('past', DateTime(2026, 12, 31, 8)),
      ], now: DateTime(2027, 1, 1, 12));
      expect(groups.first.today, isTrue);
      expect(groups.first.count, 0);
      expect(groups.last.kind, NotificationGroupKind.month);
      expect(groups.last.start, DateTime(2026, 12));
    },
  );
  test(
    'week groups keep stable identities when another notification day is added',
    () {
      final a = entry('a', DateTime(2026, 12, 1, 8));
      final b = entry('b', DateTime(2026, 12, 2, 8));
      final first = groupNotifications([a], now: DateTime(2026, 12, 10));
      final second = groupNotifications([a, b], now: DateTime(2026, 12, 10));
      expect(first[1].id, second[1].id);
    },
  );
}
