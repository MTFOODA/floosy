import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speech_to_text/speech_to_text.dart';
// This is the public platform seam of the pinned speech_to_text dependency.
// ignore: depend_on_referenced_packages
import 'package:speech_to_text_platform_interface/speech_to_text_platform_interface.dart';
import 'package:floosy/core/services/assistant_speech_service.dart';

class _Platform extends SpeechToTextPlatform {
  bool permitted = true, emitsStatus = true;
  int localeCalls = 0, listenCalls = 0;
  String? locale;
  List<SpeechConfigOption>? configuration;
  List<dynamic> availableLocales = ['en_US:English'];
  Completer<List<dynamic>>? pendingLocales;
  @override
  Future<bool> initialize({
    debugLogging = false,
    List<SpeechConfigOption>? options,
  }) async {
    configuration = options;
    return permitted;
  }

  @override
  Future<List<dynamic>> locales() async {
    localeCalls++;
    return pendingLocales?.future ?? availableLocales;
  }

  @override
  Future<bool> listen({
    String? localeId,
    partialResults = true,
    onDevice = false,
    int listenMode = 0,
    sampleRate = 0,
    SpeechListenOptions? options,
  }) async {
    listenCalls++;
    locale = localeId;
    if (emitsStatus) onStatus?.call('listening');
    return true;
  }

