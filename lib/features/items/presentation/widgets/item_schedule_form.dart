import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:hijri/hijri_calendar.dart';
import '../../../../core/localization/app_localizations.dart';
import '../../../../domain/entities/recurring_item.dart';
import '../../../settings/presentation/cubit/cards_cubit.dart';

class ItemScheduleDraft {
  bool enabled;
  ItemRepeat repeat;
  ItemCalendar calendar;
  Set<int> weekdays;
  DateTime startDate;
  TimeOfDay time;
  String? cardId;
  bool payWithCash;
  ItemScheduleDraft(RecurringItem? value)
    : enabled = value?.enabled ?? true,
      repeat = value?.repeat ?? ItemRepeat.weekdays,
      calendar = value?.calendar ?? ItemCalendar.gregorian,
      weekdays = {
        ...?value?.weekdays,
        if (value == null) ...{1, 2, 3, 4, 5, 6, 7},
      },
      startDate = value?.startDate ?? DateTime.now(),
      time = TimeOfDay(hour: value?.hour ?? 8, minute: value?.minute ?? 0),
      cardId = value?.cardId,
      payWithCash = value?.payWithCash ?? true;
  bool get valid =>
      !enabled ||
      (cardId != null &&
          (repeat != ItemRepeat.weekdays || weekdays.isNotEmpty));
}

class ItemScheduleForm extends StatefulWidget {
  final ItemScheduleDraft draft;
  const ItemScheduleForm({super.key, required this.draft});
  @override
  State<ItemScheduleForm> createState() => _ItemScheduleFormState();
}

