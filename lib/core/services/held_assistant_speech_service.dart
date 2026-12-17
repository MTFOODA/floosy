import 'dart:async';
import 'assistant_speech_service.dart';

/// Keeps one user-controlled recording across the phone recognizer's short
/// sessions. Silence never submits; releasing the control or Send does.
class HeldAssistantSpeechService
    implements AssistantSpeechService, AssistantSpeechLevels {
  @override
  Stream<double> get levels => delegate is AssistantSpeechLevels
      ? (delegate as AssistantSpeechLevels).levels
      : const Stream<double>.empty();
  final AssistantSpeechService delegate;
  HeldAssistantSpeechService(this.delegate);
  int _generation = 0;
  int _segment = 0;
  bool _active = false, _starting = false, _stopping = false;
  String _language = 'ar', _confirmed = '', _current = '';
  Timer? _restart, _stopTimeout;
  void Function(String)? _text;
  void Function()? _done;
  void Function(AssistantSpeechFailure)? _error;
  String get _transcript =>
      [_confirmed, _current].where((s) => s.isNotEmpty).join(' ');

  @override
  Future<void> start({
    required String language,
    bool keepListening = false,
    required void Function(String) onText,
    required void Function() onDone,
    required void Function(AssistantSpeechFailure) onError,
  }) async {
    final cleanup = cancel();
    final generation = _generation;
    await cleanup;
    if (generation != _generation) return;
    _active = true;
    _stopping = false;
    _language = language;
    _confirmed = '';
    _current = '';
    _text = onText;
    _done = onDone;
    _error = onError;
    await _listen(generation);
  }

  bool _valid(int generation) => _active && generation == _generation;

  Future<void> _listen(int generation) async {
    if (!_valid(generation) || _stopping) return;
    final segment = ++_segment;
    bool currentSegment() => _valid(generation) && segment == _segment;
    _starting = true;
    try {
      await delegate.start(
        language: _language,
        keepListening: true,
        onText: (words) {
          if (!currentSegment()) return;
          _current = words.trim();
          _text?.call(_transcript);
        },
        onDone: () {
          if (!currentSegment()) return;
          _confirmed = _transcript;
          _current = '';
          _segment++;
          if (_stopping) {
            _finish(generation);
          } else {
            _scheduleRestart(generation);
          }
        },
        onError: (failure) {
          if (!currentSegment()) return;
          if (failure == AssistantSpeechFailure.noSpeech) {
            _confirmed = _transcript;
            _current = '';
            _segment++;
            if (_stopping) {
              _finish(generation);
            } else {
              _scheduleRestart(generation);
            }
          } else {
            _fail(generation, failure);
          }
        },
      );
    } on AssistantSpeechException catch (error) {
      _fail(generation, error.failure);
    } catch (_) {
      _fail(generation, AssistantSpeechFailure.unavailable);
    } finally {
      if (_valid(generation)) _starting = false;
    }
  }

  void _scheduleRestart(int generation) {
    if (_restart != null || !_valid(generation)) return;
    final cleanup = delegate.cancel();
    _restart = Timer(const Duration(milliseconds: 180), () async {
      _restart = null;
      if (!_valid(generation) || _stopping) return;
      try {
        await cleanup;
        if (_valid(generation) && !_stopping) await _listen(generation);
      } catch (_) {
        _fail(generation, AssistantSpeechFailure.unavailable);
      }
    });
  }

  void _finish(int generation) {
    if (!_valid(generation)) return;
    final done = _done;
    _active = false;
    _stopping = false;
    _starting = false;
    _restart?.cancel();
    _restart = null;
    _stopTimeout?.cancel();
    _stopTimeout = null;
    unawaited(delegate.cancel());
    done?.call();
  }

  void _fail(int generation, AssistantSpeechFailure failure) {
    if (!_valid(generation)) return;
    final error = _error;
    unawaited(cancel());
    error?.call(failure);
  }

  @override
  Future<void> stop() async {
    if (!_active || _stopping) return;
    final generation = _generation;
    _stopping = true;
    if (_restart != null || _starting) {
      _finish(generation);
      return;
    }
    // Give the recognizer its final-result window; some implementations return
    // no callback when stopped during silence, so retain the last known words.
    _stopTimeout = Timer(const Duration(seconds: 3), () => _finish(generation));
    try {
      await delegate.stop();
    } catch (_) {
      _fail(generation, AssistantSpeechFailure.unavailable);
    }
  }

  @override
  Future<void> cancel() async {
    _generation++;
    _active = false;
    _starting = false;
    _stopping = false;
    _restart?.cancel();
    _restart = null;
    _stopTimeout?.cancel();
    _stopTimeout = null;
    _text = null;
    _done = null;
    _error = null;
    await delegate.cancel();
  }
}
