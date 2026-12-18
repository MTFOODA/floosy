import 'package:flutter/material.dart';
import '../../../../core/localization/app_localizations.dart';
import '../../../../core/utils/money_formatter.dart';
import '../../../../core/theme/app_design_system.dart';
import '../../../../domain/entities/bank_directory.dart';
import '../../../../domain/usecases/assistant_card_tools.dart';
import '../cubit/ai_chat_cubit.dart';

class AssistantActionCard extends StatelessWidget {
  final ChatMessage message;
  final bool busy;
  final VoidCallback confirm, reject;
  const AssistantActionCard({
    super.key,
    required this.message,
    required this.busy,
    required this.confirm,
    required this.reject,
  });
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.s(context);
    final a = message.action!.arguments;
    final name = message.action!.name;
    final pending = message.actionStatus == ChatActionStatus.pending;
    final details = <String>[];
    if (AssistantCardTools.names.contains(name)) {
      String label(String ar, String en) => l.isArabic ? ar : en;
      String money(int amount) =>
          formatMoney(amount, symbol: l.currencySymbol('EGP'));
      details.add(
        '${BankCatalog.displayName(message.card?.bankName, arabic: l.isArabic)} •••• ${message.card?.last4 ?? ''}',
      );
      switch (name) {
        case 'update_card_appearance':
          details.add(
            '${label('لونا الكارت', 'Card colors')}: ${a['color_a']} / ${a['color_b']}',
          );
        case 'configure_card_credit':
          details.add(
            a['is_credit_card'] == true
                ? label('نوع الكارت: كريدت', 'Card type: credit')
                : label('نوع الكارت: ديبت', 'Card type: debit'),
          );
          if (a['is_credit_card'] == true) {
            details.add(
              '${label('الحد الائتماني', 'Credit limit')}: ${money(a['credit_limit_minor'] as int)}',
            );
          }
          if (a.containsKey('cash_withdrawal_enabled')) {
            details.add(
              '${label('السحب النقدي', 'Cash withdrawals')}: ${a['cash_withdrawal_enabled'] == true ? label('مفعّل', 'on') : label('متوقف', 'off')}',
            );
          }
        case 'add_card_balance':
          details.add(
            '${message.card?.isCreditCard == true ? label('إضافة سداد', 'Add repayment') : label('إضافة للرصيد', 'Add to balance')}: ${money(a['amount_minor'] as int)}',
          );
        case 'set_card_balance':
          details.add(
            '${label('الرصيد الجديد', 'New balance')}: ${money(a['balance_minor'] as int)}',
          );
        case 'configure_salary':
          if (a.containsKey('monthly_salary_minor')) {
            details.add(
              '${label('الراتب الشهري', 'Monthly salary')}: ${money(a['monthly_salary_minor'] as int)}',
            );
          }
          if (a.containsKey('cycle_start_day')) {
            details.add(
              '${label('يوم بداية الدورة', 'Cycle start day')}: ${a['cycle_start_day']}',
            );
          }
          if (a.containsKey('auto_detect_salary')) {
            details.add(
              '${label('اكتشاف الراتب', 'Salary detection')}: ${a['auto_detect_salary'] == true ? label('مفعّل', 'on') : label('متوقف', 'off')}',
            );
          }
          details.add(
            label(
              'ده إعداد للراتب؛ مش إضافة حركة دخل.',
              'This configures salary; it does not create income.',
            ),
          );
      }
    } else if (name == 'create_transaction') {
      details.add('${l['typeLabel']}: ${_type(l, a['type'] as String)}');
      details.add(
        formatMoney(a['amount_minor'] as int, symbol: l.currencySymbol('EGP')),
      );
      details.add(
        (l.isArabic ? a['note_ar'] ?? a['note'] : a['note']) as String,
      );
      details.add(
        '${l['transactionDate']}: ${a['date']}${a['time'] == null ? '' : ' ${a['time']}'}',
      );
      details.add(
        a['payment_source'] == 'selected'
            ? '${message.card?.bankName ?? ''} •••• ${message.card?.last4 ?? ''}'
            : (l.isArabic ? 'الكاش / بدون بطاقة' : 'Cash / no card'),
      );
    } else if (name == 'create_item') {
      details.add(
        message.card == null
            ? l['itemsUnassigned']
            : '${message.card!.bankName ?? ''} •••• ${message.card!.last4}',
      );
      details.add(
        (l.isArabic ? a['name_ar'] ?? a['name'] : a['name']) as String,
      );
      details.add(
        formatMoney(a['price_minor'] as int, symbol: l.currencySymbol('EGP')),
      );
    } else if (name == 'generate_item_image') {
      details.add(
        (l.isArabic
                ? message.itemNameAr ?? message.itemName
                : message.itemName) ??
            '',
      );
      details.add(l['aiImageReplaceNotice']);
    } else if (name == 'schedule_item') {
      details.add(
        (l.isArabic
                ? message.itemNameAr ?? message.itemName
                : message.itemName) ??
            '',
      );
      details.add(
        formatMoney(
          message.itemPriceMinor ?? 0,
          symbol: l.currencySymbol('EGP'),
        ),
      );
      details.add('${l['transactionDate']}: ${a['start_date']}');
      details.add(
        '${(a['hour'] as int).toString().padLeft(2, '0')}:${(a['minute'] as int).toString().padLeft(2, '0')}',
      );
      final repeat = a['repeat'] as String;
      details.add(
        (l.isArabic
            ? {
                'weekdays': 'أيام محددة كل أسبوع',
                'monthly': 'كل شهر',
                'quarterly': 'كل ٣ شهور',
                'yearly': 'كل سنة',
              }
            : {
                'weekdays': 'Selected weekdays',
                'monthly': 'Every month',
                'quarterly': 'Every 3 months',
                'yearly': 'Every year',
              })[repeat]!,
      );
      if (repeat == 'weekdays') {
        final days = l.isArabic
            ? [
                'الإثنين',
                'الثلاثاء',
                'الأربعاء',
                'الخميس',
                'الجمعة',
                'السبت',
                'الأحد',
              ]
            : ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
        details.add(
          (a['weekdays'] as List)
              .cast<int>()
              .map((d) => days[d - 1])
              .join('، '),
        );
      }
      details.add(
        a['pay_with_cash'] == true ? l['cashExpense'] : l['cardPurchase'],
      );
      details.add(
        '${message.card?.bankName ?? ''} •••• ${message.card?.last4 ?? ''}',
      );
      details.add(l['aiReminderNoDeduction']);
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              l[AssistantCardTools.names.contains(name)
                  ? 'aiReviewCardChange'
                  : {
                      'create_transaction': 'aiReviewTransaction',
                      'create_item': 'aiReviewItem',
                      'schedule_item': 'aiReviewReminder',
                      'generate_item_image': 'aiReviewImage',
                    }[name]!],
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            if (message.image != null) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Image.memory(
                  message.image!.bytes,
                  height: 200,
                  fit: BoxFit.contain,
                  cacheWidth: 512,
                  errorBuilder: (_, __, ___) => Text(l['aiImageInvalid']),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                l['aiImageGenerated'],
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            ...details.map(
              (d) => Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(d),
              ),
            ),
            if (pending)
              Wrap(
                spacing: 8,
                children: [
                  FilledButton(
                    onPressed: busy ? null : confirm,
                    child: Text(l['aiConfirmAction']),
                  ),
                  TextButton(
                    onPressed: busy ? null : reject,
                    child: Text(l['cancel']),
                  ),
                ],
              )
            else
              Text(
                l[switch (message.actionStatus) {
                  ChatActionStatus.completed => 'aiActionCompleted',
                  ChatActionStatus.failed => 'aiActionFailed',
                  _ => 'aiActionCancelled',
                }],
              ),
          ],
        ),
      ),
    );
  }
}

