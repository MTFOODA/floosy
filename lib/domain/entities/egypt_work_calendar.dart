/// Public calendar only. Dates from an unannounced year remain estimates.
class EgyptWorkCalendar {
  final Map<String, bool> holidays;
  final Set<int> years;
  final Set<int> verifiedYears;
  const EgyptWorkCalendar({
    this.holidays = const {},
    this.years = const {},
    this.verifiedYears = const {},
  });
  factory EgyptWorkCalendar.fromJson(Map<String, dynamic> value) {
    if (value['version'] != 1 ||
        value['country'] != 'EG' ||
        value['holidays'] is! List ||
        (value['holidays'] as List).length > 3000) {
      throw const FormatException('Invalid Egypt calendar');
    }
    final days = <String, bool>{};
    for (final row in value['holidays'] as List) {
      final key = row['date'] as String;
      final date = DateTime.tryParse(key);
      if (date == null ||
          date.year < 2020 ||
          date.year > 2100 ||
          key != dateKey(date)) {
        throw const FormatException('Invalid holiday date');
      }
      days[key] = row['confirmed'] == true;
    }
    final years = (value['years'] as List).cast<int>().toSet();
    return EgyptWorkCalendar(
      holidays: Map.unmodifiable(days),
      years: years,
      verifiedYears: years
          .where(
            (y) =>
                days.keys.any((k) => k.startsWith('$y-')) &&
                days.entries
                    .where((e) => e.key.startsWith('$y-'))
                    .every((e) => e.value),
          )
          .toSet(),
    );
  }
  static String dateKey(DateTime day) =>
      '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';
  bool isWorkingDay(DateTime day) =>
      day.weekday != DateTime.friday &&
      day.weekday != DateTime.saturday &&
      !holidays.containsKey(dateKey(day));
  DateTime previousWorkingDay(DateTime day) {
    var date = DateTime(day.year, day.month, day.day);
    for (var i = 0; i < 45; i++) {
      if (isWorkingDay(date)) return date;
      date = DateTime(date.year, date.month, date.day - 1);
    }
    throw StateError('Calendar has an invalid non-working interval');
  }

  bool isEstimate(DateTime from, DateTime through) {
    var day = DateTime(from.year, from.month, from.day);
    while (!day.isAfter(through)) {
      if (!verifiedYears.contains(day.year) ||
          holidays[dateKey(day)] == false) {
        return true;
      }
      day = DateTime(day.year, day.month, day.day + 1);
    }
    return false;
  }
}
