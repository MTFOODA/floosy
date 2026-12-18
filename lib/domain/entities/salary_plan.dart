import 'transaction_model.dart';

/// Calendar-day allowance, not an inferred public-holiday calendar.
class SalaryDetectionSettings {
  final int? paymentWindowEndDay;
  final int earlyPaymentDays;
  final int amountToleranceMinor;
  const SalaryDetectionSettings({
    this.paymentWindowEndDay,
    this.earlyPaymentDays = 3,
    this.amountToleranceMinor = 500,
  });
  void validate() {
    if (paymentWindowEndDay != null &&
            (paymentWindowEndDay! < 1 || paymentWindowEndDay! > 31) ||
        earlyPaymentDays < 0 ||
        earlyPaymentDays > 14 ||
        amountToleranceMinor < 0) {
      throw ArgumentError('Invalid salary detection settings');
    }
  }

  Map<String, dynamic> toJson() => {
    'payment_window_end_day': paymentWindowEndDay,
    'early_payment_days': earlyPaymentDays,
    'amount_tolerance_minor': amountToleranceMinor,
  };
  factory SalaryDetectionSettings.fromJson(Map<String, dynamic> json) =>
      SalaryDetectionSettings(
        paymentWindowEndDay: (json['payment_window_end_day'] as num?)?.toInt(),
        earlyPaymentDays: (json['early_payment_days'] as num?)?.toInt() ?? 3,
        amountToleranceMinor:
            (json['amount_tolerance_minor'] as num?)?.toInt() ?? 500,
      );
}

/// Encrypted on-device income configuration. Its configured opening value is
/// applied to the selected debit-card baseline; later movements remain in the
/// single existing ledger and are never duplicated here.
class SalaryPlan {
  /// The one debit card this income plan belongs to. Salary never leaks to a
  /// second card just because both cards belong to the same user.
  final String? cardId;
  final String? cardLast4;
  final String? bankName;
  final int monthlySalaryMinor;
  final int cycleStartDay;
  final int startingBalanceMinor;
  final bool autoDetectSalary;
  final DateTime effectiveFrom;
  final SalaryDetectionSettings detection;

  const SalaryPlan({
    this.cardId,
    this.cardLast4,
    this.bankName,
    required this.monthlySalaryMinor,
    required this.cycleStartDay,
    required this.startingBalanceMinor,
    required this.autoDetectSalary,
    required this.effectiveFrom,
    this.detection = const SalaryDetectionSettings(),
  });

  Map<String, dynamic> toJson(String id) => {
    'id': id,
    'card_id': cardId,
    'card_last4': cardLast4,
    'bank_name': bankName,
    'monthly_salary_minor': monthlySalaryMinor,
    'cycle_start_day': cycleStartDay,
    'starting_balance_minor': startingBalanceMinor,
    'auto_detect_salary': autoDetectSalary,
    'effective_from': effectiveFrom.toUtc().toIso8601String(),
    'detection': detection.toJson(),
  };

  factory SalaryPlan.fromJson(Map<String, dynamic> json) => SalaryPlan(
    detection: SalaryDetectionSettings.fromJson(
      Map<String, dynamic>.from(json['detection'] as Map? ?? const {}),
    ),
    cardId: json['card_id'] as String?,
    cardLast4: json['card_last4'] as String?,
    bankName: json['bank_name'] as String?,
    monthlySalaryMinor: (json['monthly_salary_minor'] as num?)?.toInt() ?? 0,
    cycleStartDay: ((json['cycle_start_day'] as num?)?.toInt() ?? 1)
        .clamp(1, 31)
        .toInt(),
    startingBalanceMinor:
        (json['starting_balance_minor'] as num?)?.toInt() ?? 0,
    autoDetectSalary: json['auto_detect_salary'] != false,
    effectiveFrom:
        DateTime.tryParse(
          json['effective_from']?.toString() ?? '',
        )?.toLocal() ??
        DateTime.now(),
  );

  DateTime paymentWindowStart(DateTime cycleStart) =>
      detection.paymentWindowEndDay == null
      ? DateTime(
          cycleStart.year,
          cycleStart.month,
          cycleStart.day - detection.earlyPaymentDays,
        )
      : cycleStart;

  DateTime paymentWindowEndExclusive(DateTime cycleStart) {
    final endDay = detection.paymentWindowEndDay;
    if (endDay == null) {
      return DateTime(cycleStart.year, cycleStart.month, cycleStart.day + 1);
    }
    final month = DateTime(
      cycleStart.year,
      cycleStart.month + (endDay < cycleStartDay ? 1 : 0),
      1,
    );
    final day = endDay.clamp(1, DateTime(month.year, month.month + 1, 0).day);
    return DateTime(month.year, month.month, day + 1);
  }

