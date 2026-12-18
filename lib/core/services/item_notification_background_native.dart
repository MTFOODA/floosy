import 'dart:convert';
import 'dart:ui';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import '../../app/composition_root.dart';
import '../../data/local/database/notification_database.dart';
import '../../data/services/notification_session_store.dart';
import '../../data/services/item_notification_action_processor.dart';
import 'item_notification_service.dart';

const notificationChangesPort = 'floosy_notification_changes';

class _OfflineNotificationClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async =>
      throw StateError('Notification actions operate on the local vault only');
}

/// Registered by the OS plugin; must survive release tree shaking. This opens
/// no Activity, login page or biometric prompt and never starts SMS imports.
@pragma('vm:entry-point')
void itemNotificationBackground(NotificationResponse response) async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  tzdata.initializeTimeZones();
  final database = openNotificationDatabase();
  SupabaseClient? client;
  AppDependencies? actionDependencies;
  final notifications = ItemNotificationService(
    resolveImage: (reference) async =>
        actionDependencies?.itemImageService.resolveImage(reference),
  );
  var arabic = true;
  try {
    final payload = jsonDecode(response.payload ?? '') as Map;
    // Investment deposits always open a foreground review; no headless credit.
    if (payload['investment'] != null) return;
    final creditAction = payload['credit_tracking'] == true;
    final id =
        (creditAction ? payload['record'] : payload['occurrence']) as String;
    final session = NotificationSessionStore(database);
    final user = await session.activeUser();
    if (user == null) {
      await notifications.showActionResult(
        response.id,
        null,
        arabic: arabic,
        unavailable: true,
      );
      return;
    }
    // Reuse the existing local ledger composition without initializing Auth or
    // granting any network access. All repositories below are device adapters.
    client = SupabaseClient(
      'https://local.invalid',
      'local-only',
      httpClient: _OfflineNotificationClient(),
    );
    final dependencies = AppDependencies(client: client, database: database)
      ..currentUserId = () => user;
    actionDependencies = dependencies;
    arabic =
        (await dependencies.preferences.read('floosy_language_code') ?? 'ar') ==
        'ar';
    if (creditAction) {
      if (response.actionId == 'credit_paid') {
        await dependencies.creditRepayments.acknowledge(user, id);
      } else if (response.actionId == 'credit_no') {
        await dependencies.creditRepayments.decline(user, id);
      }
      if (await session.activeUser() != user) return;
      await dependencies.creditRepayments.synchronize(user, arabic: arabic);
      IsolateNameServer.lookupPortByName(notificationChangesPort)?.send(true);
      return;
    }
    final repository = dependencies.recurringItems;
    try {
      final occurrence = await ItemNotificationActionProcessor(repository)(
        id,
        response.actionId ?? '',
        input: response.input,
      );
      final stillAuthorized = await session.activeUser() == user;
      await notifications.showActionResult(
        response.id,
        stillAuthorized ? occurrence : null,
        arabic: arabic,
        unavailable: !stillAuthorized,
      );
    } catch (error) {
      if (await session.activeUser() != user) {
        await notifications.showActionResult(
          response.id,
          null,
          arabic: arabic,
          unavailable: true,
        );
        return;
      }
      final code = error is FormatException
          ? 'invalid_extra'
          : 'payment_failed';
      try {
        await repository.recordActionError(id, code);
      } catch (_) {}
      final occurrence = await repository.occurrence(id);
      await notifications.showActionResult(
        response.id,
        occurrence,
        arabic: arabic,
        unavailable: occurrence == null,
        error: code,
      );
    }
    if (await session.activeUser() != user) {
      if (response.id != null) await notifications.cancel(response.id!);
      return;
    }
    // Replenish reminders even if the app was terminated; retain the committed
    // action result if scheduling is temporarily unavailable.
    try {
      await database.transaction(() async {
        await session.authorize(user);
        await repository.synchronize(arabic: arabic);
      });
    } catch (_) {}
    IsolateNameServer.lookupPortByName(notificationChangesPort)?.send(true);
  } catch (_) {
    // The vault can be unavailable before the first device unlock after reboot.
    // Keep the original notification for a retry; never create a replacement DB.
  } finally {
    await database.close();
    await client?.dispose();
  }
}
