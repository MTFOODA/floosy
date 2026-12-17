import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:floosy/core/services/item_notification_service.dart';
import 'package:floosy/domain/entities/recurring_item.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dexterous.com/flutter/local_notifications');
  const imageCacheChannel = MethodChannel('floosy/notification_images');
  final calls = <MethodCall>[];
  Map<String, dynamic>? launch;
  late Directory thumbnails;
  setUp(() async {
    thumbnails = await Directory.systemTemp.createTemp(
      'floosy-thumbnail-test-',
    );
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    calls.clear();
    launch = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(imageCacheChannel, (call) async {
          calls.add(call);
          return 0;
        });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return switch (call.method) {
            'initialize' || 'requestNotificationsPermission' => true,
            'canScheduleExactNotifications' ||
            'requestExactAlarmsPermission' => false,
            'pendingNotificationRequests' => [],
            'getNotificationAppLaunchDetails' =>
              launch ?? {'notificationLaunchedApp': false},
            _ => null,
          };
        });
  });
  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(imageCacheChannel, null);
    final parent = Directory.systemTemp.absolute.path;
    if (!thumbnails.absolute.path.startsWith(
      '$parent${Platform.pathSeparator}floosy-thumbnail-test-',
    )) {
      throw StateError('Unexpected thumbnail test directory');
    }
    await thumbnails.delete(recursive: true);
  });
  test(
    'Android schedules three background actions with inline extra input and falls back when exact alarms are denied',
    () async {
      final service = ItemNotificationService(
        thumbnailDirectory: () async => thumbnails,
        resolveImage: (reference) async {
          expect(reference, 'vault-media:item-images/u/item');
          return 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
        },
      );
      expect(await service.requestPermission(), isTrue);
      await service.reconcile([
        ItemOccurrence(
          id: 'opaque-id',
          userId: 'u',
          itemId: 'item',
          revision: 'v',
          name: 'مواصلات',
          currency: 'EGP',
          cardId: 'card',
          due: DateTime.now().add(const Duration(days: 1)),
          amountMinor: 2000,
          notificationId: 12,
          payWithCash: true,
          imageUrl: 'vault-media:item-images/u/item',
        ),
      ], arabic: true);
      final arguments =
          calls.singleWhere((c) => c.method == 'zonedSchedule').arguments
              as Map;
      final details = arguments['platformSpecifics'] as Map;
      final actions = (details['actions'] as List).cast<Map>();
      expect(details['largeIcon'], isNotNull);
      expect(details['largeIcon'], isA<String>());
      expect(await File(details['largeIcon'] as String).exists(), isTrue);
      expect(actions.map((a) => a['id']), ['deduct', 'add', 'skip']);
      expect(actions.map((a) => a['title']), ['اخصم', 'أضيف', 'الغي']);
      expect(actions.every((a) => a['showsUserInterface'] == false), isTrue);
      expect(actions.every((a) => a['cancelNotification'] == false), isTrue);
      expect(
        (actions.singleWhere((a) => a['id'] == 'add')['inputs'] as List).length,
        1,
      );
      expect(details['scheduleMode'], 'inexactAllowWhileIdle');
      expect(jsonDecode(arguments['payload'] as String), {
        'occurrence': 'opaque-id',
      });
      expect(
        calls.any((c) => c.method == 'requestExactAlarmsPermission'),
        isTrue,
      );
    },
  );
  test(
    'sixty reminders share one thumbnail instead of persisting sixty copies of its bytes',
    () async {
      var reads = 0;
      final service = ItemNotificationService(
        thumbnailDirectory: () async => thumbnails,
        resolveImage: (_) async {
          reads++;
          return 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
        },
      );
      await service.reconcile([
        for (var index = 0; index < 60; index++)
          ItemOccurrence(
            id: 'occurrence-$index',
            userId: 'u',
            itemId: 'item',
            revision: 'v',
            name: 'Transport',
            currency: 'EGP',
            cardId: 'card',
            due: DateTime(2027, 1, index + 1),
            amountMinor: 2000,
            notificationId: index + 1,
            payWithCash: true,
            imageUrl: 'vault-media:photo',
          ),
      ], arabic: false);
      final scheduled = calls
          .where((c) => c.method == 'zonedSchedule')
          .map((c) => c.arguments as Map)
          .toList();
      expect(scheduled, hasLength(60));
      expect(reads, 1);
      final paths = scheduled
          .map((s) => (s['platformSpecifics'] as Map)['largeIcon'])
          .toSet();
      expect(paths, hasLength(1));
      expect(paths.single, isA<String>());
      expect(jsonEncode(scheduled).length, lessThan(200000));
      expect(
        Directory(
          '${thumbnails.path}/notification_thumbnails',
        ).listSync().length,
        1,
      );
    },
  );
  test(
    'Android compacts legacy embedded images before the native plugin can load the old alarm cache',
    () async {
      await ItemNotificationService().cancelAll();
      expect(calls.first.method, 'compactLegacyImages');
      expect(calls.indexWhere((c) => c.method == 'initialize'), greaterThan(0));
    },
  );
  test(
    'a failed image-cache repair still permits normal notification initialization',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(imageCacheChannel, (_) async {
            throw PlatformException(code: 'CACHE_REPAIR_FAILED');
          });
      await ItemNotificationService().cancelAll();
      expect(calls.any((c) => c.method == 'cancelAll'), isTrue);
    },
  );
  test(
    'a cold-start action is retained until the account is prepared and consumed once',
    () async {
      launch = {
        'notificationLaunchedApp': true,
        'notificationResponse': {
          'notificationId': 12,
          'notificationResponseType': 0,
          'actionId': '',
          'payload': jsonEncode({'occurrence': 'opaque-id'}),
        },
      };
      final service = ItemNotificationService();
      await service.cancelAll();
      final action = service.takeLaunchAction()!;
      expect((action.occurrenceId, action.action), ('opaque-id', 'open'));
      expect(service.takeLaunchAction(), isNull);
    },
  );
  test(
    'iOS actions use a background text input and do not request the app UI',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      IOSFlutterLocalNotificationsPlugin.registerWith();
      await ItemNotificationService().cancelAll();
      final init =
          calls.singleWhere((c) => c.method == 'initialize').arguments as Map;
      final categories = (init['notificationCategories'] as List).cast<Map>();
      for (final category in categories.where((c) => (c['identifier'] as String).startsWith('item_'))) {
        final actions = (category['actions'] as List).cast<Map>();
        expect(actions.map((a) => a['identifier']), ['deduct', 'add', 'skip']);
        expect(actions.every((a) => (a['options'] as List).isEmpty), isTrue);
        expect(
          actions.singleWhere((a) => a['identifier'] == 'add')['type'],
          'text',
        );
      }
      expect(init['dispatcher_handle'], isNotNull);
    },
  );
  test(
    'successful feedback shows the committed total and removes action buttons',
    () async {
      final o = ItemOccurrence(
        id: 'o',
        userId: 'u',
        itemId: 'i',
        revision: 'v',
        name: 'Transport',
        currency: 'EGP',
        cardId: 'c',
        due: DateTime.now(),
        amountMinor: 2000,
        notificationId: 12,
        payWithCash: true,
        status: 'paid',
        totalMinor: 2500,
        extraMinor: 500,
        resolvedAt: DateTime(2026, 12, 7, 9, 42),
      );
      await ItemNotificationService().showActionResult(12, o, arabic: false);
      final show =
          calls.singleWhere((c) => c.method == 'show').arguments as Map;
      expect(show['body'], 'Deducted 25 EGP · Action time: 09:42');
      expect((show['platformSpecifics'] as Map)['actions'], isEmpty);
    },
  );
}
