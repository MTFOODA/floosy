import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:speech_to_text/speech_to_text.dart';
import 'package:speech_to_text/speech_recognition_result.dart';

enum AssistantSpeechFailure {
  permission,
  unavailable,
  language,
  network,
  busy,
  noSpeech,
  audio,
  timeout,
  tooLong,
}

class AssistantSpeechException implements Exception {
  final AssistantSpeechFailure failure;
  const AssistantSpeechException(this.failure);
}

abstract interface class AssistantSpeechService {
  Future<void> start({
    required String language,
    bool keepListening = false,
    required void Function(String) onText,
    required void Function() onDone,
    required void Function(AssistantSpeechFailure) onError,
  });
  Future<void> stop();
  Future<void> cancel();
}

/// شدة الميكروفون اختيارية؛ عدم دعمها لا يولّد موجة صوتية وهمية.
abstract interface class AssistantSpeechLevels {
  Stream<double> get levels;
}

/// One recognizer instance per app. Audio goes to the platform speech service;
/// Floosy neither records audio files nor submits audio to its model gateway.
class DeviceAssistantSpeechService
    implements AssistantSpeechService, AssistantSpeechLevels {
  final _levels = StreamController<double>.broadcast();
  @override
  Stream<double> get levels => _levels.stream;
  static final shared = DeviceAssistantSpeechService();
  final SpeechToText _speech;
  final TargetPlatform _platform;
  DeviceAssistantSpeechService({
    SpeechToText? recognizer,
    TargetPlatform? platform,
  }) : _speech = recognizer ?? SpeechToText(),
       _platform = platform ?? defaultTargetPlatform;
  int _generation = 0;
  void Function()? _done;
  void Function(AssistantSpeechFailure)? _error;
  Completer<void>? _ready;
  bool _heardListening = false;
  bool _finalReceived = false, _completed = false;

  void _complete() {
    if (!_finalReceived || _completed) return;
    _completed = true;
    _done?.call();
  }

  static AssistantSpeechFailure failureFor(String code) => switch (code) {
    'error_permission' ||
    'error_insufficient_permissions' => AssistantSpeechFailure.permission,
    'error_language_not_supported' ||
    'error_language_unavailable' => AssistantSpeechFailure.language,
    'error_network' ||
    'error_network_timeout' ||
    'error_server' ||
    'error_server_disconnected' => AssistantSpeechFailure.network,
    'error_busy' ||
    'error_recognizer_busy' ||
    'error_too_many_requests' => AssistantSpeechFailure.busy,
    'error_no_match' ||
    'error_speech_timeout' => AssistantSpeechFailure.noSpeech,
    'error_audio_error' || 'error_audio' => AssistantSpeechFailure.audio,
    _ => AssistantSpeechFailure.unavailable,
  };

  void _signalReady() {
    if (_ready?.isCompleted == false) _ready!.complete();
  }

  @override
  Future<void> start({
    required String language,
    bool keepListening = false,
    required void Function(String) onText,
    required void Function() onDone,
    required void Function(AssistantSpeechFailure) onError,
  }) async {
    if (language != 'ar' && language != 'en') {
      throw ArgumentError.value(language, 'language');
    }
    final generation = ++_generation;
    _done = onDone;
    _error = onError;
    _heardListening = false;
    _finalReceived = false;
    _completed = false;
    _ready = Completer<void>();
    bool active() => generation == _generation;
    final available = await _speech
        .initialize(
          onStatus: (status) {
            if (status == 'listening') {
              _heardListening = true;
              _signalReady();
            }
            if (_heardListening && status == 'done') {
              _complete();
            }
          },
          onError: (error) {
            _signalReady();
            _error?.call(failureFor(error.errorMsg));
          },
          debugLogging: false,
          options: [SpeechToText.androidNoBluetooth],
        )
        .timeout(
          const Duration(seconds: 20),
          onTimeout: () => throw const AssistantSpeechException(
            AssistantSpeechFailure.timeout,
          ),
        );
    if (!active()) return;
    if (!available) {
      onError(AssistantSpeechFailure.permission);
      return;
    }
    var locale = language == 'ar' ? 'ar_EG' : 'en_US';
    // Android 33+ in speech_to_text 7.5 reports ON-DEVICE languages only.
    // Network Arabic may work despite an absent locale; some services never
    // finish this query at all. Let the recognizer validate the requested tag.
    if (_platform != TargetPlatform.android) {
      try {
        final locales = await _speech.locales().timeout(
          const Duration(seconds: 3),
        );
        if (!active()) return;
        final matching = locales
            .where(
              (l) =>
                  l.localeId.replaceAll('-', '_') == language ||
                  l.localeId.replaceAll('-', '_').startsWith('${language}_'),
            )
            .toList();
        locale =
            matching
                .where((l) => l.localeId.replaceAll('-', '_') == locale)
                .firstOrNull
                ?.localeId ??
            matching.firstOrNull?.localeId ??
            locale;
      } on TimeoutException {
        /* Optional discovery must never block recording. */
      } on PlatformException {
        /* The requested locale can still be recognized. */
      }
    }
    if (!active()) return;
    // Dictation can emit a stable utterance while keeping the SAME recognition
    // session open. Subsequent partials describe the next utterance, not the
    // whole request. Keep stable words apart from the currently revised words.
    var settledWords = '', stableSegment = '', interimWords = '';
    var atBoundary = false;
    await _speech
        .listen(
          onSoundLevelChange: (value) {
            if (active()) _levels.add(((value + 2) / 12).clamp(0.0, 1.0));
          },
          onResult: (result) {
            if (!active() || _completed) return;
            final incomingWords = result.recognizedWords.trim();
            // Empty silence notifications must not erase the last visible words.
            if (incomingWords.isEmpty && !result.finalResult) return;
            final words = incomingWords.isEmpty ? interimWords : incomingWords;
            final repeatsStableEnding =
                atBoundary &&
                words == stableSegment &&
                result.resultTypeValue != ResultType.partial;
            final transcript = [
              if (settledWords.isNotEmpty) settledWords,
              if (words.isNotEmpty && !repeatsStableEnding) words,
            ].join(' ');
            if (transcript.isNotEmpty) onText(transcript);
            if (result.resultTypeValue == ResultType.intermediate) {
              settledWords = transcript;
              stableSegment = words;
              interimWords = '';
              atBoundary = true;
            } else if (!result.finalResult && words.isNotEmpty) {
              atBoundary = false;
              interimWords = words;
            }
            if (result.finalResult) {
              _finalReceived = true;
              _complete();
            }
          },
          listenOptions: SpeechListenOptions(
            localeId: locale,
            listenFor: const Duration(seconds: 60),
            pauseFor: Duration(seconds: keepListening ? 60 : 2),
            contextualPhrases: language == 'ar'
                ? ['فلوسي', 'كريدت', 'ديبت', 'رصيد', 'راتب', 'سي آي بي']
                : ['Floosy', 'CIB', 'credit limit', 'salary'],
            listenMode: ListenMode.dictation,
            partialResults: true,
            cancelOnError: true,
            enableHapticFeedback: true,
          ),
        )
        .timeout(
          const Duration(seconds: 6),
          onTimeout: () => throw const AssistantSpeechException(
            AssistantSpeechFailure.timeout,
          ),
        );
    if (!active()) return;
    await _ready!.future.timeout(
      const Duration(seconds: 4),
      onTimeout: () =>
          throw const AssistantSpeechException(AssistantSpeechFailure.timeout),
    );
  }

  @override
  Future<void> stop() => _speech.stop();
  @override
  Future<void> cancel() async {
    _generation++;
    _done = null;
    _error = null;
    _signalReady();
    await _speech.cancel();
  }
}
