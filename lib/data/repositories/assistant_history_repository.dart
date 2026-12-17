import '../../domain/repositories/assistant_history_repository.dart';
import '../local/datasources/private_record_store.dart';

/// Headers are separate so history never decodes every image or chat at once.
class LocalAssistantHistoryRepository implements AssistantHistoryRepository {
  final PrivateRecordStore store;
  LocalAssistantHistoryRepository(this.store);
  void _owner(String user) {
    if (store.owner != user) throw StateError('Account changed');
  }

  AssistantConversation _header(Map<String, dynamic> row) =>
      AssistantConversation(
        id: row['id'] as String,
        title: row['title'] as String,
        updatedAt: DateTime.parse(row['updated_at'] as String),
      );
  @override
  Future<List<AssistantConversation>> list(String userId) async {
    _owner(userId);
    final rows = await store.list('assistant_threads', userId: userId);
    _owner(userId);
    return rows.map(_header).toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  }

  @override
  Future<AssistantConversation?> get(String userId, String id) async {
    _owner(userId);
    final header = await store.get('assistant_threads', id);
    _owner(userId);
    if (header == null) return null;
    final data = await store.get('assistant_thread_messages', id);
    _owner(userId);
    final messages = <Map<String, dynamic>>[];
    for (final raw in data?['messages'] as List? ?? []) {
      final message = Map<String, dynamic>.from(raw as Map);
      if (message['image_ref'] is String) {
        final image = await store.get(
          'assistant_chat_images',
          message['image_ref'] as String,
        );
        _owner(userId);
        if (image != null) message['image'] = image['image'];
      }
      if (message['voice_ref'] is String) {
        final audio = await store.get(
          'assistant_chat_audio',
          message['voice_ref'] as String,
        );
        _owner(userId);
        if (audio != null) message['voice'] = audio['voice'];
      }
      messages.add(message);
    }
    final value = _header(header);
    return AssistantConversation(
      id: value.id,
      title: value.title,
      updatedAt: value.updatedAt,
      messages: messages,
    );
  }

  @override
  Future<void> save(String userId, AssistantConversation conversation) =>
      store.database.transaction(() async {
        _owner(userId);
        final messages = <Map<String, dynamic>>[];
        for (var i = 0; i < conversation.messages.length; i++) {
          final message = Map<String, dynamic>.from(conversation.messages[i]);
          if (message['image'] != null) {
            final image = message.remove('image');
            final ref = '${conversation.id}/$i';
            if (await store.get('assistant_chat_images', ref) == null) {
              await store.put('assistant_chat_images', {
                'id': ref,
                'image': image,
              }, userId: userId);
            }
            message['image_ref'] = ref;
          }
          // الصوت منفصل مثل الصور حتى لا يُعاد تشفيره مع كل رد نصي جديد.
          if (message['voice'] != null) {
            final voice = message.remove('voice');
            final ref = '${conversation.id}/$i';
            if (await store.get('assistant_chat_audio', ref) == null) {
              await store.put('assistant_chat_audio', {
                'id': ref,
                'voice': voice,
              }, userId: userId);
            }
            message['voice_ref'] = ref;
          }
          messages.add(message);
        }
        await store.put('assistant_thread_messages', {
          'id': conversation.id,
          'messages': messages,
        }, userId: userId);
        await store.put('assistant_threads', {
          'id': conversation.id,
          'title': conversation.title,
          'updated_at': conversation.updatedAt.toUtc().toIso8601String(),
        }, userId: userId);
        _owner(userId);
      });
  @override
  Future<void> delete(
    String userId,
    String id,
  ) => store.database.transaction(() async {
    _owner(userId);
    await store.database.customStatement(
      "DELETE FROM private_records WHERE owner=? AND ((kind IN ('assistant_threads','assistant_thread_messages') AND id=?) OR (kind IN ('assistant_chat_images','assistant_chat_audio') AND substr(id,1,?)=?))",
      [userId, id, id.length + 1, '$id/'],
    );
    _owner(userId);
  });
}