String _type(AppLocalizations l, String type) =>
    l[{
          'purchase': 'typePurchase',
          'cash_expense': 'typeCashExpense',
          'income': 'typeIncome',
          'transfer_in': 'typeTransferIn',
          'transfer_out': 'typeTransferOut',
          'atm_withdrawal': 'typeAtm',
          'refund': 'typeRefund',
          'adjustment': 'typeAdjustment',
          'reversal': 'typeReversal',
        }[type] ??
        type];

/// بطاقة دليل مبنية من حسابات الجهاز الفعلية، مع فصل العملات.
class AssistantStatisticsCard extends StatelessWidget {
  final Map<String, dynamic> statistics;
  const AssistantStatisticsCard({super.key, required this.statistics});
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.s(context);
    final totals = statistics['totals_by_currency_minor'] as Map;
    final merchants = statistics['top_merchants'] as List;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              l['aiStatisticsEvidence'],
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            Text(
              '${statistics['start_date']} → ${statistics['end_date_exclusive']} (${l['aiEndExclusive']})',
            ),
            Text('${statistics['confirmed_count']} ${l['aiConfirmedRecords']}'),
            if ((statistics['query'] as String).isNotEmpty)
              Text(statistics['query'] as String),
            for (final currency in totals.entries) ...[
              const SizedBox(height: 8),
              Text(
                l.currencyName(currency.key as String),
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              for (final total in (currency.value as Map).entries)
                Text(
                  '${_type(l, total.key as String)}: ${formatMoney(total.value as int, symbol: l.currencySymbol(currency.key as String))}',
                ),
              for (final merchant
                  in merchants
                      .where((m) => m['currency'] == currency.key)
                      .take(5)) ...[
                const SizedBox(height: 8),
                Text(
                  '${l.isArabic ? merchant['label_ar'] ?? merchant['label'] : merchant['label']} · ${formatMoney(merchant['amount_minor'] as int, symbol: l.currencySymbol(currency.key as String))}',
                ),
                LinearProgressIndicator(
                  value: _ratio(merchant as Map, currency.value as Map),
                  color: FloosyDesign.positive,
                  backgroundColor: context.fc.borderSubtle,
                ),
              ],
            ],
            const SizedBox(height: 8),
            Text(
              l['aiStatisticsDefinition'],
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  double _ratio(Map merchant, Map totals) {
    final consumption =
        (totals['purchase'] as int? ?? 0) +
        (totals['cash_expense'] as int? ?? 0);
    return consumption == 0
        ? 0
        : ((merchant['amount_minor'] as int) / consumption).clamp(0.0, 1.0);
  }
}

/// قائمة الحركات الفعلية؛ لا تعرض أرقام بطاقات أو رسائل SMS الخام.
class AssistantRecentTransactionsCard extends StatelessWidget {
  final List<Map<String, dynamic>> rows;
  const AssistantRecentTransactionsCard({super.key, required this.rows});
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.s(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              l['aiSuggestRecent'],
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
            if (rows.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(l['noTransactions']),
              ),
            for (final row in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(
                      Icons.receipt_long_outlined,
                      size: 19,
                      color: FloosyDesign.primaryPurple,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            (l.isArabic ? row['label_ar'] : row['label'])
                                as String,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          Text(
                            '${_type(l, row['type'] as String)} · ${(row['date'] as String).replaceFirst('T', ' ').substring(0, 16)}',
                            style: TextStyle(
                              fontSize: 11,
                              color: context.fc.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        formatMoney(
                          row['amount_minor'] as int,
                          symbol: l.currencySymbol(row['currency'] as String),
                        ),
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
