import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:floosy/core/localization/app_localizations.dart';
import 'package:floosy/core/widgets/common/keyboard_aware_padding.dart';
import 'package:floosy/domain/usecases/assistant_tools.dart';
import 'package:floosy/features/ai/presentation/cubit/ai_chat_cubit.dart';
import 'package:floosy/features/ai/presentation/screens/ai_chat_screen.dart';
import 'package:floosy/features/ai/presentation/widgets/ai_suggestions.dart';
import 'package:floosy/features/ai/presentation/mascot/floosy_mascot.dart';
import 'package:floosy/features/ai/presentation/mascot/mascot_state.dart';

class _Tools extends Fake implements AssistantTools {}

Widget _app(
  AIChatCubit chat,
  String language,
  Brightness brightness,
  AppLocalizations l,
) => BlocProvider.value(
  value: chat,
  child: MaterialApp(
    locale: Locale(language),
    supportedLocales: supportedLocales,
    theme: ThemeData(
      brightness: brightness,
      useMaterial3: true,
      fontFamily: 'Preview',
    ),
    localizationsDelegates: [
      _Loaded(l),
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    home: const TickerMode(
      enabled: false,
      child: RepaintBoundary(
        key: ValueKey('ai-capture'),
        child: AIChatScreen(),
      ),
    ),
  ),
);

class _Loaded extends LocalizationsDelegate<AppLocalizations> {
  final AppLocalizations value;
  const _Loaded(this.value);
  @override
  bool isSupported(Locale locale) => true;
  @override
  Future<AppLocalizations> load(Locale locale) async => value;
  @override
  bool shouldReload(_Loaded old) => false;
}

Future<void> _show(
  WidgetTester tester,
  AIChatCubit chat,
  String language,
  Brightness brightness,
) async {
  final l = AppLocalizations(Locale(language));
  await tester.runAsync(l.load);
  await tester.pumpWidget(_app(chat, language, brightness, l));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'keyboard relayout preserves welcome widgets, scroll, draft and composer',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      final chat = AIChatCubit(null, _Tools(), () => 'u', () => null, () {});
      await chat.enable();
      await _show(tester, chat, 'en', Brightness.dark);
      final welcome = tester.widget<AIWelcomeContent>(
        find.byType(AIWelcomeContent),
      );
      await tester.drag(
        find.byKey(const ValueKey('assistant-welcome-scroll')),
        const Offset(0, -130),
      );
      await tester.pumpAndSettle();
      final scroll = tester.state<ScrollableState>(
        find
            .descendant(
              of: find.byKey(const ValueKey('assistant-welcome-scroll')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      final offset = scroll.position.pixels;
      await tester.enterText(
        find.byType(TextField),
        'Coffee, 50 EGP, yesterday at 9:15',
      );
      tester.view.viewInsets = const FakeViewPadding(bottom: 330);
      await tester.pumpAndSettle();
      expect(
        identical(
          welcome,
          tester.widget<AIWelcomeContent>(find.byType(AIWelcomeContent)),
        ),
        isTrue,
      );
      expect(scroll.position.pixels, offset);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        contains('9:15'),
      );
      expect(
        tester.getRect(find.byType(TextField)).bottom,
        lessThanOrEqualTo(514),
      );
      expect(find.byType(FloosyMascot), findsOneWidget);
      expect(tester.takeException(), isNull);
      tester.view.viewInsets = const FakeViewPadding();
      await tester.pumpAndSettle();
      expect(scroll.position.pixels, offset);
      await tester.pumpWidget(const SizedBox.shrink());
      await chat.close();
    },
  );

  testWidgets('keyboard padding rebuilds only its shell, not form content', (
    tester,
  ) async {
    var builds = 0;
    final child = Builder(
      builder: (_) {
        builds++;
        return const SizedBox(height: 30, child: Text('Form'));
      },
    );
    final keyboard = ValueNotifier(0.0);
    await tester.pumpWidget(
      MaterialApp(
        home: ValueListenableBuilder<double>(
          valueListenable: keyboard,
          child: KeyboardAwarePadding(child: child),
          builder: (_, bottom, child) => MediaQuery(
            data: MediaQueryData(
              size: const Size(400, 800),
              viewInsets: EdgeInsets.only(bottom: bottom),
            ),
            child: child!,
          ),
        ),
      ),
    );
    final initial = builds;
    keyboard.value = 300;
    await tester.pumpAndSettle();
    expect(builds, initial);
    expect(
      tester.widget<AnimatedPadding>(find.byType(AnimatedPadding)).padding,
      const EdgeInsets.only(bottom: 300),
    );
    await tester.pumpWidget(const SizedBox.shrink());
    keyboard.dispose();
  });

  for (final language in ['ar', 'en']) {
    for (final brightness in Brightness.values) {
      for (final size in [
        const Size(320, 540),
        const Size(390, 844),
        const Size(900, 700),
      ]) {
        testWidgets('responsive welcome $language $brightness $size', (
          tester,
        ) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final chat = AIChatCubit(
            null,
            _Tools(),
            () => 'u',
            () => null,
            () {},
          );
          await chat.enable();
          await _show(tester, chat, language, brightness);
          expect(find.byType(AISuggestionCard), findsNWidgets(6));
          expect(find.byType(FloosyMascot), findsOneWidget);
          final l = AppLocalizations.s(
            tester.element(find.byType(AIChatScreen)),
          );
          await tester.ensureVisible(find.text(l['aiSuggestCompare']));
          await tester.tap(find.text(l['aiSuggestCompare']));
          await tester.pumpAndSettle();
          expect(
            chat.state.messages.where((m) => m.isUser).single.text,
            l['aiQuestionCompare'],
          );
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          await chat.close();
        });
      }
    }
  }

  testWidgets(
    'large text and native-sized keyboard keep the draft and composer visible',
    (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      tester.view.viewInsets = const FakeViewPadding(bottom: 340);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final chat = AIChatCubit(null, _Tools(), () => 'u', () => null, () {});
      await chat.enable();
      await _show(tester, chat, 'ar', Brightness.dark);
      final text = List.filled(25, 'طلب عربي طويل كامل').join(' ');
      await tester.enterText(find.byType(TextField), text);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        text,
      );
      expect(
        tester.getRect(find.byType(TextField)).bottom,
        lessThanOrEqualTo(360),
      );
      expect(find.byType(FloosyMascot), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await chat.close();
    },
  );

  testWidgets(
    'mascot keeps features inside F and reacts without rebuilding chat',
    (tester) async {
      for (final eye in FloosyMascotPainter.eyeCenters) {
        expect(
          FloosyMascotPainter.upperBar.contains(eye + const Offset(12, 15)),
          isTrue,
        );
        expect(
          FloosyMascotPainter.upperBar.contains(eye - const Offset(12, 15)),
          isTrue,
        );
      }
      expect(
        FloosyMascotPainter.middleBar.contains(FloosyMascotPainter.mouthCenter),
        isTrue,
      );
      final level = MascotAudioLevel();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FloosyMascot(
              state: MascotState.listening,
              audioLevel: level,
              semanticLabel: 'Floosy',
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.byType(FloosyMascot));
      level.update(.8);
      await tester.pump(const Duration(milliseconds: 180));
      final painter = tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((w) => w.painter)
          .whereType<FloosyMascotPainter>()
          .single;
      expect(painter.animation.reaction, greaterThan(0));
      expect(painter.audioLevel.value, .8);
      painter.animation.look(const Offset(10, -10));
      expect(painter.animation.gaze, const Offset(1, -1));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(painter.animation.clock.isAnimating, false);
      final beforeResume = painter.animation.seconds;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(painter.animation.seconds, greaterThan(beforeResume));
      await tester.pumpWidget(const SizedBox.shrink());
      level.dispose();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('capture the implemented dark welcome for visual review', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final chat = AIChatCubit(null, _Tools(), () => 'u', () => null, () {});
    await chat.enable();
    final icons = File(
      'C:/flutter/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    );
    if (icons.existsSync()) {
      await tester.runAsync(() async {
        final loader = FontLoader(
          'MaterialIcons',
        )..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())));
        await loader.load();
      });
    }
    final font = File('C:/Windows/Fonts/arial.ttf');
    if (font.existsSync()) {
      await tester.runAsync(() async {
        final loader = FontLoader('Preview')
          ..addFont(Future.value(ByteData.sublistView(font.readAsBytesSync())));
        await loader.load();
      });
    }
    await _show(tester, chat, 'en', Brightness.dark);
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('ai-capture')),
    );
    await tester.runAsync(() async {
      final snapshot = await boundary.toImage(pixelRatio: 2);
      final png = await snapshot.toByteData(format: ui.ImageByteFormat.png);
      await Directory('.diag').create(recursive: true);
      await File(
        '.diag/ai-redesign-dark.png',
      ).writeAsBytes(png!.buffer.asUint8List());
      snapshot.dispose();
    });
    await tester.pumpWidget(const SizedBox.shrink());
    await chat.close();
  });
}
