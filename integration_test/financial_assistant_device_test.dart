import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:path_provider/path_provider.dart';
import 'package:floosy/main.dart' as app;
import 'package:floosy/app/app_runtime.dart';
import 'package:floosy/config/supabase_config.dart';
import 'package:floosy/domain/entities/assistant_reply.dart';
import 'package:floosy/domain/repositories/assistant_image_repository.dart';
import 'package:floosy/features/ai/presentation/screens/ai_chat_screen.dart';
import 'package:floosy/core/localization/app_localizations.dart';
import 'package:floosy/domain/entities/generated_item_image.dart';
import 'package:floosy/domain/entities/transaction_model.dart';
import 'package:floosy/domain/repositories/financial_assistant_repository.dart';
import 'package:floosy/domain/usecases/assistant_tools.dart';
import 'package:floosy/features/ai/presentation/cubit/ai_chat_cubit.dart';
import 'package:floosy/features/ai/presentation/widgets/assistant_cards.dart';

/// Explicit simulator for testing tool execution separately from provider
/// inference. It is only compiled into this integration-test entrypoint.
class _DeviceToolScenario
    implements FinancialAssistantRepository, AssistantImageGenerator {
  AssistantOperation? operation;
  final GeneratedItemImage fixture;
  _DeviceToolScenario(this.fixture);
  @override
  Future<GeneratedItemImage> generateItemImage(String prompt) async => fixture;
  @override
  Future<AssistantReply> reply({
    required List<Map<String, dynamic>> messages,
    required Map<String, dynamic> context,
    required bool arabic,
  }) async {
    final results = context['tool_results'] as List?;
    if (results != null && results.isNotEmpty) {
      final facts = results.last['result'] as Map;
      final amount =
          (facts['totals_by_currency_minor'] as Map)['EGP']['cash_expense']
              as int;
      return AssistantReply(
        'اختبار محلي للأدوات: مصروف القهوة التجريبي ${(amount / 100).toStringAsFixed(2)} جنيه. إضافة العنصر بالصورة لم تسجّل مصروفًا إضافيًا.',
      );
    }
    return AssistantReply(
      'اختبار محلي للأدوات — راجع البيانات الوهمية قبل التأكيد. هذا الرد تجريبي وليس من جيميني.',
      operation,
    );
  }
}

