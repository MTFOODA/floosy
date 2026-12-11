import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:floosy/core/localization/app_localizations.dart';
import 'package:floosy/core/widgets/common/bottom_navigation.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'back visits previous tabs, detail/dialog back stays local, double back exits only Home',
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
              for (final path in [
                '/dashboard',
                '/ai',
                '/transactions',
                '/analytics',
                '/settings',
              ])
                GoRoute(
                  path: path,
                  builder: (context, _) => Scaffold(
                    body: Column(
                      children: [
                        Text('Page $path'),
                        TextButton(
                          onPressed: () => context.push('/detail'),
                          child: const Text('Open detail'),
                        ),
                        TextButton(
                          onPressed: () => showDialog<void>(
                            context: context,
                            builder: (_) =>
                                const AlertDialog(title: Text('Dialog')),
                          ),
                          child: const Text('Open dialog'),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          GoRoute(
            path: '/detail',
            builder: (_, __) => const Scaffold(body: Text('Detail')),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        MaterialApp.router(
          routerConfig: router,
          locale: const Locale('en'),
          supportedLocales: supportedLocales,
          localizationsDelegates: [
            _Translations(l),
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tab(String label, String path) async {
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        expect(router.routeInformationProvider.value.uri.path, path);
      }

      Future<void> backTo(String path) async {
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(router.routeInformationProvider.value.uri.path, path);
        expect(exits, 0);
      }

      await tab(l['navAI'], '/ai');
      await tab(l['navTransactions'], '/transactions');
      await tab(l['navSettings'], '/settings');
      await tester.tap(find.text('Open detail'));
      await tester.pumpAndSettle();
      await backTo('/settings');
      await tester.tap(find.text('Open dialog'));
      await tester.pumpAndSettle();
      await backTo('/settings');
      expect(find.text('Dialog'), findsNothing);
      await backTo('/transactions');
      await backTo('/ai');
      await backTo('/dashboard');
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(find.text('Press back again to exit'), findsOneWidget);
      expect(exits, 0);
      await tester.pump(const Duration(seconds: 3));
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(exits, 0, reason: 'An expired first back gesture must not exit');
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(exits, 1);
      await tester.pumpWidget(const SizedBox());
    },
  );
}

class _Translations extends LocalizationsDelegate<AppLocalizations> {
  final AppLocalizations value;
  const _Translations(this.value);
  @override
  bool isSupported(Locale locale) => true;
  @override
  Future<AppLocalizations> load(Locale locale) async => value;
  @override
  bool shouldReload(_Translations old) => false;
}
