import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:floosy/domain/entities/item_model.dart';
import 'package:floosy/domain/repositories/item_repository.dart';
import 'package:floosy/domain/repositories/financial_queries_repository.dart';
import 'package:floosy/domain/usecases/load_items.dart';
import 'package:floosy/features/items/presentation/cubit/items_cubit.dart';

class _Items extends Fake implements ItemRepository {
  final pending = Completer<List<Item>>();
  @override
  Future<List<Item>> getAllItems(String user) => pending.future;
}

class _Queries extends Fake implements FinancialQueriesRepository {
  @override
  Future<Map<String, int>> getConfirmedItemUsageCounts(
    String user,
    int year,
    int month,
  ) async => {'old': 3};
  @override
  Future<bool> isHighFrequency({
    required String userId,
    required String itemId,
  }) async => true;
}

void main() {
  const old = Item(id: 'old', userId: 'u', name: 'Coffee', priceMinor: 5000);
  const created = Item(
    id: 'new',
    userId: 'u',
    name: 'Breakfast',
    priceMinor: 7000,
    imageUrl: 'vault-media:new-image',
  );

  test(
    'committed image item is visible immediately and a pre-write read cannot remove it',
    () async {
      final repository = _Items();
      final cubit = ItemsCubit(repository, _Queries(), () => 'u', () {});
      addTearDown(cubit.close);
      cubit.clear(
        const ItemsSnapshot(
          all: [old],
          usage: {'old': 3},
          highFrequency: {'old': true},
        ),
      );
      final obsoleteRead = cubit.reload();
      expect(cubit.state.isLoading, true);
      cubit.applyCommittedItem(created);
      expect(cubit.state.isLoading, false);
      expect(cubit.state.value!.active, contains(created));
      expect(cubit.state.value!.usage['old'], 3);
      expect(cubit.state.value!.highFrequency['old'], true);
      repository.pending.complete([old]);
      await obsoleteRead;
      expect(cubit.state.value!.active.map((item) => item.id), ['new', 'old']);
      expect(cubit.state.value!.active.first.imageUrl, 'vault-media:new-image');
    },
  );

  test(
    'image replacement updates the same visible item without waiting for a full refresh',
    () async {
      final cubit = ItemsCubit(_Items(), _Queries(), () => 'u', () {});
      addTearDown(cubit.close);
      cubit.clear(const ItemsSnapshot(all: [old]));
      final updated = old.copyWith(imageUrl: 'vault-media:replacement');
      cubit.applyCommittedItem(updated);
      expect(cubit.state.value!.all, [updated]);
      expect(cubit.state.value!.all.single.priceMinor, old.priceMinor);
      cubit.applyCommittedItem(updated);
      expect(cubit.state.value!.all, hasLength(1));
    },
  );

  test(
    'another account or a disposed screen cannot receive a late committed item',
    () async {
      String? owner = 'other';
      final cubit = ItemsCubit(_Items(), _Queries(), () => owner, () {});
      cubit.clear(const ItemsSnapshot());
      cubit.applyCommittedItem(created);
      expect(cubit.state.value!.all, isEmpty);
      owner = 'u';
      cubit.applyCommittedItem(created);
      expect(cubit.state.value!.all, [created]);
      await cubit.close();
      cubit.applyCommittedItem(old);
      expect(cubit.state.value!.all, [created]);
    },
  );
}
