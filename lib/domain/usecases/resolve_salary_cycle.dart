import '../entities/egypt_work_calendar.dart';
import '../entities/salary_plan.dart';
import '../entities/transaction_model.dart';

class ResolvedSalaryCycle {
  final SalaryPlan? plan;
  final DateTime start, endExclusive;
  final DateTime? predicted;
  final Transaction? payment;
  final int candidates;
  final bool outsideWindow, estimate;
  const ResolvedSalaryCycle({
    required this.plan,
    required this.start,
    required this.endExclusive,
    this.predicted,
    this.payment,
    this.candidates = 0,
    this.outsideWindow = false,
    this.estimate = false,
  });
}

class _Payment {
  final SalaryPlan plan;
  final DateTime nominal;
  final Transaction transaction;
  final int score;
  _Payment(this.plan, this.nominal, this.transaction, this.score);
  DateTime get day {
    final t = transaction.transactionDate.toLocal();
    return DateTime(t.year, t.month, t.day);
  }
}

/// Derives cycles from real, uniquely matched income. Never mutates a ledger.
class ResolveSalaryCycle {
  final EgyptWorkCalendar calendar;
  const ResolveSalaryCycle(this.calendar);
  static DateTime anchor(int year, int month, int day) {
    final m = DateTime(year, month, 1);
    return DateTime(
      m.year,
      m.month,
      day.clamp(1, DateTime(m.year, m.month + 1, 0).day),
    );
  }

  static int days(DateTime a, DateTime b) => DateTime.utc(
    a.year,
    a.month,
    a.day,
  ).difference(DateTime.utc(b.year, b.month, b.day)).inDays;
  ResolvedSalaryCycle call({
    required DateTime at,
    required SalaryPlan active,
    required List<SalaryPlan> history,
    required List<Transaction> transactions,
    required Map<String, String> messages,
  }) {
    final plans = [...history, active]
      ..sort((a, b) => b.effectiveFrom.compareTo(a.effectiveFrom));
    SalaryPlan? planAt(DateTime day) =>
        plans.where((p) => !p.effectiveFrom.isAfter(day)).firstOrNull;
    final groups = <DateTime, List<_Payment>>{};
    for (final tx in transactions) {
      final date = tx.transactionDate.toLocal();
      _Payment? best;
      var distance = 1000;
      for (var month = -1; month <= 1; month++) {
        final m = DateTime(date.year, date.month + month, 1);
        final provisional = planAt(DateTime(m.year, m.month + 1, 0));
        if (provisional == null) continue;
        final nominal = anchor(m.year, m.month, provisional.cycleStartDay);
        final plan = planAt(nominal);
        if (plan == null ||
            !plan.matchesSalaryIdentity(tx, messageBody: messages[tx.id])) {
          continue;
        }
        final expected = calendar.previousWorkingDay(nominal);
        final candidateDistance = days(date, expected).abs();
        if (candidateDistance > 20 || candidateDistance >= distance) continue;
        final first = calendar.previousWorkingDay(
          plan.paymentWindowStart(nominal),
        );
        final inWindow =
            !date.isBefore(first) &&
            date.isBefore(plan.paymentWindowEndExclusive(nominal));
        final explicit = isSalaryTransactionText(
          '${tx.notes ?? ''} ${tx.notesAr ?? ''} ${tx.merchantName ?? ''} ${messages[tx.id] ?? ''}',
        );
        best = _Payment(
          plan,
          nominal,
          tx,
          explicit
              ? 4
              : inWindow
              ? 3
              : 2,
        );
        distance = candidateDistance;
      }
      if (best != null) (groups[best.nominal] ??= []).add(best);
    }
    final payments = <_Payment>[];
    final ambiguous = <DateTime, int>{};
    for (final entry in groups.entries) {
      final high = entry.value
          .map((p) => p.score)
          .reduce((a, b) => a > b ? a : b);
      final preferred = entry.value.where((p) => p.score == high).toList();
      if (preferred.length == 1) {
        payments.add(preferred.single);
      } else {
        ambiguous[entry.key] = preferred.length;
      }
    }
    payments.sort((a, b) => a.day.compareTo(b.day));
    final current = payments.where((p) => !p.day.isAfter(at)).lastOrNull;
    if (current == null) {
      var nominal = anchor(at.year, at.month, active.cycleStartDay);
      if (nominal.isAfter(at)) {
        nominal = anchor(at.year, at.month - 1, active.cycleStartDay);
      }
      final plan = planAt(nominal);
      final start = plan == null ? DateTime(at.year, at.month, 1) : nominal;
      final end = plan == null
          ? DateTime(start.year, start.month + 1, 1)
          : anchor(start.year, start.month + 1, plan.cycleStartDay);
      return ResolvedSalaryCycle(
        plan: plan,
        start: start,
        endExclusive: end,
        predicted: plan == null ? null : calendar.previousWorkingDay(end),
        candidates: ambiguous[nominal] ?? 0,
        estimate: calendar.isEstimate(start, end),
      );
    }
    final latest = payments
        .where((p) => !p.day.isAfter(current.day))
        .toList()
        .reversed
        .take(2)
        .toList();
    final observed = latest
        .map(
          (p) => days(p.day, calendar.previousWorkingDay(p.nominal)) == 0
              ? p.nominal
              : p.day,
        )
        .toList();
    final monthOffsets = [
      for (var i = 0; i < observed.length; i++)
        (observed[i].year - latest[i].nominal.year) * 12 +
            observed[i].month -
            latest[i].nominal.month,
    ];
    final observedDays = observed.map((d) => d.day).toList()..sort();
    final learned =
        observed.length == 2 &&
        monthOffsets[0] == monthOffsets[1] &&
        observedDays.last - observedDays.first <= 4;
    final nextNominal = anchor(
      current.nominal.year,
      current.nominal.month + 1,
      current.plan.cycleStartDay,
    );
    final predicted = calendar.previousWorkingDay(
      learned
          ? anchor(
              nextNominal.year,
              nextNominal.month + monthOffsets[0],
              observedDays.last,
            )
          : nextNominal,
    );
    final next = payments.where((p) => p.day.isAfter(current.day)).firstOrNull;
    var end = next?.day ?? predicted;
    // A late payment does not hide spending after the predicted payday.
    if (!end.isAfter(at)) end = DateTime(at.year, at.month, at.day + 1);
    final pendingAmbiguity = ambiguous.entries
        .where((e) => e.key.isAfter(current.nominal) && !e.key.isAfter(at))
        .firstOrNull;
    return ResolvedSalaryCycle(
      plan: current.plan,
      start: current.day,
      endExclusive: end,
      predicted: predicted,
      payment: current.transaction,
      candidates: pendingAmbiguity?.value ?? 1,
      outsideWindow: current.score == 2,
      estimate: calendar.isEstimate(
        predicted.isBefore(nextNominal) ? predicted : nextNominal,
        predicted.isAfter(nextNominal) ? predicted : nextNominal,
      ),
    );
  }
}
