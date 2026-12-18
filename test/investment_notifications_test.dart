import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:floosy/core/services/item_notification_service.dart';
import 'package:floosy/domain/entities/investment.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dexterous.com/flutter/local_notifications');
  final pending = <int, String?>{}, calls = <MethodCall>[];
  Map<String, dynamic>? launch;
  var enabled = true;
  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    pending.clear();
    calls.clear();
    launch = null;
    enabled = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (call.method == 'zonedSchedule') {
            final args = call.arguments as Map;
            pending[args['id'] as int] = args['payload'] as String?;
          }
          if (call.method == 'cancel') {
            pending.remove((call.arguments as Map)['id']);
          }
          return switch (call.method) {
            'initialize' || 'requestNotificationsPermission' => true,
            'areNotificationsEnabled' => enabled,
            'getNotificationAppLaunchDetails' =>
              launch ?? {'notificationLaunchedApp': false},
            'pendingNotificationRequests' =>
              pending.entries
                  .map(
                    (e) => {
                      'id': e.key,
                      'title': '',
                      'body': '',
                      'payload': e.value,
                    },
                  )
                  .toList(),
            'getActiveNotifications' => [],
            _ => null,
          };
        });
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });
  InvestmentNotice notice(
    String id,
    DateTime due, {
    InvestmentNoticeKind kind = InvestmentNoticeKind.payout,
    bool notified = false,
  }) => InvestmentNotice(
    InvestmentReturn(
      id: id,
      planId: 'plan',
      revision: 'r',
      cardId: 'card',
      name: 'Certificate',
      nameAr: 'شهادة',
      due: due,
      amountMinor: kind == InvestmentNoticeKind.payout ? 100000 : 0,
      notified: notified,
    ),
    '1234',
    kind: kind,
    milestoneDate: kind == InvestmentNoticeKind.payout
        ? null
        : due.add(const Duration(days: 7)),
  );
  test(
    'investment reminders have their own namespace and sibling reconciliation preserves them',
    () async {
      final service = ItemNotificationService(),
          due = DateTime.now().add(const Duration(days: 20));
      await service.reconcileInvestments([notice('return', due)], arabic: true);
      final id = pending.keys.single;
      expect(id, lessThanOrEqualTo(investmentNotificationCeiling));
      final scheduled =
          calls.singleWhere((c) => c.method == 'zonedSchedule').arguments
              as Map;
      expect(
        jsonDecode(scheduled['payload'] as String)['investment'],
        'return',
      );
      final details = scheduled['platformSpecifics'] as Map;
      expect(details['actions'], anyOf(isNull, isEmpty));
      await service.reconcileInvestments([notice('return', due)], arabic: true);
      expect(calls.where((c) => c.method == 'zonedSchedule'), hasLength(1));
      await service.reconcile([], arabic: true);
      await service.reconcileCredit([], arabic: true);
      expect(pending.containsKey(id), true);
      pending[1900000000] = 'legacy item';
      pending[-123] = 'credit';
      await service.cancelInvestmentNotifications();
      expect(pending.keys.toSet(), {1900000000, -123});
    },
  );
  test(
    'iOS shares its pending budget across item, credit, maturity and early redemption reminders',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      IOSFlutterLocalNotificationsPlugin.registerWith();
      for (var i = 0; i < 63; i++) {
        pending[i] = 'item';
      }
      final service = ItemNotificationService(),
          due = DateTime.now().add(const Duration(days: 10));
      final result = await service.reconcileInvestments([
        notice('return', due),
        notice(
          'maturity',
          due.add(const Duration(days: 1)),
          kind: InvestmentNoticeKind.maturity,
        ),
        notice(
          'break',
          due.add(const Duration(days: 2)),
          kind: InvestmentNoticeKind.breakAvailable,
        ),
      ], arabic: false);
      expect(result.limited, true);
      expect(result.accepted, {'return'});
      expect(pending, hasLength(64));
      await service.reconcileCredit([], arabic: false);
      expect(pending, hasLength(64));
    },
  );
  test(
    'only the latest overdue payout alerts while maturity and break eligibility remain separate',
    () async {
      final service = ItemNotificationService(), clock = DateTime.now();
      await service.reconcileInvestments([
        notice('old', clock.subtract(const Duration(days: 60))),
        notice('latest', clock.subtract(const Duration(days: 1))),
        notice(
          'maturity',
          clock.subtract(const Duration(hours: 2)),
          kind: InvestmentNoticeKind.maturity,
        ),
        notice(
          'break',
          clock.subtract(const Duration(hours: 3)),
          kind: InvestmentNoticeKind.breakAvailable,
        ),
      ], arabic: true);
      final alerts = calls
          .where((c) => c.method == 'show')
          .map((c) => c.arguments as Map)
          .toList();
      expect(alerts, hasLength(3));
      expect(
        alerts
            .map((a) => jsonDecode(a['payload'] as String)['investment'])
            .toSet(),
        {'latest', 'maturity', 'break'},
      );
      expect(alerts.any((a) => (a['title'] as String).contains('الكسر')), true);
    },
  );
  test(
    'a denied notification is not marked delivered and can alert after enabling permission',
    () async {
      final service = ItemNotificationService();
      final value = notice(
        'due',
        DateTime.now().subtract(const Duration(days: 1)),
      );
      final future = notice(
        'future',
        DateTime.now().add(const Duration(days: 2)),
      );
      enabled = false;
      final denied = await service.reconcileInvestments([
        value,
        future,
      ], arabic: false);
      expect(denied.limited, isTrue);
      expect(denied.accepted, isEmpty);
      expect(calls.where((c) => c.method == 'show'), isEmpty);
      enabled = true;
      final granted = await service.reconcileInvestments([
        value,
        future,
      ], arabic: false);
      expect(granted.accepted, {'due', 'future'});
      expect(calls.where((c) => c.method == 'show'), hasLength(1));
      expect(calls.where((c) => c.method == 'zonedSchedule'), hasLength(1));
    },
  );
  test(
    'cold-start investment tap opens foreground review rather than an item deduction',
    () async {
      launch = {
        'notificationLaunchedApp': true,
        'notificationResponse': {
          'notificationId': -1000000001,
          'notificationResponseType': 0,
          'payload': jsonEncode({'investment': 'return'}),
        },
      };
      final service = ItemNotificationService();
      await service.reconcileInvestments([], arabic: false);
      final action = service.takeLaunchAction();
      expect(action?.action, 'investment');
      expect(action?.occurrenceId, 'return');
      expect(service.takeLaunchAction(), isNull);
      expect(
        calls.where((c) => c.method == 'show' || c.method == 'zonedSchedule'),
        isEmpty,
      );
    },
  );
}
