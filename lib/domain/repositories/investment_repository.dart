import '../entities/investment.dart';

abstract interface class InvestmentRepository {
  Future<InvestmentSnapshot> synchronize(String user, {required bool arabic});
  Future<void> save(String user, InvestmentPlan plan);
  Future<void> setActive(String user, String id, bool active);
  Future<InvestmentReturnReview> review(String user, String id);
  Future<void> confirm(
    String user,
    InvestmentReturnReview review, {
    required int amountMinor,
    String? existingTransactionId,
    bool separateDeposit = false,
    DateTime? receivedAt,
  });
  Future<void> skip(String user, String id);
  Future<void> resolveReceipt(
    String user,
    String id, {
    String? previousReturnId,
  });
  Future<bool> requestPermission();
  Future<void> cancelNotifications();
}

abstract interface class InvestmentNotifications {
  Future<bool> requestInvestmentPermission();
  Future<InvestmentNoticeResult> reconcileInvestments(
    List<InvestmentNotice> notices, {
    required bool arabic,
  });
  Future<void> cancelInvestmentNotifications();
}
