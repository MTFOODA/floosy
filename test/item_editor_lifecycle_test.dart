import 'support/inert_finance_cubit.dart';
import 'package:floosy/domain/entities/detected_card_model.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:floosy/core/localization/app_localizations.dart';
import 'package:floosy/domain/entities/auth_session.dart';
import 'package:floosy/domain/repositories/auth_repository.dart';
import 'package:floosy/domain/repositories/item_repository.dart';
import 'package:floosy/domain/repositories/financial_queries_repository.dart';
import 'package:floosy/domain/usecases/load_items.dart';
import 'package:floosy/features/auth/presentation/cubit/auth_cubit.dart';
import 'package:floosy/features/items/presentation/cubit/items_cubit.dart';
import 'package:floosy/features/items/presentation/cubit/recurring_items_cubit.dart';
import 'package:floosy/features/items/presentation/screens/items_screen.dart';
import 'package:floosy/features/items/presentation/widgets/item_editor_dialog.dart';
import 'package:floosy/features/items/presentation/widgets/item_occurrence_dialog.dart';
import 'package:floosy/domain/entities/recurring_item.dart';

late AppLocalizations _english;

class _Localizations extends LocalizationsDelegate<AppLocalizations> {
  const _Localizations();
  @override
  bool isSupported(Locale locale) => locale.languageCode == 'en';
  @override
  Future<AppLocalizations> load(Locale locale) => SynchronousFuture(_english);
  @override
  bool shouldReload(_Localizations old) => false;
}

Widget _app(Widget child) => MaterialApp(
  locale: const Locale('en'),
  supportedLocales: supportedLocales,
  localizationsDelegates: const [
    _Localizations(),
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  home: child,
);

class _Account implements AccountRepository {
  @override
  AccountSession? get session => const AccountSession(AccountUser(id: 'u'));
  @override
  Stream<AccountUpdate> get changes => const Stream.empty();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Items implements ItemRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('Cancellation must not persist anything');
}

class _Queries implements FinancialQueriesRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    _english = AppLocalizations(const Locale('en'));
    await _english.load();
  });
  for (final systemBack in [false, true]) {
    testWidgets(
      'leaving a focused unsaved item using ${systemBack ? 'system back' : 'toolbar back'} is safe and reopening starts empty',
      (tester) async {
        final auth = AuthCubit(_Account());
        final items = ItemsCubit(_Items(), _Queries(), () => 'u', () {});
        items.clear(const ItemsSnapshot());
        final finance = inertFinance(
          card: DetectedCard(id: 'card-a', userId: 'u', last4: '1234'),
        );
        addTearDown(finance.close);
        final recurring = RecurringItemsCubit(
          null,
          () => 'u',
          () => false,
          () {},
        );
        addTearDown(auth.close);
        addTearDown(items.close);
        addTearDown(recurring.close);
        await tester.pumpWidget(
          MultiBlocProvider(
            providers: [
              BlocProvider.value(value: auth),
              BlocProvider.value(value: items),
              BlocProvider.value(value: recurring),
              BlocProvider.value(value: finance),
            ],
            child: MaterialApp(
              key: UniqueKey(),
              locale: const Locale('en'),
              supportedLocales: supportedLocales,
              localizationsDelegates: const [
                _Localizations(),
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              home: const ItemsScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byType(FloatingActionButton));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byType(TextField).first);
        await tester.enterText(
          find.byType(TextField).first,
          'Unsaved transport',
        );
        await tester.pump();
        if (systemBack) {
          await tester.binding.handlePopRoute();
        } else {
          await tester.tap(find.byIcon(Icons.arrow_back_rounded));
        }
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(TextField), findsNothing);
        expect(items.state.value!.all, isEmpty);
        await tester.tap(find.byType(FloatingActionButton));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<TextField>(find.byType(TextField).first)
              .controller!
              .text,
          isEmpty,
        );
        expect(tester.takeException(), isNull);
        await tester.tap(find.byIcon(Icons.arrow_back_rounded));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'saving a focused new item returns its values after a safe exit transition',
    (tester) async {
      ItemEditorResult? result;
      await tester.pumpWidget(
        _app(
          Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  result = await showDialog<ItemEditorResult>(
                    context: context,
                    builder: (_) => const ItemEditorDialog(),
                  );
                },
                child: const Text('Open editor'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open editor'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byType(TextField).first);
      await tester.enterText(find.byType(TextField).first, 'Transport');
      await tester.ensureVisible(find.byType(TextField).last);
      await tester.enterText(find.byType(TextField).last, '20');
      await tester.tap(find.widgetWithText(ElevatedButton, _english['add']));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(result!.name, 'Transport');
      expect(result!.priceMinor, 2000);
      expect(find.byType(ItemEditorDialog), findsNothing);
    },
  );

  for (final save in [false, true]) {
    testWidgets(
      'extra amount dialog safely ${save ? 'confirms' : 'dismisses'} a focused field',
      (tester) async {
        ItemOccurrenceDecision? result;
        final occurrence = ItemOccurrence(
          id: 'o',
          userId: 'u',
          itemId: 'i',
          revision: 'v',
          name: 'Transport',
          currency: 'EGP',
          cardId: 'card',
          due: DateTime(2026, 12, 7),
          amountMinor: 2000,
          notificationId: 12,
          payWithCash: true,
        );
        await tester.pumpWidget(
          _app(
            Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () async {
                    result = await showDialog<ItemOccurrenceDecision>(
                      context: context,
                      builder: (_) => ItemOccurrenceDialog(
                        occurrence: occurrence,
                        addExtra: true,
                      ),
                    );
                  },
                  child: const Text('Open reminder'),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Open reminder'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), '٥');
        if (save) {
          await tester.tap(find.text('Deduct'));
        } else {
          await tester.binding.handlePopRoute();
        }
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(result, save ? (skip: false, extra: 500) : null);
        expect(find.byType(ItemOccurrenceDialog), findsNothing);
      },
    );
  }
}
