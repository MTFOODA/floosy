import 'dart:math' as math;
import 'package:flutter/animation.dart';
import 'package:flutter/foundation.dart';
import 'mascot_state.dart';

/// ساعة رسم واحدة تعزل حركة فلوسي عن إعادة بناء المحادثة.
class MascotAnimationController extends ChangeNotifier {
  final AnimationController clock;
  MascotState state = MascotState.idle;
  MascotState previous = MascotState.idle;
  double changedAt = 0, tappedAt = -10;
  bool reducedMotion = false;
  double _elapsedOffset = 0;
  Offset gaze = Offset.zero;

  MascotAnimationController({required TickerProvider vsync})
    : clock = AnimationController(
        vsync: vsync,
        duration: const Duration(days: 1),
      ) {
    clock.addListener(notifyListeners);
  }

  double get seconds =>
      _elapsedOffset + (clock.lastElapsedDuration?.inMicroseconds ?? 0) / 1e6;
  double get transition =>
      reducedMotion ? 1 : ((seconds - changedAt) / .32).clamp(0, 1);
  double get reaction =>
      reducedMotion ? 0 : (1 - (seconds - tappedAt) / .85).clamp(0, 1);
  double get blink {
    if (reducedMotion) return 0;
    final t = seconds % 11.9;
    for (final at in [2.3, 6.1, 6.55, 10.4]) {
      final distance = (t - at).abs();
      if (distance < .095) return 1 - distance / .095;
    }
    return 0;
  }

  /// يوقف المؤقت في الخلفية وعند طلب تقليل الحركة.
  void configure({required MascotState next, required bool animate}) {
    if (next != state) {
      previous = state;
      state = next;
      changedAt = seconds;
      if (next == MascotState.happy) tappedAt = seconds;
    }
    reducedMotion = !animate;
    if (animate && !clock.isAnimating) {
      _elapsedOffset = seconds;
      clock.repeat();
    }
    if (!animate && clock.isAnimating) clock.stop();
  }

  /// النظرة تتحرك داخل حد آمن فلا تخرج الحدقتان من بياض العين.
  void look(Offset value) {
    gaze = Offset(value.dx.clamp(-1, 1), value.dy.clamp(-1, 1));
    notifyListeners();
  }

  /// رد فعل قصير مستقل؛ يعود تلقائيًا لحالة التسجيل أو التفكير الحالية.
  void tap() {
    tappedAt = seconds;
    notifyListeners();
  }

  double get float => reducedMotion ? 0 : math.sin(seconds * 1.8);

  @override
  void dispose() {
    clock.dispose();
    super.dispose();
  }
}
