import 'dart:convert';
import '../entities/assistant_reply.dart';
import '../entities/bank_directory.dart';
import '../entities/detected_card_model.dart';
import '../repositories/detected_card_repository.dart';
import '../repositories/money_repository.dart';
import '../repositories/salary_plan_repository.dart';
import '../repositories/transaction_repository.dart';
import '../services/card_ownership.dart';
import 'configure_card.dart';

class AssistantCardTools {
  final DetectedCardRepository cards;
  final MoneyRepository money;
  final SalaryPlanRepository? salary;
  final TransactionRepository transactions;
  final String? Function() currentUser;
  AssistantCardTools(
    this.cards,
    this.money,
    this.salary,
    this.transactions,
    this.currentUser,
  );
  static const names = {
    'update_card_appearance',
    'configure_card_credit',
    'add_card_balance',
    'set_card_balance',
    'configure_salary',
  };
  static bool needsIdentity(AssistantOperation operation) =>
      names.contains(operation.name) ||
      operation.name == 'schedule_item' ||
      (operation.name == 'create_transaction' &&
          operation.arguments['payment_source'] == 'selected');
  void owner(String user) {
    if (currentUser() != user) throw StateError('Account changed');
  }

  static String digits(String text) => text.replaceAllMapped(
    RegExp(r'[\u0660-\u0669\u06F0-\u06F9]'),
    (m) => (m[0]!.codeUnitAt(0) & 15).toString(),
  );

  Future<DetectedCard> resolve(String user, Map<String, dynamic> a) async {
    owner(user);
    if (a['bank_name'] is! String ||
        (a['bank_name'] as String).trim().isEmpty ||
        a['card_last4'] is! String ||
        !RegExp(r'^\d{4}$').hasMatch(a['card_last4'] as String)) {
      throw const AssistantClarification(
        'حدّد اسم البنك وآخر 4 أرقام للكارت اللي تقصده.',
        'Which bank and last four card digits should I use?',
      );
    }
    final matches = (await cards.getCards(user))
        .where(
          (c) =>
              c.userId == user &&
              c.last4 == a['card_last4'] &&
              sameIssuingBank(c.bankName, a['bank_name'] as String),
        )
        .toList();
    owner(user);
    if (matches.length != 1) {
      throw AssistantClarification(
        matches.isEmpty
            ? 'مش لاقي كارت مطابق للبنك وآخر 4 أرقام. راجعهم من البطاقات المكتشفة.'
            : 'في أكتر من كارت بنفس البنك وآخر 4 أرقام. راجع البطاقات المكررة الأول عشان ما أعدّلش كارت غلط.',
        matches.isEmpty
            ? 'No detected card matches that bank and last four digits. Check the card details.'
            : 'More than one card has that bank and last four digits. Resolve the duplicate cards first.',
      );
    }
    return matches.single;
  }

