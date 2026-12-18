import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../core/localization/app_localizations.dart';
import '../../../../core/theme/app_design_system.dart';
import '../../../../core/state/load_state.dart';
import '../../../../core/utils/money_formatter.dart';
import '../../../../domain/entities/investment.dart';
import '../../../../domain/entities/detected_card_model.dart';
import '../../../dashboard/presentation/cubit/finance_cubit.dart';
import '../../../settings/presentation/cubit/cards_cubit.dart';
import '../../../items/presentation/cubit/recurring_items_cubit.dart';
import '../cubit/investments_cubit.dart';
import '../widgets/investment_editor.dart';
import '../widgets/investment_home.dart';

class InvestmentsScreen extends StatefulWidget {
  final InvestmentKind? initialKind;
  const InvestmentsScreen({super.key, this.initialKind});
  @override
  State<InvestmentsScreen> createState() => _InvestmentsScreenState();
}

class _InvestmentsScreenState extends State<InvestmentsScreen> {
  String? _card, _focus;
  bool _busy = false, _archived = false;
  late InvestmentKind? _kind = widget.initialKind;
  InvestmentsCubit get cubit => context.read<InvestmentsCubit>();
  @override
  void initState() {
    super.initState();
    _card = context.read<FinanceCubit>().state.value?.card?.id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadAction();
    });
  }

  Future<void> _loadAction() async {
    final recurring = context.read<RecurringItemsCubit>(),
        action = context.read<RecurringItemsCubit>().state.action;
    if (action?.action == 'investment') {
      _focus = action!.occurrenceId;
      recurring.consumeAction();
    }
    await cubit.reload();
    if (!mounted) return;
    final focused = cubit.state.value?.returns
        .where((r) => r.id == _focus)
        .firstOrNull;
    if (focused != null) setState(() => _card = focused.cardId);
    final event = cubit.state.value?.milestones
        .where((r) => r.id == _focus)
        .firstOrNull;
    if (event != null) {
      setState(() {
        _card = event.cardId;
        _kind = null;
      });
    }
  }

  Future<void> _run(Future<void> Function() work) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await work();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppLocalizations.s(context)['investmentFailed']),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirm(InvestmentReturn payment) async {
    InvestmentReturnReview? value;
    await _run(() async {
      value = await cubit.review(payment.id);
    });
    if (!mounted || value == null) return;
    final result = await showDialog<_DepositChoice>(
      context: context,
      builder: (_) => _ReturnDialog(value!),
    );
    if (result == null || !mounted) return;
    await _run(
      () => cubit.confirm(
        value!,
        amountMinor: result.amount,
        existingTransactionId: result.existingId,
        separateDeposit: result.separate,
        receivedAt: result.date,
      ),
    );
  }

  String _date(DateTime value) {
    final d = value.toLocal();
    return '${d.year}/${d.month.toString().padLeft(2, '0')}/${d.day.toString().padLeft(2, '0')}';
  }

  String _money(int amount) => formatMoney(
    amount,
    symbol: AppLocalizations.s(context).currencySymbol('EGP'),
  );
  String _cardName(String id) {
    final card = (context.read<CardsCubit>().state.value ?? [])
        .where((c) => c.id == id)
        .firstOrNull;
    return card == null
        ? AppLocalizations.s(context)['investmentNoCard']
        : '${card.bankName ?? ''} ••••${card.last4}';
  }

  Future<void> _receipt(InvestmentReceiptReview value) async {
    final l = AppLocalizations.s(context);
    final selected = await showDialog<String>(
      context: context,
      builder: (dialog) => SimpleDialog(
        title: Text(l['investmentReceiptReview']),
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(l['investmentReceiptHelp']),
          ),
          for (final p in value.possibleReturns)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialog, p.id),
              child: Text(
                '${l['investmentLinkPrevious']}: ${p.displayName(l.isArabic)}\n${_money(p.actualMinor ?? p.amountMinor)} · ${_date(p.due)}',
              ),
            ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialog, '__new__'),
            child: Text(l['investmentSeparateBankReceipt']),
          ),
        ],
      ),
    );
    if (selected != null && mounted) {
      await _run(
        () => cubit.resolveReceipt(
          value.receipt.id,
          selected == '__new__' ? null : selected,
        ),
      );
    }
  }

  void _history(InvestmentPlan plan) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(sheet).height * .75,
          child: BlocBuilder<InvestmentsCubit, LoadState<InvestmentSnapshot>>(
            bloc: cubit,
            builder: (context, state) {
              final l = AppLocalizations.s(context);
              final records =
                  [
                      ...(cubit.state.value?.returns ?? <InvestmentReturn>[]),
                    ].where((r) => r.planId == plan.id).toList()
                    ..sort((a, b) => b.due.compareTo(a.due));
              return Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(18),
                    child: Text(
                      '${l['investmentReturnHistory']} — ${plan.displayName(l.isArabic)}',
                    ),
                  ),
                  Expanded(
                    child: ListView.builder(
                      itemCount: records.length,
                      itemBuilder: (context, index) {
                        final r = records[index];
                        return ListTile(
                          title: Text(_money(r.actualMinor ?? r.amountMinor)),
                          subtitle: Text(
                            '${_date(r.due)} · ${_cardName(r.cardId)}',
                          ),
                          trailing: Text(l['investmentStatus${r.status}']),
                        );
                      },
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.s(context),
        state = context.watch<InvestmentsCubit>().state;
    final snapshot = state.value ?? const InvestmentSnapshot(),
        cards = context.watch<CardsCubit>().state.value ?? <DetectedCard>[];
    final validFilter = cards.any((c) => c.id == _card) ? _card : null;
    final kindIds = snapshot.plans
        .where((p) => _kind == null || p.kind == _kind)
        .map((p) => p.id)
        .toSet();
    final plans = snapshot.plans
        .where(
          (p) =>
              (_archived || p.active) &&
              (validFilter == null || p.cardId == validFilter) &&
              kindIds.contains(p.id),
        )
        .toList();
    final due =
        snapshot.returns
            .where(
              (r) =>
                  r.status == 'pending' &&
                  !r.due.isAfter(DateTime.now()) &&
                  (validFilter == null || r.cardId == validFilter) &&
                  kindIds.contains(r.planId),
            )
            .toList()
          ..sort((a, b) => b.due.compareTo(a.due));
    return BlocListener<RecurringItemsCubit, RecurringItemsState>(
      listenWhen: (a, b) =>
          a.action != b.action && b.action?.action == 'investment',
      listener: (_, _) => _loadAction(),
      child: Scaffold(
        backgroundColor: context.fc.background,
        appBar: AppBar(
          title: Text(l['investmentsTitle']),
          actions: [
            IconButton(
              key: const ValueKey('add-investment'),
              tooltip: l['investmentAdd'],
              onPressed: _busy
                  ? null
                  : () => showInvestmentEditor(
                      context,
                      cardId: validFilter,
                      kind: _kind,
                    ),
              icon: const Icon(Icons.add_rounded),
            ),
          ],
        ),
        body: RefreshIndicator(
          onRefresh: cubit.reload,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
            children: [
              if (_busy || state.isLoading) const LinearProgressIndicator(),
              if (state.hasError)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(l['investmentFailed']),
                ),
              if (snapshot.notificationsLimited)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(l['investmentNotificationLimited']),
                ),
              DropdownButtonFormField<String>(
                key: ValueKey('investment-filter-${validFilter ?? ''}'),
                initialValue: validFilter ?? '',
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: l['investmentLinkedCard'],
                ),
                items: [
                  DropdownMenuItem(
                    value: '',
                    child: Text(l['investmentForAllCards']),
                  ),
                  for (final c in cards)
                    DropdownMenuItem(
                      value: c.id,
                      child: Text(
                        '${c.bankName ?? ''} ••••${c.last4}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (value) => setState(() {
                  _card = value == '' ? null : value;
                  _focus = null;
                }),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                key: ValueKey('investment-kind-filter-${_kind?.name ?? ''}'),
                initialValue: _kind?.name ?? '',
                isExpanded: true,
                decoration: InputDecoration(labelText: l['typeLabel']),
                items: [
                  DropdownMenuItem(
                    value: '',
                    child: Text(l['investmentAllTypes']),
                  ),
                  for (final kind in InvestmentKind.values)
                    DropdownMenuItem(
                      value: kind.name,
                      child: Text(l['investmentKind${kind.name}']),
                    ),
                ],
                onChanged: (v) => setState(
                  () =>
                      _kind = v == '' ? null : InvestmentKind.values.byName(v!),
                ),
              ),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: Text(l['investmentShowArchived']),
                value: _archived,
                onChanged: (v) => setState(() => _archived = v),
              ),
              if (plans.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Text(
                    l['investmentEmpty'],
                    textAlign: TextAlign.center,
                  ),
                ),
              for (final p in plans)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            FinanceEmblem(
                              investment: true,
                              size: 44,
                              deposit: p.kind == InvestmentKind.deposit,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                p.displayName(l.isArabic),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            PopupMenuButton<String>(
                              enabled: !_busy,
                              onSelected: (v) => v == 'edit'
                                  ? showInvestmentEditor(context, existing: p)
                                  : _run(
                                      () => cubit.setActive(p.id, !p.active),
                                    ),
                              itemBuilder: (_) => [
                                PopupMenuItem(
                                  value: 'edit',
                                  child: Text(l['investmentEdit']),
                                ),
                                PopupMenuItem(
                                  value: 'active',
                                  child: Text(
                                    l[p.active
                                        ? 'investmentArchive'
                                        : 'investmentRestore'],
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Text(
                          '${l['investmentKind${p.kind.name}']} · ${_cardName(p.cardId)}',
                        ),
                        Text(
                          '${l['investmentPrincipal']}: ${_money(p.principalMinor)}',
                        ),
                        Text(
                          '${l['investmentExpectedReturn']}: ${_money(p.returnMinor)} · ${l['investmentPeriod${p.period.name}']}',
                          style: const TextStyle(color: FloosyDesign.positive),
                        ),
                        Text(
                          '${l['investmentMaturity']}: ${_date(p.maturityDate)}',
                        ),
                        if (p.termLength != null)
                          Text(
                            '${l['investmentTerm']}: ${p.termLength} ${l['investmentUnit${p.termUnit.name}']}',
                          ),
                        if (p.breakAvailableDate != null)
                          Text(
                            '${l['investmentBreakAvailable']}: ${_date(p.breakAvailableDate!)}',
                          ),
                        if (!p.active) Text(l['investmentArchived']),
                        Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: TextButton.icon(
                            onPressed: () => _history(p),
                            icon: const Icon(Icons.history),
                            label: Text(l['investmentReturnHistory']),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              for (final receipt in snapshot.receipts.where(
                (r) => validFilter == null || r.receipt.cardId == validFilter,
              ))
                Card(
                  child: ListTile(
                    title: Text(l['investmentReceiptReview']),
                    subtitle: Text(
                      '${_money(receipt.receipt.amountMinor)} · ${_date(receipt.receipt.transactionDate)}',
                    ),
                    trailing: const Icon(Icons.fact_check_outlined),
                    onTap: _busy ? null : () => _receipt(receipt),
                  ),
                ),
              const SizedBox(height: 16),
              Text(l['investmentDueReturns'], style: context.fc.sectionTitle),
              if (due.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  child: Text(l['investmentNothingDue']),
                ),
              for (final r in due)
                Card(
                  key: ValueKey('investment-due-${r.id}'),
                  color: r.id == _focus ? context.fc.elevatedSurface : null,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          r.displayName(l.isArabic),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        Text('${_money(r.amountMinor)} · ${_date(r.due)}'),
                        Text(
                          _cardName(r.cardId),
                          style: const TextStyle(fontSize: 12),
                        ),
                        Wrap(
                          spacing: 12,
                          children: [
                            FilledButton.icon(
                              key: ValueKey('confirm-investment-${r.id}'),
                              onPressed: _busy ? null : () => _confirm(r),
                              icon: const Icon(Icons.south_west),
                              label: Text(l['investmentConfirmReturn']),
                            ),
                            TextButton(
                              onPressed: _busy
                                  ? null
                                  : () async {
                                      final accepted = await showDialog<bool>(
                                        context: context,
                                        builder: (dialog) => AlertDialog(
                                          content: Text(
                                            l['investmentSkipHelp'],
                                          ),
                                          actions: [
                                            TextButton(
                                              onPressed: () =>
                                                  Navigator.pop(dialog, false),
                                              child: Text(l['cancel']),
                                            ),
                                            FilledButton(
                                              onPressed: () =>
                                                  Navigator.pop(dialog, true),
                                              child: Text(l['confirm']),
                                            ),
                                          ],
                                        ),
                                      );
                                      if (accepted == true && mounted) {
                                        await _run(() => cubit.skip(r.id));
                                      }
                                    },
                              child: Text(l['investmentSkipReturn']),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DepositChoice {
  final int amount;
  final String? existingId;
  final bool separate;
  final DateTime date;
  const _DepositChoice(this.amount, this.existingId, this.separate, this.date);
}

class _ReturnDialog extends StatefulWidget {
  final InvestmentReturnReview review;
  const _ReturnDialog(this.review);
  @override
  State<_ReturnDialog> createState() => _ReturnDialogState();
}

class _ReturnDialogState extends State<_ReturnDialog> {
  final _form = GlobalKey<FormState>();
  late final _amount = TextEditingController(
    text: (widget.review.payment.amountMinor / 100).toStringAsFixed(2),
  );
  late String? _source = widget.review.candidates.isEmpty ? '__new__' : null;
  DateTime _date = DateTime.now();
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.s(context);
    return AlertDialog(
      title: Text(l['investmentConfirmReturn']),
      content: SingleChildScrollView(
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(widget.review.payment.displayName(l.isArabic)),
              const SizedBox(height: 12),
              Text(l['investmentConfirmHelp']),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                key: const ValueKey('investment-deposit-source'),
                initialValue: _source,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: l['investmentExistingDeposit'],
                ),
                items: [
                  DropdownMenuItem(
                    value: '__new__',
                    child: Text(
                      l['investmentNewDeposit'],
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  for (final t in widget.review.candidates)
                    DropdownMenuItem(
                      value: t.id,
                      child: Text(
                        '${t.transactionDate.toLocal().day}/${t.transactionDate.toLocal().month} · ${formatMoney(t.amountMinor, symbol: l.currencySymbol('EGP'))}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                validator: (v) =>
                    v == null ? l['investmentChooseReceipt'] : null,
                onChanged: (v) => setState(() {
                  _source = v;
                  final bank = widget.review.candidates
                      .where((t) => t.id == v)
                      .firstOrNull;
                  if (bank != null) {
                    _amount.text = (bank.amountMinor / 100).toStringAsFixed(2);
                    _date = bank.transactionDate;
                  }
                }),
              ),
              const SizedBox(height: 12),
              TextFormField(
                key: const ValueKey('investment-actual-amount'),
                controller: _amount,
                readOnly: _source != null && _source != '__new__',
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: l['investmentAmountActual'],
                  suffixText: l.currencySymbol('EGP'),
                ),
                validator: (v) => (parseMoneyMinor(v ?? '') ?? 0) <= 0
                    ? l['invalidAmount']
                    : null,
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(l['investmentDateReceived']),
                subtitle: Text(
                  '${_date.toLocal().year}/${_date.toLocal().month}/${_date.toLocal().day}',
                ),
                onTap: _source != '__new__'
                    ? null
                    : () async {
                        final now = DateTime.now();
                        final selected = await showDatePicker(
                          context: context,
                          initialDate: _date.toLocal(),
                          firstDate: DateTime(now.year - 50),
                          lastDate: now,
                        );
                        if (selected != null && mounted) {
                          setState(
                            () => _date = DateTime(
                              selected.year,
                              selected.month,
                              selected.day,
                              now.hour,
                              now.minute,
                            ),
                          );
                        }
                      },
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l['cancel']),
        ),
        FilledButton(
          key: const ValueKey('investment-final-confirm'),
          onPressed: () {
            if (_form.currentState!.validate()) {
              Navigator.pop(
                context,
                _DepositChoice(
                  parseMoneyMinor(_amount.text)!,
                  _source == '__new__' ? null : _source,
                  _source == '__new__',
                  _date,
                ),
              );
            }
          },
          child: Text(l['confirm']),
        ),
      ],
    );
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }
}
