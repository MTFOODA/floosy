import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:record/record.dart';
import '../../../../domain/entities/assistant_voice_clip.dart';

/// مراحل المذكرة الصوتية الحقيقية؛ الإملاء المباشر يظل مسارًا مستقلًا.
enum VoiceRecordingPhase { idle, recording, paused, preview, failed }

/// يسجل PCM في الذاكرة، مع إيقاف مؤقت ومعاينة، بدون ملفات عامة أو تسجيلين للميكروفون.
class VoiceRecordingController extends ChangeNotifier {
  AudioRecorder? _instance;
  AudioRecorder get _recorder => _instance ??= AudioRecorder();
  VoiceRecordingController({AudioRecorder? recorder}) : _instance = recorder;
  VoiceRecordingPhase phase = VoiceRecordingPhase.idle;
  final ValueNotifier<double> amplitude = ValueNotifier(0);
  final List<double> levels = [];
  final Stopwatch elapsed = Stopwatch();
  BytesBuilder _pcm = BytesBuilder(copy: false);
  StreamSubscription<Uint8List>? _subscription;
  Timer? _limit;
  AssistantVoiceClip? clip;
  Future<AssistantVoiceClip?>? _finishing;
  int _generation = 0;
  bool _disposed = false;

  /// يبدأ فقط بعد إذن الميكروفون، ويحد مدة التسجيل إلى تسعين ثانية.
  Future<void> start() async {
    await discard();
    final generation = _generation;
    try {
      if (!await _recorder.hasPermission()) {
        throw StateError('microphone_permission');
      }
      if (_disposed || generation != _generation) return;
      _pcm = BytesBuilder(copy: false);
      final stream = await _recorder.startStream(
        const RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: 16000,
          numChannels: 1,
        ),
      );
      if (_disposed || generation != _generation) {
        await _recorder.cancel();
        return;
      }
      phase = VoiceRecordingPhase.recording;
      elapsed
        ..reset()
        ..start();
      _subscription = stream.listen(
        (chunk) {
          if (_disposed ||
              generation != _generation ||
              phase != VoiceRecordingPhase.recording) {
            return;
          }
          if (_pcm.length + chunk.length > 2880000) {
            unawaited(finish());
            return;
          }
          _pcm.add(chunk);
          final data = ByteData.sublistView(chunk);
          var sum = 0.0;
          for (var offset = 0; offset + 1 < data.lengthInBytes; offset += 2) {
            final sample = data.getInt16(offset, Endian.little) / 32768;
            sum += sample * sample;
          }
          final level = (math.sqrt(sum / math.max(1, chunk.length ~/ 2)) * 5)
              .clamp(0.0, 1.0);
          amplitude.value = level;
          levels.add(level);
          if (levels.length > 128) {
            final compressed = [
              for (var i = 0; i + 1 < levels.length; i += 2)
                (levels[i] + levels[i + 1]) / 2,
            ];
            levels
              ..clear()
              ..addAll(compressed);
          }
        },
        onError: (Object _) {
          if (!_disposed && generation == _generation) {
            phase = VoiceRecordingPhase.failed;
            unawaited(_recorder.cancel());
            elapsed.stop();
            notifyListeners();
          }
        },
        onDone: () {
          if (!_disposed &&
              generation == _generation &&
              _finishing == null &&
              phase == VoiceRecordingPhase.recording) {
            unawaited(finish());
          }
        },
      );
      _limit = Timer(const Duration(seconds: 90), () => unawaited(finish()));
      notifyListeners();
    } catch (_) {
      if (!_disposed && generation == _generation) {
        phase = VoiceRecordingPhase.failed;
        notifyListeners();
      }
      rethrow;
    }
  }

  /// يوقف الوقت والصوت معًا؛ لا يُسقط المقاطع السابقة عند الاستئناف.
  Future<void> pause() async {
    if (phase != VoiceRecordingPhase.recording) return;
    await _recorder.pause();
    if (_disposed) return;
    elapsed.stop();
    amplitude.value = 0;
    phase = VoiceRecordingPhase.paused;
    notifyListeners();
  }

  /// يستأنف نفس التسجيل الحقيقي بدل إنشاء صوت منفصل.
  Future<void> resume() async {
    if (phase != VoiceRecordingPhase.paused) return;
    await _recorder.resume();
    if (_disposed) return;
    elapsed.start();
    phase = VoiceRecordingPhase.recording;
    notifyListeners();
  }

  /// يغلف PCM بهيدر WAV متوافق مع المشغل والتفريغ؛ المعاينة لا ترسل شيئًا.
  Future<AssistantVoiceClip?> finish() =>
      _finishing ??= _finish().whenComplete(() {
        _finishing = null;
      });

  /// يجمع نتيجة واحدة حتى لو انتهت مهلة التسجيل مع ضغط الإرسال في اللحظة نفسها.
  Future<AssistantVoiceClip?> _finish() async {
    if (phase != VoiceRecordingPhase.recording &&
        phase != VoiceRecordingPhase.paused) {
      return clip;
    }
    final generation = _generation;
    _limit?.cancel();
    elapsed.stop();
    await _recorder.stop();
    await _subscription?.cancel();
    if (_disposed || generation != _generation) return null;
    final pcm = _pcm.takeBytes();
    if (pcm.isEmpty) {
      phase = VoiceRecordingPhase.failed;
      notifyListeners();
      return null;
    }
    final wav = Uint8List(44 + pcm.length);
    final header = ByteData.sublistView(wav);
    void text(int offset, String value) =>
        wav.setRange(offset, offset + value.length, value.codeUnits);
    text(0, 'RIFF');
    header.setUint32(4, 36 + pcm.length, Endian.little);
    text(8, 'WAVE');
    text(12, 'fmt ');
    header.setUint32(16, 16, Endian.little);
    header.setUint16(20, 1, Endian.little);
    header.setUint16(22, 1, Endian.little);
    header.setUint32(24, 16000, Endian.little);
    header.setUint32(28, 32000, Endian.little);
    header.setUint16(32, 2, Endian.little);
    header.setUint16(34, 16, Endian.little);
    text(36, 'data');
    header.setUint32(40, pcm.length, Endian.little);
    wav.setRange(44, wav.length, pcm);
    clip = AssistantVoiceClip(
      wav,
      Duration(microseconds: pcm.length * 1000000 ~/ 32000),
      List.unmodifiable(levels),
    );
    phase = VoiceRecordingPhase.preview;
    amplitude.value = 0;
    notifyListeners();
    return clip;
  }

  /// المسح وإغلاق الصفحة يلغيان التسجيل ويمسحان الذاكرة، ولا يرسلان طلبًا.
  Future<void> discard() async {
    _generation++;
    _limit?.cancel();
    elapsed
      ..stop()
      ..reset();
    await _subscription?.cancel();
    _subscription = null;
    if (phase == VoiceRecordingPhase.recording ||
        phase == VoiceRecordingPhase.paused) {
      await _recorder.cancel();
    }
    _pcm.clear();
    levels.clear();
    clip = null;
    if (!_disposed) {
      phase = VoiceRecordingPhase.idle;
      amplitude.value = 0;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(
      discard().whenComplete(() async {
        await _instance?.dispose();
      }),
    );
    amplitude.dispose();
    super.dispose();
  }
}
