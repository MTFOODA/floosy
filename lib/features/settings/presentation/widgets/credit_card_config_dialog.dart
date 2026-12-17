import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:floosy/features/auth/presentation/cubit/auth_cubit.dart';
import '../../../../core/localization/app_localizations.dart';
import '../../../../core/theme/app_design_system.dart';
import '../../../../domain/entities/detected_card_model.dart';
import '../../../../domain/entities/credit_repayment.dart';
import '../../../../domain/entities/bank_directory.dart';
import '../../../../core/utils/money_formatter.dart';

/// Dialog for configuring a credit card's settings.
class CreditCardConfigDialog extends StatefulWidget {
  final String cardId;
  final CreditCardConfig? currentConfig;
  final CreditRepaymentSettings? trackingSettings;
  final List<DetectedCard> fundingCards;
  final Future<bool> Function()? requestTrackingPermission;

  const CreditCardConfigDialog({
    super.key,
    required this.cardId,
    this.currentConfig,
    this.trackingSettings,
    this.fundingCards = const [],
    this.requestTrackingPermission,
  });

  @override
  State<CreditCardConfigDialog> createState() => _CreditCardConfigDialogState();
}

class _CreditCardConfigDialogState extends State<CreditCardConfigDialog> {
  late TextEditingController _limitController;
  late bool _cashWithdrawalEnabled;
  bool? _isCreditCard;
  late final TextEditingController _reminderController, _estimatedController;
  String? _fundingCardId;
  bool _trackingEnabled = true, _saving = false;

  /// A credit card's My Balance always starts at 0. The customer adds money
  /// via the dashboard '+' button, never through this dialog (requirement #1).
  /// The currentBalanceMinor is therefore hard-coded to 0 on save.
  static const _kInitialBalanceMinor = 0;

  @override
  void initState() {
    super.initState();
    final config = widget.currentConfig;
    final tracking = widget.trackingSettings;
    _fundingCardId =
        widget.fundingCards.any((c) => c.id == tracking?.fundingCardId)
        ? tracking?.fundingCardId
        : null;
    _trackingEnabled = tracking?.enabled ?? true;
    _reminderController = TextEditingController(
      text: '${tracking?.reminderDays ?? 5}',
    );
    _estimatedController = TextEditingController(
      text: '${tracking?.estimatedDays ?? 55}',
    );
    _isCreditCard = config?.isCreditCard ?? false;
    _cashWithdrawalEnabled = config?.cashWithdrawalEnabled ?? false;

    final limitMinor = (config?.creditLimitMinor ?? 0);
    _limitController = TextEditingController(
      text: (limitMinor / 100).toStringAsFixed(2),
    );
  }

