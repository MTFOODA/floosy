import '../entities/assistant_reply.dart';

abstract interface class FinancialAssistantRepository {
  Future<AssistantReply> reply({
    required List<Map<String, dynamic>> messages,
    required Map<String, dynamic> context,
    required bool arabic,
  });
}
