import 'package:hijri/hijri_calendar.dart';
import 'package:timezone/timezone.dart' as tz;

enum ItemRepeat { weekdays, monthly, quarterly, yearly }

enum ItemCalendar { gregorian, hijri }

class ItemCalendarRangeException implements Exception {}

/// The start date is a wall-clock date in [timeZone], not a UTC instant.
/// Month/year calculations always use the original day to avoid month-end drift.
class RecurringItem {
  factory RecurringItem.cardAssignment(String itemId, String cardId) =>
      RecurringItem(
        itemId: itemId,
        cardId: cardId,
        revision: 'item-card-$itemId',
        timeZone: 'UTC',
        startDate: DateTime(2000, 1, 1),
        hour: 8,
        minute: 0,
        enabled: false,
      );
  final String itemId, revision, timeZone, cardId;
  final DateTime startDate;
  final int hour, minute;
  final ItemRepeat repeat;
  final ItemCalendar calendar;
  final Set<int> weekdays;
  final bool payWithCash;
  final bool enabled;
  final DateTime? mutedUntil;

  const RecurringItem({
    required this.itemId,
    required this.revision,
    required this.timeZone,
    required this.cardId,
    required this.startDate,
    required this.hour,
    required this.minute,
    this.repeat = ItemRepeat.weekdays,
    this.calendar = ItemCalendar.gregorian,
    this.weekdays = const {1, 2, 3, 4, 5, 6, 7},
    this.payWithCash = true,
    this.enabled = true,
    this.mutedUntil,
  });

  void validate() {
    if (itemId.isEmpty ||
        revision.isEmpty ||
        (enabled && cardId.isEmpty) ||
        hour < 0 ||
        hour > 23 ||
        minute < 0 ||
        minute > 59 ||
        (enabled &&
            repeat == ItemRepeat.weekdays &&
            (weekdays.isEmpty || weekdays.any((d) => d < 1 || d > 7)))) {
      throw ArgumentError('Invalid recurring item schedule');
    }
    tz.getLocation(timeZone);
  }

  bool isMuted(DateTime now) => mutedUntil?.isAfter(now) ?? false;

  bool suppresses(DateTime due) {
    final until = mutedUntil;
    if (until == null) return false;
    final location = tz.getLocation(timeZone);
    final end = tz.TZDateTime.from(until, location);
    final start = tz.TZDateTime(location, end.year, end.month, end.day - 1);
    return !due.isBefore(start) && due.isBefore(until);
  }

  DateTime nextAfter(DateTime after) {
    validate();
    final location = tz.getLocation(timeZone);
    final local = tz.TZDateTime.from(after, location);
    if (repeat == ItemRepeat.weekdays) {
      var day = DateTime(local.year, local.month, local.day);
      final start = DateTime(startDate.year, startDate.month, startDate.day);
      if (day.isBefore(start)) day = start;
      for (var i = 0; i < 8; i++) {
        final candidate = tz.TZDateTime(
          location,
          day.year,
          day.month,
          day.day,
          hour,
          minute,
        );
        if (weekdays.contains(day.weekday) && candidate.isAfter(after)) {
          return candidate.toUtc();
        }
        day = DateTime(day.year, day.month, day.day + 1);
      }
      throw StateError('No matching weekday');
    }
    final step = switch (repeat) {
      ItemRepeat.quarterly => 3,
      ItemRepeat.yearly => 12,
      _ => 1,
    };
    final hijri = calendar == ItemCalendar.hijri
        ? HijriCalendar.fromDate(startDate)
        : null;
    final year = hijri?.hYear ?? startDate.year;
    final month = hijri?.hMonth ?? startDate.month;
    final day = hijri?.hDay ?? startDate.day;
    // Bounded by the supported Umm al-Qura range. Current schedules can span decades.
    for (var index = 0; index < 1200; index++) {
      final absolute = year * 12 + month - 1 + index * step;
      final y = absolute ~/ 12;
      final m = absolute % 12 + 1;
      DateTime date;
      if (hijri != null) {
        if (y > 1499) throw ItemCalendarRangeException();
        final first = hijri.hijriToGregorian(y, m, 1);
        final length = HijriCalendar.fromDate(first).lengthOfMonth;
        date = hijri.hijriToGregorian(y, m, day.clamp(1, length));
      } else {
        date = DateTime(y, m, day.clamp(1, DateTime(y, m + 1, 0).day));
      }
      final candidate = tz.TZDateTime(
        location,
        date.year,
        date.month,
        date.day,
        hour,
        minute,
      );
      if (candidate.isAfter(after)) return candidate.toUtc();
    }
    throw StateError('Schedule is outside the supported calendar range');
  }

