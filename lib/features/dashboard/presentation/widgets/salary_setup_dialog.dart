import 'package:flutter/material.dart';
import '../../../../core/localization/app_localizations.dart';
import '../../../../core/utils/money_formatter.dart';
import '../../../../domain/entities/salary_plan.dart';

Future<void> showSalarySetupDialog(
  BuildContext context, {
  required int currentBalanceMinor,
  SalaryPlan? existing,
  required Future<void> Function(
    int balance,
    int? salary,
    int day,
    bool detect,
    SalaryDetectionSettings detection,
  )
  onSave,
}) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _SalarySetupDialog(
    currentBalanceMinor: currentBalanceMinor,
    existing: existing,
    onSave: onSave,
  ),
);

class _SalarySetupDialog extends StatefulWidget {
  const _SalarySetupDialog({
    required this.currentBalanceMinor,
    required this.existing,
    required this.onSave,
  });

  final int currentBalanceMinor;
  final SalaryPlan? existing;
  final Future<void> Function(
    int balance,
    int? salary,
    int day,
    bool detect,
    SalaryDetectionSettings detection,
  )
  onSave;

  @override
  State<_SalarySetupDialog> createState() => _SalarySetupDialogState();
}

class _SalarySetupDialogState extends State<_SalarySetupDialog> {
  final _form = GlobalKey<FormState>();
  late final _salary = TextEditingController(
    text: widget.existing == null
        ? ''
        : (widget.existing!.monthlySalaryMinor / 100).toStringAsFixed(2),
  );
  late final _balance = TextEditingController(
    text: (widget.currentBalanceMinor / 100).toStringAsFixed(2),
  );
  late int _day = widget.existing?.cycleStartDay ?? 1;
  late bool _detect = widget.existing?.autoDetectSalary ?? true;
  late bool _range = widget.existing?.detection.paymentWindowEndDay != null;
  late int _endDay = widget.existing?.detection.paymentWindowEndDay ?? 5;
  late final _early = TextEditingController(
    text: '${widget.existing?.detection.earlyPaymentDays ?? 3}',
  );
  late final _tolerance = TextEditingController(
    text: ((widget.existing?.detection.amountToleranceMinor ?? 500) / 100)
        .toStringAsFixed(2),
  );
  bool _saving = false;
  bool _failed = false;

