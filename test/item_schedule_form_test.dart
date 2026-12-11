import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:floosy/core/localization/app_localizations.dart';
import 'package:floosy/domain/entities/detected_card_model.dart';
import 'package:floosy/domain/entities/recurring_item.dart';
import 'package:floosy/domain/repositories/detected_card_repository.dart';
import 'package:floosy/domain/repositories/money_repository.dart';
import 'package:floosy/features/settings/presentation/cubit/cards_cubit.dart';
import 'package:floosy/features/items/presentation/widgets/item_schedule_form.dart';

class _Cards implements DetectedCardRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Money implements MoneyRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _LoadedTranslations extends LocalizationsDelegate<AppLocalizations> {
  final AppLocalizations values;
  const _LoadedTranslations(this.values);
  @override
  bool isSupported(Locale locale) => locale == values.locale;
  @override
  Future<AppLocalizations> load(Locale locale) => SynchronousFuture(values);
  @override
  bool shouldReload(_LoadedTranslations old) => values != old.values;
}

void main() {
  for (final language in ['ar', 'en']) {
    testWidgets(
      'recurrence form fits a narrow phone with large $language text and edits weekdays',
      (tester) async {
        tester.view.physicalSize = const Size(360, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        // Asset I/O can finish after pumpAndSettle under parallel suite load.
        final translations = AppLocalizations(Locale(language));
        await tester.runAsync(translations.load);
        final cards = CardsCubit(_Cards(), _Money(), () => 'u', () {});
        cards.clear([
          DetectedCard(
            id: 'card',
            userId: 'u',
            last4: '1234',
            bankName: 'البنك المصري للتنمية والاستثمار والتمويل',
          ),
        ]);
        addTearDown(cards.close);
        final draft = ItemScheduleDraft(
          RecurringItem(
            itemId: 'item',
            revision: 'v',
            timeZone: 'Africa/Cairo',
            cardId: 'card',
            startDate: DateTime(2026, 12, 7),
            hour: 8,
            minute: 0,
          ),
        );
        await tester.pumpWidget(
          BlocProvider.value(
            value: cards,
            child: MaterialApp(
              locale: Locale(language),
              supportedLocales: supportedLocales,
              localizationsDelegates: [
                _LoadedTranslations(translations),
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: const TextScaler.linear(1.4)),
                child: child!,
              ),
              home: Scaffold(
                body: SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: ItemScheduleForm(draft: draft),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final day = find.text(language == 'ar' ? 'الإثنين' : 'Mon');
        await tester.tap(day);
        await tester.pumpAndSettle();
        expect(draft.weekdays.contains(1), isFalse);
        await tester.drag(
          find.byType(SingleChildScrollView).first,
          const Offset(0, -500),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(draft.valid, isTrue);
        await tester.ensureVisible(find.byType(SwitchListTile));
        await tester.tap(find.byType(SwitchListTile));
        await tester.pumpAndSettle();
        expect(draft.enabled, isFalse);
        expect(
          find.byType(DropdownButtonFormField<ItemRepeat>),
          findsOneWidget,
        );
        expect(
          find
              .byType(AbsorbPointer)
              .evaluate()
              .any((element) => (element.widget as AbsorbPointer).absorbing),
          isTrue,
        );
        final selectedDays = {...draft.weekdays};
        await tester.ensureVisible(day);
        await tester.tap(day, warnIfMissed: false);
        await tester.pumpAndSettle();
        expect(draft.weekdays, selectedDays);
        await tester.ensureVisible(find.byType(SwitchListTile));
        await tester.tap(find.byType(SwitchListTile));
        await tester.pumpAndSettle();
        expect(draft.enabled, isTrue);
        expect(draft.weekdays, selectedDays);
      },
    );
  }
}
