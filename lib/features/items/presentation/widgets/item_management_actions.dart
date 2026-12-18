import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:uuid/uuid.dart';
import '../../../../core/localization/app_localizations.dart';
import '../../../../domain/entities/item_model.dart';
import '../../../../domain/entities/recurring_item.dart';
import '../../../../domain/usecases/save_item.dart';
import '../../../auth/presentation/cubit/auth_cubit.dart';
import '../cubit/items_cubit.dart';
import '../../../dashboard/presentation/cubit/finance_cubit.dart';
import '../cubit/recurring_items_cubit.dart';
import 'item_editor_dialog.dart';

Future<void> showItemEditor(BuildContext context, [Item? existing]) async {
  final recurring = context.read<RecurringItemsCubit>();
  final items = context.read<ItemsCubit>();
  final auth = context.read<AuthCubit>();
  final user = auth.state.userId;
  if (user == null) return;
  final plan = recurring.state.schedules
      .where((p) => p.itemId == existing?.id)
      .firstOrNull;
  final result = await showDialog<ItemEditorResult>(
    context: context,
    builder: (_) => ItemEditorDialog(
      existing: existing,
      existingSchedule: plan,
      initialCardId: context.read<FinanceCubit>().state.value?.card?.id,
      requestReminderPermission: recurring.repository?.requestPermission,
    ),
  );
  if (result == null || !context.mounted || auth.state.userId != user) return;
  try {
    final item = await items.save(
      ItemDraft(
        existing: existing,
        userId: user,
        name: result.name,
        nameAr: result.nameAr,
        priceMinor: result.priceMinor,
        icon: '',
        pickedImagePath: result.pickedImagePath,
      ),
    );
    if (auth.state.userId != user) return;
    final repository = recurring.repository;
    if (repository != null) {
      final d = result.schedule;
      await recurring.save(
        RecurringItem(
          itemId: item.id,
          revision: const Uuid().v4(),
          enabled: d.enabled,
          mutedUntil: plan?.mutedUntil,
          timeZone: plan != null && !plan.revision.startsWith('item-card-')
              ? plan.timeZone
              : await repository.deviceTimeZone(),
          cardId: d.cardId ?? '',
          startDate: d.startDate,
          hour: d.time.hour,
          minute: d.time.minute,
          repeat: d.repeat,
          calendar: d.calendar,
          weekdays: d.weekdays,
          payWithCash: d.payWithCash,
        ),
      );
    }
    await items.reload();
  } catch (_) {
    if (context.mounted) {
      _message(context, AppLocalizations.s(context)['error']);
    }
  }
}

enum _ItemAction { edit, mute, suspend, delete }

Future<void> showItemActions(BuildContext context, Item item) async {
  final l = AppLocalizations.s(context);
  final items = context.read<ItemsCubit>();
  final recurring = context.read<RecurringItemsCubit>();
  final auth = context.read<AuthCubit>();
  final user = auth.state.userId;
  if (user == null || item.userId != user) return;
  final plan = recurring.state.schedules
      .where((p) => p.itemId == item.id)
      .firstOrNull;
  final muted = plan?.isMuted(DateTime.now()) == true;
  final selected = await showModalBottomSheet<_ItemAction>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    constraints: BoxConstraints(
      maxHeight: MediaQuery.sizeOf(context).height * .85,
    ),
    builder: (sheetContext) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: Text(
                l.isArabic ? item.nameAr ?? item.name : item.name,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: Text(l['edit']),
              onTap: () => Navigator.pop(sheetContext, _ItemAction.edit),
            ),
            ListTile(
              leading: const Icon(Icons.notifications_paused_outlined),
              title: Text(
                l.isArabic
                    ? (muted
                          ? 'التنبيهات متوقفة اليوم'
                          : 'إيقاف التنبيهات لليوم فقط')
                    : (muted
                          ? 'Reminders muted today'
                          : 'Mute reminders for today'),
              ),
              enabled: item.isActive && plan?.enabled == true && !muted,
              onTap: () => Navigator.pop(sheetContext, _ItemAction.mute),
            ),
            ListTile(
              leading: Icon(
                item.isActive
                    ? Icons.pause_circle_outline
                    : Icons.play_circle_outline,
              ),
              title: Text(
                l.isArabic
                    ? (item.isActive ? 'تعليق مؤقت' : 'إعادة تفعيل العنصر')
                    : (item.isActive ? 'Suspend item' : 'Resume item'),
              ),
              subtitle: Text(
                l.isArabic
                    ? 'احتفظ بالعنصر وإعداداته لوقت ما تحتاجه'
                    : 'Keep the item and its settings for later',
              ),
              onTap: () => Navigator.pop(sheetContext, _ItemAction.suspend),
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: Text(l['delete']),
              onTap: () => Navigator.pop(sheetContext, _ItemAction.delete),
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    ),
  );
  if (selected == null || !context.mounted || auth.state.userId != user) return;
  try {
    switch (selected) {
      case _ItemAction.edit:
        await showItemEditor(context, item);
      case _ItemAction.mute:
        await recurring.muteToday(item.id);
        if (context.mounted) {
          _message(
            context,
            l.isArabic
                ? 'تنبيهات العنصر هترجع تلقائيًا بكرة'
                : 'Reminders resume automatically tomorrow',
          );
        }
      case _ItemAction.suspend:
        await items.updateItem(item.copyWith(isActive: !item.isActive));
        await recurring.reload();
        await items.reload();
      case _ItemAction.delete:
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text(l['delete']),
            content: Text(
              l.isArabic
                  ? 'حذف «${item.nameAr ?? item.name}» من العناصر؟ هيفضل سجل المعاملات محفوظ.'
                  : 'Delete “${item.name}” from your items? Existing transactions will be kept.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: Text(l['cancel']),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: Text(l['delete']),
              ),
            ],
          ),
        );
        if (confirmed != true || auth.state.userId != user) return;
        await items.archiveItem(item.id);
        await recurring.remove(item.id);
        await items.reload();
    }
  } catch (_) {
    if (context.mounted) _message(context, l['error']);
  }
}

void _message(BuildContext context, String message) => ScaffoldMessenger.of(
  context,
).showSnackBar(SnackBar(content: Text(message)));
