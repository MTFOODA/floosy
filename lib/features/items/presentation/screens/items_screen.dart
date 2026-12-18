import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:floosy/features/auth/presentation/cubit/auth_cubit.dart';
import 'package:floosy/features/items/presentation/cubit/items_cubit.dart';
import 'package:go_router/go_router.dart';
import '../../../../core/localization/app_localizations.dart';
import '../../../../core/utils/app_logger.dart';
import '../../../../routing/app_routes.dart';
import '../cubit/recurring_items_cubit.dart';
import '../../../dashboard/presentation/cubit/finance_cubit.dart';
import '../widgets/item_management_actions.dart';
import '../widgets/item_photo_card.dart';

/// Item management — lives INSIDE Settings per product spec.
///
/// Add / Edit / Disable-Enable / Delete items with name, price and image.
/// Images and schedules are stored in the encrypted device vault.
class ItemsScreen extends StatefulWidget {
  const ItemsScreen({super.key});

  @override
  State<ItemsScreen> createState() => _ItemsScreenState();
}

class _ItemsScreenState extends State<ItemsScreen> {
  bool _unassigned = false;
  @override
  Widget build(BuildContext context) {
    final userId = context.watch<AuthCubit>().state.userId;
    final l = AppLocalizations.s(context);
    final recurring = context.watch<RecurringItemsCubit>().state;

    if (userId == null) {
      return Scaffold(
        appBar: AppBar(title: Text(l['activeItems'])),
        body: Center(child: Text(l['error'])),
      );
    }

    final itemsAsync = context.watch<ItemsCubit>().state.map(
      (data) => data.forCard(
        context.watch<FinanceCubit>().state.value?.card?.id,
        recurring.schedules,
        unassigned: _unassigned,
      ),
    );

    return Scaffold(
      appBar: AppBar(
        title: Text(l[_unassigned ? 'itemsUnassigned' : 'activeItems']),
        actions: [
          IconButton(
            tooltip: l['itemsUnassigned'],
            onPressed: () => setState(() => _unassigned = !_unassigned),
            icon: Icon(_unassigned ? Icons.link_off : Icons.link),
          ),
        ],
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () {
            logInfo('NAV_BACK items → previous route');
            context.canPop() ? context.pop() : context.go(AppRoutes.settings);
          },
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => showItemEditor(context),
        icon: const Icon(Icons.add),
        label: Text(l['addItem']),
      ),
      body: itemsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(l['failedToLoad']),
              const SizedBox(height: 12),
              ElevatedButton(
                onPressed: () => context.read<ItemsCubit>().reload(),
                child: Text(l['retry']),
              ),
            ],
          ),
        ),
        data: (items) {
          if (items.every((item) => item.isArchived)) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.local_mall_outlined,
                    size: 64,
                    color: Colors.grey[400],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    l['noItems'],
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    l['noItemsSubtitle'],
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.grey[600]),
                  ),
                ],
              ),
            );
          }
          final visible = items.where((item) => !item.isArchived).toList();
          return RefreshIndicator(
            onRefresh: () async {
              await Future.wait([
                context.read<ItemsCubit>().reload(),
                context.read<RecurringItemsCubit>().reload(),
              ]);
            },
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 100),
              physics: const AlwaysScrollableScrollPhysics(),
              children: [
                if (recurring.failed)
                  ListTile(
                    leading: const Icon(Icons.notifications_off_outlined),
                    title: Text(
                      l.isArabic
                          ? 'تعذّر تحديث تنبيهات الموبايل'
                          : 'Could not update phone reminders',
                    ),
                    trailing: IconButton(
                      icon: const Icon(Icons.refresh),
                      onPressed: () =>
                          context.read<RecurringItemsCubit>().reload(),
                    ),
                  ),
                if (recurring.pending.isNotEmpty)
                  ListTile(
                    leading: const Icon(Icons.notifications_active_outlined),
                    title: Text(l['notifications']),
                    trailing: Text('${recurring.pending.length}'),
                    onTap: () => context.push(AppRoutes.notifications),
                  ),
                ItemPhotoGrid(
                  items: visible,
                  schedules: recurring.schedules,
                  onTap: (item) => showItemEditor(context, item),
                  onLongPress: (item) => showItemActions(context, item),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
