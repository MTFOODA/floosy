import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:floosy/features/ai/presentation/voice/assistant_read_aloud.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'an unavailable TTS engine cannot prevent leaving the page or returning to the microphone',
    () async {
      const channel = MethodChannel('flutter_tts');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => throw PlatformException(code: 'unsupported_engine'),
      );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final reader = AssistantReadAloud();
      await expectLater(
        reader.speak('Hello', arabic: false),
        throwsA(isA<PlatformException>()),
      );
      await reader.stop();
      expect(reader.speaking.value, false);
      reader.dispose();
      await Future<void>.delayed(Duration.zero);
    },
  );
}
