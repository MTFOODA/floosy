import 'recurring_item.dart';

enum NotificationGroupKind { day, week, month }

class NotificationGroup {
  final String id;
  final NotificationGroupKind kind;
  final DateTime start, end;
  final bool today;
  final List<ItemOccurrence> entries;
  final List<NotificationGroup> children;
  const NotificationGroup({
    required this.id,
    required this.kind,
    required this.start,
    required this.end,
    this.today = false,
    this.entries = const [],
    this.children = const [],
  });
  int get count =>
      entries.length + children.fold<int>(0, (n, child) => n + child.count);
  bool contains(String occurrenceId) =>
      entries.any((o) => o.id == occurrenceId) ||
      children.any((g) => g.contains(occurrenceId));
}

DateTime notificationDay(DateTime date) =>
    DateTime(date.year, date.month, date.day);
String _dateId(DateTime date) => '${date.year}-${date.month}-${date.day}';

/// Current day stays expanded. Older days in this week, completed weeks in this
/// month, and completed months collapse progressively without losing any rows.
List<NotificationGroup> groupNotifications(
  List<ItemOccurrence> entries, {
  required DateTime now,
  int firstWeekday = DateTime.saturday,
}) {
  final today = notificationDay(now);
  final weekStart = DateTime(
    today.year,
    today.month,
    today.day - (today.weekday - firstWeekday + 7) % 7,
  );
  final monthStart = DateTime(today.year, today.month);
  final days = <DateTime, List<ItemOccurrence>>{};
  for (final entry in entries) {
    if (entry.due.isAfter(now)) continue;
    final day = notificationDay(entry.due.toLocal());
    days.putIfAbsent(day, () => []).add(entry);
  }
  NotificationGroup dayGroup(DateTime day) {
    final values = days[day]!..sort(compareNotificationOrder);
    return NotificationGroup(
      id: 'day-${_dateId(day)}',
      kind: NotificationGroupKind.day,
      start: day,
      end: day,
      today: day == today,
      entries: values,
    );
  }

  List<NotificationGroup> weeks(List<DateTime> values) {
    final groups = <DateTime, List<NotificationGroup>>{};
    for (final day in values) {
      final start = DateTime(
        day.year,
        day.month,
        day.day - (day.weekday - firstWeekday + 7) % 7,
      );
      groups.putIfAbsent(start, () => []).add(dayGroup(day));
    }
    return [
      for (final start in groups.keys.toList()..sort((a, b) => b.compareTo(a)))
        NotificationGroup(
          id: 'week-${values.first.year}-${values.first.month}-${_dateId(start)}',
          kind: NotificationGroupKind.week,
          start: start,
          end: DateTime(start.year, start.month, start.day + 6),
          children: groups[start]!,
        ),
    ];
  }

  final ordered = days.keys.toList()..sort((a, b) => b.compareTo(a));
  final result = <NotificationGroup>[];
  result.addAll(
    ordered
        .where((d) => !d.isBefore(weekStart) && !d.isBefore(monthStart))
        .map(dayGroup),
  );
  result.addAll(
    weeks(
      ordered
          .where((d) => !d.isBefore(monthStart) && d.isBefore(weekStart))
          .toList(),
    ),
  );
  final months = <DateTime, List<DateTime>>{};
  for (final day in ordered.where((d) => d.isBefore(monthStart))) {
    months.putIfAbsent(DateTime(day.year, day.month), () => []).add(day);
  }
  for (final month in months.keys.toList()..sort((a, b) => b.compareTo(a))) {
    result.add(
      NotificationGroup(
        id: 'month-${_dateId(month)}',
        kind: NotificationGroupKind.month,
        start: month,
        end: DateTime(month.year, month.month + 1, 0),
        children: weeks(months[month]!),
      ),
    );
  }
  // Always provide today's inbox, even when it is empty.
  if (!result.any((group) => group.today)) {
    result.insert(
      0,
      NotificationGroup(
        id: 'day-${_dateId(today)}',
        kind: NotificationGroupKind.day,
        start: today,
        end: today,
        today: true,
      ),
    );
  }
  return result;
}
