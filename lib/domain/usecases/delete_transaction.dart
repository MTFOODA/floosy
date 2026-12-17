import '../repositories/transaction_repository.dart';
import '../repositories/detected_card_repository.dart';
import '../services/card_ownership.dart';

class DeleteTransaction {
  final TransactionRepository _transactions;
  final DetectedCardRepository _cards;
  const DeleteTransaction(this._transactions, this._cards);
  Future<void> call({
    required String userId,
    required String transactionId,
  }) async {
    final existing = await _transactions.getTransactions(
      userId: userId,
      syncWithRemote: false,
    );
    if (!existing.any(
      (row) => row.id == transactionId && row.userId == userId,
    )) {
      throw StateError('Transaction does not belong to this account');
    }
    final trash = _transactions;
    if (trash is! TransactionTrashRepository) {
      throw UnsupportedError('Transaction trash is unavailable');
    }
    await (trash as TransactionTrashRepository).moveToTrash(
      userId,
      transactionId,
    );
    await _recomputeCounts(userId);
  }

  Future<void> restore({
    required String userId,
    required String transactionId,
  }) async {
    await (_transactions as TransactionTrashRepository).restoreFromTrash(
      userId,
      transactionId,
    );
    await _recomputeCounts(userId);
  }

  Future<void> deletePermanently({
    required String userId,
    required String transactionId,
  }) async {
    await (_transactions as TransactionTrashRepository)
        .permanentlyDeleteTrashed(userId, transactionId);
    await _recomputeCounts(userId);
  }

  Future<void> _recomputeCounts(String userId) async {
    final rows = await _transactions.getTransactions(
      userId: userId,
      syncWithRemote: false,
    );
    final cards = await _cards.getCards(userId);
    await _cards.recomputeTransactionCountsForCards(
      userId,
      (card) => CardOwnership.forCard(rows, card, cards).length,
    );
  }
}