  @override
  void dispose() {
    _salary.dispose();
    _balance.dispose();
    _early.dispose();
    _tolerance.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    final salary = parseMoneyMinor(_salary.text);
    setState(() {
      _saving = true;
      _failed = false;
    });
    try {
      await widget.onSave(
        parseMoneyMinor(_balance.text)!,
        salary,
        _day,
        _detect,
        SalaryDetectionSettings(
          paymentWindowEndDay: _range ? _endDay : null,
          earlyPaymentDays:
              int.tryParse(normalizeMoneyDigits(_early.text)) ?? 3,
          amountToleranceMinor: parseMoneyMinor(_tolerance.text) ?? 500,
        ),
      );
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _failed = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.s(context);
    const keyboard = TextInputType.numberWithOptions(decimal: true);
    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        title: Text(l['salarySetupTitle']),
        content: SingleChildScrollView(
          child: Form(
            key: _form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(l['salarySetupDialogHint']),
                const SizedBox(height: 14),
                TextFormField(
                  controller: _balance,
                  enabled: !_saving,
                  keyboardType: keyboard,
                  decoration: InputDecoration(
                    labelText: l['startingAccountBalance'],
                    hintText: l['startingBalanceHint'],
                  ),
                  validator: (value) {
                    final balance = parseMoneyMinor(value ?? '');
                    return balance == null ||
                            (balance < 0 &&
                                balance != widget.currentBalanceMinor)
                        ? l['accountBalanceInvalid']
                        : null;
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _salary,
                  enabled: !_saving,
                  keyboardType: keyboard,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: l['monthlySalaryOptional'],
                    hintText: l['salaryAmountHint'],
                    helperText: l['salaryOptionalHint'],
                    helperMaxLines: 2,
                  ),
                  validator: (value) {
                    if (value == null || value.trim().isEmpty) return null;
                    return (parseMoneyMinor(value) ?? 0) <= 0
                        ? l['invalidAmount']
                        : null;
                  },
                ),
                if (_salary.text.trim().isNotEmpty) ...[
                  const SizedBox(height: 12),
                  DropdownButtonFormField<bool>(
                    key: const ValueKey('salary-payment-mode'),
                    isExpanded: true,
                    initialValue: _range,
                    decoration: InputDecoration(
                      labelText: l['salaryPaymentPolicy'],
                    ),
                    items: [
                      DropdownMenuItem(
                        value: false,
                        child: Text(l['salaryFixedDay']),
                      ),
                      DropdownMenuItem(
                        value: true,
                        child: Text(l['salaryDateRange']),
                      ),
                    ],
                    onChanged: _saving
                        ? null
                        : (value) => setState(() => _range = value ?? false),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<int>(
                    key: const ValueKey('salary-start-day'),
                    initialValue: _day,
                    isExpanded: true,
                    items: [
                      for (var day = 1; day <= 31; day++)
                        DropdownMenuItem(value: day, child: Text('$day')),
                    ],
                    onChanged: _saving
                        ? null
                        : (value) => setState(() => _day = value ?? 1),
                    decoration: InputDecoration(
                      labelText:
                          l[_range ? 'salaryWindowStart' : 'salaryPayDay'],
                    ),
                  ),
                  if (_range) ...[
                    const SizedBox(height: 12),
                    DropdownButtonFormField<int>(
                      key: const ValueKey('salary-end-day'),
                      initialValue: _endDay,
                      decoration: InputDecoration(
                        labelText: l['salaryWindowEnd'],
                        helperText: l['salaryCrossMonthHint'],
                        helperMaxLines: 3,
                      ),
                      items: [
                        for (var day = 1; day <= 31; day++)
                          DropdownMenuItem(value: day, child: Text('$day')),
                      ],
                      onChanged: _saving
                          ? null
                          : (value) => setState(() => _endDay = value ?? 5),
                    ),
                  ] else ...[
                    const SizedBox(height: 12),
                    TextFormField(
                      key: const ValueKey('salary-early-days'),
                      controller: _early,
                      enabled: !_saving,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: l['salaryEarlyDays'],
                        helperText: l['salaryEarlyDaysHint'],
                        helperMaxLines: 4,
                      ),
                      validator: (value) {
                        final days = int.tryParse(
                          normalizeMoneyDigits(value ?? ''),
                        );
                        return days == null || days < 0 || days > 14
                            ? l['salaryInvalidEarlyDays']
                            : null;
                      },
                    ),
                  ],
                  const SizedBox(height: 12),
                  TextFormField(
                    key: const ValueKey('salary-amount-tolerance'),
                    controller: _tolerance,
                    enabled: !_saving,
                    keyboardType: keyboard,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      labelText: l['salaryAmountTolerance'],
                      suffixText: l.currencySymbol('EGP'),
                      helperText: l['salaryToleranceHint'],
                      helperMaxLines: 3,
                    ),
                    validator: (value) =>
                        (parseMoneyMinor(value ?? '') ?? -1) < 0
                        ? l['invalidAmount']
                        : null,
                  ),
                  if (parseMoneyMinor(_salary.text) case final int amount)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                        l.t('salaryAcceptedRange', {
                          'min': formatMoney(
                            (amount - (parseMoneyMinor(_tolerance.text) ?? 0))
                                .clamp(1, amount),
                            symbol: l.currencySymbol('EGP'),
                          ),
                          'max': formatMoney(
                            amount + (parseMoneyMinor(_tolerance.text) ?? 0),
                            symbol: l.currencySymbol('EGP'),
                          ),
                        }),
                      ),
                    ),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    value: _detect,
                    onChanged: _saving
                        ? null
                        : (value) => setState(() => _detect = value),
                    title: Text(l['autoDetectSalary']),
                    subtitle: Text(l['autoDetectSalaryHint']),
                  ),
                ],
                if (_failed)
                  Text(
                    l['salaryBalanceUpdateFailed'],
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(),
            child: Text(l['cancel']),
          ),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: Text(l[_saving ? 'saving' : 'save']),
          ),
        ],
      ),
    );
  }
}
