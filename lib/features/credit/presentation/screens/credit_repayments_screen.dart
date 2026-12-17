import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart' show DateFormat;
import '../../../../core/localization/app_localizations.dart';
import '../../../../core/theme/app_design_system.dart';
import '../../../../core/utils/money_formatter.dart';
import '../../../../domain/entities/bank_directory.dart';
import '../../../../domain/entities/credit_repayment.dart';
import '../../../../domain/entities/detected_card_model.dart';
import '../../../../domain/entities/transaction_model.dart';
import '../cubit/credit_repayments_cubit.dart';

/// حركات الكريدت وتأكيد السداد في مكان مستقل، دون خلط الإقرار بإضافة الرصيد.
class CreditRepaymentsScreen extends StatefulWidget {
  const CreditRepaymentsScreen({super.key});
  @override
  State<CreditRepaymentsScreen> createState() => _CreditRepaymentsScreenState();
}

/// يمنع النقرات المتزامنة، ويحتفظ بالقائمة السابقة عند فشل التحقق.
class _CreditRepaymentsScreenState extends State<CreditRepaymentsScreen> {
  bool _busy = false;
  CreditRepaymentsCubit get cubit => context.read<CreditRepaymentsCubit>();
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final action = cubit.state.action;
      cubit.consumeAction();
      if (action?.action == 'credit_paid') {
        await _run(() => cubit.acknowledge(action!.recordId));
      } else if (action?.action == 'credit_no') {
        await _run(() => cubit.decline(action!.recordId));
      } else {
        await cubit.reload();
      }
    });
  }

  String _card(DetectedCard card) =>
      '${BankCatalog.displayName(card.bankName, arabic: AppLocalizations.s(context).isArabic)} ••••${card.last4}';
  String _money(int value, String currency) => formatMoney(
    value,
    symbol: AppLocalizations.s(context).currencySymbol(currency),
  );

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppLocalizations.s(context)['creditOperationFailed']),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// لا نختار مستفيدًا عند تعدد كروت الكريدت المرتبطة بالمصدر.
  Future<void> _confirm(CreditPaymentQuestion question) async {
    final l = AppLocalizations.s(context);
    String? target = question.beneficiaries.length == 1
        ? question.beneficiaries.single.id
        : null;
    String? receipt;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (dialog, update) => AlertDialog(
          title: Text(l['creditConfirmPayment']),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '${_money(question.debit.amountMinor, question.debit.currency)}\n${_card(question.source)}\n${DateFormat('yyyy/MM/dd HH:mm').format(question.debit.transactionDate.toLocal())}',
                ),
                const SizedBox(height: 16),
                DropdownButtonFormField<String>(
                  key: const ValueKey('credit-beneficiary'),
                  initialValue: target,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: l['creditBeneficiary'],
                  ),
                  items: [
                    for (final c in question.beneficiaries)
                      DropdownMenuItem(
                        value: c.id,
                        child: Text(_card(c), overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (value) => update(() {
                    target = value;
                    receipt = null;
                  }),
                ),
                if (question.existingReceipts.any(
                  (r) => r.cardId == target,
                )) ...[
                  const SizedBox(height: 12),
                  Text(l['creditExistingReceiptHelp']),
                  DropdownButtonFormField<String>(
                    key: ValueKey('credit-receipt-$target'),
                    initialValue: receipt,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: l['creditExistingReceipt'],
                    ),
                    items: [
                      for (final r in question.existingReceipts.where(
                        (r) => r.cardId == target,
                      ))
                        DropdownMenuItem(
                          value: r.id,
                          child: Text(
                            '${_money(r.amountMinor, r.currency)} · ${DateFormat('MM/dd HH:mm').format(r.transactionDate.toLocal())}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (value) => update(() => receipt = value),
                  ),
                ],
                const SizedBox(height: 16),
                Text(l['creditPaymentEffect']),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: Text(l['cancel']),
            ),
            FilledButton(
              key: const ValueKey('confirm-credit-repayment'),
              onPressed:
                  target == null ||
                      question.existingReceipts.any(
                            (r) => r.cardId == target,
                          ) &&
                          receipt == null
                  ? null
                  : () => Navigator.pop(dialog, true),
              child: Text(l['confirm']),
            ),
          ],
        ),
      ),
    );
    if (!mounted || accepted != true || target == null) return;
    await _run(
      () => cubit.confirm(question, target!, existingReceiptId: receipt),
    );
  }

  /// رسالة إضافية تبقى معلقة إلى أن يحدد المستخدم أنها تأكيد سابق أو إيداع مستقل.
  Future<void> _receipt(CreditReceiptReview review) async {
    final l = AppLocalizations.s(context);
    final choice = await showDialog<String>(
      context: context,
      builder: (dialog) => SimpleDialog(
        title: Text(l['creditReceiptReview']),
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(l['creditReceiptHelp']),
          ),
          for (var i = 0; i < review.possibleRepaymentIds.length; i++)
            SimpleDialogOption(
              onPressed: () =>
                  Navigator.pop(dialog, review.possibleRepaymentIds[i]),
              child: Text(
                '${l['creditLinkPreviousPayment']} ${i + 1}\n${review.previousDebits.where((t) => t.id == review.possibleRepaymentIds[i]).map((t) => '${_money(t.amountMinor, t.currency)} · ••••${t.cardLast4 ?? ''} · ${DateFormat('MM/dd HH:mm').format(t.transactionDate.toLocal())}').join()}',
              ),
            ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialog, 'new'),
            child: Text(l['creditIndependentPayment']),
          ),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    await _run(
      () => cubit.resolveReceipt(
        review.receipt.id,
        choice == 'new' ? null : choice,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.s(context),
        state = context.watch<CreditRepaymentsCubit>().state;
    final snapshot = state.snapshot;
    final pending = snapshot.questions
        .where((q) => q.decision == 'pending')
        .toList();
    final history = snapshot.questions
        .where((q) => q.decision != 'pending')
        .toList();
    final now = DateTime.now();
    final groups = <String, CreditTrackedDebit>{
      for (final d in snapshot.debits)
        '${d.card.id}|${d.transaction.currency}': d,
    };
    return Scaffold(
      backgroundColor: context.fc.background,
      appBar: AppBar(
        title: Text(l['creditRepaymentTracking']),
        actions: [
          IconButton(
            tooltip: l['refresh'],
            onPressed: _busy ? null : () => _run(cubit.reload),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: cubit.reload,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 30),
          children: [
            Text(
              l['creditEstimatedHelp'],
              style: TextStyle(fontSize: 12, color: context.fc.textSecondary),
            ),
            if (state.failed || snapshot.notificationsLimited)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(l['creditNotificationLimited']),
              ),
            if (_busy) const LinearProgressIndicator(),
            if (groups.isEmpty && pending.isEmpty && snapshot.receipts.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 32),
                child: Text(
                  l['creditTrackingEmpty'],
                  textAlign: TextAlign.center,
                ),
              ),
            for (final group in groups.values)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        _card(group.card),
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      Text(
                        '${l['creditOutstandingTracked']}: ${_money(group.cardOutstandingMinor, group.transaction.currency)}',
                      ),
                      for (final debit in snapshot.debits.where(
                        (d) =>
                            d.card.id == group.card.id &&
                            d.transaction.currency ==
                                group.transaction.currency,
                      )) ...[
                        const Divider(),
                        Text(
                          '${_money(debit.transaction.amountMinor, debit.transaction.currency)} · ${DateFormat('yyyy/MM/dd HH:mm').format(debit.transaction.transactionDate.toLocal())}',
                        ),
                        Text(
                          debit.transaction.displayDescription(
                                arabic: l.isArabic,
                              ) ??
                              '',
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          debit.covered
                              ? l['creditCovered']
                              : debit.acknowledged
                              ? l['creditReminderStopped']
                              : debit.overdue(now)
                              ? l.t('creditOverdueDays', {
                                  'days': '${-debit.daysRemaining(now)}',
                                })
                              : l.t('creditRemainingDays', {
                                  'days': '${debit.daysRemaining(now)}',
                                }),
                          style: TextStyle(
                            color: debit.overdue(now)
                                ? FloosyDesign.negative
                                : context.fc.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                        Text(
                          '${l['creditEstimatedDate']}: ${DateFormat('yyyy/MM/dd').format(debit.estimatedDue)}',
                          style: const TextStyle(fontSize: 12),
                        ),
                        if (!debit.covered)
                          Align(
                            alignment: AlignmentDirectional.centerEnd,
                            child: TextButton.icon(
                              key: ValueKey(
                                'credit-paid-${debit.transaction.id}',
                              ),
                              onPressed: _busy
                                  ? null
                                  : () => _run(
                                      () => cubit.acknowledge(
                                        debit.transaction.id,
                                        acknowledged: !debit.acknowledged,
                                      ),
                                    ),
                              icon: Icon(
                                debit.acknowledged
                                    ? Icons.notifications_active_outlined
                                    : Icons.check_circle_outline,
                              ),
                              label: Text(
                                l[debit.acknowledged
                                    ? 'creditResumeReminder'
                                    : 'creditMarkPaid'],
                              ),
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
              ),
            if (pending.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  l['creditPaymentQuestions'],
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            for (final question in pending)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(l['creditIsRepayment']),
                      Text(
                        '${_card(question.source)} · ${_money(question.debit.amountMinor, question.debit.currency)}',
                      ),
                      Text(
                        DateFormat(
                          'yyyy/MM/dd HH:mm',
                        ).format(question.debit.transactionDate.toLocal()),
                      ),
                      Wrap(
                        spacing: 12,
                        children: [
                          FilledButton(
                            onPressed: _busy ? null : () => _confirm(question),
                            child: Text(l['creditYesReview']),
                          ),
                          TextButton(
                            onPressed: _busy
                                ? null
                                : () => _run(
                                    () => cubit.decline(question.debit.id),
                                  ),
                            child: Text(l['creditNotRepayment']),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            for (final receipt in snapshot.receipts)
              Card(
                child: ListTile(
                  title: Text(l['creditReceiptReview']),
                  subtitle: Text(
                    '${_money(receipt.receipt.amountMinor, receipt.receipt.currency)} · ${DateFormat('yyyy/MM/dd HH:mm').format(receipt.receipt.transactionDate.toLocal())}',
                  ),
                  onTap: _busy ? null : () => _receipt(receipt),
                  trailing: const Icon(Icons.rule_rounded),
                ),
              ),
            if (history.isNotEmpty)
              ExpansionTile(
                title: Text(l['creditPaymentHistory']),
                children: [
                  for (final question in history)
                    ListTile(
                      title: Text(
                        '${_card(question.source)} · ${_money(question.debit.amountMinor, question.debit.currency)}',
                      ),
                      subtitle: Text(
                        question.decision == 'confirmed'
                            ? '${l['creditPaymentRecorded']} ••••${question.beneficiaries.where((c) => c.id == question.creditedCardId).firstOrNull?.last4 ?? ''}'
                            : l['creditNotRepayment'],
                      ),
                      leading: Icon(
                        question.decision == 'confirmed'
                            ? Icons.check_circle_outline
                            : Icons.close_rounded,
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
