import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:path_provider/path_provider.dart';
import 'package:intl/intl.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import '../../domain/entities/recurring_item.dart';
import '../utils/money_formatter.dart';
import 'item_notification_background.dart';

abstract interface class ItemNotifications {
  Stream<ItemNotificationAction> get actions;
  ItemNotificationAction? takeLaunchAction();
  Future<String> deviceTimeZone();
  Future<bool> requestPermission();
  Future<void> reconcile(
    List<ItemOccurrence> occurrences, {
    required bool arabic,
  });
  Future<void> cancel(int id);
  Future<void> cancelAll();
}

/// Bodies open the inbox; buttons and inline replies use the OS background callback.
class ItemNotificationService implements ItemNotifications {
  final Future<String?> Function(String reference)? resolveImage;
  final Future<Directory> Function() thumbnailDirectory;
  ItemNotificationService({
    this.resolveImage,
    Future<Directory> Function()? thumbnailDirectory,
  }) : thumbnailDirectory = thumbnailDirectory ?? getTemporaryDirectory;
  final Map<String, Future<String?>> _thumbnails = {};
  final _plugin = FlutterLocalNotificationsPlugin();
  final _actions = StreamController<ItemNotificationAction>.broadcast();
  Future<void>? _initializing;
  ItemNotificationAction? _launch;
  bool? _lastArabic;
  bool get _supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);
  @override
  Stream<ItemNotificationAction> get actions => _actions.stream;
  @override
  ItemNotificationAction? takeLaunchAction() {
    final value = _launch;
    _launch = null;
    return value;
  }

  void _response(NotificationResponse response, {bool launch = false}) {
    try {
      final payload = jsonDecode(response.payload ?? '') as Map;
      final action = ItemNotificationAction(
        payload['occurrence'] as String,
        response.actionId?.isNotEmpty == true ? response.actionId! : 'open',
      );
      if (launch) {
        _launch = action;
      } else {
        _actions.add(action);
      }
    } catch (_) {
      /* Ignore obsolete or unrelated notifications. */
    }
  }

  Future<void> _initialize() => _initializing ??= () async {
    tzdata.initializeTimeZones();
    if (!_supported) return;
    if (defaultTargetPlatform == TargetPlatform.android) {
      try {
        await const MethodChannel(
          'floosy/notification_images',
        ).invokeMethod<int>('compactLegacyImages');
      } on MissingPluginException {
        // Headless engines do not have the Activity's migration bridge.
      } on PlatformException {
        // Preserve the original cache and let the plugin reconcile it normally.
      }
    }
    await _plugin.initialize(
      InitializationSettings(
        android: const AndroidInitializationSettings('ic_stat_floosy'),
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
          notificationCategories: [
            for (final ar in [true, false])
              DarwinNotificationCategory(
                ar ? 'item_ar' : 'item_en',
                actions: [
                  DarwinNotificationAction.plain(
                    'deduct',
                    ar ? 'اخصم' : 'Deduct',
                  ),
                  DarwinNotificationAction.text(
                    'add',
                    ar ? 'أضيف' : 'Add extra',
                    buttonTitle: ar ? 'اخصم' : 'Deduct',
                    placeholder: ar
                        ? 'الزيادة للمرة دي فقط'
                        : 'Extra amount this time',
                  ),
                  DarwinNotificationAction.plain('skip', ar ? 'الغي' : 'Skip'),
                ],
              ),
          ],
        ),
      ),
      onDidReceiveNotificationResponse: _response,
      onDidReceiveBackgroundNotificationResponse: itemNotificationBackground,
    );
    final launch = await _plugin.getNotificationAppLaunchDetails();
    if (launch?.didNotificationLaunchApp == true &&
        launch?.notificationResponse != null) {
      _response(launch!.notificationResponse!, launch: true);
    }
  }();

  @override
  Future<String> deviceTimeZone() async {
    await _initialize();
    return (await FlutterTimezone.getLocalTimezone()).identifier;
  }

  @override
  Future<bool> requestPermission() async {
    await _initialize();
    if (!_supported) return false;
    if (defaultTargetPlatform == TargetPlatform.android) {
      final android = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()!;
      final granted = await android.requestNotificationsPermission() ?? false;
      if (granted && await android.canScheduleExactNotifications() != true) {
        await android.requestExactAlarmsPermission();
      }
      return granted;
    }
    return await _plugin
            .resolvePlatformSpecificImplementation<
              IOSFlutterLocalNotificationsPlugin
            >()!
            .requestPermissions(alert: true, badge: true, sound: true) ??
        false;
  }

  List<AndroidNotificationAction> _androidActions(bool ar) => [
    AndroidNotificationAction(
      'deduct',
      ar ? 'اخصم' : 'Deduct',
      cancelNotification: false,
    ),
    AndroidNotificationAction(
      'add',
      ar ? 'أضيف' : 'Add extra',
      cancelNotification: false,
      inputs: [
        AndroidNotificationActionInput(
          label: ar ? 'الزيادة للمرة دي فقط' : 'Extra amount this time',
        ),
      ],
    ),
    AndroidNotificationAction(
      'skip',
      ar ? 'الغي' : 'Skip',
      cancelNotification: false,
    ),
  ];

  Future<String?> _thumbnail(String reference) =>
      _thumbnails.putIfAbsent(reference, () async {
        try {
          final data = await resolveImage?.call(reference);
          if (data?.startsWith('data:image/') != true) return null;
          final bytes = await compute(
            base64Decode,
            data!.substring(data.indexOf(',') + 1),
          );
          final digest = sha256.convert(bytes).toString();
          final directory = Directory(
            '${(await thumbnailDirectory()).path}/notification_thumbnails',
          );
          await directory.create(recursive: true);
          final file = File('${directory.path}/$digest.png');
          if (await file.exists()) return file.path;
          final codec = await ui.instantiateImageCodec(
            bytes,
            targetWidth: 192,
            targetHeight: 192,
            allowUpscaling: false,
          );
          try {
            final frame = await codec.getNextFrame();
            try {
              final thumbnail = await frame.image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              if (thumbnail == null) return null;
              await file.writeAsBytes(
                thumbnail.buffer.asUint8List(),
                flush: true,
              );
            } finally {
              frame.image.dispose();
            }
          } finally {
            codec.dispose();
          }
          return file.path;
        } catch (_) {
          return null;
        }
      });

  Future<NotificationDetails> _details(
    bool ar, {
    bool actionable = true,
    bool feedback = false,
    ItemOccurrence? occurrence,
  }) async {
    final reference = occurrence?.imageUrl;
    final thumbnail = reference == null ? null : await _thumbnail(reference);
    return NotificationDetails(
      android: AndroidNotificationDetails(
        'recurring_items',
        'Recurring items',
        channelDescription: 'Scheduled item payment reminders',
        icon: 'ic_stat_floosy',
        importance: feedback ? Importance.defaultImportance : Importance.high,
        priority: feedback ? Priority.defaultPriority : Priority.high,
        visibility: NotificationVisibility.private,
        // Persist a shared path, never repeat the bitmap bytes in every alarm.
        largeIcon: thumbnail == null ? null : FilePathAndroidBitmap(thumbnail),
        onlyAlertOnce: feedback,
        playSound: !feedback,
        enableVibration: !feedback,
        actions: actionable ? _androidActions(ar) : const [],
      ),
      iOS: DarwinNotificationDetails(
        presentSound: !feedback,
        attachments: thumbnail == null
            ? null
            : [DarwinNotificationAttachment(thumbnail)],
        categoryIdentifier: actionable ? (ar ? 'item_ar' : 'item_en') : null,
      ),
    );
  }

  @override
  Future<void> reconcile(
    List<ItemOccurrence> occurrences, {
    required bool arabic,
  }) async {
    await _initialize();
    if (!_supported) return;
    _thumbnails.clear();
    final pending = await _plugin.pendingNotificationRequests();
    final desired = {for (final o in occurrences) o.notificationId};
    for (final request in pending) {
      if (!desired.contains(request.id)) await _plugin.cancel(request.id);
    }
    final existing = pending.map((e) => e.id).toSet();
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    final exact = await android?.canScheduleExactNotifications() == true;
    for (final o in occurrences) {
      if (existing.contains(o.notificationId) && _lastArabic == arabic) {
        continue;
      }
      await _plugin.zonedSchedule(
        o.notificationId,
        o.displayName(arabic),
        '${formatMoney(o.amountMinor, symbol: o.currency)} — ${arabic ? 'اخصم أو زوّد للمرة دي أو تخطّاها' : 'Deduct, add extra once, or skip'}',
        tz.TZDateTime.from(o.due, tz.UTC),
        await _details(arabic, occurrence: o),
        androidScheduleMode: exact
            ? AndroidScheduleMode.exactAllowWhileIdle
            : AndroidScheduleMode.inexactAllowWhileIdle,
        payload: jsonEncode({'occurrence': o.id}),
      );
    }
    _lastArabic = arabic;
  }

  Future<void> showActionResult(
    int? id,
    ItemOccurrence? occurrence, {
    required bool arabic,
    bool unavailable = false,
    String? error,
  }) async {
    await _initialize();
    if (!_supported || (id == null && occurrence == null)) return;
    final pending = occurrence?.status == 'pending' && !unavailable;
    final String body;
    if (unavailable) {
      body = arabic
          ? 'التنبيه لم يعد متاحًا لهذا الحساب'
          : 'Reminder no longer available for this account';
    } else if (error == 'invalid_extra') {
      body = arabic
          ? 'اكتب مبلغ إضافي صحيح أكبر من صفر'
          : 'Enter a positive extra amount';
    } else if (error != null && pending) {
      body = arabic
          ? 'تعذّر الخصم. راجع رصيد الكاش أو حاول تاني.'
          : 'Payment failed. Check pocket cash or retry.';
    } else if (occurrence?.status == 'paid') {
      body =
          '${arabic ? 'تم خصم' : 'Deducted'} ${formatMoney(occurrence!.totalMinor ?? occurrence.amountMinor, symbol: occurrence.currency)}';
    } else if (occurrence?.status == 'skipped') {
      body = arabic ? 'تم تخطّي المرة دي' : 'This occurrence was skipped';
    } else {
      body = arabic ? 'التنبيه متوقف' : 'Reminder is paused';
    }
    final actionTime = occurrence?.resolvedAt;
    final message = actionTime == null || unavailable
        ? body
        : '$body · ${arabic ? 'وقت الاختيار' : 'Action time'}: ${DateFormat.Hm().format(actionTime.toLocal())}';
    await _plugin.show(
      occurrence?.notificationId ?? id!,
      unavailable ? 'Floosy' : occurrence?.displayName(arabic) ?? 'Floosy',
      message,
      await _details(
        arabic,
        actionable: pending,
        feedback: true,
        occurrence: unavailable ? null : occurrence,
      ),
      payload: occurrence == null || unavailable
          ? null
          : jsonEncode({'occurrence': occurrence.id}),
    );
  }

  @override
  Future<void> cancel(int id) async {
    await _initialize();
    if (_supported) await _plugin.cancel(id);
  }

  @override
  Future<void> cancelAll() async {
    await _initialize();
    if (_supported) await _plugin.cancelAll();
  }
}
