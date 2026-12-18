import 'package:timezone/timezone.dart' as tz;
import 'transaction_model.dart';

enum InvestmentKind { certificate, deposit }

enum InvestmentPeriod { monthly, quarterly, semiannual, yearly, maturity }

enum InvestmentTimeUnit { days, months, years }

enum InvestmentNoticeKind { payout, maturity, breakAvailable }

class InvestmentPlan {
  final String id, userId, cardId, name, revision, timeZone;
  final String? nameAr;
  final InvestmentKind kind;
  final InvestmentPeriod period;
  final int principalMinor, returnMinor;
  final DateTime startDate, firstReturnDate, maturityDate;
  final bool active, notify;
  final int? termLength, breakAfterLength;
  final InvestmentTimeUnit termUnit, breakAfterUnit;
  final int maturityNoticeDays;
  const InvestmentPlan({
    required this.id,
    required this.userId,
    required this.cardId,
    required this.name,
    this.nameAr,
    required this.kind,
    required this.principalMinor,
    required this.returnMinor,
    required this.startDate,
    required this.firstReturnDate,
    required this.maturityDate,
    required this.revision,
    this.timeZone = 'Africa/Cairo',
    this.period = InvestmentPeriod.monthly,
    this.active = true,
    this.notify = true,
    this.termLength,
    this.termUnit = InvestmentTimeUnit.months,
    this.breakAfterLength,
    this.breakAfterUnit = InvestmentTimeUnit.months,
    this.maturityNoticeDays = 7,
  });
  static DateTime dateAfter(
    DateTime start,
    int length,
    InvestmentTimeUnit unit,
  ) {
    if (unit == InvestmentTimeUnit.days) {
      return DateTime(start.year, start.month, start.day + length);
    }
    final month = DateTime(
      start.year,
      start.month + length * (unit == InvestmentTimeUnit.years ? 12 : 1),
      1,
    );
    return DateTime(
      month.year,
      month.month,
      start.day.clamp(1, DateTime(month.year, month.month + 1, 0).day),
    );
  }

  DateTime? get breakAvailableDate => breakAfterLength == null
      ? null
      : dateAfter(startDate, breakAfterLength!, breakAfterUnit);
  String displayName(bool arabic) =>
      arabic && (nameAr?.trim().isNotEmpty ?? false) ? nameAr! : name;
  void validate() {
    if (id.isEmpty ||
        userId.isEmpty ||
        cardId.isEmpty ||
        name.trim().isEmpty ||
        name.length > 100 ||
        principalMinor <= 0 ||
        returnMinor <= 0 ||
        principalMinor >= 100000000000000 ||
        returnMinor >= 100000000000000 ||
        firstReturnDate.isBefore(startDate) ||
        maturityDate.isBefore(firstReturnDate) ||
        maturityDate.isAfter(
          dateAfter(startDate, 7, InvestmentTimeUnit.years),
        ) ||
        revision.isEmpty ||
        kind == InvestmentKind.certificate &&
            maturityDate.isBefore(
              dateAfter(startDate, 3, InvestmentTimeUnit.months),
            ) ||
        !maturityDate.isAfter(startDate) ||
        maturityNoticeDays < 0 ||
        maturityNoticeDays > 365 ||
        nameAr != null && nameAr!.length > 100) {
      throw ArgumentError('Invalid investment');
    }
    if (termLength != null &&
        (termLength! <= 0 ||
            dateAfter(startDate, termLength!, termUnit) != maturityDate)) {
      throw ArgumentError('Invalid investment term');
    }
    if (breakAfterLength != null &&
        (breakAfterLength! < 0 ||
            !breakAvailableDate!.isBefore(maturityDate))) {
      throw ArgumentError('Invalid early redemption period');
    }
    tz.getLocation(timeZone);
  }

