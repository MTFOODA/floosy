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
import 'package:floosy/domain/entities/assistant_language.dart';
import 'package:floosy/domain/entities/transaction_model.dart';
import 'package:floosy/domain/usecases/assistant_tools.dart';
import 'package:floosy/features/ai/presentation/cubit/ai_chat_cubit.dart';
import 'package:floosy/features/ai/presentation/screens/ai_chat_screen.dart';
import 'package:floosy/features/ai/presentation/widgets/assistant_cards.dart';

/// Owner-approved disposable records. All responses and pictures come from the
/// deployed gateway and real providers; there are no simulated model responses.
/// Always run with --no-uninstall and restore the normal APK in a shell finally.
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('real Gemini and Cloudflare create records and show statistics', (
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
        debugPrint('FLOOSY_LIVE_WAITING_FOR_UNLOCK');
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
      debugPrint('FLOOSY_LIVE_READINESS ${jsonEncode(report)}');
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
          'FLOOSY_LIVE_REPLY ${jsonEncode({'text': reply.text, 'operation': reply.action?.toJson(), 'usable': reply.includeInHistory})}',
        );
        expect(reply.includeInHistory, true, reason: reply.text);
        return reply;
      }

      Future<void> confirm() async {
        final label = AppLocalizations.s(
          tester.element(find.byType(AIChatScreen)),
        )['aiConfirmAction'];
        final button = find.text(label);
        if (button.evaluate().isEmpty) {
          await tester.scrollUntilVisible(
            button,
            200,
            scrollable: find
                .descendant(
                  of: find.byType(AIChatScreen),
                  matching: find.byType(Scrollable),
                )
                .first,
            maxScrolls: 30,
          );
        }
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pump();
        await idle();
        expect(
          chat.state.messages.any(
            (m) => m.actionStatus == ChatActionStatus.failed,
          ),
          false,
        );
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

      final marker = 'AItest${DateTime.now().millisecondsSinceEpoch}';
      report['marker'] = marker;
      final today = assistantDay(DateTime.now());
      final tomorrow = assistantDay(
        DateTime.now().add(const Duration(days: 1)),
      );
      await setLanguage('en');
      final transactionReply = await send(
        'سجّل معاملة تجريبية مصروف كاش 12.34 جنيه بتاريخ $today الساعة 14:35. الوصف قهوة اختبار $marker، واحتفظ بالكود $marker في الوصف باللغتين. الدفع كاش بدون بطاقة.',
      );
      expect(transactionReply.action?.name, 'create_transaction');
      expect(transactionReply.action!.arguments['amount_minor'], 1234);
      expect(transactionReply.action!.arguments['type'], 'cash_expense');
      expect(assistantUsesArabic(transactionReply.text, fallback: false), true);
      expect(transactionReply.action!.arguments['note_ar'], contains(marker));
      await confirm();
      final transaction =
          (await runtime.repositories.transactions.getTransactions(
            userId: user,
          )).singleWhere((t) => t.notes?.contains(marker) == true);
      expect(transaction.amountMinor, 1234);
      expect(transaction.source, TransactionSource.ai_assisted);
      expect(transaction.notesAr, isNotEmpty);
      report['transaction_saved'] = true;
      report['transaction_amount_minor'] = transaction.amountMinor;
      report['arabic_reply_in_english_app'] = true;

      final itemReply = await send(
        'ضيف عنصر جديد اسمه قهوة اختبار $marker بسعر 50 جنيه وولّد له صورة فنجان قهوة أبيض على خلفية فاتحة. احتفظ بالكود $marker في الاسم بالعربي والإنجليزي. ده عنصر فقط، ما تسجلش مصروف جديد.',
      );
      expect(itemReply.action?.name, 'create_item');
      expect(itemReply.action!.arguments['price_minor'], 5000);
      expect(
        itemReply.image,
        isNotNull,
        reason: 'Cloudflare must return a real preview',
      );
      final itemEnglish = itemReply.action!.arguments['name'] as String;
      final itemArabic = itemReply.action!.arguments['name_ar'] as String;
      Finder itemLabel(String text) => find.descendant(
        of: find.byType(AssistantActionCard).last,
        matching: find.text(text),
      );
      expect(itemLabel(itemEnglish), findsOneWidget);
      await setLanguage('ar');
      expect(itemLabel(itemArabic), findsOneWidget);
      expect(itemLabel(itemEnglish), findsNothing);
      await confirm();
      final item = (await runtime.repositories.items.getActiveItems(
        user,
      )).singleWhere((i) => i.name == itemEnglish);
      expect(item.nameAr, itemArabic);
      expect(item.imageUrl, startsWith('vault-media:'));
      expect(
        await runtime.repositories.queries.resolveImage(item.imageUrl!),
        startsWith('data:image/'),
      );
      report['item_saved_with_cloudflare_image'] = true;
      report['image_bytes'] = itemReply.image!.bytes.length;
      report['item_price_minor'] = item.priceMinor;
      report['proposal_locale_switch_verified'] = true;
      await tester.ensureVisible(find.byType(AssistantActionCard).last);
      await tester.pumpAndSettle();
      await capture('floosy-live-item');

      final statisticsReply = await send(
        'Show statistics for transactions whose description contains $marker from $today to $tomorrow exclusive. Query the exact code $marker only. Give a 10% spending reduction example using the actual total. The reusable item price is not spending.',
      );
      expect(assistantUsesArabic(statisticsReply.text, fallback: true), false);
      final stats = statisticsReply.statistics;
      expect(stats, isNotNull);
      expect(stats!['confirmed_count'], 1);
      expect(stats['totals_by_currency_minor'], {
        'EGP': {'cash_expense': 1234},
      });
      report['english_reply_in_arabic_app'] = true;
      report['statistics_count'] = 1;
      report['statistics_total_minor'] = 1234;
      await tester.ensureVisible(find.byType(AssistantStatisticsCard).last);
      await tester.pumpAndSettle();
      await capture('floosy-live-statistics');
      if (runtime.finance.state.value?.card != null &&
          runtime.repositories.recurringItems != null) {
        final reminderCard = runtime.finance.state.value!.card!;
        final reminder = await send(
          'Set a reminder for the existing item "$itemEnglish" at 09:00 every Sunday through Thursday, starting $tomorrow. Skip Friday and Saturday. Use bank ${reminderCard.bankName} card ending ${reminderCard.last4} and pay_with_cash false. Do not create a second item or a transaction.',
        );
        expect(reminder.action?.name, 'schedule_item');
        final args = reminder.action!.arguments;
        expect(args['item_id'], item.id);
        expect(args['hour'], 9);
        expect(args['minute'], 0);
        expect((args['weekdays'] as List).toSet(), {1, 2, 3, 4, 7});
        expect(args['pay_with_cash'], false);
        final before = (await runtime.repositories.transactions.getTransactions(
          userId: user,
        )).length;
        await confirm();
        final saved = (await runtime.repositories.recurringItems!.schedules())
            .singleWhere((s) => s.itemId == item.id);
        expect(saved.weekdays, {1, 2, 3, 4, 7});
        expect(
          (await runtime.repositories.transactions.getTransactions(
            userId: user,
          )).length,
          before,
        );
        report['weekday_reminder_saved'] = true;
        await capture('floosy-live-reminder');
      }
      report['passed'] = true;
    } finally {
      binding.shouldPropagateDevicePointerEvents = pointer;
      binding.reportData?.remove('screenshots');
      binding.reportData = report;
      if (supportPath != null) {
        await File(
          '$supportPath/floosy-live-report.json',
        ).writeAsString(jsonEncode(report));
      }
      if (activeRuntime != null && originalLocale != null) {
        await activeRuntime.locale.setLocale(originalLocale);
      }
      debugPrint('FLOOSY_LIVE_REPORT ${jsonEncode(report)}');
    }
  }, timeout: const Timeout(Duration(minutes: 12)));
}
