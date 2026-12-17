import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;
import 'package:http/http.dart' as http;
import '../../domain/entities/assistant_reply.dart';
import '../../domain/repositories/financial_assistant_repository.dart';
import '../../domain/repositories/assistant_image_repository.dart';
import '../../domain/entities/generated_item_image.dart';
import '../../domain/entities/assistant_voice_clip.dart';
import '../../domain/repositories/assistant_audio_repository.dart';

/// A separate, explicitly enabled path. The general financial network boundary
/// remains closed. Provider secrets never enter the Flutter application.
class HostedFinancialAssistant
    implements
        FinancialAssistantRepository,
        AssistantImageGenerator,
        AssistantAudioRepository {
  final http.Client client;
  final Uri endpoint;
  final String publishableKey;
  final String? Function() accessToken;
  HostedFinancialAssistant({
    required this.client,
    required this.endpoint,
    required this.publishableKey,
    required this.accessToken,
  }) {
    if (endpoint.scheme != 'https' ||
        endpoint.path != '/functions/v1/financial-assistant' ||
        endpoint.hasQuery ||
        endpoint.hasFragment) {
      throw ArgumentError('Invalid assistant endpoint');
    }
  }

  AssistantFailure _failure(http.Response response, {bool image = false}) {
    String? code;
    try {
      code = (jsonDecode(response.body) as Map)['error'] as String?;
    } catch (_) {
      /* A proxy may return HTML. */
    }
    return switch (code) {
      'provider_timeout' => AssistantFailure.timedOut,
      'provider_busy' ||
      'provider_unavailable' => AssistantFailure.providerBusy,
      'provider_configuration' => AssistantFailure.notConfigured,
      'invalid_response' ||
      'invalid_request' => AssistantFailure.invalidResponse,
      'invalid_image' ||
      'image_provider_unavailable' => AssistantFailure.imageUnavailable,
      'response_blocked' => AssistantFailure.responseBlocked,
      _ =>
        response.statusCode == 504
            ? AssistantFailure.timedOut
            : image
            ? AssistantFailure.imageUnavailable
            : AssistantFailure.providerBusy,
    };
  }

  /// يرسل الصوت المختار فقط، مع التحقق من الجلسة بعد التفريغ أيضًا.
  @override
  Future<String> transcribe(
    AssistantVoiceClip clip, {
    required bool arabic,
  }) async {
    if (clip.bytes.length > 3000000 ||
        clip.duration > const Duration(seconds: 90)) {
      throw const FormatException('Voice note too large');
    }
    final token = accessToken();
    if (token == null) {
      throw const AssistantException(AssistantFailure.signedOut);
    }
    try {
      final response = await client
          .post(
            endpoint,
            headers: {
              'Authorization': 'Bearer $token',
              'apikey': publishableKey,
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'mode': 'transcribe',
              'audio': base64Encode(clip.bytes),
              'language': arabic ? 'ar' : 'en',
            }),
          )
          .timeout(const Duration(seconds: 65));
      if (!_sameSession(token) ||
          response.statusCode == 401 ||
          response.statusCode == 403) {
        throw const AssistantException(AssistantFailure.signedOut);
      }
      if (response.statusCode == 429) {
        throw const AssistantException(AssistantFailure.rateLimited);
      }
      if (response.statusCode != 200) {
        throw AssistantException(_failure(response));
      }
      final text = (jsonDecode(response.body) as Map)['text'];
      if (text is! String || text.trim().isEmpty || text.length > 2000) {
        throw const FormatException('Invalid transcript');
      }
      return text.trim();
    } on AssistantException {
      rethrow;
    } on TimeoutException {
      throw const AssistantException(AssistantFailure.timedOut);
    } catch (_) {
      throw const AssistantException(AssistantFailure.unavailable);
    }
  }

  // A refresh rotates the access token without changing the signed-in session.
  // This is only a stale-response guard; server Auth still verifies every JWT.
  bool _sameSession(String sent) {
    final current = accessToken();
    if (current == sent) return true;
    if (current == null) return false;
    try {
      Map claims(String jwt) =>
          jsonDecode(
                utf8.decode(
                  base64Url.decode(base64Url.normalize(jwt.split('.')[1])),
                ),
              )
              as Map;
      final a = claims(sent), b = claims(current);
      return a['sub'] is String &&
          a['session_id'] is String &&
          a['sub'] == b['sub'] &&
          a['session_id'] == b['session_id'];
    } catch (_) {
      return false;
    }
  }

  @override
  Future<GeneratedItemImage> generateItemImage(String prompt) async {
    if (prompt.trim().isEmpty || prompt.length > 800) {
      throw const FormatException('Invalid image description');
    }
    final token = accessToken();
    if (token == null) {
      throw const AssistantException(AssistantFailure.signedOut);
    }
    try {
      final response = await client
          .post(
            endpoint,
            headers: {
              'Authorization': 'Bearer $token',
              'apikey': publishableKey,
              'Content-Type': 'application/json',
            },
            body: jsonEncode({'mode': 'image', 'prompt': prompt}),
          )
          .timeout(const Duration(seconds: 65));
      if (!_sameSession(token) ||
          response.statusCode == 401 ||
          response.statusCode == 403) {
        throw const AssistantException(AssistantFailure.signedOut);
      }
      if (response.statusCode == 503) {
        throw const AssistantException(AssistantFailure.imageNotConfigured);
      }
      if (response.statusCode == 429) {
        throw const AssistantException(AssistantFailure.rateLimited);
      }
      if (response.statusCode != 200) {
        throw AssistantException(_failure(response, image: true));
      }
      final image = GeneratedItemImage.fromJson(
        jsonDecode(response.body) as Map<String, dynamic>,
      );
      final buffer = await ui.ImmutableBuffer.fromUint8List(image.bytes);
      ui.ImageDescriptor? descriptor;
      try {
        descriptor = await ui.ImageDescriptor.encoded(buffer);
        if (descriptor.width < 1 ||
            descriptor.height < 1 ||
            descriptor.width > 2048 ||
            descriptor.height > 2048) {
          throw const FormatException('Invalid image dimensions');
        }
        final codec = await descriptor.instantiateCodec(targetWidth: 512);
        try {
          final frame = await codec.getNextFrame();
          frame.image.dispose();
        } finally {
          codec.dispose();
        }
      } finally {
        descriptor?.dispose();
        buffer.dispose();
      }
      if (!_sameSession(token)) {
        throw const AssistantException(AssistantFailure.signedOut);
      }
      return image;
    } on AssistantException {
      rethrow;
    } on TimeoutException {
      throw const AssistantException(AssistantFailure.timedOut);
    } on FormatException {
      throw const AssistantException(AssistantFailure.invalidResponse);
    } catch (_) {
      throw const AssistantException(AssistantFailure.unavailable);
    }
  }

  @override
  Future<AssistantReply> reply({
    required List<Map<String, dynamic>> messages,
    required Map<String, dynamic> context,
    required bool arabic,
  }) async {
    final token = accessToken();
    if (token == null) {
      throw const AssistantException(AssistantFailure.signedOut);
    }
    try {
      final response = await client
          .post(
            endpoint,
            headers: {
              'Authorization': 'Bearer $token',
              'apikey': publishableKey,
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'messages': messages,
              'context': context,
              'language': arabic ? 'ar' : 'en',
            }),
          )
          .timeout(const Duration(seconds: 75));
      if (!_sameSession(token)) {
        throw const AssistantException(AssistantFailure.signedOut);
      }
      if (response.statusCode == 429) {
        throw const AssistantException(AssistantFailure.rateLimited);
      }
      if (response.statusCode == 401 || response.statusCode == 403) {
        throw const AssistantException(AssistantFailure.signedOut);
      }
      if (response.statusCode == 503 || response.statusCode == 404) {
        throw const AssistantException(AssistantFailure.notConfigured);
      }
      if (response.statusCode != 200) {
        throw AssistantException(_failure(response));
      }
      return AssistantReply.fromJson(
        jsonDecode(response.body) as Map<String, dynamic>,
      );
    } on AssistantException {
      rethrow;
    } on TimeoutException {
      throw const AssistantException(AssistantFailure.timedOut);
    } on FormatException {
      throw const AssistantException(AssistantFailure.invalidResponse);
    } on TypeError {
      throw const AssistantException(AssistantFailure.invalidResponse);
    } catch (_) {
      throw const AssistantException(AssistantFailure.unavailable);
    }
  }
}