  Map<String, dynamic> toJson() => {
    'id': itemId,
    'revision': revision,
    'time_zone': timeZone,
    'card_id': cardId,
    'start_date': startDate.toIso8601String(),
    'hour': hour,
    'minute': minute,
    'repeat': repeat.name,
    'calendar': calendar.name,
    'weekdays': weekdays.toList()..sort(),
    'pay_with_cash': payWithCash,
    'enabled': enabled,
    'muted_until': mutedUntil?.toUtc().toIso8601String(),
  };

  factory RecurringItem.fromJson(Map<String, dynamic> json) => RecurringItem(
    itemId: json['id'] as String,
    revision: json['revision'] as String,
    timeZone: json['time_zone'] as String,
    cardId: json['card_id'] as String,
    startDate: DateTime.parse(json['start_date'] as String),
    hour: json['hour'] as int,
    minute: json['minute'] as int,
    repeat: ItemRepeat.values.byName(json['repeat'] as String),
    calendar: ItemCalendar.values.byName(json['calendar'] as String),
    weekdays: (json['weekdays'] as List).cast<int>().toSet(),
    payWithCash: json['pay_with_cash'] != false,
    enabled: json['enabled'] != false,
    mutedUntil: DateTime.tryParse(json['muted_until']?.toString() ?? ''),
  );
}

class ItemOccurrence {
  final String id, userId, itemId, revision, name, currency, cardId;
  final DateTime due;
  final int amountMinor, notificationId;
  final bool payWithCash;
  final String status;
  final int? totalMinor, extraMinor;
  final DateTime? resolvedAt;
  final String? actionError;
  final String? imageUrl;
  final String? supersededBy;
  final String? nameEn, nameAr;
  String displayName(bool arabic) =>
      (arabic ? nameAr ?? nameEn : nameEn) ?? name;
  String get slot => '$userId|$itemId|${due.toUtc().toIso8601String()}';
  const ItemOccurrence({
    required this.id,
    required this.userId,
    required this.itemId,
    required this.revision,
    required this.name,
    required this.currency,
    required this.cardId,
    required this.due,
    required this.amountMinor,
    required this.notificationId,
    required this.payWithCash,
    this.status = 'pending',
    this.totalMinor,
    this.extraMinor,
    this.resolvedAt,
    this.actionError,
    this.imageUrl,
    this.supersededBy,
    this.nameEn,
    this.nameAr,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'user_id': userId,
    'item_id': itemId,
    'revision': revision,
    'name': name,
    'currency': currency,
    'card_id': cardId,
    'due': due.toUtc().toIso8601String(),
    'amount_minor': amountMinor,
    'notification_id': notificationId,
    'pay_with_cash': payWithCash,
    'status': status,
    'total_minor': totalMinor,
    'extra_minor': extraMinor,
    'resolved_at': resolvedAt?.toUtc().toIso8601String(),
    'action_error': actionError,
    'image_url': imageUrl,
    'superseded_by': supersededBy,
    'name_en': nameEn,
    'name_ar': nameAr,
  };
  factory ItemOccurrence.fromJson(Map<String, dynamic> j) => ItemOccurrence(
    id: j['id'] as String,
    userId: j['user_id'] as String,
    itemId: j['item_id'] as String,
    revision: j['revision'] as String,
    name: j['name'] as String,
    currency: j['currency'] as String,
    cardId: j['card_id'] as String,
    due: DateTime.parse(j['due'] as String),
    amountMinor: j['amount_minor'] as int,
    notificationId: j['notification_id'] as int,
    payWithCash: j['pay_with_cash'] as bool,
    status: j['status'] as String,
    totalMinor: j['total_minor'] as int?,
    extraMinor: j['extra_minor'] as int?,
    resolvedAt: DateTime.tryParse(j['resolved_at']?.toString() ?? ''),
    actionError: j['action_error'] as String?,
    imageUrl: j['image_url'] as String?,
    supersededBy: j['superseded_by'] as String?,
    nameEn: j['name_en'] as String?,
    nameAr: j['name_ar'] as String?,
  );
}

/// Actions change the card's contents, never its position in the inbox.
int compareNotificationOrder(ItemOccurrence a, ItemOccurrence b) {
  final due = b.due.compareTo(a.due);
  return due != 0 ? due : a.id.compareTo(b.id);
}

class ItemNotificationAction {
  final String occurrenceId, action;
  const ItemNotificationAction(this.occurrenceId, this.action);
}
