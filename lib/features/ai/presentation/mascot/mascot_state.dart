import 'package:flutter/foundation.dart';

/// حالات فلوسي؛ مصدرها التسجيل والطلب والحفظ، وليس ردودًا مالية مصطنعة.
enum MascotState {
  idle,
  listening,
  recordingLocked,
  thinking,
  analyzing,
  speaking,
  happy,
  surprised,
  error,
  offline,
}

/// وصف الوجه منفصل عن حركة الجسم حتى تظل العينان داخل الشريط العلوي.
class MascotExpression {
  final double eyes, brows, smile, mouth;
  const MascotExpression(this.eyes, this.brows, this.smile, this.mouth);

  /// يحوّل حالة المساعد إلى تعبير قابل للاستيفاء التدريجي.
  factory MascotExpression.forState(MascotState state) => switch (state) {
    MascotState.listening ||
    MascotState.recordingLocked => const MascotExpression(1.08, -.6, .4, .12),
    MascotState.thinking ||
    MascotState.analyzing => const MascotExpression(.88, -.9, .15, .08),
    MascotState.speaking => const MascotExpression(1, -.2, .7, .35),
    MascotState.happy => const MascotExpression(.9, -.8, 1, .35),
    MascotState.surprised => const MascotExpression(1.2, -1, .1, .8),
    MascotState.error => const MascotExpression(.9, .6, -.4, .08),
    MascotState.offline => const MascotExpression(.8, .2, .35, .04),
    MascotState.idle => const MascotExpression(1, 0, .65, .08),
  };
}

/// يختار الحالة من أحداث حقيقية، بأولوية للميكروفون والحفظ الجاري.
MascotState resolveMascotState({
  required bool enabled,
  required bool listening,
  required bool locked,
  required bool thinking,
  required bool analyzing,
  bool speaking = false,
  bool error = false,
  bool saved = false,
}) {
  if (!enabled) return MascotState.offline;
  if (listening) {
    return locked ? MascotState.recordingLocked : MascotState.listening;
  }
  if (speaking) return MascotState.speaking;
  if (analyzing) return MascotState.analyzing;
  if (thinking) return MascotState.thinking;
  if (error) return MascotState.error;
  if (saved) return MascotState.happy;
  return MascotState.idle;
}

/// قيمة شدة حقيقية من الميكروفون؛ الصفر يعني عدم توافر قياس صوتي.
class MascotAudioLevel extends ValueNotifier<double> {
  MascotAudioLevel() : super(0);
  void update(double level) => value = level.isFinite ? level.clamp(0, 1) : 0;
}
