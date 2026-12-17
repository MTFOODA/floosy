import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:floosy/core/services/assistant_speech_service.dart';
import 'package:floosy/core/services/held_assistant_speech_service.dart';

class _Segments implements AssistantSpeechService {
  void Function(String)? text;
  void Function()? done;
  void Function(AssistantSpeechFailure)? error;
  int starts = 0, cancels = 0;
  bool completesStop = true;
  bool? keepListeningRequested;
  Completer<void>? startup;
  @override
  Future<void> start({
    required String language,
    bool keepListening = false,
    required void Function(String) onText,
    required void Function() onDone,
    required void Function(AssistantSpeechFailure) onError,
  }) async {
    keepListeningRequested = keepListening;
    starts++;
    text = onText;
    done = onDone;
    error = onError;
    if (startup != null) await startup!.future;
  }

  @override
  Future<void> stop() async {
    if (completesStop) done?.call();
  }

  @override
  Future<void> cancel() async {
    cancels++;
  }
}

void main() {
  late _Segments native;
  late HeldAssistantSpeechService speech;
  late List<String> words;
  late List<AssistantSpeechFailure> errors;
  var done = 0;
  setUp(() {
    native = _Segments();
    speech = HeldAssistantSpeechService(native);
    words = [];
    errors = [];
    done = 0;
  });
  tearDown(() => speech.cancel());
  Future<void> start() => speech.start(
    language: 'ar',
    onText: words.add,
    onDone: () => done++,
    onError: errors.add,
  );

  testWidgets(
    'keeps complete words across OS sessions and submits only on release',
    (tester) async {
      await start();
      expect(native.keepListeningRequested, true);
      native.text!('coffee for');
      native.text!('coffee for fifty');
      final oldText = native.text!;
      final oldDone = native.done!;
      native.done!();
      native.done!();
      expect(done, 0);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(errors, isEmpty, reason: 'Native startup failures');
      expect(
        native.cancels,
        greaterThan(1),
        reason: 'Recognizer restart must run cleanup',
      );
      expect(native.starts, 2);
      oldText('stale words');
      oldDone();
      native.text!('on my card');
      native.text!('on my CIB card');
      expect(words.last, 'coffee for fifty on my CIB card');
      expect(done, 0);
      await speech.stop();
      await speech.stop();
      expect(done, 1);
      await tester.pump(const Duration(seconds: 4));
      expect(native.starts, 2);
    },
  );

  testWidgets(
    'silence restarts listening without sending or duplicating text',
    (tester) async {
      await start();
      native.error!(AssistantSpeechFailure.noSpeech);
      expect(errors, isEmpty);
      expect(done, 0);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(native.starts, 2);
      native.text!('one request');
      native.done!();
      await speech.stop();
      expect(words.last, 'one request');
      expect(done, 1);
      await tester.pump(const Duration(seconds: 4));
      expect(native.starts, 2);
    },
  );

  testWidgets(
    'cancel discards scheduled restarts and ignores late native callbacks',
    (tester) async {
      await start();
      native.text!('old request');
      final oldText = native.text!;
      final oldDone = native.done!;
      native.done!();
      await speech.cancel();
      await tester.pump(const Duration(seconds: 1));
      oldText('late result');
      oldDone();
      expect(native.starts, 1);
      expect(done, 0);
      expect(words, ['old request']);
    },
  );

  testWidgets(
    'stop waits for corrected final words instead of submitting an interim number',
    (tester) async {
      native.completesStop = false;
      await start();
      native.text!('five');
      await speech.stop();
      expect(done, 0);
      native.text!('fifty pounds');
      native.done!();
      expect(words.last, 'fifty pounds');
      expect(done, 1);
      await tester.pump(const Duration(seconds: 4));
      expect(done, 1);
    },
  );

  testWidgets(
    'stop can finish during silence even when native code never responds',
    (tester) async {
      native.completesStop = false;
      await start();
      native.text!('keep these words');
      await speech.stop();
      expect(done, 0);
      await tester.pump(const Duration(seconds: 3));
      expect(done, 1);
      expect(words.last, 'keep these words');
      await tester.pump(const Duration(seconds: 1));
      expect(native.starts, 1);
    },
  );

  testWidgets(
    'a failed microphone session reports the error and never submits',
    (tester) async {
      await start();
      native.text!('unfinished');
      native.error!(AssistantSpeechFailure.network);
      await tester.pump(const Duration(seconds: 4));
      expect(errors, [AssistantSpeechFailure.network]);
      expect(done, 0);
      expect(native.starts, 1);
    },
  );

  testWidgets(
    'cancelling while permission startup is pending prevents late recording',
    (tester) async {
      native.startup = Completer<void>();
      final pending = start();
      await tester.pump();
      await tester.pumpAndSettle();
      expect(
        native.starts,
        1,
        reason: 'Native permission startup must have begun',
      );
      final oldText = native.text!;
      final oldDone = native.done!;
      await speech.cancel();
      native.startup!.complete();
      await pending;
      oldText('late permission result');
      oldDone();
      await tester.pump(const Duration(seconds: 1));
      expect(words, isEmpty);
      expect(done, 0);
      expect(native.starts, 1);
    },
  );
}
