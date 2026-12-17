import 'detected_card_model.dart';
import 'transaction_model.dart';

/// إعدادات متابعة تقديرية لكل كريدت، منفصلة عن الحد الائتماني ورصيد البنك.
class CreditRepaymentSettings {
  final String cardId;
  final String? fundingCardId;
  final int reminderDays, estimatedDays;
  final bool enabled;
  const CreditRepaymentSettings({
    required this.cardId,
    this.fundingCardId,
    this.reminderDays = 5,
    this.estimatedDays = 55,
    this.enabled = true,
  });

  void validate() {
    if (cardId.isEmpty ||
        fundingCardId == cardId ||
        reminderDays < 1 ||
        reminderDays > 365 ||
        estimatedDays < 1 ||
        estimatedDays > 365) {
      throw ArgumentError('Invalid credit tracking settings');
    }
  }

  Map<String, dynamic> toJson() => {
    'id': cardId,
    'funding_card_id': fundingCardId,
    'reminder_days': reminderDays,
    'estimated_days': estimatedDays,
    'enabled': enabled,
  };
  factory CreditRepaymentSettings.fromJson(Map<String, dynamic> j) =>
      CreditRepaymentSettings(
        cardId: j['id'] as String,
        fundingCardId: j['funding_card_id'] as String?,
        reminderDays: j['reminder_days'] as int? ?? 5,
        estimatedDays: j['estimated_days'] as int? ?? 55,
        enabled: j['enabled'] != false,
      );
}

/// بصمة القيم المالية تمنع تنفيذ موافقة قديمة بعد تعديل الحركة.
String creditTransactionStamp(Transaction tx) =>
    '${tx.id}|${tx.userId}|${tx.cardId}|${tx.cardLast4}|${tx.type.name}|${tx.amountMinor}|${tx.currency}|${tx.transactionDate.toUtc().toIso8601String()}|${tx.status.name}';

/// حالة تذكير حركة شراء؛ الإقرار اليدوي لا يعني إضافة سداد إلى الرصيد.
class CreditTrackedDebit {
  final Transaction transaction;
  final DetectedCard card;
  final CreditRepaymentSettings settings;
  final bool acknowledged, covered;
  final int cardOutstandingMinor;
  const CreditTrackedDebit({
    required this.transaction,
    required this.card,
    required this.settings,
    required this.acknowledged,
    required this.covered,
    required this.cardOutstandingMinor,
  });
  DateTime get estimatedDue {
    final date = transaction.transactionDate.toLocal();
    return DateTime(
      date.year,
      date.month,
      date.day + settings.estimatedDays,
      date.hour,
      date.minute,
    );
  }

  bool overdue(DateTime now) =>
      !covered && !acknowledged && !now.isBefore(estimatedDue);
  int daysRemaining(DateTime now) {
    final local = now.toLocal(), due = estimatedDue;
    return DateTime.utc(
      due.year,
      due.month,
      due.day,
    ).difference(DateTime.utc(local.year, local.month, local.day)).inDays;
  }

  bool get needsReminder => !acknowledged && !covered;
}

/// سؤال يخص خصمًا موجودًا بالفعل؛ لا ينشئ خصمًا ثانيًا على كارت المصدر.
class CreditPaymentQuestion {
  final Transaction debit;
  final DetectedCard source;
  final List<DetectedCard> beneficiaries;
  final List<Transaction> existingReceipts;
  final String decision;
  final String? creditedCardId, repaymentId;
  const CreditPaymentQuestion({
    required this.debit,
    required this.source,
    required this.beneficiaries,
    this.existingReceipts = const [],
    this.decision = 'pending',
    this.creditedCardId,
    this.repaymentId,
  });
}

/// رسالة سداد صريحة غامضة الربط؛ تبقى معلقة حتى اختيار تأكيد سابق أو سداد جديد.
class CreditReceiptReview {
  final Transaction receipt;
  final List<String> possibleRepaymentIds;
  final List<Transaction> previousDebits;
  const CreditReceiptReview(
    this.receipt,
    this.possibleRepaymentIds, {
    this.previousDebits = const [],
  });
}

/// لقطة موحدة لشاشة المتابعة؛ مبالغ العملات لا تُجمع معًا.
class CreditRepaymentSnapshot {
  final List<CreditTrackedDebit> debits;
  final List<CreditPaymentQuestion> questions;
  final List<CreditReceiptReview> receipts;
  final bool notificationsLimited;
  const CreditRepaymentSnapshot({
    this.debits = const [],
    this.questions = const [],
    this.receipts = const [],
    this.notificationsLimited = false,
  });
}

/// حمولة إشعار واحدة لكل حركة، بتكرار مستمر حتى الحل الصريح.
class CreditNotificationSpec {
  final DateTime? estimatedDue;
  final String id, recordId, kind, title, body;
  final int intervalDays;
  final bool notifyNow;
  const CreditNotificationSpec({
    required this.id,
    required this.recordId,
    required this.kind,
    required this.title,
    required this.body,
    this.intervalDays = 5,
    this.notifyNow = false,
    this.estimatedDue,
  });
}

/// انتقال من إشعار إلى المتابعة؛ إجراءات الإضافة المالية تفتح واجهة التأكيد.
class CreditNotificationAction {
  final String recordId, action;
  const CreditNotificationAction(this.recordId, this.action);
}