  int get months => switch (period) {
    InvestmentPeriod.monthly => 1,
    InvestmentPeriod.quarterly => 3,
    InvestmentPeriod.semiannual => 6,
    InvestmentPeriod.yearly => 12,
    InvestmentPeriod.maturity => 0,
  };
  Iterable<DateTime> returnDates(
    DateTime through, {
    bool includeNext = false,
  }) sync* {
    final location = tz.getLocation(timeZone);
    for (var index = 0; index < 1201; index++) {
      final anchor = period == InvestmentPeriod.maturity
          ? maturityDate
          : firstReturnDate;
      final month = DateTime(anchor.year, anchor.month + index * months, 1);
      final day = anchor.day.clamp(
        1,
        DateTime(month.year, month.month + 1, 0).day,
      );
      final due = tz.TZDateTime(location, month.year, month.month, day, 9);
      final end = tz.TZDateTime(
        location,
        maturityDate.year,
        maturityDate.month,
        maturityDate.day,
        23,
        59,
        59,
      );
      if (due.isAfter(end)) return;
      if (due.isAfter(through)) {
        if (includeNext) yield due.toUtc();
        return;
      }
      yield due.toUtc();
      if (period == InvestmentPeriod.maturity) return;
    }
    throw StateError('Investment date range is too large');
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'user_id': userId,
    'card_id': cardId,
    'name': name,
    'name_ar': nameAr,
    'kind': kind.name,
    'period': period.name,
    'principal_minor': principalMinor,
    'return_minor': returnMinor,
    'start_date': startDate.toIso8601String(),
    'first_return_date': firstReturnDate.toIso8601String(),
    'maturity_date': maturityDate.toIso8601String(),
    'revision': revision,
    'time_zone': timeZone,
    'active': active,
    'notify': notify,
    'term_length': termLength,
    'term_unit': termUnit.name,
    'break_after_length': breakAfterLength,
    'break_after_unit': breakAfterUnit.name,
    'maturity_notice_days': maturityNoticeDays,
  };
  factory InvestmentPlan.fromJson(Map<String, dynamic> j) => InvestmentPlan(
    id: j['id'] as String,
    userId: j['user_id'] as String,
    cardId: j['card_id'] as String,
    name: j['name'] as String,
    nameAr: j['name_ar'] as String?,
    kind: InvestmentKind.values.byName(j['kind'] as String),
    period: InvestmentPeriod.values.byName(j['period'] as String),
    principalMinor: j['principal_minor'] as int,
    returnMinor: j['return_minor'] as int,
    startDate: DateTime.parse(j['start_date'] as String),
    firstReturnDate: DateTime.parse(j['first_return_date'] as String),
    maturityDate: DateTime.parse(j['maturity_date'] as String),
    revision: j['revision'] as String,
    timeZone: j['time_zone'] as String? ?? 'Africa/Cairo',
    active: j['active'] != false,
    notify: j['notify'] != false,
    termLength: j['term_length'] as int?,
    termUnit: InvestmentTimeUnit.values.byName(
      j['term_unit'] as String? ?? 'months',
    ),
    breakAfterLength: j['break_after_length'] as int?,
    breakAfterUnit: InvestmentTimeUnit.values.byName(
      j['break_after_unit'] as String? ?? 'months',
    ),
    maturityNoticeDays: j['maturity_notice_days'] as int? ?? 7,
  );
}

class InvestmentReturn {
  final String id, planId, revision, cardId, name;
  final String? nameAr, transactionId;
  final DateTime due;
  final int amountMinor;
  final int? actualMinor;
  final String status;
  final bool notified;
  const InvestmentReturn({
    required this.id,
    required this.planId,
    required this.revision,
    required this.cardId,
    required this.name,
    this.nameAr,
    required this.due,
    required this.amountMinor,
    this.actualMinor,
    this.status = 'pending',
    this.transactionId,
    this.notified = false,
  });
  String displayName(bool arabic) =>
      arabic && (nameAr?.isNotEmpty ?? false) ? nameAr! : name;
  Map<String, dynamic> toJson() => {
    'id': id,
    'plan_id': planId,
    'revision': revision,
    'card_id': cardId,
    'name': name,
    'name_ar': nameAr,
    'due': due.toUtc().toIso8601String(),
    'amount_minor': amountMinor,
    'actual_minor': actualMinor,
    'status': status,
    'transaction_id': transactionId,
    'notified': notified,
  };
  factory InvestmentReturn.fromJson(Map<String, dynamic> j) => InvestmentReturn(
    id: j['id'] as String,
    planId: j['plan_id'] as String,
    revision: j['revision'] as String,
    cardId: j['card_id'] as String,
    name: j['name'] as String,
    nameAr: j['name_ar'] as String?,
    due: DateTime.parse(j['due'] as String),
    amountMinor: j['amount_minor'] as int,
    actualMinor: j['actual_minor'] as int?,
    status: j['status'] as String,
    transactionId: j['transaction_id'] as String?,
    notified: j['notified'] == true,
  );
}

