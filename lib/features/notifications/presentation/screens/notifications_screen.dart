import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../../../../app/app_runtime.dart';
import '../../../../core/localization/app_localizations.dart';
import '../../../../core/theme/app_design_system.dart';
import '../../../../core/utils/money_formatter.dart';
import '../../../../core/widgets/common/item_image.dart';
import '../../../../domain/entities/notification_timeline.dart';
import '../../../../domain/entities/recurring_item.dart';
import '../../../../routing/app_routes.dart';
import '../../../items/presentation/cubit/recurring_items_cubit.dart';
import '../../../items/presentation/widgets/item_occurrence_dialog.dart';

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});
  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  final Map<String, bool> _expanded = {};
  final Set<String> _busy = {};
  String? _focusId;
  bool _handlingLaunch = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        context.read<RecurringItemsCubit>().reload(synchronize: false);
      }
    });
  }

  Future<void> _handleLaunch(List<NotificationGroup> groups) async {
    final runtime = context.read<AppRuntime>();
    if (runtime.lock.state.required ||
        runtime.preparation.state.loading ||
        runtime.preparation.state.failed) {
      return;
    }
    final cubit = context.read<RecurringItemsCubit>();
    final action = cubit.state.action;
    if (action == null || _handlingLaunch) return;
    _handlingLaunch = true;
    cubit.consumeAction();
    void expand(NotificationGroup group) {
      if (group.contains(action.occurrenceId)) {
        _expanded[group.id] = true;
        for (final child in group.children) {
          expand(child);
        }
      }
    }

    setState(() {
      _focusId = action.occurrenceId;
      for (final group in groups) {
        expand(group);
      }
    });
    // Compatibility with reminders delivered before background actions were enabled.
    final occurrence = cubit.state.history
        .where((o) => o.id == action.occurrenceId)
        .firstOrNull;
    if (occurrence?.status == 'pending' && action.action != 'open') {
      await _act(occurrence!, action.action);
    }
    _handlingLaunch = false;
  }

  Future<void> _act(ItemOccurrence occurrence, String action) async {
    if (_busy.contains(occurrence.id)) return;
    setState(() => _busy.add(occurrence.id));
    final cubit = context.read<RecurringItemsCubit>();
    final l = AppLocalizations.s(context);
    try {
      if (action == 'add') {
        final decision = await showDialog<ItemOccurrenceDecision>(
          context: context,
          builder: (_) =>
              ItemOccurrenceDialog(occurrence: occurrence, addExtra: true),
        );
        if (decision == null || !mounted) return;
        await cubit.resolve(
          occurrence.id,
          skip: decision.skip,
          extraMinor: decision.extra,
        );
      } else {
        await cubit.resolve(occurrence.id, skip: action == 'skip');
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              l.isArabic
                  ? 'تعذّر التنفيذ. راجع رصيد الكاش ومصدر الدفع وحاول تاني.'
                  : 'Could not complete the action. Check the payment source and pocket cash.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy.remove(occurrence.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.s(context);
    final state = context.watch<RecurringItemsCubit>().state;
    final material = MaterialLocalizations.of(context);
    final first = material.firstDayOfWeekIndex == 0
        ? 7
        : material.firstDayOfWeekIndex;
    final groups = groupNotifications(
      state.history,
      now: DateTime.now(),
      firstWeekday: first,
    );
    if (state.action != null && !_handlingLaunch) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _handleLaunch(groups);
      });
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(l['notifications']),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.canPop()
              ? context.pop()
              : context.go(AppRoutes.dashboard),
        ),
      ),
      body: RefreshIndicator(
        onRefresh: context.read<RecurringItemsCubit>().reload,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            if (state.loading) const LinearProgressIndicator(minHeight: 2),
            if (state.failed)
              ListTile(
                leading: const Icon(Icons.sync_problem),
                title: Text(
                  l.isArabic
                      ? 'تعذّر تحديث التنبيهات. اسحب لإعادة المحاولة.'
                      : 'Could not refresh reminders. Pull to retry.',
                ),
              ),
            for (final group in groups) _group(group, l),
          ],
        ),
      ),
    );
  }

  Widget _group(NotificationGroup group, AppLocalizations l, {int depth = 0}) {
    final locale = l.locale.toString();
    final yesterday = notificationDay(
      DateTime.now().subtract(const Duration(days: 1)),
    );
    final title = switch (group.kind) {
      NotificationGroupKind.month => DateFormat.yMMMM(
        locale,
      ).format(group.start),
      NotificationGroupKind.week =>
        '${l.isArabic ? 'الأسبوع' : 'Week'} · ${DateFormat.MMMd(locale).format(group.start)} – ${DateFormat.MMMd(locale).format(group.end)}',
      NotificationGroupKind.day =>
        group.today
            ? (l.isArabic ? 'اليوم' : 'Today')
            : group.start == yesterday
            ? (l.isArabic ? 'أمس' : 'Yesterday')
            : DateFormat.MMMMEEEEd(locale).format(group.start),
    };
    final expanded = _expanded[group.id] ?? group.today;
    return Padding(
      padding: EdgeInsetsDirectional.only(start: depth > 0 ? 10 : 0, bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Material(
            color: depth == 0 ? context.fc.cardSurface : Colors.transparent,
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => setState(() => _expanded[group.id] = !expanded),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 14,
                ),
                child: Row(
                  children: [
                    Icon(
                      expanded ? Icons.expand_less : Icons.expand_more,
                      size: 21,
                      color: context.fc.textSecondary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        title,
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: context.fc.textPrimary,
                          fontSize: 14,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '${group.count}',
                      style: TextStyle(color: context.fc.textMuted),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (expanded) ...[
            if (group.today &&
                group.count == 0 &&
                !context.read<RecurringItemsCubit>().state.loading)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  l.isArabic
                      ? 'مفيش إشعارات النهارده لسه'
                      : 'No notifications today yet',
                  style: context.fc.bodyTextSmall,
                ),
              ),
            for (final child in group.children)
              _group(child, l, depth: depth + 1),
            for (final entry in group.entries) _entry(entry, l),
          ],
        ],
      ),
    );
  }

  Widget _entry(ItemOccurrence o, AppLocalizations l) {
    final pending = o.status == 'pending';
    final status = switch (o.status) {
      'paid' => l.isArabic ? 'تم الخصم' : 'Deducted',
      'skipped' => l.isArabic ? 'تم تخطّي المرة دي' : 'Skipped',
      'muted' => l.isArabic ? 'تم كتم تنبيهات اليوم' : 'Muted for the day',
      'stopped' => l.isArabic ? 'تم إيقاف التنبيه' : 'Reminder stopped',
      'cancelled' => l.isArabic ? 'التنبيه متوقف' : 'Cancelled',
      _ => l.isArabic ? 'في انتظار قرارك' : 'Awaiting your action',
    };
    return Container(
      key: ValueKey(o.id),
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: context.fc.cardSurface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: _focusId == o.id
              ? Theme.of(context).colorScheme.primary
              : context.fc.borderSubtle,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (o.imageUrl?.isNotEmpty == true) ...[
                FloosyItemImage(
                  imageUrl: o.imageUrl,
                  width: 64,
                  height: 64,
                  radius: 10,
                  fit: BoxFit.cover,
                  fallback: ColoredBox(color: context.fc.elevatedSurface),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            o.displayName(l.isArabic),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: context.fc.textPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          DateFormat.Hm(
                            l.locale.toString(),
                          ).format(o.due.toLocal()),
                          style: context.fc.bodyTextSmall,
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      formatMoney(
                        o.totalMinor ?? o.amountMinor,
                        symbol: l.currencySymbol(o.currency),
                      ),
                      style: context.fc.bodyText,
                    ),
                    if ((o.extraMinor ?? 0) > 0)
                      Text(
                        '${l.isArabic ? 'الزيادة للمرة دي' : 'Extra this time'}: ${formatMoney(o.extraMinor!, symbol: l.currencySymbol(o.currency))}',
                        style: context.fc.bodyTextSmall,
                      ),
                    const SizedBox(height: 6),
                    Text(status, style: context.fc.bodyTextSmall),
                    if (o.resolvedAt != null)
                      Text(
                        '${l.isArabic ? 'وقت الاختيار' : 'Action time'}: ${DateFormat.yMMMd(l.locale.toString()).add_Hm().format(o.resolvedAt!.toLocal())}',
                        style: context.fc.bodyTextSmall,
                      ),
                    if (pending && o.actionError != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          l.isArabic
                              ? 'آخر محاولة لم تكتمل. تقدر تحاول تاني.'
                              : 'The last attempt failed. You can retry.',
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                            fontSize: 12,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          if (pending) ...[
            const SizedBox(height: 10),
            if (_busy.contains(o.id))
              const LinearProgressIndicator()
            else
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  FilledButton(
                    onPressed: () => _act(o, 'deduct'),
                    child: Text(l.isArabic ? 'اخصم' : 'Deduct'),
                  ),
                  OutlinedButton(
                    onPressed: () => _act(o, 'add'),
                    child: Text(l.isArabic ? 'أضيف' : 'Add extra'),
                  ),
                  TextButton(
                    onPressed: () => _act(o, 'skip'),
                    child: Text(l.isArabic ? 'الغي' : 'Skip'),
                  ),
                ],
              ),
          ],
        ],
      ),
    );
  }
}
