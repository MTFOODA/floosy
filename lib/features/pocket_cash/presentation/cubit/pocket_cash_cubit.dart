import '../../../../core/state/async_cubit.dart';
import '../../../../domain/entities/item_model.dart';
import '../../../../domain/repositories/cash_wallet_repository.dart';
import '../../../../domain/repositories/transaction_repository.dart';
import '../../../../domain/entities/transaction_model.dart';

class PocketCashCubit extends AsyncCubit<(int, List<CashMovement>)> {
  final CashWalletRepository _repository;
  final String? Function() _userId;
  final void Function() _onChanged;
  final TransactionRepository? _transactions;
  Map<String, Transaction> _descriptions = {};
  String? _descriptionOwner;
  int _loadGeneration = 0;
  PocketCashCubit(
    this._repository,
    this._userId,
    this._onChanged, {
    TransactionRepository? transactions,
  }) : _transactions = transactions;

  String? movementDescription(CashMovement movement, {required bool arabic}) =>
      _descriptionOwner == _userId() && movement.referenceType == 'transaction'
      ? _descriptions[movement.referenceId]?.localizedNotes(arabic: arabic) ??
            movement.description
      : movement.description;
  Future<void> reload() {
    final userId = _userId();
    final generation = ++_loadGeneration;
    _descriptionOwner = null;
    _descriptions = {};
    if (userId == null) {
      clear((0, const []));
      return Future.value();
    }
    return load(() async {
      final rows =
          await _transactions?.getTransactions(userId: userId) ??
          <Transaction>[];
      if (generation == _loadGeneration && _userId() == userId) {
        _descriptions = {for (final row in rows) row.id: row};
        _descriptionOwner = userId;
      }
      return (
        await _repository.getCashBalance(userId),
        await _repository.getMovements(userId),
      );
    });
  }

  Future<int> getCashBalance(String userId) =>
      _repository.getCashBalance(userId);

  Future<CashWallet> getOrCreateWallet(String userId, String currency) =>
      _repository.getOrCreateWallet(userId, currency);

  Future<List<CashMovement>> getMovements(String userId) =>
      _repository.getMovements(userId);

  Future<CashMovement> addCash({
    required String userId,
    required String walletId,
    required int amountMinor,
    required String description,
  }) async {
    final result = await _repository.addCash(
      userId: userId,
      walletId: walletId,
      amountMinor: amountMinor,
      description: description,
    );
    _onChanged();
    return result;
  }
}