String investmentTransactionStamp(Transaction t) =>
    '${t.id}|${t.userId}|${t.cardId}|${t.amountMinor}|${t.currency}|${t.status.name}|${t.type.name}|${t.transactionDate.toUtc().toIso8601String()}';

class InvestmentReturnReview {
  final InvestmentReturn payment;
  final List<Transaction> candidates;
  const InvestmentReturnReview(this.payment, this.candidates);
  String get stamp =>
      '${payment.id}|${payment.revision}|${payment.cardId}|${payment.amountMinor}|${payment.status}|${payment.due.toIso8601String()}|${candidates.map(investmentTransactionStamp).join(';')}';
}

class InvestmentReceiptReview {
  final Transaction receipt;
  final List<InvestmentReturn> possibleReturns;
  const InvestmentReceiptReview(this.receipt, this.possibleReturns);
}

class InvestmentSnapshot {
  final List<InvestmentPlan> plans;
  final List<InvestmentReturn> returns;
  final List<InvestmentReceiptReview> receipts;
  final bool notificationsLimited;
  final List<InvestmentMilestone> milestones;
  const InvestmentSnapshot({
    this.plans = const [],
    this.returns = const [],
    this.receipts = const [],
    this.milestones = const [],
    this.notificationsLimited = false,
  });
  List<InvestmentPlan> forCard(String? cardId) =>
      plans.where((p) => p.active && p.cardId == cardId).toList();
}

class InvestmentNotice {
  final InvestmentReturn payment;
  final String last4;
  final InvestmentNoticeKind kind;
  final DateTime? milestoneDate;
  const InvestmentNotice(
    this.payment,
    this.last4, {
    this.kind = InvestmentNoticeKind.payout,
    this.milestoneDate,
  });
}

class InvestmentMilestone {
  final String id, planId, cardId, name;
  final String? nameAr;
  final InvestmentNoticeKind kind;
  final DateTime due, targetDate;
  final bool notified;
  const InvestmentMilestone({
    required this.id,
    required this.planId,
    required this.cardId,
    required this.name,
    this.nameAr,
    required this.kind,
    required this.due,
    required this.targetDate,
    this.notified = false,
  });
  Map<String, dynamic> toJson() => {
    'id': id,
    'plan_id': planId,
    'card_id': cardId,
    'name': name,
    'name_ar': nameAr,
    'kind': kind.name,
    'due': due.toIso8601String(),
    'target_date': targetDate.toIso8601String(),
    'notified': notified,
  };
  factory InvestmentMilestone.fromJson(Map<String, dynamic> j) =>
      InvestmentMilestone(
        id: j['id'] as String,
        planId: j['plan_id'] as String,
        cardId: j['card_id'] as String,
        name: j['name'] as String,
        nameAr: j['name_ar'] as String?,
        kind: InvestmentNoticeKind.values.byName(j['kind'] as String),
        due: DateTime.parse(j['due'] as String),
        targetDate: DateTime.parse(j['target_date'] as String),
        notified: j['notified'] == true,
      );
  InvestmentReturn get notification => InvestmentReturn(
    id: id,
    planId: planId,
    revision: 'milestone',
    cardId: cardId,
    name: name,
    nameAr: nameAr,
    due: due,
    amountMinor: 0,
    status: 'alert',
    notified: notified,
  );
}

class InvestmentNoticeResult {
  final Set<String> accepted;
  final bool limited;
  const InvestmentNoticeResult(this.accepted, {this.limited = false});
}
