import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:floosy/core/localization/app_localizations.dart';
import 'package:floosy/domain/entities/salary_plan.dart';
import 'package:floosy/features/dashboard/presentation/widgets/salary_setup_dialog.dart';
import 'package:floosy/theme/app_theme.dart';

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

void main() {
  for (final language in ['ar', 'en']) {
    testWidgets(
      'salary policy saves cross-month window and amount tolerance in $language at narrow width',
      (tester) async {
        tester.view.physicalSize = const Size(320, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final l = AppLocalizations(Locale(language));
        await tester.runAsync(l.load);
        SalaryDetectionSettings? saved;
        int? savedDay;
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.darkTheme,
            locale: Locale(language),
            supportedLocales: supportedLocales,
            localizationsDelegates: [
              _Loaded(l),
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showSalarySetupDialog(
                    context,
                    currentBalanceMinor: 100000,
                    existing: SalaryPlan(
                      monthlySalaryMinor: 200031,
                      cycleStartDay: 25,
                      startingBalanceMinor: 0,
                      autoDetectSalary: true,
                      effectiveFrom: DateTime(2026, 12, 25),
                    ),
                    onSave: (balance, salary, day, detect, detection) async {
                      saved = detection;
                      savedDay = day;
                    },
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        final mode = find.byKey(const ValueKey('salary-payment-mode'));
        await tester.ensureVisible(mode);
        await tester.tap(mode);
        await tester.pumpAndSettle();
        await tester.tap(find.text(l['salaryDateRange']).last);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('salary-end-day')), findsOneWidget);
        expect(find.byKey(const ValueKey('salary-early-days')), findsNothing);
        final tolerance = find.byKey(const ValueKey('salary-amount-tolerance'));
        await tester.ensureVisible(tolerance);
        await tester.enterText(tolerance, '-1');
        await tester.tap(find.widgetWithText(FilledButton, l['save']));
        await tester.pumpAndSettle();
        expect(saved, isNull);
        await tester.ensureVisible(tolerance);
        await tester.enterText(tolerance, language == 'ar' ? '٥' : '5');
        tester.testTextInput.hide();
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, l['save']));
        await tester.pumpAndSettle();
        expect(savedDay, 25);
        expect(saved!.paymentWindowEndDay, 5);
        expect(saved!.amountToleranceMinor, 500);
        expect(find.byType(AlertDialog), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