  // A model-generated card ID or the currently selected card is never proof
  // that the user specified a target. Only user turns in this request count.
  void requireExplicitTarget(DetectedCard card, Iterable<String> userTurns) {
    String normalize(String value) => digits(value)
        .toLowerCase()
        .replaceAll(RegExp(r'[\u064B-\u065F\u0640]'), '')
        .replaceAll(RegExp('[أإآ]'), 'ا')
        .replaceAll(RegExp(r'[^a-z0-9\u0600-\u06ff]+'), ' ')
        .trim()
        .replaceAll(RegExp(r'\s+'), ' ');
    final text = normalize(userTurns.join(' '));
    final bank = BankCatalog.byIdentity(card.bankName);
    final identities = [
      if (bank != null) bank.code,
      if (bank != null) bank.name,
      if (bank != null) bank.nameAr,
      if (bank != null) ...bank.aliases,
      if (card.bankName != null) card.bankName!,
      if (bank?.code == 'CIB') ...['C I B', 'سي اي بي'],
    ];
    final bankMentioned = identities.any((s) {
      final name = normalize(s);
      return RegExp(r'[a-z\u0621-\u064a]').hasMatch(name) &&
          RegExp(
            '(^|[^a-z0-9\u0600-\u06ff])${RegExp.escape(name)}(?=\$|[^a-z0-9\u0600-\u06ff])',
          ).hasMatch(text);
    });
    // Speech recognizers may emit each digit as a word or with spaces.
    const spokenDigits = <String, String>{
      'zero': '0',
      'oh': '0',
      'one': '1',
      'two': '2',
      'three': '3',
      'four': '4',
      'five': '5',
      'six': '6',
      'seven': '7',
      'eight': '8',
      'nine': '9',
      'صفر': '0',
      'واحد': '1',
      'واحدة': '1',
      'اتنين': '2',
      'اثنين': '2',
      'تلاتة': '3',
      'تلاته': '3',
      'ثلاثة': '3',
      'ثلاثه': '3',
      'اربعة': '4',
      'اربعه': '4',
      'خمسة': '5',
      'خمسه': '5',
      'ستة': '6',
      'سته': '6',
      'سبعة': '7',
      'سبعه': '7',
      'ثمانية': '8',
      'ثمانيه': '8',
      'تمانية': '8',
      'تمانيه': '8',
      'تسعة': '9',
      'تسعه': '9',
    };
    final digitText = text
        .split(' ')
        .map((word) => spokenDigits[word] ?? word)
        .join(' ');
    final spokenLast4 =
        RegExp(r'(?<![0-9] )\b[0-9] [0-9] [0-9] [0-9]\b(?! [0-9])')
            .allMatches(digitText)
            .any((match) => match[0]!.replaceAll(' ', '') == card.last4);
    final last4Mentioned =
        spokenLast4 ||
        RegExp('(?<![0-9])${card.last4}(?![0-9])').hasMatch(text);
    if (!bankMentioned || !last4Mentioned) {
      throw AssistantClarification(
        !bankMentioned && !last4Mentioned
            ? 'محتاج اسم البنك وآخر 4 أرقام في طلبك قبل ما أجهّز تغيير للكارت.'
            : !bankMentioned
            ? 'محتاج اسم البنك بالكامل أو اختصاره للكارت المقصود.'
            : 'محتاج آخر 4 أرقام للكارت المقصود.',
        !bankMentioned && !last4Mentioned
            ? 'Please specify the bank and last four card digits in your request before I prepare this change.'
            : !bankMentioned
            ? 'Please specify the bank name or its abbreviation for this card.'
            : 'Please specify the last four card digits for this card.',
      );
    }
  }

  static int amount(Map<String, dynamic> a, String key, {int minimum = 0}) {
    final n = a[key];
    if (n is! int || n < minimum || n > 100000000000) {
      throw const AssistantClarification(
        'حدّد المبلغ بوضوح بالجنيه المصري، وهل هو إضافة ولا قيمة جديدة.',
        'Specify the amount in EGP and whether to add it or set a new value.',
      );
    }
    return n;
  }

