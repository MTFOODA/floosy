import 'dart:async';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../domain/entities/credit_repayment.dart';
import '../../../../domain/repositories/credit_repayment_repository.dart';

/// لقطة المتابعة وإجراء الإشعار محفوظان معًا حتى فتح التطبيق بالبصمة.
class CreditRepaymentsState {
  final CreditRepaymentSnapshot snapshot;
  final CreditNotificationAction? action;
  final bool loading, failed;
  const CreditRepaymentsState({
    this.snapshot = const CreditRepaymentSnapshot(),
    this.action,
    this.loading = false,
    this.failed = false,
  });
}

/// يعزل إعادة تحميل المتابعة، ويمنع عرض بيانات أو نتائج لحساب خرج بالفعل.
class CreditRepaymentsCubit extends Cubit<CreditRepaymentsState> {
  final CreditRepaymentRepository? repository;
  final String? Function() userId;
  final bool Function() arabic;
  final void Function() onChanged;
  StreamSubscription<CreditNotificationAction>? _subscription;
  Future<void>? _loading;
  int _generation = 0;
  CreditRepaymentsCubit(
    this.repository,
    this.userId,
    this.arabic,
    this.onChanged,
  ) : super(const CreditRepaymentsState()) {
    _subscription = repository?.actions.listen((action) {
      if (!isClosed) unawaited(_receiveAction(action));
    });
  }

  /// أزرار إيقاف التذكير ورفض السداد تعمل حتى لو كانت الشاشة مفتوحة بالفعل.
  Future<void> _receiveAction(CreditNotificationAction action) async {
    final user = userId();
    if (user == null) {
      emit(CreditRepaymentsState(snapshot: state.snapshot, action: action));
      return;
    }
    try {
      if (action.action == 'credit_paid') {
        await acknowledge(action.recordId);
      } else if (action.action == 'credit_no') {
        await decline(action.recordId);
      }
      if (!isClosed && userId() == user) {
        emit(
          CreditRepaymentsState(
            snapshot: state.snapshot,
            action: CreditNotificationAction(action.recordId, 'open_credit'),
          ),
        );
      }
    } catch (_) {
      if (!isClosed && userId() == user) {
        emit(CreditRepaymentsState(snapshot: state.snapshot, failed: true));
      }
    }
  }

  void clear() {
    _generation++;
    if (!isClosed) emit(const CreditRepaymentsState());
  }

  void consumeAction() => emit(
    CreditRepaymentsState(snapshot: state.snapshot, failed: state.failed),
  );

  Future<void> reload() async {
    final user = userId(), repo = repository;
    if (user == null || repo == null || isClosed) return;
    if (_loading != null) {
      await _loading;
      if (userId() == user && !isClosed) return reload();
      return;
    }
    final generation = _generation;
    _loading = () async {
      try {
        final result = await repo.synchronize(user, arabic: arabic());
        if (isClosed || userId() != user || generation != _generation) return;
        emit(
          CreditRepaymentsState(
            snapshot: result,
            action: state.action ?? repo.takeLaunchAction(),
          ),
        );
      } catch (_) {
        if (!isClosed && userId() == user && generation == _generation) {
          emit(
            CreditRepaymentsState(
              snapshot: state.snapshot,
              action: state.action,
              failed: true,
            ),
          );
        }
      }
    }();
    try {
      await _loading;
    } finally {
      _loading = null;
    }
  }

  Future<void> acknowledge(String id, {bool acknowledged = true}) async {
    final user = userId();
    if (user == null) throw StateError('Account changed');
    await repository!.acknowledge(user, id, acknowledged: acknowledged);
    await reload();
    onChanged();
  }

  Future<void> decline(String id) async {
    final user = userId();
    if (user == null) throw StateError('Account changed');
    await repository!.decline(user, id);
    await reload();
    onChanged();
  }

  Future<void> confirm(
    CreditPaymentQuestion question,
    String cardId, {
    String? existingReceiptId,
  }) async {
    final user = userId();
    if (user == null) throw StateError('Account changed');
    await repository!.confirm(
      user,
      question.debit.id,
      cardId,
      expectedStamp: creditTransactionStamp(question.debit),
      existingReceiptId: existingReceiptId,
    );
    await reload();
    onChanged();
  }

  Future<void> resolveReceipt(String id, String? previous) async {
    final user = userId();
    if (user == null) throw StateError('Account changed');
    await repository!.resolveReceipt(user, id, previousRepaymentId: previous);
    await reload();
    onChanged();
  }

  @override
  Future<void> close() async {
    _generation++;
    await _subscription?.cancel();
    await _loading;
    return super.close();
  }
}
