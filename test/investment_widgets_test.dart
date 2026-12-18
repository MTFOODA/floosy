import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:floosy/core/localization/app_localizations.dart';
import 'package:floosy/core/widgets/common/bottom_navigation.dart';
import 'package:floosy/domain/entities/auth_session.dart';
import 'package:floosy/domain/entities/detected_card_model.dart';
import 'package:floosy/domain/entities/investment.dart';
import 'package:floosy/domain/entities/transaction_model.dart';
import 'package:floosy/domain/repositories/auth_repository.dart';
import 'package:floosy/domain/repositories/detected_card_repository.dart';
import 'package:floosy/domain/repositories/money_repository.dart';
import 'package:floosy/domain/repositories/investment_repository.dart';
import 'package:floosy/domain/usecases/load_finances.dart';
import 'package:floosy/features/auth/presentation/cubit/auth_cubit.dart';
import 'package:floosy/features/settings/presentation/cubit/cards_cubit.dart';
import 'package:floosy/features/items/presentation/cubit/recurring_items_cubit.dart';
import 'package:floosy/features/investments/presentation/cubit/investments_cubit.dart';
import 'package:floosy/features/investments/presentation/screens/investments_screen.dart';
import 'package:floosy/features/investments/presentation/widgets/investment_editor.dart';
import 'package:floosy/features/investments/presentation/widgets/investment_home.dart';
import 'package:floosy/features/investments/presentation/widgets/investment_quick_actions_fab.dart';
import 'package:floosy/theme/app_theme.dart';
import 'support/inert_finance_cubit.dart';

class _Account extends Fake implements AccountRepository {
  @override
  AccountSession? get session => const AccountSession(AccountUser(id: 'u'));
  @override
  Stream<AccountUpdate> get changes => const Stream.empty();
}

class _Cards extends Fake implements DetectedCardRepository {}

class _Money extends Fake implements MoneyRepository {}

class _Repo extends Fake implements InvestmentRepository {
  InvestmentPlan? saved;
  InvestmentSnapshot snapshot = const InvestmentSnapshot();
  InvestmentReturnReview? returnReview;
  String? linkedId;
  int? credited;
  @override
  Future<bool> requestPermission() async => false;
  @override
  Future<void> save(String user, InvestmentPlan plan) async {
    plan.validate();
    saved = plan;
  }

  @override
  Future<InvestmentSnapshot> synchronize(
    String user, {
    required bool arabic,
  }) async => snapshot;
  @override
  Future<InvestmentReturnReview> review(String user, String id) async =>
      returnReview!;
  @override
  Future<void> confirm(
    String user,
    InvestmentReturnReview review, {
    required int amountMinor,
    String? existingTransactionId,
    bool separateDeposit = false,
    DateTime? receivedAt,
  }) async {
    linkedId = existingTransactionId;
    credited = amountMinor;
  }
}

class _Loaded extends LocalizationsDelegate<AppLocalizations> {
  final AppLocalizations value;
  const _Loaded(this.value);
  @override
  bool isSupported(Locale locale) => true;
  @override
  Future<AppLocalizations> load(Locale locale) => SynchronousFuture(value);
  @override
  bool shouldReload(_Loaded old) => false;
}