  Future<DetectedCard> validate(String user, AssistantOperation op) async {
    final a = op.arguments;
    final allowed = <String>{
      'bank_name',
      'card_last4',
      ...switch (op.name) {
        'update_card_appearance' => {'color_a', 'color_b'},
        'configure_card_credit' => {
          'is_credit_card',
          'credit_limit_minor',
          'cash_withdrawal_enabled',
        },
        'add_card_balance' => {'amount_minor'},
        'set_card_balance' => {'balance_minor'},
        'configure_salary' => {
          'monthly_salary_minor',
          'cycle_start_day',
          'auto_detect_salary',
        },
        _ => <String>{},
      },
    };
    if (!names.contains(op.name) || a.keys.any((k) => !allowed.contains(k))) {
      throw const FormatException('Unsupported card operation fields');
    }
    final card = await resolve(user, a);
    switch (op.name) {
      case 'update_card_appearance':
        for (final key in ['color_a', 'color_b']) {
          if (a[key] is! String ||
              !RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(a[key] as String)) {
            throw const AssistantClarification(
              'تحب تستخدم أنهي لونين للكارت؟',
              'Which two card colors would you like?',
            );
          }
        }
      case 'configure_card_credit':
        if (a['is_credit_card'] is! bool ||
            (a.containsKey('cash_withdrawal_enabled') &&
                a['cash_withdrawal_enabled'] is! bool)) {
          throw const FormatException('Invalid credit configuration');
        }
        if (a['is_credit_card'] == true) {
          if (!a.containsKey('credit_limit_minor')) {
            throw const AssistantClarification(
              'تحب الحد الائتماني للكارت يكون كام بالجنيه؟',
              'What credit limit in EGP would you like?',
            );
          }
          amount(a, 'credit_limit_minor', minimum: 1);
        } else if (a.containsKey('credit_limit_minor') &&
            a['credit_limit_minor'] != 0) {
          throw const FormatException('Debit cards have no credit limit');
        }
      case 'add_card_balance':
        final value = amount(a, 'amount_minor', minimum: 1);
        if (card.isCreditCard) {
          final maximum = await money.getMaxAddableForCard(
            user,
            card.last4,
            bankName: card.bankName,
          );
          if (maximum == null || value > maximum) {
            throw const AssistantClarification(
              'المبلغ أكبر من السداد المسموح للكارت. راجع المتاح وحدّد مبلغ السداد.',
              'That payment exceeds this card’s available repayment amount. Specify an allowed payment.',
            );
          }
        }
      case 'set_card_balance':
        amount(a, 'balance_minor');
        if (card.isCreditCard) {
          throw const AssistantClarification(
            'الكارت كريدت؛ تقصد تعديل الحد الائتماني ولا إضافة مبلغ سداد؟',
            'This is a credit card. Do you want to change its credit limit or add a repayment?',
          );
        }
      case 'configure_salary':
        if (salary == null || card.isCreditCard) {
          throw const AssistantClarification(
            'إعداد الراتب محتاج كارت ديبت. حدّد البنك وآخر 4 أرقام لكارت ديبت.',
            'Salary settings require a debit card. Specify its bank and last four digits.',
          );
        }
        final existing = await salary!.getPlan(
          user,
          cardId: card.id,
          migrateLegacy: false,
        );
        if (a.containsKey('monthly_salary_minor')) {
          amount(a, 'monthly_salary_minor', minimum: 1);
        }
        if ((!a.containsKey('monthly_salary_minor') && existing == null) ||
            (!a.containsKey('cycle_start_day') && existing == null)) {
          throw const AssistantClarification(
            'حدّد قيمة الراتب ويوم بداية دورة الراتب من 1 إلى 31.',
            'Specify the monthly salary and its cycle start day from 1 to 31.',
          );
        }
        if ((a.containsKey('cycle_start_day') &&
                (a['cycle_start_day'] is! int ||
                    (a['cycle_start_day'] as int) < 1 ||
                    (a['cycle_start_day'] as int) > 31)) ||
            (a.containsKey('auto_detect_salary') &&
                a['auto_detect_salary'] is! bool) ||
            a.length == 2) {
          throw const FormatException('Invalid salary settings');
        }
    }
    owner(user);
    return card;
  }

  Future<String> snapshot(String user, DetectedCard card) async {
    final value = await cards.getCardById(user, card.id);
    if (value == null) throw StateError('Card removed');
    final balance = await money.getCardBalance(
      user,
      card.last4,
      bankName: card.bankName,
    );
    final plan = await salary?.getPlan(
      user,
      cardId: card.id,
      migrateLegacy: false,
    );
    owner(user);
    return jsonEncode({
      'card': value.toJson(),
      'balance': balance.myBalanceMinor,
      'salary': plan?.toJson(card.id),
    });
  }

