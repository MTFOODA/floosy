import 'dart:async';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:record/record.dart';
import 'package:floosy/features/ai/presentation/voice/voice_recording_controller.dart';

class _Recorder extends Fake implements AudioRecorder {
  final pcm = StreamController<Uint8List>.broadcast(sync: true);
  bool permission = true;
  int pauses = 0, resumes = 0, stops = 0, cancellations = 0;
  Completer<void>? stopping;
  @override
  Future<bool> hasPermission({bool request = true}) async => permission;
  @override
  Future<Stream<Uint8List>> startStream(RecordConfig config) async {
    expect(config.encoder, AudioEncoder.pcm16bits);
    expect(config.sampleRate, 16000);
    return pcm.stream;
  }

  @override
  Future<void> pause() async {
    pauses++;
  }

  @override
  Future<void> resume() async {
    resumes++;
  }

  @override
  Future<String?> stop() async {
    stops++;
    await stopping?.future;
    return null;
  }

  @override
  Future<void> cancel() async {
    cancellations++;
  }

  @override
  Future<void> dispose() async {
    await pcm.close();
  }
}

void main() {
  test(
    'pause and resume retain PCM; preview WAV and waveform contain actual audio only',
    () async {
      final device = _Recorder();
      final voice = VoiceRecordingController(recorder: device);
      await voice.start();
      final first = Uint8List(3200);
      final data = ByteData.sublistView(first);
      for (var i = 0; i < 3200; i += 2) {
        data.setInt16(i, 4000, Endian.little);
      }
      device.pcm.add(first);
      expect(voice.amplitude.value, greaterThan(0));
      await voice.pause();
      device.pcm.add(Uint8List(3200));
      expect(voice.phase, VoiceRecordingPhase.paused);
      expect(voice.amplitude.value, 0);
      await voice.resume();
      device.pcm.add(first);
      final clip = (await voice.finish())!;
      expect(voice.phase, VoiceRecordingPhase.preview);
      expect(clip.bytes.length, 6444);
      expect(clip.duration, const Duration(milliseconds: 200));
      expect(String.fromCharCodes(clip.bytes.take(4)), 'RIFF');
      expect(
        ByteData.sublistView(clip.bytes).getUint32(40, Endian.little),
        6400,
      );
      expect(clip.levels.every((value) => value > 0), isTrue);
      expect(device.pauses, 1);
      expect(device.resumes, 1);
      await voice.discard();
      expect(voice.clip, isNull);
      expect(voice.phase, VoiceRecordingPhase.idle);
      voice.dispose();
    },
  );
  test(
    'concurrent stop gestures finish only one preview and do not lose PCM',
    () async {
      final device = _Recorder()..stopping = Completer<void>();
      final voice = VoiceRecordingController(recorder: device);
      await voice.start();
      device.pcm.add(Uint8List(3200));
      final a = voice.finish();
      final b = voice.finish();
      expect(identical(a, b), isTrue);
      device.stopping!.complete();
      expect(await a, same(await b));
      expect(device.stops, 1);
      voice.dispose();
    },
  );
  test(
    'denied permission and cancellation cannot produce a voice message',
    () async {
      final device = _Recorder()..permission = false;
      final voice = VoiceRecordingController(recorder: device);
      await expectLater(voice.start(), throwsStateError);
      expect(voice.phase, VoiceRecordingPhase.failed);
      expect(voice.clip, isNull);
      device.permission = true;
      await voice.start();
      device.pcm.add(Uint8List(3200));
      await voice.discard();
      device.pcm.add(Uint8List(3200));
      expect(await voice.finish(), isNull);
      expect(device.cancellations, 1);
      voice.dispose();
    },
  );
}
