import 'package:integration_test/integration_test.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:floosy/app/composition_root.dart';
import 'package:floosy/core/localization/app_localizations.dart';
import 'package:floosy/core/widgets/common/bottom_navigation.dart';
import 'package:floosy/data/local/database/app_database.dart' as db;
import 'package:floosy/data/repositories/investment_repository.dart';
import 'package:floosy/domain/entities/auth_session.dart';
import 'package:floosy/domain/entities/investment.dart';
import 'package:floosy/domain/repositories/auth_repository.dart';
import 'package:floosy/domain/repositories/investment_repository.dart';
import 'package:floosy/domain/usecases/load_finances.dart';
import 'package:floosy/features/auth/presentation/cubit/auth_cubit.dart';
import 'package:floosy/features/dashboard/presentation/cubit/finance_cubit.dart';
import 'package:floosy/features/investments/presentation/cubit/investments_cubit.dart';
import 'package:floosy/features/investments/presentation/screens/investments_screen.dart';
import 'package:floosy/features/investments/presentation/widgets/investment_home.dart';
import 'package:floosy/features/investments/presentation/widgets/investment_quick_actions_fab.dart';
import 'package:floosy/features/items/presentation/cubit/recurring_items_cubit.dart';
import 'package:floosy/features/settings/presentation/cubit/cards_cubit.dart';
import 'package:floosy/theme/app_theme.dart';

const _user = 'isolated-investments-fixture';

class _Account extends Fake implements AccountRepository {
  @override
  AccountSession? get session => const AccountSession(AccountUser(id: _user));
  @override
  Stream<AccountUpdate> get changes => const Stream.empty();
}

class _Notifications implements InvestmentNotifications {
  List<InvestmentNotice> notices = [];
  @override
  Future<bool> requestInvestmentPermission() async => false;
  @override
  Future<InvestmentNoticeResult> reconcileInvestments(
    List<InvestmentNotice> value, {
    required bool arabic,
  }) async {
    notices = value;
    return InvestmentNoticeResult(value.map((n) => n.payment.id).toSet());
  }

  @override
  Future<void> cancelInvestmentNotifications() async => notices.clear();
}

