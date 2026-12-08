import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../../../core/localization/app_localizations.dart';
import '../../../../core/utils/money_formatter.dart';
import '../../../../domain/entities/recurring_item.dart';

typedef ItemOccurrenceDecision = ({bool skip, int extra});

class ItemOccurrenceDialog extends StatefulWidget {
  final ItemOccurrence occurrence;
  final bool addExtra;
  const ItemOccurrenceDialog({
    super.key,
    required this.occurrence,
    this.addExtra = false,
  });
  @override
  State<ItemOccurrenceDialog> createState() => _ItemOccurrenceDialogState();
}

class _ItemOccurrenceDialogState extends State<ItemOccurrenceDialog> {
  final extra = TextEditingController();
  late bool adding = widget.addExtra;
  String? error;
  @override
  void dispose() {
    extra.dispose();
    super.dispose();
  }

  int previewExtra() {
    final value = parseMoneyMinor(extra.text);
    return value != null && value > 0 && value < 100000000000000 ? value : 0;
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.s(context);
    final o = widget.occurrence;
    return AlertDialog(
      title: Text(o.displayName(l.isArabic)),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              formatMoney(o.amountMinor, symbol: l.currencySymbol(o.currency)),
            ),
            Text(
              DateFormat.yMMMd(
                l.locale.toString(),
              ).add_Hm().format(o.due.toLocal()),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (adding) ...[
              const SizedBox(height: 12),
              TextField(
                controller: extra,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: l.isArabic
                      ? 'مبلغ إضافي للمرة دي فقط'
                      : 'Extra amount for this occurrence',
                  errorText: error,
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 8),
              Text(
                '${l.isArabic ? 'الإجمالي' : 'Total'}: ${formatMoney(o.amountMinor + previewExtra(), symbol: l.currencySymbol(o.currency))}',
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, (skip: true, extra: 0)),
          child: Text(l.isArabic ? 'الغي المرة دي' : 'Skip this time'),
        ),
        TextButton(
          onPressed: () => setState(() => adding = true),
          child: Text(l.isArabic ? 'أضيف' : 'Add extra'),
        ),
        FilledButton(
          onPressed: () {
            final value = adding ? parseMoneyMinor(extra.text) : 0;
            if (value == null ||
                value >= 100000000000000 ||
                value < 0 ||
                (adding && value == 0)) {
              setState(
                () => error = l.isArabic
                    ? 'اكتب مبلغ إضافي أكبر من صفر'
                    : 'Enter a positive extra amount',
              );
              return;
            }
            Navigator.pop(context, (skip: false, extra: value));
          },
          child: Text(l.isArabic ? 'اخصم' : 'Deduct'),
        ),
      ],
    );
  }
}
