import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:uuid/uuid.dart';
import '../../../../core/localization/app_localizations.dart';
import '../../../../core/utils/money_formatter.dart';
import '../../../../domain/entities/investment.dart';
import '../../../auth/presentation/cubit/auth_cubit.dart';
import '../../../settings/presentation/cubit/cards_cubit.dart';
import '../cubit/investments_cubit.dart';

Future<void> showInvestmentEditor(
  BuildContext context, {
  InvestmentPlan? existing,
  String? cardId,
  InvestmentKind? kind,
}) => showDialog<void>(
  context: context,
  builder: (_) => InvestmentEditor(
    existing: existing,
    initialCardId: cardId,
    initialKind: kind,
  ),
);

class InvestmentEditor extends StatefulWidget {
  final InvestmentPlan? existing;
  final String? initialCardId;
  final InvestmentKind? initialKind;
  const InvestmentEditor({
    super.key,
    this.existing,
    this.initialCardId,
    this.initialKind,
  });
  @override
  State<InvestmentEditor> createState() => _InvestmentEditorState();
}

class _InvestmentEditorState extends State<InvestmentEditor> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.existing?.name ?? '');
  late final _nameAr = TextEditingController(
    text: widget.existing?.nameAr ?? '',
  );
  late final _principal = TextEditingController(
    text: widget.existing == null
        ? ''
        : (widget.existing!.principalMinor / 100).toStringAsFixed(2),
  );
  late final _amount = TextEditingController(
    text: widget.existing == null
        ? ''
        : (widget.existing!.returnMinor / 100).toStringAsFixed(2),
  );
  late InvestmentKind _kind =
      widget.existing?.kind ?? widget.initialKind ?? InvestmentKind.certificate;
  late InvestmentPeriod _period =
      widget.existing?.period ??
      (_kind == InvestmentKind.deposit
          ? InvestmentPeriod.maturity
          : InvestmentPeriod.monthly);
  late String? _card = widget.existing?.cardId ?? widget.initialCardId;
  late DateTime _start =
      widget.existing?.startDate ?? DateUtils.dateOnly(DateTime.now());
  late DateTime _first = widget.existing?.firstReturnDate ?? _shift(_start, 1);
  late DateTime _end = widget.existing?.maturityDate ?? _shift(_start, 36);
  late final _term = TextEditingController(
    text: widget.existing == null
        ? ''
        : '${widget.existing!.termLength ?? ((widget.existing!.maturityDate.year - widget.existing!.startDate.year) * 12 + widget.existing!.maturityDate.month - widget.existing!.startDate.month)}',
  );
  late InvestmentTimeUnit _termUnit =
      widget.existing?.termUnit ?? InvestmentTimeUnit.months;
  late bool _breakAllowed = widget.existing?.breakAfterLength != null;
  late final _break = TextEditingController(
    text: widget.existing?.breakAfterLength?.toString() ?? '',
  );
  late InvestmentTimeUnit _breakUnit =
      widget.existing?.breakAfterUnit ?? InvestmentTimeUnit.months;
  late final _noticeDays = TextEditingController(
    text: '${widget.existing?.maturityNoticeDays ?? 7}',
  );
  late bool _notify = widget.existing?.notify ?? true;
  bool _saving = false;
  String? _error;
  int? _integer(String value) =>
      int.tryParse(normalizeMoneyDigits(value).trim());
  int _limit(InvestmentTimeUnit unit) => switch (unit) {
    InvestmentTimeUnit.days => 2600,
    InvestmentTimeUnit.months => 84,
    InvestmentTimeUnit.years => 7,
  };
  void _updateEnd() {
    final length = _integer(_term.text);
    if (length != null && length > 0 && length <= _limit(_termUnit)) {
      _end = InvestmentPlan.dateAfter(_start, length, _termUnit);
    }
  }

  static DateTime _shift(DateTime d, int months) {
    final m = DateTime(d.year, d.month + months, 1);
    return DateTime(
      m.year,
      m.month,
      d.day.clamp(1, DateTime(m.year, m.month + 1, 0).day),
    );
  }

  String _date(DateTime date) =>
      '${date.year}/${date.month.toString().padLeft(2, '0')}/${date.day.toString().padLeft(2, '0')}';
  Future<void> _pick(DateTime value, void Function(DateTime) update) async {
    final today = DateTime.now();
    final result = await showDatePicker(
      context: context,
      initialDate: value,
      firstDate: DateTime(today.year - 50),
      lastDate: DateTime(today.year + 100),
    );
    if (result != null && mounted) setState(() => update(result));
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    _updateEnd();
    final l = AppLocalizations.s(context),
        user = context.read<AuthCubit>().state.userId;
    if (user == null) return;
    final first = _period == InvestmentPeriod.maturity ? _end : _first;
    if (first.isBefore(_start) || _end.isBefore(first)) {
      setState(() => _error = l['investmentInvalidDates']);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final cubit = context.read<InvestmentsCubit>();
    try {
      if (_notify) {
        try {
          await cubit.repository?.requestPermission();
        } catch (_) {}
      }
      if (!mounted || context.read<AuthCubit>().state.userId != user) return;
      await cubit.save(
        InvestmentPlan(
          id: widget.existing?.id ?? const Uuid().v4(),
          userId: user,
          cardId: _card!,
          name: _name.text.trim(),
          nameAr: _nameAr.text.trim().isEmpty ? null : _nameAr.text.trim(),
          kind: _kind,
          principalMinor: parseMoneyMinor(_principal.text)!,
          returnMinor: parseMoneyMinor(_amount.text)!,
          startDate: _start,
          firstReturnDate: first,
          maturityDate: _end,
          period: _period,
          termLength: _integer(_term.text),
          termUnit: _termUnit,
          breakAfterLength: _breakAllowed ? _integer(_break.text) : null,
          breakAfterUnit: _breakUnit,
          maturityNoticeDays: _integer(_noticeDays.text)!,
          revision: const Uuid().v4(),
          active: widget.existing?.active ?? true,
          notify: _notify,
        ),
      );
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = l['investmentFailed'];
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.s(context),
        cards = context.watch<CardsCubit>().state.value ?? [];
    final selected = cards.any((c) => c.id == _card) ? _card : null;
    String? money(String? value) {
      final minor = parseMoneyMinor(value ?? '');
      return minor == null || minor <= 0 || minor >= 100000000000000
          ? l['invalidAmount']
          : null;
    }

    return Dialog.fullscreen(
      child: PopScope(
        canPop: !_saving,
        child: Scaffold(
          appBar: AppBar(
            title: Text(
              l[widget.existing == null ? 'investmentAdd' : 'investmentEdit'],
            ),
          ),
          body: Form(
            key: _form,
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Text(l['investmentSetupHelp']),
                const SizedBox(height: 16),
                DropdownButtonFormField<InvestmentKind>(
                  key: const ValueKey('investment-kind'),
                  initialValue: _kind,
                  isExpanded: true,
                  items: [
                    for (final kind in InvestmentKind.values)
                      DropdownMenuItem(
                        value: kind,
                        child: Text(l['investmentKind${kind.name}']),
                      ),
                  ],
                  decoration: InputDecoration(labelText: l['typeLabel']),
                  onChanged: _saving
                      ? null
                      : (v) => setState(() {
                          _kind = v!;
                          if (_kind == InvestmentKind.certificate &&
                              _termUnit == InvestmentTimeUnit.days) {
                            _termUnit = InvestmentTimeUnit.months;
                          }
                          _updateEnd();
                        }),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  key: const ValueKey('investment-card'),
                  initialValue: selected,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: l['investmentLinkedCard'],
                  ),
                  items: [
                    for (final card in cards)
                      DropdownMenuItem(
                        value: card.id,
                        child: Text(
                          '${card.bankName ?? ''} ••••${card.last4}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  validator: (v) => v == null ? l['investmentNoCard'] : null,
                  onChanged: _saving ? null : (v) => setState(() => _card = v),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const ValueKey('investment-name'),
                  controller: _name,
                  enabled: !_saving,
                  maxLength: 100,
                  decoration: InputDecoration(labelText: l['investmentName']),
                  validator: (v) => (v ?? '').trim().isEmpty
                      ? l['investmentInvalidFields']
                      : null,
                ),
                TextFormField(
                  controller: _nameAr,
                  enabled: !_saving,
                  maxLength: 100,
                  decoration: InputDecoration(labelText: l['investmentNameAr']),
                ),
                TextFormField(
                  key: const ValueKey('investment-principal'),
                  controller: _principal,
                  enabled: !_saving,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: l['investmentPrincipal'],
                    suffixText: l.currencySymbol('EGP'),
                  ),
                  validator: money,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const ValueKey('investment-return'),
                  controller: _amount,
                  enabled: !_saving,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: l['investmentReturnAmount'],
                    suffixText: l.currencySymbol('EGP'),
                  ),
                  validator: money,
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<InvestmentPeriod>(
                  key: const ValueKey('investment-period'),
                  initialValue: _period,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: l['investmentPeriod']),
                  items: [
                    for (final p in InvestmentPeriod.values)
                      DropdownMenuItem(
                        value: p,
                        child: Text(l['investmentPeriod${p.name}']),
                      ),
                  ],
                  onChanged: _saving
                      ? null
                      : (v) => setState(() => _period = v!),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const ValueKey('investment-term'),
                  controller: _term,
                  enabled: !_saving,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: l['investmentTerm'],
                    helperText:
                        l[_kind == InvestmentKind.certificate
                            ? 'investmentCertificateTermHelp'
                            : 'investmentDepositTermHelp'],
                    helperMaxLines: 3,
                  ),
                  onChanged: (_) => setState(_updateEnd),
                  validator: (v) {
                    final n = _integer(v ?? '');
                    if (n == null || n <= 0 || n > _limit(_termUnit)) {
                      return l['investmentInvalidTerm'];
                    }
                    final end = InvestmentPlan.dateAfter(_start, n, _termUnit);
                    return end.isAfter(
                              InvestmentPlan.dateAfter(
                                _start,
                                7,
                                InvestmentTimeUnit.years,
                              ),
                            ) ||
                            _kind == InvestmentKind.certificate &&
                                end.isBefore(_shift(_start, 3))
                        ? l['investmentInvalidTerm']
                        : null;
                  },
                ),
                DropdownButtonFormField<InvestmentTimeUnit>(
                  key: ValueKey('investment-term-unit-${_kind.name}'),
                  initialValue: _termUnit,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: l['investmentTimeUnit'],
                  ),
                  items: [
                    for (final unit in InvestmentTimeUnit.values.where(
                      (u) =>
                          _kind == InvestmentKind.deposit ||
                          u != InvestmentTimeUnit.days,
                    ))
                      DropdownMenuItem(
                        value: unit,
                        child: Text(l['investmentUnit${unit.name}']),
                      ),
                  ],
                  onChanged: _saving
                      ? null
                      : (v) => setState(() {
                          _termUnit = v!;
                          _updateEnd();
                        }),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(l['investmentStartDate']),
                  subtitle: Text(_date(_start)),
                  trailing: const Icon(Icons.calendar_month_outlined),
                  onTap: _saving
                      ? null
                      : () => _pick(_start, (d) {
                          _start = d;
                          _updateEnd();
                        }),
                ),
                if (_period != InvestmentPeriod.maturity)
                  ListTile(
                    key: const ValueKey('investment-first-date'),
                    contentPadding: EdgeInsets.zero,
                    title: Text(l['investmentFirstReturn']),
                    subtitle: Text(_date(_first)),
                    trailing: const Icon(Icons.event_repeat),
                    onTap: _saving
                        ? null
                        : () => _pick(_first, (d) => _first = d),
                  ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(l['investmentMaturity']),
                  subtitle: Text(
                    _term.text.trim().isEmpty
                        ? l['investmentEnterTerm']
                        : _date(_end),
                  ),
                  trailing: const Icon(Icons.event_available_outlined),
                ),
                TextFormField(
                  key: const ValueKey('investment-maturity-notice'),
                  controller: _noticeDays,
                  enabled: !_saving,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: l['investmentMaturityNotice'],
                  ),
                  validator: (v) {
                    final n = _integer(v ?? '');
                    return n == null || n < 0 || n > 365
                        ? l['investmentInvalidNoticeDays']
                        : null;
                  },
                ),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: Text(l['investmentBreakAllowed']),
                  subtitle: Text(l['investmentBreakHelp']),
                  value: _breakAllowed,
                  onChanged: _saving
                      ? null
                      : (v) => setState(() => _breakAllowed = v),
                ),
                if (_breakAllowed) ...[
                  TextFormField(
                    key: const ValueKey('investment-break-after'),
                    controller: _break,
                    enabled: !_saving,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: l['investmentBreakAfter'],
                    ),
                    validator: (v) {
                      final n = _integer(v ?? '');
                      return n == null ||
                              n < 0 ||
                              n > _limit(_breakUnit) ||
                              !InvestmentPlan.dateAfter(
                                _start,
                                n,
                                _breakUnit,
                              ).isBefore(_end)
                          ? l['investmentInvalidBreakPeriod']
                          : null;
                    },
                  ),
                  DropdownButtonFormField<InvestmentTimeUnit>(
                    key: const ValueKey('investment-break-unit'),
                    initialValue: _breakUnit,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: l['investmentTimeUnit'],
                    ),
                    items: [
                      for (final u in InvestmentTimeUnit.values)
                        DropdownMenuItem(
                          value: u,
                          child: Text(l['investmentUnit${u.name}']),
                        ),
                    ],
                    onChanged: _saving
                        ? null
                        : (v) => setState(() => _breakUnit = v!),
                  ),
                ],
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: Text(l['investmentNotify']),
                  value: _notify,
                  onChanged: _saving
                      ? null
                      : (v) => setState(() => _notify = v),
                ),
                if (_error != null)
                  Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                const SizedBox(height: 90),
              ],
            ),
          ),
          bottomNavigationBar: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: FilledButton.icon(
                key: const ValueKey('save-investment'),
                onPressed: _saving ? null : _save,
                icon: _saving
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.check),
                label: Text(l[_saving ? 'saving' : 'save']),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _name.dispose();
    _nameAr.dispose();
    _principal.dispose();
    _amount.dispose();
    _term.dispose();
    _break.dispose();
    _noticeDays.dispose();
    super.dispose();
  }
}