/// Uses only in-memory finances. Never uninstall; restore normal APK afterwards.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  tzdata.initializeTimeZones();
  testWidgets(
    'expandable actions, scoped products, term form and one real ledger return',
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
      CardsCubit? cards;
      FinanceCubit? finance;
      InvestmentsCubit? investments;
      RecurringItemsCubit? recurring;
      GoRouter? router;
      try {
        // SQLite loads its native library using real file-system futures.
        await tester.runAsync(
          () => deps.appDatabase.customSelect('SELECT 1').get(),
        );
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
        final notifications = _Notifications();
        final repo = LocalInvestmentRepository(
          store: deps.privateRecords,
          cards: deps.detectedCardRepository,
          transactions: deps.transactionRepository,
          money: deps.moneyRepository,
          notifications: notifications,
        );
        final today = DateUtils.dateOnly(DateTime.now());
        final due = today.subtract(const Duration(days: 1));
        final start = InvestmentPlan.dateAfter(
          due,
          -1,
          InvestmentTimeUnit.months,
        );
        final certificate = InvestmentPlan(
          id: 'certificate-a',
          userId: _user,
          cardId: a.id,
          name: 'Certificate A fixture',
          kind: InvestmentKind.certificate,
          principalMinor: 1000000,
          returnMinor: 100025,
          startDate: start,
          firstReturnDate: due,
          maturityDate: InvestmentPlan.dateAfter(
            start,
            12,
            InvestmentTimeUnit.months,
          ),
          termLength: 12,
          breakAfterLength: 6,
          revision: '1',
        );
        final deposit = InvestmentPlan(
          id: 'deposit-b',
          userId: _user,
          cardId: b.id,
          name: 'Deposit B fixture',
          kind: InvestmentKind.deposit,
          principalMinor: 500000,
          returnMinor: 5000,
          startDate: today,
          firstReturnDate: today.add(const Duration(days: 7)),
          maturityDate: today.add(const Duration(days: 7)),
          termLength: 7,
          termUnit: InvestmentTimeUnit.days,
          breakAfterLength: 2,
          breakAfterUnit: InvestmentTimeUnit.days,
          maturityNoticeDays: 3,
          period: InvestmentPeriod.maturity,
          revision: '1',
        );
        await repo.save(_user, certificate);
        await repo.save(_user, deposit);
        expect(
          await deps.transactionRepository.getTransactions(userId: _user),
          isEmpty,
        );
        auth = AuthCubit(_Account());
        cards = CardsCubit(
          deps.detectedCardRepository,
          deps.moneyRepository,
          () => _user,
          () {},
        )..clear([a, b]);
        finance = FinanceCubit(
          deps.moneyRepository,
          () => _user,
          () => (a.last4, a.bankName),
          (_) async => [a, b],
          () {},
        )..clear(FinanceSnapshot.empty().withCard(a));
        final financeState = finance;
        investments = InvestmentsCubit(repo, () => _user, () => false, () {});
        await investments.reload();
        recurring = RecurringItemsCubit(null, () => _user, () => false, () {});
        router = GoRouter(
          initialLocation: '/dashboard',
          routes: [
            ShellRoute(
              builder: (_, _, child) => FloosyBottomNav(child: child),
              routes: [
                GoRoute(
                  path: '/dashboard',
                  builder: (_, _) => Scaffold(
                    body: SafeArea(
                      child: Column(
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
                          const InvestmentHomeSection(),
                        ],
                      ),
                    ),
                    floatingActionButton: const InvestmentQuickActionsFab(),
                  ),
                ),
              ],
            ),
            GoRoute(
              path: '/investments',
              builder: (_, state) => InvestmentsScreen(
                initialKind: state.uri.queryParameters['kind'] == 'deposit'
                    ? InvestmentKind.deposit
                    : InvestmentKind.certificate,
              ),
            ),
            GoRoute(
              path: '/items',
              builder: (_, _) => const Scaffold(body: Text('Items fixture')),
            ),
          ],
        );
        await tester.pumpWidget(
          MultiBlocProvider(
            providers: [
              BlocProvider.value(value: auth),
              BlocProvider.value(value: cards),
              BlocProvider.value(value: finance),
              BlocProvider.value(value: investments),
              BlocProvider.value(value: recurring),
            ],
            child: MaterialApp.router(
              theme: AppTheme.darkTheme,
              routerConfig: router,
              locale: const Locale('en'),
              supportedLocales: supportedLocales,
              localizationsDelegates: const [
                AppLocalizations.delegate,
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text(certificate.name), findsOneWidget);
        expect(find.text(deposit.name), findsNothing);
        await tester.tap(find.byKey(const ValueKey('expand-finance-actions')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('quick-action-myItems')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey('quick-action-investmentCertificates')),
        );
        await tester.pumpAndSettle();
        final snapshot = investments.state.value!;
        final payment = snapshot.returns.singleWhere(
          (r) => r.planId == certificate.id && !r.due.isAfter(DateTime.now()),
        );
        final confirm = find.byKey(
          ValueKey('confirm-investment-${payment.id}'),
        );
        await tester.ensureVisible(confirm);
        await tester.pumpAndSettle();
        await tester.tap(confirm);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('investment-final-confirm')),
        );
        await tester.pumpAndSettle();
        expect(
          await deps.transactionRepository.getTransactions(userId: _user),
          hasLength(1),
        );
        expect(
          await deps.moneyRepository.getMyBalanceForCard(
            _user,
            a.last4,
            bankName: a.bankName,
          ),
          100025,
        );
        expect(
          await deps.moneyRepository.getMyBalanceForCard(
            _user,
            b.last4,
            bankName: b.bankName,
          ),
          0,
        );
        router.pop();
        await tester.pumpAndSettle();
        await tester.tap(find.text('Card B'));
        await tester.pumpAndSettle();
        expect(find.text(deposit.name), findsOneWidget);
        expect(find.text(certificate.name), findsNothing);
        await tester.tap(find.byKey(const ValueKey('expand-finance-actions')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('quick-action-investmentDeposits')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('add-investment')));
        await tester.pumpAndSettle();
        Future<void> enter(String key, String value) async {
          final f = find.byKey(ValueKey(key));
          await tester.ensureVisible(f);
          await tester.pumpAndSettle();
          await tester.enterText(f, value);
        }

        await enter('investment-name', 'Created deposit fixture');
        await enter('investment-principal', '5000');
        await enter('investment-return', '20.12');
        await enter('investment-term', '7');
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        final unit = find.byKey(const ValueKey('investment-term-unit-deposit'));
        await tester.ensureVisible(unit);
        await tester.pumpAndSettle();
        await tester.tap(unit);
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find
                .byWidgetPredicate(
                  (w) =>
                      w is DropdownMenuItem<InvestmentTimeUnit> &&
                      w.value == InvestmentTimeUnit.days,
                )
                .last,
            matching: find.byType(Text),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('save-investment')));
        await tester.pumpAndSettle();
        final result = await repo.synchronize(_user, arabic: false);
        final created = result.plans.singleWhere(
          (p) => p.name == 'Created deposit fixture',
        );
        expect(created.cardId, b.id);
        expect(created.termUnit, InvestmentTimeUnit.days);
        expect(created.termLength, 7);
        expect(created.period, InvestmentPeriod.maturity);
        expect(created.returnMinor, 2012);
        expect(
          notifications.notices.any(
            (n) =>
                n.kind == InvestmentNoticeKind.breakAvailable &&
                n.payment.planId == deposit.id,
          ),
          isTrue,
        );
        expect(
          notifications.notices.any(
            (n) =>
                n.kind == InvestmentNoticeKind.maturity &&
                n.payment.planId == deposit.id,
          ),
          isTrue,
        );
        expect(
          await deps.transactionRepository.getTransactions(userId: _user),
          hasLength(1),
        );
        expect(tester.takeException(), isNull);
        debugPrint(
          'FLOOSY_INVESTMENTS_DEVICE_PASS expandable=true scoped_cards=true confirmed_income_once=true deposit_days_form=true maturity_and_break=true',
        );
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        router?.dispose();
        await auth?.close();
        await cards?.close();
        await finance?.close();
        await investments?.close();
        await recurring?.close();
        await deps.close();
        await client.dispose();
      }
    },
  );
}