/// Run with --no-uninstall on an owner-approved TEST account/device.
/// Checks live provider readiness, then saves labeled dummy records using an
/// explicit local model simulator and a real AI-generated image fixture.
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('live authenticated assistant and image readiness on Android', (
    tester,
  ) async {
    final previousPointerSetting = binding.shouldPropagateDevicePointerEvents;
    binding.shouldPropagateDevicePointerEvents = true;
    try {
      app.main();
      for (var attempt = 0; attempt < 90; attempt++) {
        await tester.pump(const Duration(seconds: 1));
        if (find.byType(app.FloosyApp).evaluate().isNotEmpty) break;
      }
      final root = find.byType(app.FloosyApp);
      expect(root, findsOneWidget, reason: 'Application did not start');
      final runtime = tester.element(root).read<AppRuntime>();
      for (var attempt = 0; attempt < 90; attempt++) {
        await tester.pump(const Duration(seconds: 1));
        if (runtime.preparation.state.userId != null &&
            !runtime.preparation.state.loading) {
          break;
        }
      }
      expect(
        runtime.auth.state.userId,
        isNotNull,
        reason: 'Sign in on this phone before the live test',
      );
      if (runtime.lock.state.required) {
        debugPrint('FLOOSY_DEVICE_TEST_WAITING_FOR_USER_UNLOCK');
        final unlockButton = find.byIcon(Icons.fingerprint_rounded);
        if (unlockButton.evaluate().isNotEmpty &&
            !runtime.lock.state.authenticating) {
          await tester.ensureVisible(unlockButton.first);
          await tester.tap(unlockButton.first);
          await tester.pump();
        }
      }
      for (
        var attempt = 0;
        runtime.lock.state.required && attempt < 180;
        attempt++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(seconds: 1)),
        );
        await tester.pump();
      }
      expect(
        runtime.lock.state.required,
        isFalse,
        reason: 'Unlock Floosy on the phone first',
      );
      final routerContext = tester.element(find.byType(Scaffold).first);
      GoRouter.of(routerContext).go('/ai');
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      expect(find.byType(AIChatScreen), findsOneWidget);

      final client = http.Client();
      addTearDown(client.close);
      final token = Supabase.instance.client.auth.currentSession!.accessToken;
      final endpoint = Uri.parse(
        '${SupabaseConfig.url}/functions/v1/financial-assistant',
      );
      final headers = {
        'Authorization': 'Bearer $token',
        'apikey': SupabaseConfig.publishableKey,
        'Content-Type': 'application/json',
      };
      final status = await tester.runAsync(
        () => client
            .post(
              endpoint,
              headers: headers,
              body: jsonEncode({'mode': 'status'}),
            )
            .timeout(const Duration(seconds: 30)),
      );
      expect(
        status!.statusCode,
        200,
        reason: 'Authenticated gateway status failed: ${status.statusCode}',
      );
      final availability = jsonDecode(status.body) as Map;
      binding.reportData = {
        'gateway_status': status.statusCode,
        'chat_available': availability['chat_available'],
        'image_available': availability['image_available'],
      };
      final user = runtime.auth.state.userId!;
      final beforeTransactions = await runtime.repositories.transactions
          .getTransactions(userId: user);
      final beforeItems = await runtime.repositories.items.getActiveItems(user);
      await runtime.chat.enable();
      await tester.pump();
      final language = AppLocalizations.s(
        tester.element(find.byType(AIChatScreen)),
      );
      final suggestion = find.text(language['aiQuickPlan']);
      await tester.ensureVisible(suggestion);
      await tester.tap(suggestion);
      for (var attempt = 0; attempt < 600; attempt++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump();
        if (!runtime.chat.state.typing &&
            runtime.chat.state.messages.any((m) => m.isUser)) {
          break;
        }
      }
      expect(runtime.chat.state.typing, isFalse);
      expect(runtime.chat.state.messages.where((m) => m.isUser), isNotEmpty);
      final reply = runtime.chat.state.messages.last;
      expect(reply.isUser, isFalse);
      expect(reply.text.trim(), isNotEmpty);
      if (availability['chat_available'] == false) {
        expect(
          reply.text,
          contains(
            language.isArabic ? 'مش متاح حاليًا' : 'currently unavailable',
          ),
        );
      } else {
        expect(
          reply.includeInHistory,
          isTrue,
          reason: 'Configured model did not return a usable answer',
        );
      }
      final generator =
          runtime.repositories.assistant as AssistantImageGenerator;
      final imageOutcome = await tester.runAsync(() async {
        try {
          final image = await generator.generateItemImage(
            'A ceramic coffee cup',
          );
          return image.bytes.isNotEmpty ? 'generated' : 'invalid_image';
        } on AssistantException catch (error) {
          return error.reason.name;
        }
      });
      expect(
        imageOutcome,
        availability['image_available'] == false
            ? AssistantFailure.imageNotConfigured.name
            : 'generated',
      );
      expect(
        (await runtime.repositories.transactions.getTransactions(
          userId: user,
        )).length,
        beforeTransactions.length,
        reason: 'Smoke test must not create transactions',
      );
      expect(
        (await runtime.repositories.items.getActiveItems(user)).length,
        beforeItems.length,
        reason: 'Smoke test must not create items',
      );
      binding.reportData = {
        ...binding.reportData!,
        'chat_request_completed': true,
        'image_outcome': imageOutcome,
        'ledger_unchanged': true,
      };
      debugPrint('FLOOSY_DEVICE_TEST ${jsonEncode(binding.reportData)}');

      // The owner explicitly requested disposable transaction/item scenarios.
      final support = await getApplicationSupportDirectory();
      final fixture = File('${support.path}/floosy-ai-test-coffee.png');
      expect(
        await fixture.exists(),
        isTrue,
        reason: 'Copy the generated coffee fixture into app files first',
      );
      final model = _DeviceToolScenario(
        GeneratedItemImage(await fixture.readAsBytes(), 'image/png'),
      );
      final tools = AssistantTools(
        transactions: runtime.repositories.transactions,
        items: runtime.repositories.items,
        money: runtime.repositories.money,
        queries: runtime.repositories.queries,
        recurring: runtime.repositories.recurringItems,
        cards: runtime.repositories.cards,
        currentUser: () => runtime.auth.state.userId,
        imageStore: runtime.repositories.assistantImages,
      );
      final scenario = AIChatCubit(
        model,
        tools,
        () => runtime.auth.state.userId,
        () => runtime.finance.state.value?.card,
        runtime.refresh.refresh,
      );
      addTearDown(scenario.close);
      scenario.greet(
        'جلسة اختبار محلية للبيانات الوهمية. توليد الردود هنا محاكى لاختبار الأدوات، والصورة مولّدة فعليًا مسبقًا.',
      );
      await scenario.enable();
      unawaited(
        Navigator.of(tester.element(find.byType(AIChatScreen))).push<void>(
          MaterialPageRoute(
            builder: (_) => BlocProvider.value(
              value: scenario,
              child: const AIChatScreen(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final screen = find.byType(AIChatScreen).last;
      final localizations = AppLocalizations.s(tester.element(screen));
      Future<void> idle() async {
        for (var i = 0; scenario.state.typing && i < 200; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await tester.pump();
        }
        expect(scenario.state.typing, isFalse);
        await tester.pumpAndSettle();
      }

      Future<void> send(String text) async {
        final userMessagesBefore = scenario.state.messages
            .where((m) => m.isUser)
            .length;
        final input = find.descendant(
          of: screen,
          matching: find.byType(TextField),
        );
        final field = tester.widget<TextField>(input);
        // Test the keyboard-submit handler independently of Android's text-input
        // test channel reconnecting between operations.
        field.controller!.text = text;
        expect(field.controller!.text, text);
        field.onSubmitted!(text);
        await tester.pump();
        await idle();
        expect(
          scenario.state.messages.where((m) => m.isUser).length,
          userMessagesBefore + 1,
        );
        final latest = scenario.state.messages.last;
        debugPrint(
          'FLOOSY_DEVICE_OPERATION ${latest.action?.name} ${latest.actionStatus?.name}',
        );
        if (model.operation?.name != 'statistics') {
          expect(
            latest.actionStatus,
            ChatActionStatus.pending,
            reason: latest.text,
          );
        }
      }

      Future<void> confirm() async {
        final button = find.text(localizations['aiConfirmAction']);
        if (button.evaluate().isEmpty) {
          final scrollable = find
              .descendant(of: screen, matching: find.byType(Scrollable))
              .first;
          await tester.scrollUntilVisible(
            button,
            200,
            scrollable: scrollable,
            maxScrolls: 30,
          );
        }
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pump();
        await idle();
        expect(
          scenario.state.messages.any(
            (m) => m.actionStatus == ChatActionStatus.failed,
          ),
          isFalse,
        );
      }

      final marker =
          'Floosy device test ${DateTime.now().millisecondsSinceEpoch}';
      final today = assistantDay(DateTime.now());
      model.operation = AssistantOperation('create_transaction', {
        'type': 'cash_expense',
        'amount_minor': 1234,
        'note': marker,
        'date': today,
        'time': '14:35',
        'payment_source': 'none',
      });
      await send('اختبار: سجّل مصروف كاش وهمي 12.34 جنيه للقهوة النهارده');
      await confirm();
      final transaction =
          (await runtime.repositories.transactions.getTransactions(
            userId: user,
          )).singleWhere((t) => t.notes == marker);
      expect(transaction.amountMinor, 1234);
      expect(transaction.source, TransactionSource.ai_assisted);
      final itemName = 'قهوة اختبار ${DateTime.now().millisecondsSinceEpoch}';
      model.operation = AssistantOperation('create_item', {
        'name': itemName,
        'price_minor': 5000,
        'image_prompt': 'A white ceramic cup filled with coffee',
      });
      await send('اختبار: ضيف عنصر قهوة وهمي بسعر 50 جنيه ومعاه صورة');
      await confirm();
      final item = (await runtime.repositories.items.getActiveItems(
        user,
      )).singleWhere((i) => i.name == itemName);
      expect(item.imageUrl, startsWith('vault-media:'));
      expect(
        await runtime.repositories.queries.resolveImage(item.imageUrl!),
        startsWith('data:image/png;base64,'),
      );
      var screenshotSurfaceReady = false;
      Future<void> capture(String name, String filename) async {
        try {
          if (!screenshotSurfaceReady) {
            await binding.convertFlutterSurfaceToImage();
            screenshotSurfaceReady = true;
          }
          await tester.pump();
          await File(
            '${support.path}/$filename',
          ).writeAsBytes(await binding.takeScreenshot(name));
        } catch (_) {
          debugPrint('FLOOSY_DEVICE_SCREENSHOT_UNAVAILABLE $name');
        } finally {
          binding.reportData?.remove('screenshots');
        }
      }

      await tester.ensureVisible(
        find.descendant(of: screen, matching: find.byType(Image)).last,
      );
      await tester.pumpAndSettle();
      await capture('test-item-with-picture', 'floosy-test-item.png');
      model.operation = AssistantOperation('statistics', {
        'start_date': today,
        'end_date_exclusive': assistantDay(
          DateTime.now().add(const Duration(days: 1)),
        ),
        'query': marker,
      });
      await send('اختبار: اعرض إحصائية المصروف الوهمي اللي سجلناه');
      final stats = scenario.state.messages.last.statistics!;
      expect(stats['confirmed_count'], 1);
      expect(stats['totals_by_currency_minor'], {
        'EGP': {'cash_expense': 1234},
      });
      await tester.ensureVisible(find.byType(AssistantStatisticsCard));
      await tester.pumpAndSettle();
      await capture('test-statistics', 'floosy-test-statistics.png');
      binding.reportData = {
        ...binding.reportData!,
        'tool_scenarios': 'explicit_local_simulator',
        'dummy_transaction_minor': transaction.amountMinor,
        'dummy_item_price_minor': item.priceMinor,
        'generated_picture_saved_to_encrypted_vault': true,
        'statistics_count': 1,
      };
      debugPrint('FLOOSY_DEVICE_SCENARIOS ${jsonEncode(binding.reportData)}');
    } finally {
      binding.shouldPropagateDevicePointerEvents = previousPointerSetting;
    }
  });
}