class _ItemScheduleFormState extends State<ItemScheduleForm> {
  ItemScheduleDraft get d => widget.draft;
  @override
  Widget build(BuildContext context) {
    final ar = AppLocalizations.s(context).isArabic;
    String t(String a, String e) => ar ? a : e;
    final cards = context.watch<CardsCubit>().state.value ?? [];
    final validCard = cards.any((c) => c.id == d.cardId);
    final hijri = HijriCalendar.fromDate(d.startDate);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 32),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: Text(t('تكرار تلقائي وتنبيه', 'Repeat and remind')),
          subtitle: Text(
            t(
              'حدّد الموعد، وأكّد الخصم من الإشعار',
              'Choose a schedule and confirm each payment from its reminder',
            ),
          ),
          value: d.enabled,
          onChanged: (v) => setState(() => d.enabled = v),
        ),
        AbsorbPointer(
          absorbing: !d.enabled,
          child: ExcludeFocus(
            excluding: !d.enabled,
            child: Opacity(
              opacity: d.enabled ? 1 : .45,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 12),
                  DropdownButtonFormField<ItemRepeat>(
                    isExpanded: true,
                    initialValue: d.repeat,
                    decoration: InputDecoration(
                      labelText: t('التكرار', 'Repeat'),
                    ),
                    items: [
                      DropdownMenuItem(
                        value: ItemRepeat.weekdays,
                        child: Text(
                          t('أيام محددة كل أسبوع', 'Selected weekdays'),
                        ),
                      ),
                      DropdownMenuItem(
                        value: ItemRepeat.monthly,
                        child: Text(t('كل شهر', 'Every month')),
                      ),
                      DropdownMenuItem(
                        value: ItemRepeat.quarterly,
                        child: Text(t('كل ٣ شهور', 'Every 3 months')),
                      ),
                      DropdownMenuItem(
                        value: ItemRepeat.yearly,
                        child: Text(t('كل سنة', 'Every year')),
                      ),
                    ],
                    onChanged: (v) => setState(() => d.repeat = v!),
                  ),
                  if (d.repeat == ItemRepeat.weekdays)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Wrap(
                        spacing: 6,
                        children: [
                          for (var day = 1; day <= 7; day++)
                            FilterChip(
                              label: Text(
                                (ar
                                    ? [
                                        'الإثنين',
                                        'الثلاثاء',
                                        'الأربعاء',
                                        'الخميس',
                                        'الجمعة',
                                        'السبت',
                                        'الأحد',
                                      ]
                                    : [
                                        'Mon',
                                        'Tue',
                                        'Wed',
                                        'Thu',
                                        'Fri',
                                        'Sat',
                                        'Sun',
                                      ])[day - 1],
                              ),
                              selected: d.weekdays.contains(day),
                              onSelected: (v) => setState(() {
                                v
                                    ? d.weekdays.add(day)
                                    : d.weekdays.remove(day);
                              }),
                            ),
                        ],
                      ),
                    ),
                  if (d.repeat != ItemRepeat.weekdays) ...[
                    const SizedBox(height: 12),
                    SegmentedButton<ItemCalendar>(
                      segments: [
                        ButtonSegment(
                          value: ItemCalendar.gregorian,
                          label: Text(t('ميلادي', 'Gregorian')),
                        ),
                        ButtonSegment(
                          value: ItemCalendar.hijri,
                          label: Text(t('هجري', 'Hijri')),
                        ),
                      ],
                      selected: {d.calendar},
                      onSelectionChanged: (v) =>
                          setState(() => d.calendar = v.first),
                    ),
                  ],
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.calendar_month_outlined),
                    title: Text(t('تاريخ البداية', 'Start date')),
                    subtitle: Text(
                      d.calendar == ItemCalendar.hijri &&
                              d.repeat != ItemRepeat.weekdays
                          ? '${hijri.hDay} / ${hijri.hMonth} / ${hijri.hYear} ${t('هـ', 'AH')}'
                          : '${d.startDate.day} / ${d.startDate.month} / ${d.startDate.year}',
                    ),
                    trailing: const Icon(Icons.edit_calendar_outlined),
                    onTap: () => _pickDate(ar),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.schedule),
                    title: Text(t('وقت التنبيه', 'Reminder time')),
                    subtitle: Text(d.time.format(context)),
                    trailing: const Icon(Icons.edit_outlined),
                    onTap: () async {
                      final time = await showTimePicker(
                        context: context,
                        initialTime: d.time,
                      );
                      if (time != null && mounted) {
                        setState(() => d.time = time);
                      }
                    },
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    isExpanded: true,
                    initialValue: validCard ? d.cardId : null,
                    decoration: InputDecoration(
                      labelText: t('مصدر الدفع', 'Payment source'),
                    ),
                    items: [
                      for (final card in cards)
                        DropdownMenuItem(
                          value: card.id,
                          child: Text(
                            '${card.bankName ?? ''} • ${card.last4}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (v) => setState(() => d.cardId = v),
                  ),
                  const SizedBox(height: 12),
                  SegmentedButton<bool>(
                    segments: [
                      ButtonSegment(
                        value: true,
                        label: Text(t('كاش الجيب', 'Pocket cash')),
                      ),
                      ButtonSegment(
                        value: false,
                        label: Text(t('من الكارت', 'From card')),
                      ),
                    ],
                    selected: {d.payWithCash},
                    onSelectionChanged: (v) =>
                        setState(() => d.payWithCash = v.first),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    t(
                      '«أضيف» تزود مبلغ للمرة دي بس، و«الغي» تتخطّى المرة دي. المبلغ النهائي بيتسجّل كمعاملة واحدة.',
                      'Add extra changes this occurrence only. Skip leaves it unpaid. The final total is recorded as one transaction.',
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    t(
                      'المواعيد بتتجدد مع فتح التطبيق (لحد ٦٠ تنبيه قادم). الهجري حسب تقويم أم القرى، واليوم غير الموجود في الشهر يُستخدم آخر يوم بداله.',
                      'Opening the app replenishes up to 60 upcoming reminders. Hijri uses Umm al-Qura. Short months use their last day.',
                    ),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _pickDate(bool ar) async {
    if (d.calendar != ItemCalendar.hijri || d.repeat == ItemRepeat.weekdays) {
      final date = await showDatePicker(
        context: context,
        initialDate: d.startDate,
        firstDate: DateTime(2020),
        lastDate: DateTime(2070, 12, 31),
      );
      if (date != null && mounted) setState(() => d.startDate = date);
      return;
    }
    final h = HijriCalendar.fromDate(d.startDate);
    var year = h.hYear, month = h.hMonth, day = h.hDay;
    final picked = await showDialog<DateTime>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) {
          final first = h.hijriToGregorian(year, month, 1);
          final length = HijriCalendar.fromDate(first).lengthOfMonth;
          day = day.clamp(1, length);
          return AlertDialog(
            title: Text(
              ar ? 'تاريخ هجري (أم القرى)' : 'Hijri date (Umm al-Qura)',
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<int>(
                    initialValue: year,
                    decoration: InputDecoration(
                      labelText: ar ? 'السنة' : 'Year',
                    ),
                    items: [
                      for (var y = 1441; y <= 1499; y++)
                        DropdownMenuItem(value: y, child: Text('$y')),
                    ],
                    onChanged: (v) => update(() => year = v!),
                  ),
                  DropdownButtonFormField<int>(
                    initialValue: month,
                    decoration: InputDecoration(
                      labelText: ar ? 'الشهر' : 'Month',
                    ),
                    items: [
                      for (var m = 1; m <= 12; m++)
                        DropdownMenuItem(value: m, child: Text('$m')),
                    ],
                    onChanged: (v) => update(() => month = v!),
                  ),
                  DropdownButtonFormField<int>(
                    key: ValueKey('$year-$month'),
                    initialValue: day,
                    decoration: InputDecoration(
                      labelText: ar ? 'اليوم' : 'Day',
                    ),
                    items: [
                      for (var v = 1; v <= length; v++)
                        DropdownMenuItem(value: v, child: Text('$v')),
                    ],
                    onChanged: (v) => update(() => day = v!),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(ar ? 'رجوع' : 'Back'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(
                  context,
                  h.hijriToGregorian(year, month, day),
                ),
                child: Text(ar ? 'اختيار' : 'Select'),
              ),
            ],
          );
        },
      ),
    );
    if (picked != null && mounted) setState(() => d.startDate = picked);
  }
}
