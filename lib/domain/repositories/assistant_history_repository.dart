class AssistantConversation {
  final String id, title;
  final DateTime updatedAt;
  final List<Map<String, dynamic>> messages;
  const AssistantConversation({
    required this.id,
    required this.title,
    required this.updatedAt,
    this.messages = const [],
  });
}

abstract interface class AssistantHistoryRepository {
  Future<List<AssistantConversation>> list(String userId);
  Future<AssistantConversation?> get(String userId, String id);
  Future<void> save(String userId, AssistantConversation conversation);
  Future<void> delete(String userId, String id);
}
