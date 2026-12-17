import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:go_router/go_router.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:floosy/main.dart' as app;
import 'package:floosy/app/app_runtime.dart';
import 'package:floosy/domain/entities/assistant_voice_clip.dart';
import 'package:floosy/features/ai/presentation/screens/ai_chat_screen.dart';
import 'package:floosy/features/ai/presentation/mascot/floosy_mascot.dart';
import 'package:floosy/features/ai/presentation/widgets/ai_suggestions.dart';
import 'package:floosy/features/ai/presentation/voice/voice_recording_controller.dart';

/// اختبار فعلي للواجهة والصوت والسيرفر دون إنشاء معاملات أو عناصر.
/// يجب استخدام --no-uninstall، ثم إعادة تثبيت APK العادي كتحديث.
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'interactive AI, native keyboard, recording and transcription on Android',
    (tester) async {
      binding.shouldPropagateDevicePointerEvents = true;
      final report = <String, dynamic>{'passed': false};
      AppRuntime? runtime;
      String? thread;
      bool? originalConsent;
      String? support;
      Future<void> tick([int milliseconds = 100]) async {
        await tester.runAsync(
          () => Future<void>.delayed(Duration(milliseconds: milliseconds)),
        );
        await tester.pump();
      }

      try {
        app.main();
        for (
          var i = 0;
          i < 90 && find.byType(app.FloosyApp).evaluate().isEmpty;
          i++
        ) {
          await tick(1000);
        }
        runtime = tester.element(find.byType(app.FloosyApp)).read<AppRuntime>();
        for (
          var i = 0;
          i < 90 &&
              (runtime.auth.state.userId == null ||
                  runtime.preparation.state.loading);
          i++
        ) {
          await tick(1000);
        }
        expect(
          runtime.auth.state.userId,
          isNotNull,
          reason: 'Sign in on the device',
        );
        support = (await getApplicationSupportDirectory()).path;
        if (runtime.lock.state.required) {
          debugPrint('FLOOSY_INTERACTIVE_WAITING_FOR_UNLOCK');
        }
        for (var i = 0; i < 180 && runtime.lock.state.required; i++) {
          await tick(1000);
        }
        expect(
          runtime.lock.state.required,
          false,
          reason: 'Unlock Floosy on the phone',
        );
        final user = runtime.auth.state.userId!;
        final beforeItems = (await runtime.repositories.items.getActiveItems(
          user,
        )).length;
        final beforeTransactions =
            (await runtime.repositories.transactions.getTransactions(
              userId: user,
            )).length;
        originalConsent = runtime.chat.state.enabled;
        if (!originalConsent) await runtime.chat.enable();
        GoRouter.of(tester.element(find.byType(Scaffold).first)).go('/ai');
        for (
          var i = 0;
          i < 40 && find.byType(AIChatScreen).evaluate().isEmpty;
          i++
        ) {
          await tick();
        }
        await tick(500);
        runtime.chat.newConversation('');
        thread = runtime.chat.conversationId;
        await tick(300);
        expect(find.byType(FloosyMascot), findsOneWidget);
        expect(find.byType(AISuggestionCard), findsNWidgets(6));
        report['mascot_and_cards'] = true;
        await binding.convertFlutterSurfaceToImage();
        await tester.pump();
        final welcome = tester.widget<AIWelcomeContent>(
          find.byType(AIWelcomeContent),
        );
        await File(
          '$support/ai_interactive_welcome.png',
        ).writeAsBytes(await binding.takeScreenshot('ai_interactive_welcome'));
        final field = find.byType(TextField);
        await tester.tap(field);
        for (var i = 0; i < 30 && tester.view.viewInsets.bottom == 0; i++) {
          await tick();
        }
        expect(
          tester.view.viewInsets.bottom,
          greaterThan(0),
          reason: 'Native keyboard did not open',
        );
        final input = tester.widget<TextField>(field).controller!;
        input.text = 'Keyboard layout check';
        await tick(300);
        expect(
          identical(
            welcome,
            tester.widget<AIWelcomeContent>(find.byType(AIWelcomeContent)),
          ),
          true,
        );
        final keyboardTop =
            (tester.view.physicalSize.height - tester.view.viewInsets.bottom) /
            tester.view.devicePixelRatio;
        expect(
          tester.getRect(field).bottom,
          lessThanOrEqualTo(keyboardTop + 2),
        );
        expect(input.text, 'Keyboard layout check');
        report['native_keyboard_draft_and_layout'] = true;
        FocusScope.of(tester.element(field)).unfocus();
        input.clear();
        await tick(700);

        // يسجل ثواني محلية ويُسقطها؛ لا يرفع صوت البيئة أو يحفظه في المحادثة.
        final recorder = VoiceRecordingController();
        try {
          await recorder.start();
          await tick(700);
          await recorder.pause();
          expect(recorder.phase, VoiceRecordingPhase.paused);
          await recorder.resume();
          await tick(700);
          final clip = await recorder.finish();
          expect(clip, isNotNull);
          expect(clip!.bytes.length, greaterThan(44));
          report['native_record_pause_resume_preview'] = true;
          await recorder.discard();
        } finally {
          recorder.dispose();
        }

        // عبارة اختبار مولّدة على الجهاز؛ تختبر التفريغ الحقيقي دون إرسال صوت المستخدم.
        final tts = FlutterTts();
        final temp = await getTemporaryDirectory();
        final wav = File('${temp.path}/floosy_transcription_test.wav');
        try {
          await tts.awaitSynthCompletion(true);
          await tts.setLanguage('en-US');
          final synthesized = await tts.synthesizeToFile(
            'Hello Floosy. How can you help me?',
            wav.path,
            true,
          );
          expect(synthesized, 1);
          final bytes = await wav.readAsBytes();
          expect(String.fromCharCodes(bytes.take(4)), 'RIFF');
          final text = await runtime.chat.transcribe(
            AssistantVoiceClip(bytes, const Duration(seconds: 5), const []),
            arabic: false,
          );
          expect(text.toLowerCase(), contains('help'));
          report['live_audio_transcription'] = true;
        } finally {
          await tts.stop();
          if (await wav.exists()) await wav.delete();
        }

        unawaited(
          runtime.chat.send(
            'Say hello and briefly list what you can do. Do not include any amounts or personal account details.',
            errorText: 'error',
          ),
        );
        for (var i = 0; i < 900 && runtime.chat.state.typing; i++) {
          await tick();
        }
        expect(runtime.chat.state.typing, false);
        expect(runtime.chat.state.failed, false);
        expect(runtime.chat.state.messages.last.action, isNull);
        report['live_model_reply'] = true;
        expect(
          (await runtime.repositories.items.getActiveItems(user)).length,
          beforeItems,
        );
        expect(
          (await runtime.repositories.transactions.getTransactions(
            userId: user,
          )).length,
          beforeTransactions,
        );
        report['no_financial_writes'] = true;
        report['passed'] = true;
      } finally {
        if (runtime != null && thread != null && !runtime.chat.state.typing) {
          await runtime.chat.deleteConversation(thread, '');
          if (originalConsent == false) await runtime.chat.disable();
        }
        if (support != null) {
          await File(
            '$support/ai_interactive_device_report.json',
          ).writeAsString(jsonEncode(report));
        }
        debugPrint('FLOOSY_INTERACTIVE_RESULT ${jsonEncode(report)}');
        binding.shouldPropagateDevicePointerEvents = false;
      }
    },
  );
}
