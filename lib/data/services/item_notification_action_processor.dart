import '../../core/utils/money_formatter.dart';
import '../../domain/entities/recurring_item.dart';
import '../repositories/recurring_item_repository.dart';

class ItemNotificationActionProcessor {
  final LocalRecurringItemRepository repository;
  const ItemNotificationActionProcessor(this.repository);

  Future<ItemOccurrence?> call(
    String id,
    String action, {
    String? input,
  }) async {
    if (!{'deduct', 'add', 'skip'}.contains(action)) {
      throw ArgumentError('Unknown action');
    }
    var extra = 0;
    if (action == 'add') {
      final value = parseMoneyMinor(input ?? '');
      if (value == null || value <= 0 || value >= 100000000000000) {
        throw const FormatException('invalid_extra');
      }
      extra = value;
    }
    await repository.resolve(id, skip: action == 'skip', extraMinor: extra);
    return repository.occurrence(id);
  }
}
