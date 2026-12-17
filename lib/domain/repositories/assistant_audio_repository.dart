import '../entities/assistant_voice_clip.dart';

/// تفريغ تسجيل اختاره المستخدم فقط؛ لا يرسل بيانات مالية إضافية.
abstract interface class AssistantAudioRepository {
  Future<String> transcribe(AssistantVoiceClip clip, {required bool arabic});
}
