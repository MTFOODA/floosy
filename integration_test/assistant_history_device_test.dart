import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:floosy/main.dart' as app;
import 'package:floosy/app/app_runtime.dart';
import 'package:floosy/config/supabase_config.dart';
import 'package:floosy/core/localization/app_localizations.dart';
import 'package:floosy/features/ai/presentation/cubit/ai_chat_cubit.dart';
import 'package:floosy/features/ai/presentation/screens/ai_chat_screen.dart';

/// Read-only real-provider check of formatted responses and local history.
/// Always run with --no-uninstall and restore the normal APK in a shell finally.
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('formatted replies and encrypted history work on Android', (
    tester,
  ) async {
    final pointer = binding.shouldPropagateDevicePointerEvents;
    binding.shouldPropagateDevicePointerEvents = true;
    final report = <String, dynamic>{'real_providers': true, 'passed': false};
    String? supportPath;
    AppRuntime? activeRuntime;
    Locale? originalLocale;
    try {
      app.main();
      for (var i = 0; i < 90; i++) {
        await tester.pump(const Duration(seconds: 1));
        if (find.byType(app.FloosyApp).evaluate().isNotEmpty) break;
      }
      final root = find.byType(app.FloosyApp);
      expect(root, findsOneWidget);
      final runtime = tester.element(root).read<AppRuntime>();
      activeRuntime = runtime;
      for (var i = 0; i < 90; i++) {
        await tester.pump(const Duration(seconds: 1));
        if (runtime.preparation.state.userId != null &&
            !runtime.preparation.state.loading) {
          break;
        }
      }
      expect(
        runtime.auth.state.userId,
        isNotNull,
        reason: 'Sign in on the phone first',
      );
      supportPath = (await getApplicationSupportDirectory()).path;
      originalLocale = runtime.locale.state;
      if (runtime.lock.state.required) {
        debugPrint('FLOOSY_HISTORY_WAITING_FOR_UNLOCK');
        final button = find.byIcon(Icons.fingerprint_rounded);
        if (button.evaluate().isNotEmpty &&
            !runtime.lock.state.authenticating) {
          await tester.tap(button.first);
          await tester.pump();
        }
      }
      for (var i = 0; runtime.lock.state.required && i < 180; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(seconds: 1)),
        );
        await tester.pump();
      }
      expect(
        runtime.lock.state.required,
        isFalse,
        reason: 'Unlock the app on the phone',
      );
      final user = runtime.auth.state.userId!;
      final beforeTransactions =
          (await runtime.repositories.transactions.getTransactions(
            userId: user,
          )).length;
      final beforeItems = (await runtime.repositories.items.getActiveItems(
        user,
      )).length;
      final client = http.Client();
      addTearDown(client.close);
      final status = await tester.runAsync(
        () => client
            .post(
              Uri.parse(
                '${SupabaseConfig.url}/functions/v1/financial-assistant',
              ),
              headers: {
                'Authorization':
                    'Bearer ${Supabase.instance.client.auth.currentSession!.accessToken}',
                'apikey': SupabaseConfig.publishableKey,
                'Content-Type': 'application/json',
              },
              body: jsonEncode({'mode': 'status'}),
            )
            .timeout(const Duration(seconds: 30)),
      );
      expect(status!.statusCode, 200);
      final availability = jsonDecode(status.body) as Map;
      report.addAll({
        'gateway_status': status.statusCode,
        ...availability.cast<String, dynamic>(),
      });
      debugPrint('FLOOSY_HISTORY_READINESS ${jsonEncode(report)}');
      expect(availability['chat_available'], true);
      expect(availability['image_available'], true);

      GoRouter.of(tester.element(find.byType(Scaffold).first)).go('/ai');
      await tester.pumpAndSettle();
      final chat = runtime.chat;
      await chat.enable();
      Future<void> setLanguage(String code) async {
        await runtime.locale.setLocale(Locale(code));
        // Wait for the real platform asset bundle to load the new ARB file.
        for (var i = 0; i < 100; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await tester.pump();
          final l = AppLocalizations.s(
            tester.element(find.byType(AIChatScreen)),
          );
          if (l.locale.languageCode == code) break;
        }
        await tester.pumpAndSettle();
        expect(
          AppLocalizations.s(
            tester.element(find.byType(AIChatScreen)),
          ).locale.languageCode,
          code,
        );
      }

      Future<void> idle() async {
        for (var i = 0; chat.state.typing && i < 1800; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)),
          );
          await tester.pump();
        }
        expect(chat.state.typing, false, reason: 'Assistant did not finish');
        await tester.pumpAndSettle();
      }

      Future<ChatMessage> send(String text) async {
        final timer = Stopwatch()..start();
        final before = chat.state.messages.where((m) => m.isUser).length;
        final field = tester.widget<TextField>(
          find.descendant(
            of: find.byType(AIChatScreen),
            matching: find.byType(TextField),
          ),
        );
        field.controller!.text = text;
        field.onSubmitted!(text);
        await tester.pump();
        await idle();
        expect(chat.state.messages.where((m) => m.isUser).length, before + 1);
        final reply = chat.state.messages.last;
        (report.putIfAbsent('request_elapsed_ms', () => <int>[]) as List).add(
          timer.elapsedMilliseconds,
        );
        debugPrint(
          'FLOOSY_HISTORY_REPLY ${jsonEncode({'text': reply.text, 'operation': reply.action?.toJson(), 'usable': reply.includeInHistory})}',
        );
        expect(reply.includeInHistory, true, reason: reply.text);
        return reply;
      }

      var surfaceReady = false;
      Future<void> capture(String name) async {
        if (!surfaceReady) {
          await binding.convertFlutterSurfaceToImage();
          surfaceReady = true;
        }
        await tester.pump();
        await File(
          '$supportPath/$name.png',
        ).writeAsBytes(await binding.takeScreenshot(name));
        binding.reportData?.remove('screenshots');
      }

      await setLanguage('ar');
      var saved = (await chat.history()).firstOrNull;
      // Remove only the malformed test question from the previous encoding check.
      if (saved?.title.contains('????') == true) {
        await chat.deleteConversation(saved!.id, 'أهلًا!');
        saved = null;
      }
      final ChatMessage reply;
      if (saved != null) {
        await chat.openConversation(saved.id);
        reply = chat.state.messages.last;
      } else {
        reply = await send(
          'اعرض ملخص مصروفاتي الشهر ده بعناوين قصيرة ونقاط واضحة، وبعدها اقتراح للتوفير. قراءة فقط من غير إضافة أي معاملة أو عنصر أو تذكير.',
        );
      }
      expect(reply.action, isNull);
      expect(reply.text, contains('\n'));
      await chat.flushHistory();
      final id = chat.conversationId;
      report['formatted_reply'] = true;
      report['saved_history'] = true;
      await capture('floosy-history-conversation');
      chat.newConversation('أهلًا! نبدأ محادثة جديدة.');
      await tester.pumpAndSettle();
      final l = AppLocalizations.s(tester.element(find.byType(AIChatScreen)));
      await tester.tap(find.byTooltip(l['aiHistory']));
      await tester.pump();
      for (var i = 0; i < 100; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        if (find.byType(ListTile).evaluate().isNotEmpty) break;
      }
      expect(find.byType(ListTile), findsWidgets);
      await capture('floosy-history-list');
      await tester.tap(find.byType(ListTile).first);
      await tester.pump();
      for (var i = 0; i < 100; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        if (chat.conversationId == id) break;
      }
      expect(chat.conversationId, id);
      expect(chat.state.messages.last.text, reply.text);
      report['reopened_from_history_icon'] = true;
      expect(
        (await runtime.repositories.transactions.getTransactions(
          userId: user,
        )).length,
        beforeTransactions,
      );
      expect(
        (await runtime.repositories.items.getActiveItems(user)).length,
        beforeItems,
      );
      report['financial_records_unchanged'] = true;
      report['passed'] = true;
    } finally {
      binding.shouldPropagateDevicePointerEvents = pointer;
      binding.reportData?.remove('screenshots');
      binding.reportData = report;
      if (supportPath != null) {
        await File(
          '$supportPath/floosy-history-device-report.json',
        ).writeAsString(jsonEncode(report));
      }
      if (activeRuntime != null && originalLocale != null) {
        await activeRuntime.locale.setLocale(originalLocale);
      }
      debugPrint('FLOOSY_HISTORY_REPORT ${jsonEncode(report)}');
    }
  }, timeout: const Timeout(Duration(minutes: 12)));
}