  @override
  Future<void> cancel() async {}
  @override
  Future<void> stop() async {
    onStatus?.call('notListening');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SpeechToTextPlatform original;
  late _Platform platform;
  late DeviceAssistantSpeechService service;
  final errors = <AssistantSpeechFailure>[];
  setUp(() {
    original = SpeechToTextPlatform.instance;
    platform = _Platform();
    SpeechToTextPlatform.instance = platform;
    service = DeviceAssistantSpeechService(
      recognizer: SpeechToText.withMethodChannel(),
      platform: TargetPlatform.android,
    );
    errors.clear();
  });
  tearDown(() async {
    await service.cancel();
    SpeechToTextPlatform.instance = original;
  });
  Future<void> start([String language = 'ar']) => service.start(
    language: language,
    onText: (_) {},
    onDone: () {},
    onError: errors.add,
  );

  test(
    'Android starts Arabic even when on-device discovery lists English only',
    () async {
      await start();
      expect(platform.locale, 'ar_EG');
      expect(platform.localeCalls, 0);
      expect(platform.configuration, contains(SpeechToText.androidNoBluetooth));
      expect(errors, isEmpty);
    },
  );
  test(
    'Android does not wait for a hanging locale query, and honors English choice',
    () async {
      platform.pendingLocales = Completer();
      await start('en');
      expect(platform.locale, 'en_US');
      expect(platform.localeCalls, 0);
    },
  );
  test('denied permission is distinct and never starts recording', () async {
    platform.permitted = false;
    await start();
    expect(errors, [AssistantSpeechFailure.permission]);
    expect(platform.listenCalls, 0);
  });
  test(
    'actual plugin error events distinguish silence, language and network failures across starts',
    () async {
      await start();
      platform.onError!(
        jsonEncode({'errorMsg': 'error_no_match', 'permanent': true}),
      );
      expect(errors, [AssistantSpeechFailure.noSpeech]);
      await service.cancel();
      await start();
      platform.onError!(
        jsonEncode({'errorMsg': 'error_network', 'permanent': true}),
      );
      expect(errors.last, AssistantSpeechFailure.network);
      expect(
        DeviceAssistantSpeechService.failureFor('error_language_not_supported'),
        AssistantSpeechFailure.language,
      );
      expect(
        DeviceAssistantSpeechService.failureFor('error_audio_error'),
        AssistantSpeechFailure.audio,
      );
    },
  );
  test('cancelled recording cannot write a late transcript', () async {
    final words = <String>[];
    await service.start(
      language: 'ar',
      onText: words.add,
      onDone: () {},
      onError: errors.add,
    );
    await service.cancel();
    platform.onTextRecognition!(
      jsonEncode({
        'resultType': 0,
        'alternates': [
          {'recognizedWords': 'private old recording', 'confidence': 1.0},
        ],
      }),
    );
    expect(words, isEmpty);
  });
  test(
    'stable utterances inside one native session survive pauses and later partial corrections',
    () async {
      final words = <String>[];
      var done = 0;
      await service.start(
        language: 'ar',
        keepListening: true,
        onText: words.add,
        onDone: () => done++,
        onError: errors.add,
      );
      void result(String text, int type) => platform.onTextRecognition!(
        jsonEncode({
          'resultType': type,
          'alternates': [
            {'recognizedWords': text, 'confidence': 1.0},
          ],
        }),
      );
      result('ضيف خمس', 0);
      result('ضيف خمسين جنيه', 1);
      result('لكارت سي', 0);
      expect(words.last, 'ضيف خمسين جنيه لكارت سي');
      result('لكارت سي آي بي', 1);
      result('آخره 123', 0);
      result('آخره 1234', 2);
      expect(words.last, 'ضيف خمسين جنيه لكارت سي آي بي آخره 1234');
      expect(done, 1);
      expect(platform.listenCalls, 1);
      expect(errors, isEmpty);
    },
  );
  test(
    'a final echo or empty ending preserves stable words without duplication',
    () async {
      final words = <String>[];
      await service.start(
        language: 'en',
        onText: words.add,
        onDone: () {},
        onError: errors.add,
      );
      void result(String text, int type) => platform.onTextRecognition!(
        jsonEncode({
          'resultType': type,
          'alternates': [
            {'recognizedWords': text, 'confidence': 1.0},
          ],
        }),
      );
      result('Add fifty pounds', 1);
      result('Add fifty pounds', 2);
      expect(words.last, 'Add fifty pounds');
      await service.cancel();
      await service.start(
        language: 'en',
        onText: words.add,
        onDone: () {},
        onError: errors.add,
      );
      result('Another request', 1);
      result('', 2);
      expect(words.last, 'Another request');
    },
  );
  test(
    'empty silence notifications preserve the last pending phrase through stopping',
    () async {
      final words = <String>[];
      await service.start(
        language: 'en',
        onText: words.add,
        onDone: () {},
        onError: errors.add,
      );
      void result(String text, int type) => platform.onTextRecognition!(
        jsonEncode({
          'resultType': type,
          'alternates': [
            {'recognizedWords': text, 'confidence': 1.0},
          ],
        }),
      );
      result('Add coffee', 1);
      result('for fifty pounds', 0);
      result('', 0);
      expect(words.last, 'Add coffee for fifty pounds');
      result('', 2);
      expect(words.last, 'Add coffee for fifty pounds');
    },
  );

  test(
    'silence waits for final words and completes once despite duplicate done events',
    () async {
      final words = <String>[];
      var completed = 0;
      await service.start(
        language: 'ar',
        onText: words.add,
        onDone: () => completed++,
        onError: errors.add,
      );
      void result(String text, int type) => platform.onTextRecognition!(
        jsonEncode({
          'resultType': type,
          'alternates': [
            {'recognizedWords': text, 'confidence': 1.0},
          ],
        }),
      );
      result('قهوة بخمسة', 0);
      platform.onStatus!('notListening');
      expect(completed, 0);
      result('قهوة بخمسين جنيه', 2);
      platform.onStatus!('done');
      platform.onStatus!('done');
      expect(completed, 1);
      expect(words.last, 'قهوة بخمسين جنيه');
    },
  );
  test(
    'a recognition error never submits an unfinished partial request',
    () async {
      var completed = 0;
      await service.start(
        language: 'ar',
        onText: (_) {},
        onDone: () => completed++,
        onError: errors.add,
      );
      platform.onTextRecognition!(
        jsonEncode({
          'resultType': 0,
          'alternates': [
            {'recognizedWords': 'غير رصيد', 'confidence': 1.0},
          ],
        }),
      );
      platform.onStatus!('notListening');
      platform.onStatus!('done');
      platform.onError!(
        jsonEncode({'errorMsg': 'error_network', 'permanent': true}),
      );
      expect(completed, 0);
      expect(errors, [AssistantSpeechFailure.network]);
    },
  );
  test('iOS prefers the requested available Arabic locale', () async {
    service = DeviceAssistantSpeechService(
      recognizer: SpeechToText.withMethodChannel(),
      platform: TargetPlatform.iOS,
    );
    platform.availableLocales = ['en_US:English', 'ar_SA:Arabic'];
    await start();
    expect(platform.localeCalls, 1);
    expect(platform.locale, 'ar_SA');
  });
  testWidgets(
    'optional iOS discovery times out and still starts requested language',
    (tester) async {
      service = DeviceAssistantSpeechService(
        recognizer: SpeechToText.withMethodChannel(),
        platform: TargetPlatform.iOS,
      );
      platform.pendingLocales = Completer();
      final future = start();
      await tester.pump();
      await tester.pump(const Duration(seconds: 3));
      await future;
      expect(platform.locale, 'ar_EG');
      await service.cancel();
    },
  );
  testWidgets(
    'a recognizer that never starts cannot leave the UI waiting forever',
    (tester) async {
      platform.emitsStatus = false;
      final future = start();
      final result = expectLater(
        future,
        throwsA(
          isA<AssistantSpeechException>().having(
            (e) => e.failure,
            'failure',
            AssistantSpeechFailure.timeout,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 4));
      await result;
      await service.cancel();
    },
  );
}
