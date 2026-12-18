import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../../domain/entities/egypt_work_calendar.dart';

class EgyptWorkCalendarService {
  final http.Client client;
  final DateTime Function() now;
  final void Function()? onChanged;
  DateTime? _lastAttempt;
  static final feed = Uri.parse(
    'https://raw.githubusercontent.com/MTFOODA/floosy/main/assets/data/egypt_work_calendar.json',
  );
  static const cacheKey = 'floosy_public_egypt_calendar_v1';
  static const checkedKey = 'floosy_public_egypt_calendar_checked_v1';
  EgyptWorkCalendar? _calendar;
  Future<EgyptWorkCalendar>? _loading;
  Future<void>? _refreshing;
  EgyptWorkCalendarService(
    this.client, {
    DateTime Function()? now,
    this.onChanged,
  }) : now = now ?? DateTime.now;
  Future<EgyptWorkCalendar> current() => _loading ??= _load();
  Future<EgyptWorkCalendar> _load() async {
    final local =
        jsonDecode(
              await rootBundle.loadString(
                'assets/data/egypt_work_calendar.json',
              ),
            )
            as Map<String, dynamic>;
    _calendar = EgyptWorkCalendar.fromJson(local);
    final prefs = await SharedPreferences.getInstance();
    try {
      final cached = prefs.getString(cacheKey);
      if (cached != null) {
        _calendar = EgyptWorkCalendar.fromJson(
          jsonDecode(cached) as Map<String, dynamic>,
        );
      }
    } catch (_) {
      /* Keep the bundled, validated calendar. */
    }
    unawaited(refresh());
    return _calendar!;
  }

  Future<void> refresh() =>
      _refreshing ??= _refresh().whenComplete(() => _refreshing = null);
  Future<void> _refresh() async {
    final prefs = await SharedPreferences.getInstance();
    final checked = DateTime.tryParse(prefs.getString(checkedKey) ?? '');
    if (checked != null &&
        now().difference(checked) < const Duration(hours: 24)) {
      return;
    }
    if (_lastAttempt != null &&
        now().difference(_lastAttempt!) < const Duration(minutes: 15)) {
      return;
    }
    _lastAttempt = now();
    // Only fetch a public country calendar. No bank, card, SMS or income data.
    try {
      final response = await client
          .get(feed)
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 200 || response.bodyBytes.length > 500000) {
        return;
      }
      final body = utf8.decode(response.bodyBytes);
      final value = EgyptWorkCalendar.fromJson(
        jsonDecode(body) as Map<String, dynamic>,
      );
      _calendar = value;
      final changed = prefs.getString(cacheKey) != body;
      await prefs.setString(cacheKey, body);
      await prefs.setString(checkedKey, now().toUtc().toIso8601String());
      if (changed) onChanged?.call();
    } catch (_) {
      /* Offline keeps the last valid calendar. */
    }
  }

  Future<EgyptWorkCalendar> latest() async {
    await current();
    unawaited(refresh());
    return _calendar!;
  }
}