  Future<void> _save() async {
    if (_saving) return;
    final l = AppLocalizations.s(context);

    final userId = context.read<AuthCubit>().state.userId;
    if (userId == null) {
      if (mounted) Navigator.of(context).pop();
      return;
    }
    // Persistence belongs to the CALLER: a Fixed Amount change must flow
    // through `MoneyRepository.setFixedAmountForCard` so the invariant
    // `My Balance <= Fixed Amount` can never be violated. This dialog only
    // validates the input and returns the requested configuration.
    if (_isCreditCard != true) {
      if (mounted) {
        Navigator.of(context).pop(
          CreditCardConfigResult(
            isCreditCard: false,
            repaymentSettings: widget.trackingSettings == null
                ? null
                : CreditRepaymentSettings(
                    cardId: widget.cardId,
                    fundingCardId: _fundingCardId,
                    reminderDays: widget.trackingSettings!.reminderDays,
                    estimatedDays: widget.trackingSettings!.estimatedDays,
                    enabled: false,
                  ),
            creditLimitMinor: 0,
            currentBalanceMinor: 0,
            cashWithdrawalEnabled: _cashWithdrawalEnabled,
          ),
        );
      }
      return;
    }

    final limitMinor = parseMoneyMinor(_limitController.text) ?? 0;

    if (limitMinor <= 0) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(l['creditLimitRequired'])));
      }
      return;
    }

    final interval = int.tryParse(
      normalizeMoneyDigits(_reminderController.text).trim(),
    );
    final maximum = int.tryParse(
      normalizeMoneyDigits(_estimatedController.text).trim(),
    );
    if (interval == null ||
        maximum == null ||
        interval < 1 ||
        interval > 365 ||
        maximum < 1 ||
        maximum > 365) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(l['creditInvalidDays'])));
      return;
    }
    setState(() => _saving = true);
    try {
      if (_trackingEnabled && widget.requestTrackingPermission != null) {
        final granted = await widget.requestTrackingPermission!();
        if (!mounted) return;
        if (!granted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(l['creditNotificationPermission'])),
          );
        }
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l['creditNotificationPermission'])),
        );
      }
    }
    if (mounted) {
      Navigator.of(context).pop(
        CreditCardConfigResult(
          repaymentSettings: CreditRepaymentSettings(
            cardId: widget.cardId,
            fundingCardId: _fundingCardId,
            reminderDays: interval,
            estimatedDays: maximum,
            enabled: _trackingEnabled,
          ),
          isCreditCard: true,
          creditLimitMinor: limitMinor,
          currentBalanceMinor: _kInitialBalanceMinor,
          cashWithdrawalEnabled: _cashWithdrawalEnabled,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.s(context);
    final isCreditCard = _isCreditCard ?? false;

    return AlertDialog(
      backgroundColor: context.fc.primarySurface,
      title: Text(l['creditCardConfig'], style: context.fc.cardTitle),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SwitchListTile(
              title: Text(l['isCreditCard']),
              subtitle: Text(l['creditCardHelp']),
              value: isCreditCard,
              onChanged: (value) {
                setState(() => _isCreditCard = value);
                if (!value) {
                  _limitController.clear();
                }
              },
            ),
            const Divider(),
            if (isCreditCard) ...[
              Text(
                l['creditLimit'],
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _limitController,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: l['creditLimitAmount'],
                  suffixText: l.currencySymbol('EGP'),
                  helperText: l['creditLimitHelp'],
                ),
              ),
              const SizedBox(height: 16),
              SwitchListTile(
                title: Text(l['cashWithdrawal']),
                subtitle: Text(l['cashWithdrawalHelp']),
                value: _cashWithdrawalEnabled,
                onChanged: (value) {
                  setState(() => _cashWithdrawalEnabled = value);
                },
              ),
              const Divider(),
              SwitchListTile(
                title: Text(l['creditTrackRepayment']),
                subtitle: Text(l['creditTrackingHelp']),
                value: _trackingEnabled,
                onChanged: _saving
                    ? null
                    : (value) => setState(() => _trackingEnabled = value),
              ),
              DropdownButtonFormField<String>(
                key: const ValueKey('credit-funding-card'),
                initialValue: _fundingCardId ?? '',
                isExpanded: true,
                decoration: InputDecoration(labelText: l['creditFundingCard']),
                items: [
                  DropdownMenuItem(
                    value: '',
                    child: Text(l['creditNoFundingCard']),
                  ),
                  for (final card in widget.fundingCards.where(
                    (c) => c.id != widget.cardId,
                  ))
                    DropdownMenuItem(
                      value: card.id,
                      child: Text(
                        '${BankCatalog.displayName(card.bankName, arabic: l.isArabic)} ••••${card.last4}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: _saving
                    ? null
                    : (value) => setState(
                        () => _fundingCardId = value?.isEmpty == true
                            ? null
                            : value,
                      ),
              ),
              const SizedBox(height: 14),
              TextField(
                key: const ValueKey('credit-reminder-days'),
                controller: _reminderController,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: l['creditReminderDays']),
              ),
              const SizedBox(height: 14),
              TextField(
                key: const ValueKey('credit-estimated-days'),
                controller: _estimatedController,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: l['creditEstimatedDays'],
                  helperText: l['creditEstimatedHelp'],
                  helperMaxLines: 4,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                l['creditMarkPaidHelp'],
                style: TextStyle(fontSize: 12, color: context.fc.textSecondary),
              ),
              const Divider(),
              Text(
                l['pocketCashNote'],
                style: TextStyle(
                  fontSize: 12,
                  fontStyle: FontStyle.italic,
                  color: context.fc.textMuted,
                ),
              ),
            ],
            if (!isCreditCard) ...[
              const SizedBox(height: 8),
              Text(
                l['debitCardNote'],
                style: TextStyle(
                  fontSize: 12,
                  fontStyle: FontStyle.italic,
                  color: context.fc.textMuted,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l['cancel']),
        ),
        ElevatedButton(
          onPressed: _saving ? null : _save,
          child: Text(l['save']),
        ),
      ],
    );
  }

  @override
  void dispose() {
    _limitController.dispose();
    _reminderController.dispose();
    _estimatedController.dispose();
    super.dispose();
  }
}
