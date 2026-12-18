import 'dart:async';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../domain/entities/recurring_item.dart';
import '../../../../domain/repositories/recurring_item_repository.dart';

class RecurringItemsState {
  final List<RecurringItem> schedules;
  final List<ItemOccurrence> pending;
  final List<ItemOccurrence> history;
  final ItemNotificationAction? action;
  final bool failed;
  final bool loading;
  const RecurringItemsState({
    this.schedules = const [],
    this.pending = const [],
    this.history = const [],
    this.action,
    this.failed = false,
    this.loading = false,
  });
}

class RecurringItemsCubit extends Cubit<RecurringItemsState> {
  final RecurringItemRepository? repository;
  final String? Function() userId;
  final bool Function() arabic;
  final void Function() onChanged;
  StreamSubscription<ItemNotificationAction>? _subscription;
  Future<void>? _loading;
  String? _loadedUser;
  RecurringItemsCubit(this.repository, this.userId, this.arabic, this.onChanged)
    : super(const RecurringItemsState()) {
    _subscription = repository?.actions.listen((action) {
      emit(
        RecurringItemsState(
          schedules: state.schedules,
          pending: state.pending,
          history: state.history,
          action: action,
          failed: state.failed,
          loading: state.loading,
        ),
      );
    });
  }
  void clear() {
    _loadedUser = null;
    emit(const RecurringItemsState());
  }

  void applyCommittedSchedule(RecurringItem schedule) {
    if (isClosed) return;
    emit(
      RecurringItemsState(
        schedules: [
          ...state.schedules.where((s) => s.itemId != schedule.itemId),
          schedule,
        ],
        pending: state.pending,
        history: state.history,
        action: state.action,
        failed: state.failed,
      ),
    );
  }

  void consumeAction() => emit(
    RecurringItemsState(
      schedules: state.schedules,
      pending: state.pending,
      history: state.history,
      failed: state.failed,
      loading: state.loading,
    ),
  );
  Future<void> reload({bool synchronize = true}) async {
    final repo = repository;
    final user = userId();
    if (repo == null || user == null) return;
    if (_loading != null) {
      await _loading;
      if (userId() == user && _loadedUser != user) {
        await reload(synchronize: synchronize);
      }
      return;
    }
    _loading = _load(repo, user, synchronize: synchronize);
    try {
      await _loading;
    } finally {
      _loading = null;
    }
  }

  Future<void> _load(
    RecurringItemRepository repo,
    String user, {
    required bool synchronize,
  }) async {
    var failed = false;
    Future<void> snapshot({required bool loading}) async {
      final history = await repo.history();
      var schedules = state.schedules;
      try {
        schedules = await repo.schedules();
      } catch (_) {
        failed = true;
      }
      final pending = history.where((o) => o.status == 'pending').toList()
        ..sort(compareNotificationOrder);
      if (!isClosed && userId() == user) {
        _loadedUser = user;
        emit(
          RecurringItemsState(
            schedules: schedules,
            pending: pending,
            history: history,
            action: state.action ?? repo.takeLaunchAction(),
            failed: failed,
            loading: loading,
          ),
        );
      }
    }

    try {
      // Stored history is independent of platform alarm scheduling. A slow or
      // failed native scheduler must not leave an existing inbox looking empty.
      await snapshot(loading: synchronize);
      if (synchronize && userId() == user) {
        try {
          await repo.synchronize(arabic: arabic());
        } catch (_) {
          failed = true;
        }
        await snapshot(loading: false);
      }
    } catch (_) {
      if (!isClosed && userId() == user) {
        emit(
          RecurringItemsState(
            schedules: state.schedules,
            pending: state.pending,
            history: state.history,
            action: state.action,
            failed: true,
          ),
        );
      }
    }
  }

  Future<void> save(RecurringItem schedule) async {
    await _loading;
    await repository!.save(schedule);
    await reload();
  }

  Future<void> remove(String itemId) async {
    await _loading;
    await repository?.remove(itemId);
    await reload();
  }

  Future<void> muteToday(String itemId) async {
    await _loading;
    await repository!.muteToday(itemId);
    await reload();
  }

  Future<void> resolve(
    String id, {
    bool skip = false,
    int extraMinor = 0,
  }) async {
    await _loading;
    await repository!.resolve(id, skip: skip, extraMinor: extraMinor);
    onChanged();
    await reload();
  }

  @override
  Future<void> close() async {
    await _subscription?.cancel();
    await super.close();
  }
}
