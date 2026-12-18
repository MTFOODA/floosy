import 'dart:convert';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:integration_test/integration_test.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:floosy/app/composition_root.dart';
import 'package:floosy/core/localization/app_localizations.dart';
import 'package:floosy/data/local/database/app_database.dart' as db;
import 'package:floosy/data/repositories/salary_plan_repository.dart';
import 'package:floosy/domain/entities/auth_session.dart';
import 'package:floosy/domain/entities/egypt_work_calendar.dart';
import 'package:floosy/domain/entities/recurring_item.dart';
import 'package:floosy/domain/entities/transaction_model.dart';
import 'package:floosy/domain/repositories/auth_repository.dart';
import 'package:floosy/domain/usecases/load_finances.dart';
import 'package:floosy/features/auth/presentation/cubit/auth_cubit.dart';
import 'package:floosy/features/dashboard/presentation/cubit/finance_cubit.dart';
import 'package:floosy/features/items/presentation/cubit/items_cubit.dart';
import 'package:floosy/features/items/presentation/cubit/recurring_items_cubit.dart';
import 'package:floosy/features/items/presentation/screens/items_screen.dart';
import 'package:floosy/theme/app_theme.dart';

const _user = 'isolated-smart-payroll-fixture';

class _Account extends Fake implements AccountRepository {
  @override
  AccountSession? get session => const AccountSession(AccountUser(id: _user));
  @override
  Stream<AccountUpdate> get changes => const Stream.empty();
}

/// In-memory fixtures only. Run with --no-uninstall, then restore normal APK.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  tzdata.initializeTimeZones();
  testWidgets(
    'actual salary cycle and card-specific items on the Android device',
    (tester) async {
      final client = SupabaseClient(
        'https://local.invalid',
        'test',
        httpClient: MockClient((_) async => throw StateError('No network')),
      );
      final deps = AppDependencies(
        client: client,
        database: db.AppDatabase(NativeDatabase.memory()),
      )..currentUserId = () => _user;
      AuthCubit? auth;
      ItemsCubit? items;
      FinanceCubit? finance;
      RecurringItemsCubit? recurring;
      try {
        final a = await deps.detectedCardRepository.upsertCard(
          userId: _user,
          last4: '1234',
          bankName: 'CIB',
        );
        final b = await deps.detectedCardRepository.upsertCard(
          userId: _user,
          last4: '1234',
          bankName: 'NBE',
        );
        final calendar = EgyptWorkCalendar.fromJson(
          jsonDecode(
                await rootBundle.loadString(
                  'assets/data/egypt_work_calendar.json',
                ),
              )
              as Map<String, dynamic>,
        );
        final salary = LocalSalaryPlanRepository(
          deps.privateRecords,
          deps.transactionRepository,
          deps.smsMessageLocalDataSource,
          deps.moneyLocalDataSource,
          calendar: () async => calendar,
        );
        await salary.configure(
          _user,
          monthlySalaryMinor: 200031,
          cycleStartDay: 25,
          startingBalanceMinor: 0,
          cardId: a.id,
          cardLast4: a.last4,
          bankName: a.bankName,
          effectiveFrom: DateTime(2026, 11, 25),
        );
        for (final date in [
          DateTime(2026, 11, 25, 8),
          DateTime(2026, 12, 24, 8),
        ]) {
          await deps.moneyRepository.recordSmsTransaction(
            userId: _user,
            transaction: Transaction(
              id: 'salary-${date.month}',
              userId: _user,
              cardId: a.id,
              type: TransactionType.transfer_in,
              source: TransactionSource.sms,
              amountMinor: 199900,
              transactionDate: date,
              fingerprint: 'salary-${date.month}',
            ),
          );
        }
        final cycle = await salary.summaryFor(
          _user,
          cardId: a.id,
          reference: DateTime(2026, 12, 24, 12),
        );
        expect(cycle.start, DateTime(2026, 12, 24));
        expect(cycle.salaryMinor, 199900);
        expect(cycle.predictedPayday, DateTime(2027, 1, 25));
        final first = await deps.itemRepository.createItem(
          userId: _user,
          name: 'Card A fixture',
          nameAr: null,
          priceMinor: 5000,
          currency: 'EGP',
        );
        final second = await deps.itemRepository.createItem(
          userId: _user,
          name: 'Card B fixture',
          nameAr: null,
          priceMinor: 7000,
          currency: 'EGP',
        );
        final firstPlan = RecurringItem.cardAssignment(first.id, a.id),
            secondPlan = RecurringItem.cardAssignment(second.id, b.id);
        await deps.recurringItems.save(firstPlan);
        await deps.recurringItems.save(secondPlan);
        auth = AuthCubit(_Account());
        items = ItemsCubit(
          deps.itemRepository,
          deps.queries,
          () => _user,
          () {},
        );
        await items.reload();
        finance = FinanceCubit(
          deps.moneyRepository,
          () => _user,
          () => (a.last4, a.bankName),
          (_) async => [a, b],
          () {},
        );
        finance.clear(FinanceSnapshot.empty().withCard(a));
        recurring = RecurringItemsCubit(null, () => _user, () => false, () {});
        recurring.applyCommittedSchedule(firstPlan);
        recurring.applyCommittedSchedule(secondPlan);
        final financeState = finance;
        await tester.pumpWidget(
          MultiBlocProvider(
            providers: [
              BlocProvider.value(value: auth),
              BlocProvider.value(value: items),
              BlocProvider.value(value: finance),
              BlocProvider.value(value: recurring),
            ],
            child: MaterialApp(
              theme: AppTheme.darkTheme,
              locale: const Locale('en'),
              supportedLocales: supportedLocales,
              localizationsDelegates: const [
                AppLocalizations.delegate,
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              home: Scaffold(
                body: Column(
                  children: [
                    Row(
                      children: [
                        TextButton(
                          onPressed: () => financeState.clear(
                            FinanceSnapshot.empty().withCard(a),
                          ),
                          child: const Text('Card A'),
                        ),
                        TextButton(
                          onPressed: () => financeState.clear(
                            FinanceSnapshot.empty().withCard(b),
                          ),
                          child: const Text('Card B'),
                        ),
                      ],
                    ),
                    const Expanded(child: ItemsScreen()),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text(first.name), findsOneWidget);
        expect(find.text(second.name), findsNothing);
        await tester.tap(find.text('Card B'));
        await tester.pumpAndSettle();
        expect(find.text(first.name), findsNothing);
        expect(find.text(second.name), findsOneWidget);
        await tester.tap(find.text('Card A'));
        await tester.pumpAndSettle();
        expect(find.text(first.name), findsOneWidget);
        expect(find.text(second.name), findsNothing);
        expect(
          await deps.transactionRepository.getTransactions(userId: _user),
          hasLength(2),
        );
        debugPrint(
          'FLOOSY_SMART_PAYROLL_DEVICE_PASS actual_cycle=true calendar=true card_switch=true no_duplicate_income=true',
        );
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await auth?.close();
        await items?.close();
        await finance?.close();
        await recurring?.close();
        await deps.close();
        await client.dispose();
      }
    },
  );
}
