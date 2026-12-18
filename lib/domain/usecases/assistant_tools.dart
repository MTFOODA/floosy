import 'package:uuid/uuid.dart';
import '../entities/assistant_reply.dart';
import '../entities/detected_card_model.dart';
import '../entities/recurring_item.dart';
import '../entities/transaction_model.dart';
import '../repositories/item_repository.dart';
import '../repositories/money_repository.dart';
import '../repositories/transaction_repository.dart';
import '../repositories/financial_queries_repository.dart';
import '../repositories/recurring_item_repository.dart';
import '../repositories/salary_plan_repository.dart';
import '../repositories/detected_card_repository.dart';
import '../repositories/assistant_image_repository.dart';
import '../entities/generated_item_image.dart';
import '../entities/bank_directory.dart';
import 'assistant_card_tools.dart';

DateTime assistantDate(dynamic value) {
  if (value is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
    throw const FormatException('Use YYYY-MM-DD');
  }
  final date = DateTime.parse(value);
  if (date.year < 2000 || date.year > 2100 || assistantDay(date) != value) {
    throw const FormatException('Invalid date');
  }
  return date;
}

String assistantDay(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

DateTime assistantTransactionDateTime(Map<String, dynamic> arguments) {
  final day = assistantDate(arguments['date']);
  final clock = arguments['time'];
  if (clock is! String ||
      !RegExp(r'^(?:[01][0-9]|2[0-3]):[0-5][0-9]$').hasMatch(clock)) {
    throw const AssistantClarification(
      'الحركة كانت الساعة كام؟ حدّد صباحًا ولا مساءً، أو اكتب الوقت بنظام 24 ساعة زي 15:30.',
      'What time did the transaction happen? Specify AM/PM or a 24-hour time such as 15:30.',
    );
  }
  final hour = int.parse(clock.substring(0, 2));
  final minute = int.parse(clock.substring(3, 5));
  final value = DateTime(day.year, day.month, day.day, hour, minute);
  if (value.hour != hour ||
      value.minute != minute ||
      assistantDay(value) != assistantDay(day)) {
    throw const AssistantClarification(
      'الوقت ده مش صالح في التاريخ المحدد على جهازك. راجع تاريخ ووقت الحركة.',
      'That local time is not valid on the selected date. Check the transaction date and time.',
    );
  }
  return value;
}

/// Statistics use every confirmed local record in the requested period.
/// Withdrawals are shown separately, never added to consumption spending.
Map<String, dynamic> assistantStatistics(
  List<Transaction> rows,
  DateTime start,
  DateTime end, {
  String query = '',
}) {
  final currencies = <String, Map<String, int>>{};
  final merchants = <String, Map<String, dynamic>>{};
  var count = 0;
  for (final row in rows) {
    final day = row.transactionDate.toLocal();
    if (row.status != TransactionStatus.confirmed ||
        day.isBefore(start) ||
        !day.isBefore(end) ||
        (query.isNotEmpty &&
            !'${row.merchantName ?? ''} ${row.notes ?? ''} ${row.notesAr ?? ''}'
                .toLowerCase()
                .contains(query.toLowerCase()))) {
      continue;
    }
    count++;
    final totals = currencies.putIfAbsent(row.currency, () => {});
    totals[row.type.name] = (totals[row.type.name] ?? 0) + row.amountMinor;
    if (row.type == TransactionType.purchase ||
        row.type == TransactionType.cash_expense) {
      final label =
          (row.merchantName ??
                  (row.source == TransactionSource.sms ? '' : row.notes ?? ''))
              .trim();
      if (label.isEmpty) {
        continue;
      }
      final key = '${row.currency}|${label.toLowerCase()}';
      final group = merchants.putIfAbsent(
        key,
        () => {
          'label': label.length > 80 ? label.substring(0, 80) : label,
          'label_ar':
              row.source == TransactionSource.ai_assisted &&
                  row.merchantName == null
              ? row.notesAr
              : null,
          'currency': row.currency,
          'count': 0,
          'amount_minor': 0,
          'dates': <String>[],
        },
      );
      group['count'] = (group['count'] as int) + 1;
      group['amount_minor'] = (group['amount_minor'] as int) + row.amountMinor;
      (group['dates'] as List<String>).add(assistantDay(day));
    }
  }
  final ranked = merchants.values.toList()
    ..sort(
      (a, b) => (b['amount_minor'] as int).compareTo(a['amount_minor'] as int),
    );
  final repeated = <Map<String, dynamic>>[];
  for (final group in ranked) {
    final dates = (group['dates'] as List<String>).toSet().toList()..sort();
    if (dates.length < 3) {
      continue;
    }
    final gaps = [
      for (var i = 1; i < dates.length; i++)
        assistantDate(dates[i]).difference(assistantDate(dates[i - 1])).inDays,
    ]..sort();
    repeated.add({
      ...group,
      'dates': dates.take(12).toList(),
      'median_gap_days': gaps[gaps.length ~/ 2],
      'inferred_only': true,
    });
  }
  return {
    'start_date': assistantDay(start),
    'end_date_exclusive': assistantDay(end),
    'query': query,
    'confirmed_count': count,
    'totals_by_currency_minor': currencies,
    'consumption_definition':
        'purchase + cash_expense; ATM and transfers separate; refunds separate',
    'top_merchants': ranked
        .take(15)
        .map((g) => {...g}..remove('dates'))
        .toList(),
    'possible_recurring': repeated.take(10).toList(),
  };
}

class AssistantTools {
  late final cardTools = AssistantCardTools(
    cards,
    money,
    salary,
    transactions,
    currentUser,
  );
  final TransactionRepository transactions;
  final ItemRepository items;
  final MoneyRepository money;
  final FinancialQueriesRepository queries;
  final RecurringItemRepository? recurring;
  final String? Function() currentUser;
  final SalaryPlanRepository? salary;
  final DetectedCardRepository cards;
  final AssistantImageStore? imageStore;
  AssistantTools({
    required this.transactions,
    required this.items,
    required this.money,
    required this.queries,
    required this.recurring,
    required this.currentUser,
    required this.cards,
    this.salary,
    this.imageStore,
  });

  void _owner(String user) {
    if (currentUser() != user) {
      throw StateError('Account changed');
    }
  }

  Future<Map<String, dynamic>> statistics(
    String user,
    Map<String, dynamic> args,
  ) async {
    final start = assistantDate(args['start_date']);
    final end = assistantDate(args['end_date_exclusive']);
    if (!end.isAfter(start) || end.difference(start).inDays > 3660) {
      throw const FormatException('Invalid statistics period');
    }
    final query = args['query'] ?? '';
    if (query is! String || query.length > 100) {
      throw const FormatException('Invalid filter');
    }
    _owner(user);
    final rows = await transactions.getTransactionsByRange(
      userId: user,
      startDateTime: start,
      endDateTime: end,
      syncWithRemote: false,
      limit: 1000000,
    );
    _owner(user);
    return assistantStatistics(rows, start, end, query: query);
  }

  Future<Map<String, dynamic>> context(String user, DetectedCard? card) async {
    final now = DateTime.now();
    final month = DateTime(now.year, now.month);
    final active = await items.getActiveItems(user);
    final schedules = await recurring?.schedules() ?? <RecurringItem>[];
    final usage = await queries.getConfirmedItemUsageCounts(
      user,
      now.year,
      now.month,
    );
    final ledger = await transactions.getTransactions(
      userId: user,
      syncWithRemote: false,
      limit: 1000000,
    );
    final accounts = await money.getBankAccounts(user);
    final onlyEgp =
        !ledger.any(
          (t) => t.status == TransactionStatus.confirmed && t.currency != 'EGP',
        ) &&
        !accounts.any((a) => a.isActive && a.currency != 'EGP');
    final balances = await money.getMoneySummary(user);
    final cycle = card == null || card.isCreditCard || !onlyEgp
        ? null
        : await salary?.summaryFor(user, cardId: card.id, reference: now);
    final current = await statistics(user, {
      'start_date': assistantDay(month),
      'end_date_exclusive': assistantDay(DateTime(now.year, now.month + 1)),
    });
    final previous = await statistics(user, {
      'start_date': assistantDay(DateTime(now.year, now.month - 1)),
      'end_date_exclusive': assistantDay(month),
    });
    _owner(user);
    return {
      'today': assistantDay(now),
      'now_local': now.toIso8601String(),
      'transaction_time_required': true,
      'money_unit': 'minor units; EGP 100 = 1 pound',
      'selected_card_available': card != null,
      'reminders_available': recurring != null,
      'card_tools_available': true,
      'recent_transactions_available': true,
      'balances_egp_minor': !onlyEgp
          ? null
          : {
              'bank': balances.myBalanceMinor,
              'pocket_cash': balances.pocketCashMinor,
            },
      'balances_unavailable_reason': onlyEgp
          ? null
          : 'Mixed-currency ledger: do not sum balances or invent conversions',
      'selected_card_salary_cycle': cycle == null
          ? null
          : {
              'configured': cycle.isConfigured,
              'start_date': assistantDay(cycle.start),
              'end_date_exclusive': assistantDay(cycle.endExclusive),
              'salary_minor': cycle.salaryMinor,
              'purchases_minor': cycle.purchaseMinor,
              'withdrawals_minor': cycle.withdrawalMinor,
              'transfers_minor': cycle.transferMinor,
              'cash_expenses_minor': cycle.cashExpenseMinor,
              'remaining_salary_allocation_minor': cycle.remainingMinor,
            },
      'this_month': current,
      'previous_month': previous,
      'items_total': active.length,
      'items': active
          .take(60)
          .map(
            (i) => {
              'id': i.id,
              'name': i.name,
              'name_ar': i.nameAr,
              'price_minor': i.priceMinor,
              'currency': i.currency,
              'confirmed_quantity_this_month': usage[i.id] ?? 0,
              'schedule': schedules
                  .where((s) => s.itemId == i.id)
                  .map(
                    (s) => {
                      'repeat': s.repeat.name,
                      'enabled': s.enabled,
                      'start_date': assistantDay(s.startDate),
                      'hour': s.hour,
                      'minute': s.minute,
                      'weekdays': s.weekdays.toList(),
                    },
                  )
                  .firstOrNull,
            },
          )
          .toList(),
    };
  }

  /// آخر عشر حركات مؤكدة من المخزن المحلي؛ لا نرسل رسائل البنك أو أرقام البطاقات.
  Future<List<Map<String, dynamic>>> recentTransactions(String user) async {
    final rows = await transactions.getTransactions(
      userId: user,
      syncWithRemote: false,
      limit: 1000000,
    );
    _owner(user);
    final confirmed =
        rows
            .where(
              (row) =>
                  row.userId == user &&
                  row.status == TransactionStatus.confirmed,
            )
            .toList()
          ..sort((a, b) => b.transactionDate.compareTo(a.transactionDate));
    return confirmed
        .take(10)
        .map(
          (row) => <String, dynamic>{
            'date': row.transactionDate.toLocal().toIso8601String(),
            'type': row.type.name,
            'amount_minor': row.amountMinor,
            'currency': row.currency,
            'label': row.displayDescription(arabic: false) ?? row.notes ?? '',
            'label_ar':
                row.displayDescription(arabic: true) ??
                row.notesAr ??
                row.notes ??
                '',
          },
        )
        .toList();
  }

  /// Reject malformed/unsupported writes before presenting a confirmation.
  Future<void> validate(
    String user,
    AssistantOperation op,
    DetectedCard? card,
  ) async {
    _owner(user);
    if (AssistantCardTools.names.contains(op.name)) {
      await cardTools.validate(user, op);
      return;
    }
    final a = op.arguments;
    final allowed = switch (op.name) {
      'create_transaction' => {
        'amount_minor',
        'type',
        'note',
        'note_ar',
        'date',
        'time',
        'payment_source',
        'bank_name',
        'card_last4',
      },
      'create_item' => {'name', 'name_ar', 'price_minor', 'image_prompt'},
      'generate_item_image' => {'item_id', 'image_prompt'},
      'schedule_item' => {
        'item_id',
        'start_date',
        'hour',
        'minute',
        'repeat',
        'weekdays',
        'pay_with_cash',
        'bank_name',
        'card_last4',
      },
      _ => <String>{},
    };
    if (a.keys.any((key) => !allowed.contains(key))) {
      throw const FormatException('Unsupported action fields');
    }
    if (a.containsKey('bank_name') || a.containsKey('card_last4')) {
      final resolved = await cardTools.resolve(user, a);
      if (card?.id != resolved.id || !AssistantCardTools.needsIdentity(op)) {
        throw const AssistantClarification(
          'الكارت المحدد اتغيّر. حدّد البنك وآخر 4 أرقام من جديد.',
          'The target card changed. Specify its bank and last four digits again.',
        );
      }
    }
    if ((a['payment_source'] == 'selected' || op.name == 'schedule_item') &&
        (card == null || await cards.getCardById(user, card.id) == null)) {
      throw const FormatException('Selected card is unavailable');
    }
    String string(String key, int max) {
      final v = a[key];
      if (v is! String || v.trim().isEmpty || v.length > max) {
        throw FormatException('Invalid $key');
      }
      return v;
    }

    int number(String key, int min, int max) {
      final v = a[key];
      if (v is! int || v < min || v > max) {
        throw FormatException('Invalid $key');
      }
      return v;
    }

    switch (op.name) {
      case 'create_transaction':
        number('amount_minor', 1, 100000000000);
        string('note', 200);
        if (a.containsKey('note_ar')) string('note_ar', 200);
        if (!{
          'purchase',
          'cash_expense',
          'income',
          'transfer_in',
          'transfer_out',
          'atm_withdrawal',
        }.contains(a['type'])) {
          throw const AssistantClarification(
            'نوع الحركة إيه: شراء بالكارت، مصروف كاش، دخل، تحويل، ولا سحب من الصراف؟',
            'What type of transaction is this: card purchase, cash expense, income, transfer, or ATM withdrawal?',
          );
        }
        assistantTransactionDateTime(a);
        if (a['payment_source'] != 'selected' &&
            a['payment_source'] != 'none') {
          throw const AssistantClarification(
            'الحركة كاش ولا على كارت؟ لو كارت، حدّد البنك وآخر 4 أرقام.',
            'Is this cash or a card transaction? For a card, specify the bank and its last four digits.',
          );
        }
        if (a['payment_source'] == 'selected' &&
            (card == null || card.userId != user)) {
          throw const FormatException('Select a card first');
        }
        if (a['type'] == 'cash_expense' && a['payment_source'] != 'none') {
          throw const FormatException('Cash expenses must use pocket cash');
        }
        if ((a['type'] == 'purchase' || a['type'] == 'atm_withdrawal') &&
            a['payment_source'] != 'selected') {
          throw const FormatException('Select a card for this transaction');
        }
      case 'create_item':
        string('name', 80);
        if (card != null &&
            (card.userId != user ||
                await cards.getCardById(user, card.id) == null)) {
          throw const FormatException('Select an available card for this item');
        }
        if (a.containsKey('name_ar')) string('name_ar', 80);
        number('price_minor', 1, 100000000000);
        if (a.containsKey('image_prompt')) string('image_prompt', 800);
      case 'generate_item_image':
        string('image_prompt', 800);
        final item = await items.getItem(string('item_id', 100));
        if (imageStore == null ||
            item == null ||
            item.userId != user ||
            !item.isActive ||
            item.isArchived) {
          throw const FormatException('Item image is unavailable');
        }
      case 'schedule_item':
        final item = await items.getItem(string('item_id', 100));
        if (item == null ||
            item.userId != user ||
            item.isArchived ||
            !item.isActive ||
            item.currency != 'EGP' ||
            card == null ||
            card.userId != user ||
            recurring == null) {
          throw const FormatException('Item or selected card is unavailable');
        }
        number('hour', 0, 23);
        number('minute', 0, 59);
        assistantDate(a['start_date']);
        if (!{
              'weekdays',
              'monthly',
              'quarterly',
              'yearly',
            }.contains(a['repeat']) ||
            a['pay_with_cash'] is! bool) {
          throw const FormatException('Invalid schedule');
        }
        final days = a['weekdays'];
        if (days is! List ||
            days.any((d) => d is! int || d < 1 || d > 7) ||
            (a['repeat'] == 'weekdays' && days.isEmpty)) {
          throw const FormatException('Invalid weekdays');
        }
        // Never replace a user's existing reminder without an edit workflow.
        if ((await recurring!.schedules()).any(
          (s) => s.itemId == item.id && s.enabled,
        )) {
          throw const FormatException('This item already has a reminder');
        }
      default:
        throw const FormatException('Not a write operation');
    }
    _owner(user);
  }

  Future<AssistantExecutionReceipt?> execute(
    String user,
    AssistantOperation op,
    DetectedCard? card, {
    GeneratedItemImage? image,
    String? expectedImageReference,
    String? expectedCardSnapshot,
  }) async {
    await validate(user, op, card);
    if (AssistantCardTools.names.contains(op.name)) {
      if (card == null || expectedCardSnapshot == null) {
        throw StateError('Review the card change first');
      }
      return cardTools.execute(user, op, card, expectedCardSnapshot);
    }
    final a = op.arguments;
    String value(int minor, bool ar) =>
        '${(minor / 100).toStringAsFixed(minor % 100 == 0 ? 0 : 2)} ${ar ? 'جنيه' : 'EGP'}';
    String target(bool ar) => a['payment_source'] == 'none'
        ? (a['type'] == 'cash_expense'
              ? (ar ? 'الكاش' : 'cash')
              : (ar ? 'بدون كارت' : 'no card'))
        : '${BankCatalog.displayName(card?.bankName, arabic: ar)} •••• ${card?.last4 ?? ''}';
    switch (op.name) {
      case 'create_transaction':
        final id = const Uuid().v4();
        final selected = a['payment_source'] == 'selected' ? card : null;
        final transaction = Transaction(
          id: id,
          userId: user,
          type: TransactionType.values.byName(a['type'] as String),
          source: TransactionSource.ai_assisted,
          amountMinor: a['amount_minor'] as int,
          currency: 'EGP',
          transactionDate: assistantTransactionDateTime(a),
          notes: a['note'] as String,
          notesAr: a['note_ar'] as String?,
          cardId: selected?.id,
          cardLast4: selected?.last4,
          fingerprint: 'assistant_$id',
        );
        _owner(user);
        // Reuse the atomic ledger/cash movement path for cash as well as cards.
        await money.recordSmsTransaction(
          userId: user,
          transaction: transaction,
        );
        return AssistantExecutionReceipt(
          'سجّلت حركة: ${a['note_ar'] ?? a['note']}\n${value(a['amount_minor'] as int, true)} — ${target(true)}\nالتاريخ والوقت: ${a['date']} ${a['time']}',
          'Recorded: ${a['note']}\n${value(a['amount_minor'] as int, false)} — ${target(false)}\nDate and time: ${a['date']} ${a['time']}',
        );
      case 'create_item':
        if (image == null || imageStore == null) {
          throw StateError('Generate the item image preview first');
        }
        final saved = await imageStore!.save(
          userId: user,
          image: image,
          name: a['name'] as String,
          nameAr: a['name_ar'] as String?,
          priceMinor: a['price_minor'] as int,
          cardId: card?.id,
        );
        RecurringItem? assignment;
        if (card != null) {
          assignment = RecurringItem.cardAssignment(saved.id, card.id);
        }
        return AssistantExecutionReceipt(
          'أضفت العنصر ${a['name_ar'] ?? a['name']} بسعر ${value(a['price_minor'] as int, true)} مع الصورة. لم أضف مصروفًا.',
          'Added item ${a['name']} at ${value(a['price_minor'] as int, false)} with its image. No spending was recorded.',
          committedItem: saved,
          committedSchedule: assignment,
        );
      case 'generate_item_image':
        if (image == null) throw StateError('Generate the image preview first');
        final saved = await imageStore!.save(
          userId: user,
          image: image,
          itemId: a['item_id'] as String,
          expectedImageReference: expectedImageReference,
        );
        return AssistantExecutionReceipt(
          'حدّثت صورة العنصر ${saved.nameAr ?? saved.name}.',
          'Updated the image for ${saved.name}.',
          committedItem: saved,
        );
      case 'schedule_item':
        final repo = recurring!;
        if (!await repo.requestPermission()) {
          throw StateError('Enable notifications before saving a reminder');
        }
        final zone = await repo.deviceTimeZone();
        _owner(user);
        final schedule = RecurringItem(
          itemId: a['item_id'] as String,
          revision: const Uuid().v4(),
          timeZone: zone,
          cardId: card!.id,
          startDate: assistantDate(a['start_date']),
          hour: a['hour'] as int,
          minute: a['minute'] as int,
          repeat: ItemRepeat.values.byName(a['repeat'] as String),
          weekdays: (a['weekdays'] as List).cast<int>().toSet(),
          payWithCash: a['pay_with_cash'] as bool,
        );
        await repo.save(schedule);
        final item = await items.getItem(schedule.itemId);
        final time =
            '${schedule.hour.toString().padLeft(2, '0')}:${schedule.minute.toString().padLeft(2, '0')}';
        return AssistantExecutionReceipt(
          'حفظت تذكير ${item?.nameAr ?? item?.name ?? ''} من ${a['start_date']} الساعة $time على ${BankCatalog.displayName(card.bankName, arabic: true)} •••• ${card.last4}. كل مرة هتحتاج تأكيد، ومش هيتم خصم تلقائي.',
          'Saved a reminder for ${item?.name ?? 'the item'} from ${a['start_date']} at $time on ${BankCatalog.displayName(card.bankName, arabic: false)} •••• ${card.last4}. Each occurrence requires confirmation; no automatic deduction.',
        );
      default:
        throw const FormatException('Not a write operation');
    }
  }
}
