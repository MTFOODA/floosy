import 'package:flutter/material.dart';
import '../../../../core/localization/app_localizations.dart';
import '../../../../core/theme/app_design_system.dart';
import '../../../../core/utils/money_formatter.dart';
import '../../../../core/widgets/common/item_image.dart';
import '../../../../domain/entities/item_model.dart';
import '../../../../domain/entities/recurring_item.dart';

/// Shared photo-led layout for the home screen and item management.
class ItemPhotoCard extends StatelessWidget {
  final Item item;
  final RecurringItem? schedule;
  final VoidCallback? onTap;
  final VoidCallback onLongPress;
  final bool purchasing;
  const ItemPhotoCard({
    super.key,
    required this.item,
    this.schedule,
    this.onTap,
    required this.onLongPress,
    this.purchasing = false,
  });

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.s(context);
    final status = !item.isActive
        ? (l.isArabic ? 'معلّق مؤقتًا' : 'Suspended')
        : schedule?.isMuted(DateTime.now()) == true
        ? (l.isArabic ? 'التنبيهات متوقفة اليوم' : 'Reminders muted today')
        : schedule?.enabled == true
        ? '${TimeOfDay(hour: schedule!.hour, minute: schedule!.minute).format(context)} · ${l.isArabic ? 'تنبيه متكرر' : 'Recurring'}'
        : (l.isArabic ? 'بدون تنبيه' : 'Reminders off');
    return Semantics(
      label: l.isArabic ? item.nameAr ?? item.name : item.name,
      hint: l.isArabic
          ? 'اضغط مطوّلًا لخيارات العنصر'
          : 'Long press for item options',
      child: Material(
        color: context.fc.cardSurface,
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: purchasing ? null : onTap,
          onLongPress: onLongPress,
          child: Opacity(
            opacity: item.isActive ? 1 : .55,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AspectRatio(
                  aspectRatio: 1.7,
                  child: FloosyItemImage(
                    imageUrl: item.imageUrl,
                    radius: 0,
                    fit: BoxFit.cover,
                    fallback: ColoredBox(
                      color: context.fc.elevatedSurface,
                      child: Center(
                        child: Text(
                          l.isArabic ? 'بدون صورة' : 'No photo',
                          style: TextStyle(
                            color: context.fc.textMuted,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l.isArabic ? item.nameAr ?? item.name : item.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: context.fc.textPrimary,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          formatMoney(
                            item.priceMinor,
                            symbol: l.currencySymbol(item.currency),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: context.fc.textSecondary,
                            fontSize: 13,
                          ),
                        ),
                        const Spacer(),
                        if (purchasing)
                          const LinearProgressIndicator(minHeight: 2)
                        else
                          Text(
                            status,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: context.fc.textMuted,
                              fontSize: 10,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class ItemPhotoGrid extends StatelessWidget {
  final List<Item> items;
  final List<RecurringItem> schedules;
  final void Function(Item) onTap, onLongPress;
  final String? purchasingId;
  const ItemPhotoGrid({
    super.key,
    required this.items,
    required this.schedules,
    required this.onTap,
    required this.onLongPress,
    this.purchasingId,
  });
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final columns = constraints.maxWidth < 300
          ? 1
          : constraints.maxWidth < 700
          ? 2
          : 3;
      final width = (constraints.maxWidth - (columns - 1) * 14) / columns;
      final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
      final plans = {for (final plan in schedules) plan.itemId: plan};
      return GridView.builder(
        shrinkWrap: true,
        primary: false,
        padding: EdgeInsets.zero,
        physics: const NeverScrollableScrollPhysics(),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          crossAxisSpacing: 14,
          mainAxisSpacing: 14,
          mainAxisExtent: width / 1.7 + 38 + 88 * scale,
        ),
        itemCount: items.length,
        itemBuilder: (_, index) {
          final item = items[index];
          return ItemPhotoCard(
            key: ValueKey(item.id),
            item: item,
            schedule: plans[item.id],
            onTap: () => onTap(item),
            onLongPress: () => onLongPress(item),
            purchasing: purchasingId == item.id,
          );
        },
      );
    },
  );
}
