import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:floosy/core/services/item_notification_service.dart';
import 'package:floosy/domain/entities/credit_repayment.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dexterous.com/flutter/local_notifications');
  final calls = <MethodCall>[];
  final pending = <int, String?>{};
  Map<String, dynamic>? launch;
  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    calls.clear();
    pending.clear();
    launch = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (call.method == 'periodicallyShowWithDuration') {
            final args = call.arguments as Map;
            pending[args['id'] as int] = args['payload'] as String?;
          }
          if (call.method == 'cancel') {
            pending.remove((call.arguments as Map)['id']);
          }
          return switch (call.method) {
            'initialize' || 'requestNotificationsPermission' => true,
            'pendingNotificationRequests' =>
              pending.entries
                  .map(
                    (e) => {
                      'id': e.key,
                      'title': 'Test',
                      'body': 'Test',
                      'payload': e.value,
                    },
                  )
                  .toList(),
            'getActiveNotifications' => [],
            'getNotificationAppLaunchDetails' =>
              launch ?? {'notificationLaunchedApp': false},
            _ => null,
          };
        });
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });
  CreditNotificationSpec reminder() => CreditNotificationSpec(
    id: 'credit-a',
    recordId: 'a',
    kind: 'reminder',
    title: 'Credit',
    body: 'Estimated deadline',
    intervalDays: 5,
    estimatedDue: DateTime(2027, 1, 12),
  );

  test(
    'every-five-day alarm remains scheduled without resetting on reload; sibling item reconciliation cannot cancel it',
    () async {
      final service = ItemNotificationService();
      await service.reconcileCredit([reminder()], arabic: true);
      final call =
          calls
                  .singleWhere(
                    (c) => c.method == 'periodicallyShowWithDuration',
                  )
                  .arguments
              as Map;
      final specifics = call['platformSpecifics'] as Map;
      expect(call['id'] as int, lessThan(0));
      expect(call['repeatIntervalMilliseconds'], 5 * 24 * 60 * 60 * 1000);
      expect(specifics['chronometerCountDown'], true);
      expect(specifics['onlyAlertOnce'], false);
      expect(
        ((specifics['actions'] as List).single as Map)['id'],
        'credit_paid',
      );
      await service.reconcileCredit([reminder()], arabic: true);
      expect(
        calls.where((c) => c.method == 'periodicallyShowWithDuration'),
        hasLength(1),
      );
      await service.reconcile([], arabic: true);
      expect(pending, hasLength(1));
      pending[123] = jsonEncode({'occurrence': 'item'});
      await service.reconcileCredit([], arabic: true);
      expect(pending.keys, [123]);
    },
  );
  test(
    'source debit question offers explicit review and No without a second financial mutation',
    () async {
      final service = ItemNotificationService();
      await service.reconcileCredit([
        const CreditNotificationSpec(
          id: 'question',
          recordId: 'debit',
          kind: 'question',
          title: 'Repayment?',
          body: 'Amount',
          notifyNow: true,
        ),
      ], arabic: false);
      final call =
          calls.singleWhere((c) => c.method == 'show').arguments as Map;
      final details = call['platformSpecifics'] as Map;
      final actions = (details['actions'] as List).cast<Map>();
      expect(actions.map((a) => a['id']), ['credit_yes', 'credit_no']);
      expect(actions.first['showsUserInterface'], true);
      expect(actions.last['showsUserInterface'], false);
      expect(jsonDecode(call['payload'] as String)['credit_tracking'], true);
      expect(
        calls.where((c) => c.method == 'periodicallyShowWithDuration'),
        isEmpty,
      );
    },
  );
  test(
    'cold-start credit action stays separate from recurring-item actions and is consumed once',
    () async {
      launch = {
        'notificationLaunchedApp': true,
        'notificationResponse': {
          'notificationId': -123,
          'notificationResponseType': 0,
          'actionId': 'credit_yes',
          'payload': jsonEncode({
            'credit_tracking': true,
            'record': 'debit',
            'kind': 'question',
          }),
        },
      };
      final service = ItemNotificationService();
      await service.reconcileCredit([], arabic: false);
      expect(service.takeLaunchAction(), isNull);
      final action = service.takeCreditLaunchAction()!;
      expect((action.recordId, action.action), ('debit', 'credit_yes'));
      expect(service.takeCreditLaunchAction(), isNull);
    },
  );
  test(
    'iOS notification budget reports overflow and exposes distinct credit action categories',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      IOSFlutterLocalNotificationsPlugin.registerWith();
      for (var id = 0; id < 64; id++) {
        pending[id] = '{}';
      }
      final service = ItemNotificationService();
      expect(await service.reconcileCredit([reminder()], arabic: false), true);
      expect(
        calls.where((c) => c.method == 'periodicallyShowWithDuration'),
        isEmpty,
      );
      final settings =
          calls.singleWhere((c) => c.method == 'initialize').arguments as Map;
      final categories = (settings['notificationCategories'] as List)
          .cast<Map>();
      final question = categories.singleWhere(
        (c) => c['identifier'] == 'credit_question_en',
      );
      expect(
        ((question['actions'] as List).first as Map)['identifier'],
        'credit_yes',
      );
      expect(pending, hasLength(64));
    },
  );
}
