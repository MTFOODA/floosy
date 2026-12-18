import 'package:flutter_test/flutter_test.dart';
import 'package:floosy/domain/entities/detected_card_model.dart';
import 'package:floosy/domain/repositories/money_repository.dart';
import 'package:floosy/domain/usecases/load_finances.dart';
import 'package:floosy/features/dashboard/presentation/cubit/finance_cubit.dart';

class _Money extends Fake implements MoneyRepository {}

FinanceCubit inertFinance({DetectedCard? card}) {
  final cubit = FinanceCubit(
    _Money(),
    () => 'u',
    () => (null, null),
    (_) async => [],
    () {},
  );
  cubit.clear(FinanceSnapshot.empty().withCard(card));
  return cubit;
}
