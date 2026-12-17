import 'dart:convert';
import 'dart:typed_data';

/// تسجيل WAV محلي؛ يُحفظ مع المحادثة المشفّرة ولا يدخل سياق الدفتر.
class AssistantVoiceClip {
  final Uint8List bytes;
  final Duration duration;
  final List<double> levels;
  const AssistantVoiceClip(this.bytes, this.duration, this.levels);

  /// لا نسجل المسار المؤقت أو رابطًا عامًا للصوت.
  Map<String, dynamic> toJson() => {
    'wav': base64Encode(bytes),
    'milliseconds': duration.inMilliseconds,
    'levels': levels,
  };

  /// يرفض التسجيلات الكبيرة أو غير الصالحة عند استعادة السجل.
  factory AssistantVoiceClip.fromJson(Map<String, dynamic> json) {
    final data = base64Decode(json['wav'] as String);
    final milliseconds = json['milliseconds'] as int;
    if (data.length < 44 ||
        data.length > 3000000 ||
        milliseconds < 0 ||
        milliseconds > 90000) {
      throw const FormatException('Invalid voice clip');
    }
    return AssistantVoiceClip(
      data,
      Duration(milliseconds: milliseconds),
      (json['levels'] as List)
          .take(128)
          .map((v) => (v as num).toDouble().clamp(0.0, 1.0))
          .toList(),
    );
  }
}
