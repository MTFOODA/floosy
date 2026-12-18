import 'package:uuid/uuid.dart';
import '../../domain/entities/generated_item_image.dart';
import '../../domain/entities/item_model.dart';
import '../../domain/entities/recurring_item.dart';
import '../../domain/repositories/assistant_image_repository.dart';
import '../../domain/repositories/item_repository.dart';
import '../local/datasources/private_record_store.dart';

class LocalAssistantImageStore implements AssistantImageStore {
  final PrivateRecordStore store;
  final ItemRepository items;
  LocalAssistantImageStore(this.store, this.items);

  @override
  Future<Item> save({
    required String userId,
    required GeneratedItemImage image,
    String? itemId,
    String? name,
    String? nameAr,
    int? priceMinor,
    String? expectedImageReference,
    String? cardId,
  }) => store.database.transaction(() async {
    void checkOwner() {
      if (store.owner != userId) throw StateError('Account changed');
    }

    checkOwner();
    if (cardId != null) {
      final card = await store.get('detected_cards', cardId);
      if (card == null || card['user_id'] != userId) {
        throw StateError('Item card is unavailable');
      }
    }
    var item = itemId == null ? null : await items.getItem(itemId);
    if (itemId != null &&
        (item == null ||
            item.userId != userId ||
            !item.isActive ||
            item.isArchived ||
            item.imageUrl != expectedImageReference)) {
      throw StateError('Item changed; prepare a new preview');
    }
    if (item == null) {
      if (name == null ||
          name.trim().isEmpty ||
          name.length > 80 ||
          priceMinor == null ||
          priceMinor <= 0) {
        throw ArgumentError('Invalid new item');
      }
      checkOwner();
      item = await items.createItem(
        userId: userId,
        name: name.trim(),
        nameAr: nameAr,
        priceMinor: priceMinor,
        currency: 'EGP',
        icon: 'shopping_bag',
      );
    }
    checkOwner();
    // Versioned references keep existing widgets from reusing an older bitmap.
    final mediaId = 'item-images/$userId/${item.id}/${const Uuid().v4()}';
    await store.database.customStatement(
      'INSERT INTO private_media(owner,id,mime,payload) VALUES(?,?,?,?)',
      [userId, mediaId, image.mimeType, packPrivateData(image.bytes)],
    );
    checkOwner();
    final saved = await items.updateItem(
      item.copyWith(imageUrl: 'vault-media:$mediaId'),
    );
    if (itemId == null && cardId != null) {
      await store.put(
        'recurring_items',
        RecurringItem.cardAssignment(saved.id, cardId).toJson(),
      );
    }
    checkOwner();
    return saved;
  });
}
