import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../../../core/localization/app_localizations.dart';
import '../../../../domain/repositories/settlement_review_repository.dart';
import '../../../../domain/entities/transaction_model.dart';

class SettlementReviewSheet extends StatefulWidget {
  final SettlementReviewRepository repository;
  final SettlementReviewDetails details;
  const SettlementReviewSheet({
    super.key,
    required this.repository,
    required this.details,
  });
  @override
  State<SettlementReviewSheet> createState() => _SettlementReviewSheetState();
}

class _SettlementReviewSheetState extends State<SettlementReviewSheet> {
  String? selected;
  bool saving = false;
  String? error;
  @override
  void initState() {
    super.initState();
    selected =
        widget.details.review.purchaseId ??
        (widget.details.purchases.length == 1
            ? widget.details.purchases.single.id
            : null);
  }

  Future<void> _save(bool same) async {
    if (saving) return;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await widget.repository.resolve(
        widget.details.settlement.userId,
        widget.details.settlement.id,
        samePurchase: same,
        purchaseId: selected,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(() {
          saving = false;
          error = AppLocalizations.s(context)['settlementSaveFailed'];
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.s(context);
    final d = widget.details;
    final pending = d.review.decision == SettlementDecision.pending;
    final date = DateFormat.yMMMd(l.locale.languageCode).add_Hm();
    return PopScope(
      canPop: !saving,
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l['settlementReview'],
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 12),
              Text(
                l[pending
                    ? 'settlementExplanation'
                    : d.review.decision == SettlementDecision.samePurchase
                    ? 'settlementLinked'
                    : 'settlementIndependent'],
              ),
              const SizedBox(height: 16),
              Text(
                l['settlementMessage'],
                style: Theme.of(context).textTheme.titleMedium,
              ),
              Text(
                '${d.settlement.amountMinor / 100} ${l.currencySymbol(d.settlement.currency)} · ${date.format(d.settlement.transactionDate)}',
              ),
              const SizedBox(height: 8),
              SelectableText(
                d.messages[d.settlement.id] ??
                    l['settlementMessageUnavailable'],
              ),
              const SizedBox(height: 20),
              Text(
                l['settlementPurchases'],
                style: Theme.of(context).textTheme.titleMedium,
              ),
              for (final purchase in d.purchases)
                Card(
                  child: InkWell(
                    onTap: pending && !saving
                        ? () => setState(() => selected = purchase.id)
                        : null,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              IconButton(
                                tooltip: l['settlementSelectPurchase'],
                                onPressed: pending && !saving
                                    ? () =>
                                          setState(() => selected = purchase.id)
                                    : null,
                                icon: Icon(
                                  selected == purchase.id
                                      ? Icons.radio_button_checked
                                      : Icons.radio_button_unchecked,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  purchase.displayDescription(
                                        arabic: l.isArabic,
                                      ) ??
                                      l['purchase'],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '${purchase.amountMinor / 100} ${l.currencySymbol(purchase.currency)} · ${date.format(purchase.transactionDate)} · •• ${purchase.cardLast4 ?? ''}',
                          ),
                          const SizedBox(height: 8),
                          SelectableText(
                            d.messages[purchase.id] ??
                                l['settlementMessageUnavailable'],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              if (pending) ...[
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: saving || selected == null
                      ? null
                      : () => _save(true),
                  child: Text(l['settlementSamePurchase']),
                ),
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: saving ? null : () => _save(false),
                  child: Text(l['settlementSeparatePurchase']),
                ),
              ],
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    error!,
                    style: const TextStyle(color: Colors.red),
                  ),
                ),
              if (saving)
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: Center(child: CircularProgressIndicator()),
                ),
              TextButton(
                onPressed: saving ? null : () => Navigator.pop(context),
                child: Text(l['close']),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
