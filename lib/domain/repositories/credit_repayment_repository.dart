import '../entities/credit_repayment.dart';

/// السداد المالي والإقرار بإيقاف التذكير مساران منفصلان، ومحفوظان محليًا.
abstract interface class CreditRepaymentRepository {
  Stream<CreditNotificationAction> get actions;
  CreditNotificationAction? takeLaunchAction();
  Future<CreditRepaymentSettings?> settings(String userId, String cardId);
  Future<void> configure(String userId, CreditRepaymentSettings settings);
  Future<void> configureWithCard(
    String userId,
    CreditRepaymentSettings? settings,
    Future<void> Function() applyCard,
  );
  Future<CreditRepaymentSnapshot> synchronize(
    String userId, {
    required bool arabic,
  });
  Future<void> acknowledge(
    String userId,
    String transactionId, {
    bool acknowledged = true,
  });
  Future<void> decline(String userId, String transactionId);
  Future<String> confirm(
    String userId,
    String transactionId,
    String creditCardId, {
    required String expectedStamp,
    String? existingReceiptId,
  });
  Future<void> resolveReceipt(
    String userId,
    String receiptId, {
    String? previousRepaymentId,
  });
  Future<bool> requestPermission();
  Future<void> cancelNotifications();
}

/// نفس مهيئ إشعارات التطبيق، مع ملكية مستقلة لإشعارات الكريدت.
abstract interface class CreditNotifications {
  Stream<CreditNotificationAction> get creditActions;
  CreditNotificationAction? takeCreditLaunchAction();
  Future<bool> requestPermission();
  Future<bool> reconcileCredit(
    List<CreditNotificationSpec> desired, {
    required bool arabic,
  });
  Future<void> cancelCreditNotifications();
}