List<LocalizationsDelegate<dynamic>> _delegates(AppLocalizations l) => [
  _Loaded(l),
  GlobalMaterialLocalizations.delegate,
  GlobalWidgetsLocalizations.delegate,
  GlobalCupertinoLocalizations.delegate,
];
final _a = DetectedCard(id: 'a', userId: 'u', last4: '1234', bankName: 'CIB');
final _b = DetectedCard(id: 'b', userId: 'u', last4: '1234', bankName: 'NBE');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tzdata.initializeTimeZones();
  for (final language in ['ar', 'en']) {
    testWidgets(
      'certificate term and early redemption form saves in $language at 320px without a notification permission grant',
      (tester) async {
        tester.view.physicalSize = const Size(320, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final l = AppLocalizations(Locale(language));
        await tester.runAsync(l.load);
        final auth = AuthCubit(_Account()), repo = _Repo();
        final cards = CardsCubit(_Cards(), _Money(), () => 'u', () {})
          ..clear([_a, _b]);
        final cubit = InvestmentsCubit(
          repo,
          () => 'u',
          () => language == 'ar',
          () {},
        );
        await tester.pumpWidget(
          MultiBlocProvider(
            providers: [
              BlocProvider.value(value: auth),
              BlocProvider.value(value: cards),
              BlocProvider.value(value: cubit),
            ],
            child: MaterialApp(
              theme: AppTheme.darkTheme,
              locale: Locale(language),
              supportedLocales: supportedLocales,
              localizationsDelegates: _delegates(l),
              home: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () =>
                        showInvestmentEditor(context, cardId: _a.id),
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        Future<void> enter(String key, String value) async {
          final f = find.byKey(ValueKey(key));
          await tester.ensureVisible(f);
          await tester.enterText(f, value);
        }

        await enter('investment-name', 'Test certificate');
        await enter('investment-principal', '100000');
        await enter('investment-return', '1000.25');
        await enter('investment-term', '2');
        tester.testTextInput.hide();
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('save-investment')));
        await tester.pumpAndSettle();
        expect(repo.saved, isNull);
        await enter('investment-term', language == 'ar' ? '٨٤' : '84');
        tester.testTextInput.hide();
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text(l['investmentBreakAllowed']));
        await tester.tap(find.text(l['investmentBreakAllowed']));
        await tester.pumpAndSettle();
        await enter('investment-break-after', language == 'ar' ? '٦' : '6');
        await enter(
          'investment-maturity-notice',
          language == 'ar' ? '١٤' : '14',
        );
        tester.testTextInput.hide();
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('save-investment')));
        await tester.pumpAndSettle();
        expect(repo.saved!.termLength, 84);
        expect(repo.saved!.breakAfterLength, 6);
        expect(repo.saved!.maturityNoticeDays, 14);
        expect(repo.saved!.cardId, _a.id);
        expect(repo.saved!.returnMinor, 100025);
        expect(find.byType(InvestmentEditor), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(auth.close);
        await cubit.close();
        await cards.close();
      },
    );
  }
  testWidgets(
    'expandable FAB exposes items certificates deposits and back closes it before app exit',
    (tester) async {
      final l = AppLocalizations(const Locale('en'));
      await tester.runAsync(l.load);
      var exits = 0;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'SystemNavigator.pop') exits++;
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      final router = GoRouter(
        initialLocation: '/dashboard',
        routes: [
          ShellRoute(
            builder: (_, __, child) => FloosyBottomNav(child: child),
            routes: [
              GoRoute(
                path: '/dashboard',
                builder: (_, __) => const Scaffold(
                  body: Text('Home'),
                  floatingActionButton: InvestmentQuickActionsFab(),
                ),
              ),
            ],
          ),
          GoRoute(
            path: '/items',
            builder: (_, __) => const Scaffold(body: Text('Items route')),
          ),
          GoRoute(
            path: '/investments',
            builder: (_, state) => Scaffold(
              body: Text('Destination ${state.uri.queryParameters['kind']}'),
            ),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        MaterialApp.router(
          routerConfig: router,
          theme: AppTheme.darkTheme,
          locale: const Locale('en'),
          supportedLocales: supportedLocales,
          localizationsDelegates: _delegates(l),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('expand-finance-actions')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('quick-action-myItems')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('quick-action-investmentCertificates')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('quick-action-investmentDeposits')),
        findsOneWidget,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('quick-action-myItems')), findsNothing);
      expect(exits, 0);
      expect(find.text(l['pressBackAgainToExit']), findsNothing);
      await tester.tap(find.byKey(const ValueKey('expand-finance-actions')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('quick-action-investmentDeposits')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Destination deposit'), findsOneWidget);
      expect(exits, 0);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'horizontal investments are card scoped while existing deposit choice is required in return review',
    (tester) async {
      final l = AppLocalizations(const Locale('en'));
      await tester.runAsync(l.load);
      final repo = _Repo(), clock = DateTime.now();
      InvestmentPlan p(String id, String card) => InvestmentPlan(
        id: id,
        userId: 'u',
        cardId: card,
        name: 'Plan $id',
        kind: InvestmentKind.certificate,
        principalMinor: 1000000,
        returnMinor: 100000,
        startDate: DateTime(clock.year, 1, 1),
        firstReturnDate: DateTime(clock.year, 2, 1),
        maturityDate: DateTime(clock.year + 1, 1, 1),
        revision: 'r',
      );
      final payment = InvestmentReturn(
        id: 'return',
        planId: 'A',
        revision: 'r',
        cardId: _a.id,
        name: 'Plan A',
        due: clock.subtract(const Duration(days: 1)),
        amountMinor: 100000,
      );
      final bank = Transaction(
        id: 'bank',
        userId: 'u',
        cardId: _a.id,
        type: TransactionType.income,
        source: TransactionSource.sms,
        amountMinor: 100012,
        transactionDate: clock,
        fingerprint: 'bank',
      );
      repo.snapshot = InvestmentSnapshot(
        plans: [p('A', _a.id), p('B', _b.id)],
        returns: [payment],
      );
      repo.returnReview = InvestmentReturnReview(payment, [bank]);
      final cubit = InvestmentsCubit(repo, () => 'u', () => false, () {})
        ..clear(repo.snapshot);
      final finance = inertFinance(card: _a),
          cards = CardsCubit(_Cards(), _Money(), () => 'u', () {})
            ..clear([_a, _b]);
      final recurring = RecurringItemsCubit(
        null,
        () => 'u',
        () => false,
        () {},
      );
      Widget app(Widget child) => MultiBlocProvider(
        providers: [
          BlocProvider.value(value: cubit),
          BlocProvider.value(value: finance),
          BlocProvider.value(value: cards),
          BlocProvider.value(value: recurring),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          locale: const Locale('en'),
          supportedLocales: supportedLocales,
          localizationsDelegates: _delegates(l),
          home: child,
        ),
      );
      await tester.pumpWidget(
        app(const Scaffold(body: InvestmentHomeSection())),
      );
      await tester.pumpAndSettle();
      expect(find.text('Plan A'), findsOneWidget);
      expect(find.text('Plan B'), findsNothing);
      finance.clear(FinanceSnapshot.empty().withCard(_b));
      await tester.pumpAndSettle();
      expect(find.text('Plan B'), findsOneWidget);
      expect(find.text('Plan A'), findsNothing);
      finance.clear(FinanceSnapshot.empty().withCard(_a));
      await tester.pumpWidget(app(const InvestmentsScreen()));
      await tester.pumpAndSettle();
      final confirm = find.byKey(const ValueKey('confirm-investment-return'));
      await tester.ensureVisible(confirm);
      await tester.pumpAndSettle();
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('investment-final-confirm')));
      await tester.pumpAndSettle();
      expect(repo.credited, isNull);
      await tester.tap(find.byKey(const ValueKey('investment-deposit-source')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find
              .byWidgetPredicate(
                (w) => w is DropdownMenuItem<String> && w.value == 'bank',
              )
              .last,
          matching: find.byType(Text),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('investment-final-confirm')));
      await tester.pumpAndSettle();
      expect(repo.linkedId, 'bank');
      expect(repo.credited, 100012);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await cubit.close();
      await finance.close();
      await cards.close();
      await recurring.close();
    },
  );
}
