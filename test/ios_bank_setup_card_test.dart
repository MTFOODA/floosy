import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:floosy/core/localization/app_localizations.dart';
import 'package:floosy/domain/entities/imported_bank_message.dart';
import 'package:floosy/features/settings/presentation/widgets/ios_bank_setup_card.dart';

final _loaded = <String, AppLocalizations>{};

class _Localizations extends LocalizationsDelegate<AppLocalizations> {
  const _Localizations();
  @override
  bool isSupported(Locale locale) => _loaded.containsKey(locale.languageCode);
  @override
  Future<AppLocalizations> load(Locale locale) =>
      SynchronousFuture(_loaded[locale.languageCode]!);
  @override
  bool shouldReload(_Localizations old) => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final language in ['ar', 'en']) {
      final l = AppLocalizations(Locale(language));
      await l.load();
      _loaded[language] = l;
    }
  });
  for (final language in ['ar', 'en']) {
    for (final major in [17, 26, 27]) {
      testWidgets(
        'setup iOS $major fits narrow $language screen with large text',
        (tester) async {
          tester.view.physicalSize = const Size(320, 900);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          var opens = 0;
          String? clipboard;
          final messenger =
              TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
          messenger.setMockMethodCallHandler(SystemChannels.platform, (
            call,
          ) async {
            if (call.method == 'Clipboard.setData') {
              clipboard = (call.arguments as Map)['text'] as String;
            }
            return null;
          });
          addTearDown(
            () => messenger.setMockMethodCallHandler(
              SystemChannels.platform,
              null,
            ),
          );
          await tester.pumpWidget(
            MaterialApp(
              locale: Locale(language),
              supportedLocales: supportedLocales,
              localizationsDelegates: const [
                _Localizations(),
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              home: Scaffold(
                body: MediaQuery(
                  data: const MediaQueryData(
                    textScaler: TextScaler.linear(1.5),
                  ),
                  child: SingleChildScrollView(
                    child: IosBankSetupCard(
                      iosMajor: major,
                      inbox: BankMessageInbox(
                        enabled: true,
                        messages: const [],
                        filtered: 3,
                        duplicates: 2,
                        lastTestAt: DateTime(2026, 12, 11, 12),
                      ),
                      openShortcuts: () async {
                        opens++;
                      },
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final l = AppLocalizations.s(
            tester.element(find.byType(IosBankSetupCard)),
          );
          expect(
            find.textContaining('New Blank Automation'),
            major >= 27 ? findsNothing : findsOneWidget,
          );
          expect(
            find.textContaining('Floosy → Import Bank SMS'),
            findsOneWidget,
          );
          expect(
            find.textContaining('Floosy → Test Bank SMS Connection'),
            findsOneWidget,
          );
          for (final text in tester.widgetList<SelectableText>(
            find.byType(SelectableText),
          )) {
            expect(text.data, isNot(matches(RegExp(r'\{[^}]+\}'))));
          }
          expect(find.textContaining('2026-12-11 12:00'), findsOneWidget);
          await tester.ensureVisible(find.widgetWithText(ActionChip, 'EGP'));
          await tester.tap(find.widgetWithText(ActionChip, 'EGP'));
          await tester.pumpAndSettle();
          expect(clipboard, 'EGP');
          await tester.ensureVisible(find.text(l['iosSmsOpenShortcuts']));
          await tester.tap(find.text(l['iosSmsOpenShortcuts']));
          await tester.pumpAndSettle();
          expect(opens, 1);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
