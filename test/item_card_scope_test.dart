import 'package:flutter_test/flutter_test.dart';
import 'package:floosy/domain/entities/item_model.dart';
import 'package:floosy/domain/entities/recurring_item.dart';
import 'package:floosy/domain/usecases/load_items.dart';

void main() {
  test(
    'items belong to their assigned card even with reminders switched off',
    () {
      final snapshot = ItemsSnapshot(
        all: [
          for (final id in ['a', 'b', 'legacy'])
            Item(id: id, userId: 'u', name: id, priceMinor: 500),
        ],
      );
      final assignments = [
        RecurringItem.cardAssignment('a', 'card-a'),
        RecurringItem.cardAssignment('b', 'card-b'),
      ];
      expect(snapshot.forCard('card-a', assignments).map((i) => i.id), ['a']);
      expect(snapshot.forCard('card-b', assignments).map((i) => i.id), ['b']);
      expect(snapshot.forCard(null, assignments), isEmpty);
      expect(
        snapshot
            .forCard('card-a', assignments, unassigned: true)
            .map((i) => i.id),
        ['legacy'],
      );
    },
  );
  test(
    'reassignment moves the item instead of leaving it under both cards',
    () {
      const snapshot = ItemsSnapshot(
        all: [Item(id: 'i', userId: 'u', name: 'Test', priceMinor: 500)],
      );
      final assignment = [RecurringItem.cardAssignment('i', 'card-b')];
      expect(snapshot.forCard('card-a', assignment), isEmpty);
      expect(snapshot.forCard('card-b', assignment), hasLength(1));
    },
  );
}
