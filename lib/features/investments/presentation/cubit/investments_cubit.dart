import '../../../../core/state/async_cubit.dart';
import '../../../../domain/entities/investment.dart';
import '../../../../domain/repositories/investment_repository.dart';

class InvestmentsCubit extends AsyncCubit<InvestmentSnapshot> {
  final InvestmentRepository? repository;
  final String? Function() userId;
  final bool Function() arabic;
  final void Function() onChanged;
  InvestmentsCubit(this.repository, this.userId, this.arabic, this.onChanged);
  Future<void> reload() async {
    final user = userId(), repo = repository;
    if (user == null || repo == null) {
      clear(const InvestmentSnapshot());
      return;
    }
    await load(() => repo.synchronize(user, arabic: arabic()));
  }

  Future<void> save(InvestmentPlan plan) async {
    final user = userId();
    if (user == null) throw StateError('Sign in first');
    await repository!.save(user, plan);
    await reload();
    onChanged();
  }

  Future<void> setActive(String id, bool active) async {
    final user = userId();
    if (user == null) throw StateError('Sign in first');
    await repository!.setActive(user, id, active);
    await reload();
    onChanged();
  }

  Future<InvestmentReturnReview> review(String id) async {
    final user = userId();
    if (user == null) throw StateError('Sign in first');
    return repository!.review(user, id);
  }

  Future<void> confirm(
    InvestmentReturnReview value, {
    required int amountMinor,
    String? existingTransactionId,
    bool separateDeposit = false,
    DateTime? receivedAt,
  }) async {
    final user = userId();
    if (user == null) throw StateError('Sign in first');
    await repository!.confirm(
      user,
      value,
      amountMinor: amountMinor,
      existingTransactionId: existingTransactionId,
      separateDeposit: separateDeposit,
      receivedAt: receivedAt,
    );
    await reload();
    onChanged();
  }

  Future<void> skip(String id) async {
    final user = userId();
    if (user == null) throw StateError('Sign in first');
    await repository!.skip(user, id);
    await reload();
    onChanged();
  }

  Future<void> resolveReceipt(String id, String? prior) async {
    final user = userId();
    if (user == null) throw StateError('Sign in first');
    await repository!.resolveReceipt(user, id, previousReturnId: prior);
    await reload();
    onChanged();
  }
}