  Future<AssistantExecutionReceipt> execute(
    String user,
    AssistantOperation op,
    DetectedCard expected,
    String expectedSnapshot,
  ) async {
    final repository = transactions;
    if (repository is! TransactionEvidenceRepository) {
      throw StateError('Atomic local ledger required');
    }
    return (repository as TransactionEvidenceRepository).editAtomically(() async {
      final card = await validate(user, op);
      if (card.id != expected.id ||
          await snapshot(user, card) != expectedSnapshot) {
        throw const AssistantClarification(
          'بيانات الكارت اتغيّرت بعد تجهيز الطلب. اطلب التعديل تاني لمراجعة القيم الجديدة.',
          'The card changed after this proposal. Request the change again to review its current values.',
        );
      }
      final a = op.arguments;
      String changeAr, changeEn;
      String moneyText(int n, bool ar) =>
          '${(n / 100).toStringAsFixed(n % 100 == 0 ? 0 : 2)} ${ar ? 'جنيه' : 'EGP'}';
      switch (op.name) {
        case 'update_card_appearance':
          await cards.updateAppearance(
            user,
            card.id,
            card.appearance.copyWith(
              colorA:
                  0xff000000 |
                  int.parse((a['color_a'] as String).substring(1), radix: 16),
              colorB:
                  0xff000000 |
                  int.parse((a['color_b'] as String).substring(1), radix: 16),
            ),
          );
          final saved = await cards.getCardById(user, card.id);
          if (saved?.appearance.colorA !=
                  (0xff000000 |
                      int.parse(
                        (a['color_a'] as String).substring(1),
                        radix: 16,
                      )) ||
              saved?.appearance.colorB !=
                  (0xff000000 |
                      int.parse(
                        (a['color_b'] as String).substring(1),
                        radix: 16,
                      ))) {
            throw StateError('Appearance verification failed');
          }
          changeAr = 'غيّرت لوني الكارت إلى ${a['color_a']} و${a['color_b']}.';
          changeEn =
              'Changed the card colors to ${a['color_a']} and ${a['color_b']}.';
        case 'configure_card_credit':
          final credit = a['is_credit_card'] as bool;
          final limit = credit ? a['credit_limit_minor'] as int : 0;
          await ConfigureCard(cards, money)(
            userId: user,
            original: card,
            result: CreditCardConfigResult(
              isCreditCard: credit,
              creditLimitMinor: limit,
              currentBalanceMinor: card.currentBalanceMinor,
              cashWithdrawalEnabled:
                  credit &&
                  (a['cash_withdrawal_enabled'] as bool? ??
                      card.cashWithdrawalEnabled),
            ),
          );
          final saved = await cards.getCardById(user, card.id);
          final cashEnabled =
              credit &&
              (a['cash_withdrawal_enabled'] as bool? ??
                  card.cashWithdrawalEnabled);
          if (saved?.isCreditCard != credit ||
              saved?.creditLimitMinor != limit ||
              saved?.cashWithdrawalEnabled != cashEnabled) {
            throw StateError('Credit verification failed');
          }
          changeAr = credit
              ? 'ضبطت الكارت كريدت بحد ائتماني ${moneyText(limit, true)}.'
              : 'غيّرت الكارت إلى ديبت وألغيت الحد الائتماني.';
          changeEn = credit
              ? 'Set the card to credit with a ${moneyText(limit, false)} credit limit.'
              : 'Set the card to debit and cleared its credit limit.';
          final current = await money.getCardBalance(
            user,
            card.last4,
            bankName: card.bankName,
          );
          changeAr +=
              ' السحب النقدي ${cashEnabled ? 'مفعّل' : 'متوقف'}. الرصيد الحالي ${moneyText(current.myBalanceMinor, true)}.';
          changeEn +=
              ' Cash withdrawals are ${cashEnabled ? 'on' : 'off'}. Current balance: ${moneyText(current.myBalanceMinor, false)}.';
        case 'add_card_balance':
          final amount = a['amount_minor'] as int;
          final before = await money.getCardBalance(
            user,
            card.last4,
            bankName: card.bankName,
          );
          await money.addBalanceManually(
            userId: user,
            cardLast4: card.last4,
            bankName: card.bankName,
            amountMinor: amount,
          );
          final after = await money.getCardBalance(
            user,
            card.last4,
            bankName: card.bankName,
          );
          if (after.myBalanceMinor != before.myBalanceMinor + amount) {
            throw StateError('Balance addition verification failed');
          }
          changeAr =
              'أضفت ${moneyText(amount, true)}${card.isCreditCard ? ' كسداد' : ' للرصيد'}. الرصيد الحالي ${moneyText(after.myBalanceMinor, true)}.';
          changeEn =
              'Added ${moneyText(amount, false)}${card.isCreditCard ? ' as a repayment' : ' to the balance'}. Current balance: ${moneyText(after.myBalanceMinor, false)}.';
        case 'set_card_balance':
          final amount = a['balance_minor'] as int;
          await money.setCurrentBalanceForCard(
            userId: user,
            cardLast4: card.last4,
            bankName: card.bankName,
            targetBalanceMinor: amount,
          );
          final after = await money.getCardBalance(
            user,
            card.last4,
            bankName: card.bankName,
          );
          if (after.myBalanceMinor != amount) {
            throw StateError('Balance verification failed');
          }
          changeAr = 'ضبطت الرصيد الحالي على ${moneyText(amount, true)}.';
          changeEn = 'Set the current balance to ${moneyText(amount, false)}.';
        case 'configure_salary':
          final existing = await salary!.getPlan(
            user,
            cardId: card.id,
            migrateLegacy: false,
          );
          final amount =
              a['monthly_salary_minor'] as int? ?? existing!.monthlySalaryMinor;
          final day = a['cycle_start_day'] as int? ?? existing!.cycleStartDay;
          final current = await money.getCardBalance(
            user,
            card.last4,
            bankName: card.bankName,
          );
          final auto =
              a['auto_detect_salary'] as bool? ??
              existing?.autoDetectSalary ??
              true;
          await salary!.configure(
            user,
            monthlySalaryMinor: amount,
            cycleStartDay: day,
            startingBalanceMinor:
                existing?.startingBalanceMinor ?? current.myBalanceMinor,
            cardId: card.id,
            cardLast4: card.last4,
            bankName: card.bankName,
            autoDetectSalary: auto,
          );
          final saved = await salary!.getPlan(
            user,
            cardId: card.id,
            migrateLegacy: false,
          );
          if (saved?.monthlySalaryMinor != amount ||
              saved?.cycleStartDay != day ||
              saved?.autoDetectSalary != auto) {
            throw StateError('Salary verification failed');
          }
          changeAr =
              'ضبطت الراتب الشهري على ${moneyText(amount, true)} وبداية الدورة يوم $day. اكتشاف الراتب ${auto ? 'مفعّل' : 'متوقف'}. إعداد الراتب لم يضف حركة دخل.';
          changeEn =
              'Set monthly salary to ${moneyText(amount, false)}, starting on day $day. Salary detection is ${auto ? 'on' : 'off'}. This setting did not create an income transaction.';
        default:
          throw const FormatException('Unsupported card operation');
      }
      owner(user);
      final bankAr = BankCatalog.displayName(card.bankName, arabic: true);
      final bankEn = BankCatalog.displayName(card.bankName, arabic: false);
      return AssistantExecutionReceipt(
        '$bankAr •••• ${card.last4}\n$changeAr',
        '$bankEn •••• ${card.last4}\n$changeEn',
      );
    });
  }
}