  bool matchesSalaryPayment(
    Transaction transaction,
    DateTime cycleStart, {
    String? messageBody,
  }) {
    if (!matchesSalaryIdentity(transaction, messageBody: messageBody)) {
      return false;
    }
    final date = transaction.transactionDate.toLocal();
    return !date.isBefore(paymentWindowStart(cycleStart)) &&
        date.isBefore(paymentWindowEndExclusive(cycleStart));
  }

  bool matchesSalaryIdentity(Transaction transaction, {String? messageBody}) {
    if (!autoDetectSalary ||
        transaction.cardId != cardId ||
        transaction.currency != 'EGP' ||
        transaction.status != TransactionStatus.confirmed ||
        transaction.amountMinor <= 0 ||
        ![
          TransactionType.income,
          TransactionType.transfer_in,
        ].contains(transaction.type)) {
      return false;
    }
    final text =
        '${transaction.merchantName ?? ''} ${transaction.notes ?? ''} ${transaction.notesAr ?? ''} ${messageBody ?? ''}';
    if (RegExp(
      r'refund|reversal|استرداد|مرتجع|استرجاع',
      caseSensitive: false,
    ).hasMatch(text)) {
      return false;
    }
    if (transaction.source != TransactionSource.sms &&
        !isSalaryTransactionText(text)) {
      return false;
    }
    return (transaction.amountMinor - monthlySalaryMinor).abs() <=
        detection.amountToleranceMinor;
  }
}

/// Auditable numbers used by the home salary card and the local advisor.
class SalaryCycleSummary {
  final SalaryPlan? plan;
  final DateTime start;
  final DateTime endExclusive;
  final int purchaseCount;
  final int purchaseMinor;
  final int withdrawalCount;
  final int withdrawalMinor;
  final int transferCount;
  final int transferMinor;
  final int cashExpenseCount;
  final int cashExpenseMinor;
  final int salaryMessageCount;
  final int salaryMessageMinor;
  final int trackedItemCount;
  final int salaryCandidateCount;
  final DateTime? predictedPayday;
  final bool calendarEstimate;
  final bool salaryOutsideWindow;

  const SalaryCycleSummary({
    required this.plan,
    required this.start,
    required this.endExclusive,
    this.purchaseCount = 0,
    this.purchaseMinor = 0,
    this.withdrawalCount = 0,
    this.withdrawalMinor = 0,
    this.transferCount = 0,
    this.transferMinor = 0,
    this.cashExpenseCount = 0,
    this.cashExpenseMinor = 0,
    this.salaryMessageCount = 0,
    this.salaryMessageMinor = 0,
    this.trackedItemCount = 0,
    this.salaryCandidateCount = 0,
    this.predictedPayday,
    this.calendarEstimate = false,
    this.salaryOutsideWindow = false,
  });

  int get salaryMinor => salaryMessageCount == 1
      ? salaryMessageMinor
      : plan?.monthlySalaryMinor ?? 0;

  /// A withdrawal consumes salary allocation once. Cash expenses are kept
  /// separate because they spend pocket cash created by that withdrawal.
  int get allocatedSpendMinor =>
      purchaseMinor + withdrawalMinor + transferMinor;
  int get remainingMinor =>
      (salaryMinor - allocatedSpendMinor).clamp(0, salaryMinor).toInt();
  int get totalActivityMinor =>
      purchaseMinor + withdrawalMinor + transferMinor + cashExpenseMinor;
  int get transactionCount =>
      purchaseCount + withdrawalCount + transferCount + cashExpenseCount;
  double get withdrawalRatio =>
      salaryMinor == 0 ? 0 : withdrawalMinor / salaryMinor;
  bool get hasSalaryEvidence => salaryMessageCount > 0;
  bool get isConfigured => plan != null && salaryMinor > 0;
}

bool isSalaryTransactionText(String? value) {
  final text = (value ?? '').toLowerCase();
  return RegExp(
    r'(?:(?:\bsalary\b|\bpayroll\b|\bwage\b)|\u0631\u0627\u062a\u0628|\u0645\u0631\u062a\u0628|\u0623\u062c\u0631|\u0627\u062c\u0648\u0631)',
  ).hasMatch(text);
}

bool isConfirmedOutgoing(Transaction transaction) =>
    transaction.status == TransactionStatus.confirmed &&
    transaction.type.isOutgoing;
