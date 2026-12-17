import 'dart:async';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:flutter/foundation.dart';
import '../../../../domain/entities/assistant_language.dart';

/// قراءة اختيارية بمحرك الجهاز؛ لا يدّعي وجود visemes أو شدة صوت غير متاحة.
class AssistantReadAloud {
  FlutterTts? _tts;
  final ValueNotifier<bool> speaking = ValueNotifier(false);
  bool _disposed = false;
  int _generation = 0;

  /// لا يبدأ أي صوت إلا بطلب المستخدم، ويختار اللغة من نص الرد نفسه.
  Future<void> speak(String text, {required bool arabic}) async {
    if (_disposed) return;
    final generation = ++_generation;
    bool active() => !_disposed && generation == _generation;
    final engine = _tts ??= FlutterTts();
    engine.setStartHandler(() {
      if (!_disposed) speaking.value = true;
    });
    void stopped() {
      if (!_disposed) speaking.value = false;
    }

    engine.setCompletionHandler(stopped);
    engine.setCancelHandler(stopped);
    engine.setErrorHandler((_) => stopped());
    await engine.stop();
    if (!active()) return;
    await engine.setLanguage(
      assistantUsesArabic(text, fallback: arabic) ? 'ar-EG' : 'en-US',
    );
    await engine.setSpeechRate(.46);
    if (!active()) return;
    final result = await engine.speak(text.replaceAll(RegExp(r'[#*]'), ''));
    if (result == 0) throw StateError('tts_unavailable');
  }

  /// يوقف القراءة عند الميكروفون أو الخروج من الصفحة.
  Future<void> stop() async {
    _generation++;
    try {
      await _tts?.stop();
    } catch (_) {
      // غياب محرك القراءة لا يعطل إغلاق الصفحة أو استخدام الميكروفون.
    }
    if (!_disposed) speaking.value = false;
  }

  void dispose() {
    _disposed = true;
    unawaited(stop());
    speaking.dispose();
  }
}
