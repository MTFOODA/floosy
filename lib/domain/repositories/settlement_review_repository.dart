import '../entities/transaction_model.dart';

enum SettlementDecision { pending, samePurchase, independent }

class SettlementReview {
  final String transactionId;
  final List<String> candidateIds;
  final SettlementDecision decision;
  final String? purchaseId;
  const SettlementReview({
    required this.transactionId,
    required this.candidateIds,
    required this.decision,
    this.purchaseId,
  });
}

class SettlementReviewDetails {
  final SettlementReview review;
  final Transaction settlement;
  final List<Transaction> purchases;
  final Map<String, String> messages;
  const SettlementReviewDetails(
    this.review,
    this.settlement,
    this.purchases,
    this.messages,
  );
}

abstract interface class SettlementReviewRepository {
  Future<Map<String, SettlementReview>> reviews(String userId);
  Future<SettlementReviewDetails> details(String userId, String transactionId);
  Future<void> resolve(
    String userId,
    String transactionId, {
    required bool samePurchase,
    String? purchaseId,
  });
}
