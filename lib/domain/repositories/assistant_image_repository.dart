import '../entities/generated_item_image.dart';
import '../entities/item_model.dart';

abstract interface class AssistantImageGenerator {
  Future<GeneratedItemImage> generateItemImage(String prompt);
}

abstract interface class AssistantImageStore {
  /// Atomically create an item or update its image in the encrypted local vault.
  Future<Item> save({
    required String userId,
    required GeneratedItemImage image,
    String? itemId,
    String? name,
    String? nameAr,
    int? priceMinor,
    String? expectedImageReference,
    String? cardId,
  });
}
