import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:floosy/data/repositories/app_preferences_repository.dart';
import 'package:floosy/core/localization/app_localizations.dart';
import 'package:floosy/core/widgets/common/floosy_ai_avatar.dart';
import 'package:floosy/domain/repositories/assistant_history_repository.dart';
import 'package:floosy/domain/usecases/assistant_tools.dart';
import 'package:floosy/features/ai/presentation/cubit/ai_chat_cubit.dart';
import 'package:floosy/features/ai/presentation/screens/ai_chat_screen.dart';
import 'package:floosy/features/ai/presentation/widgets/ai_widgets.dart';
import 'package:floosy/core/services/assistant_speech_service.dart';

class _Speech implements AssistantSpeechService {
  String? language;
  void Function(String)? onText;
  void Function()? done;
  void Function(AssistantSpeechFailure)? error;
  int cancellations = 0;
  int stops = 0;
  @override
  Future<void> start({
    required String language,
    bool keepListening = false,
    required void Function(String) onText,
    required void Function() onDone,
    required void Function(AssistantSpeechFailure) onError,
  }) async {
    this.language = language;
    this.onText = onText;
    done = onDone;
    error = onError;
  }

  @override
  Future<void> stop() async {
    stops++;
    done?.call();
  }

  @override
  Future<void> cancel() async {
    cancellations++;
  }
}

class _Tools extends Fake implements AssistantTools {}

class _ProgressChat extends AIChatCubit {
  _ProgressChat() : super(null, _Tools(), () => 'u', () => null, () {});
  void showStage(ChatWorkStage stage) => emit(
    FinancialChatState(
      enabled: true,
      typing: true,
      workStage: stage,
      messages: const [ChatMessage(text: 'Coffee', isUser: true)],
    ),
  );
}

class _History implements AssistantHistoryRepository {
  final rows = <String, AssistantConversation>{};
  @override
  Future<List<AssistantConversation>> list(String userId) async =>
      rows.values.toList();
  @override
  Future<AssistantConversation?> get(String userId, String id) async =>
      rows[id];
  @override
  Future<void> save(String userId, AssistantConversation value) async {
    rows[value.id] = value;
  }

  @override
  Future<void> delete(String userId, String id) async {
    rows.remove(id);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final language in ['ar', 'en']) {
    testWidgets(
      'image preparation and saving have distinct visible progress in $language',
      (tester) async {
        tester.view.physicalSize = const Size(320, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final l = AppLocalizations(Locale(language));
        await tester.runAsync(l.load);
        final cubit = _ProgressChat();
        await tester.pumpWidget(
          BlocProvider<AIChatCubit>.value(
            value: cubit,
            child: MaterialApp(
              locale: Locale(language),
              supportedLocales: supportedLocales,
              localizationsDelegates: [
                _Translations(l),
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              home: TickerMode(enabled: false, child: AIChatScreen(speech: _Speech())),
            ),
          ),
        );
        await tester.pumpAndSettle();
        cubit.showStage(ChatWorkStage.generatingImage);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 16));
        expect(find.text(l['aiGeneratingItemImage']), findsOneWidget);
        expect(find.text(l['aiSavingChanges']), findsNothing);
        cubit.showStage(ChatWorkStage.saving);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 16));
        expect(find.text(l['aiSavingChanges']), findsOneWidget);
        expect(find.text(l['aiGeneratingItemImage']), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await cubit.close();
      },
    );
    testWidgets(
      'hold recording, slide lock, release, cancellation and header work in $language',
      (tester) async {
        tester.view.physicalSize = const Size(320, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final speech = _Speech();
        final cubit = AIChatCubit(null, _Tools(), () => 'u', () => null, () {});
        final l = AppLocalizations(Locale(language));
        await tester.runAsync(l.load);
        await cubit.enable();
        await tester.pumpWidget(
          BlocProvider.value(
            value: cubit,
            child: MaterialApp(
              locale: Locale(language),
              supportedLocales: supportedLocales,
              localizationsDelegates: [
                _Translations(l),
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              home: TickerMode(enabled: false, child: AIChatScreen(speech: speech)),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final greeting = tester.getRect(find.text(l['aiHello']));
        for (final key in [
          'aiHistory',
          'aiNewConversation',
          'aiDisableCloud',
        ]) {
          expect(
            (tester.getCenter(find.byTooltip(l[key])).dy - greeting.center.dy)
                .abs(),
            lessThan(5),
          );
        }
        expect(speech.language, isNull);
        final microphone = find.byKey(const ValueKey('assistant-voice-button'));
        await tester.tap(microphone);
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          speech.language,
          isNull,
          reason: 'A brief tap must not begin recording',
        );
        final field = find.byType(TextField);
        final micRect = tester.getRect(microphone);
        final fieldRect = tester.getRect(field);
        expect(
          language == 'ar'
              ? micRect.left >= fieldRect.right
              : micRect.right <= fieldRect.left,
          true,
        );
        Future<TestGesture> hold() async {
          final gesture = await tester.startGesture(
            tester.getCenter(microphone),
          );
          await tester.pump(const Duration(milliseconds: 600));
          await tester.pumpAndSettle();
          return gesture;
        }

        var gesture = await hold();
        expect(speech.language, language);
        speech.onText!('CIB 1234');
        await tester.pump();
        expect(tester.widget<TextField>(field).controller!.text, 'CIB 1234');
        expect(cubit.state.messages.where((m) => m.isUser), isEmpty);
        // An OS recognition segment ending must not submit a held request.
        speech.done!();
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pumpAndSettle();
        speech.onText!('add 50');
        await tester.pump();
        expect(cubit.state.messages.where((m) => m.isUser), isEmpty);
        await gesture.up();
        await tester.pumpAndSettle();
        expect(
          speech.stops,
          greaterThan(0),
          reason: 'Releasing the held microphone must stop its recognizer',
        );
        expect(
          cubit.state.messages.where((m) => m.isUser).single.text,
          'CIB 1234 add 50',
        );
        expect(tester.widget<TextField>(field).controller!.text, isEmpty);
        expect(find.text(l['aiVoiceArabic']), findsNothing);
        expect(find.text(l['aiVoiceEnglish']), findsNothing);
        gesture = await hold();
        speech.onText!('locked request');
        await gesture.moveBy(const Offset(0, -80));
        await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.lock_rounded), findsWidgets);
        expect(cubit.state.messages.where((m) => m.isUser), hasLength(1));
        final recordedText = List.generate(
          7,
          (i) =>
              '$language sentence $i with full card details and amount fifty pounds',
        ).join('\n');
        speech.onText!(recordedText);
        await tester.pumpAndSettle();
        expect(tester.getSize(field).height, greaterThan(fieldRect.height));
        expect(tester.widget<TextField>(field).controller!.text, recordedText);
        expect(tester.widget<TextField>(field).maxLines, greaterThan(1));
        expect(
          tester.widget<TextField>(field).textInputAction,
          TextInputAction.newline,
        );
        await tester.tap(find.byIcon(Icons.send_rounded));
        await tester.pumpAndSettle();
        expect(
          cubit.state.messages.where((m) => m.isUser).last.text,
          recordedText,
        );
        expect(cubit.state.messages.where((m) => m.isUser), hasLength(2));
        gesture = await hold();
        speech.onText!('discard this recording');
        await gesture.moveBy(const Offset(0, -80));
        await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip(l['cancel']));
        await tester.pumpAndSettle();
        expect(cubit.state.messages.where((m) => m.isUser), hasLength(2));
        expect(tester.widget<TextField>(field).controller!.text, isEmpty);
        gesture = await hold();
        final lateText = speech.onText!;
        final lateDone = speech.done!;
        final count = speech.cancellations;
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pumpAndSettle();
        expect(speech.cancellations, greaterThan(count));
        lateText('should be ignored');
        lateDone();
        await gesture.up();
        await tester.pumpAndSettle();
        expect(cubit.state.messages.where((m) => m.isUser), hasLength(2));
        expect(tester.widget<TextField>(field).controller!.text, isEmpty);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        gesture = await hold();
        speech.onText!('x' * 2001);
        await tester.pump();
        await gesture.up();
        await tester.pump();
        expect(find.text(l['aiVoiceTooLong']), findsOneWidget);
        expect(cubit.state.messages.where((m) => m.isUser), hasLength(2));
        ScaffoldMessenger.of(tester.element(field)).clearSnackBars();
        await tester.pumpAndSettle();
        gesture = await hold();
        speech.error!(AssistantSpeechFailure.permission);
        await tester.pump();
        await gesture.up();
        await tester.pump();
        expect(find.text(l['aiVoicePermissionDenied']), findsOneWidget);
        expect(tester.widget<TextField>(field).readOnly, false);
        await tester.pumpWidget(const SizedBox.shrink());
        await cubit.close();
        expect(tester.takeException(), isNull);
      },
    );
  }
  for (final language in ['ar', 'en']) {
    testWidgets(
      'saved consent and generic addition shortcuts work in $language',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        tester.view.physicalSize = const Size(320, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final cubit = AIChatCubit(
          null,
          _Tools(),
          () => 'u',
          () => null,
          () {},
          preferences: SharedAppPreferences(),
        );
        final l = AppLocalizations(Locale(language));
        await tester.runAsync(l.load);
        try {
          await tester.pumpWidget(
            BlocProvider.value(
              value: cubit,
              child: MaterialApp(
                locale: Locale(language),
                supportedLocales: supportedLocales,
                localizationsDelegates: [
                  _Translations(l),
                  GlobalMaterialLocalizations.delegate,
                  GlobalWidgetsLocalizations.delegate,
                  GlobalCupertinoLocalizations.delegate,
                ],
                home: const TickerMode(enabled: false, child: AIChatScreen()),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final agree = find.widgetWithText(FilledButton, l['aiEnableCloud']);
          expect(agree.hitTestable(), findsOneWidget);
          final card = find.ancestor(of: agree, matching: find.byType(Card));
          final cardBounds = tester.getRect(card);
          final buttonBounds = tester.getRect(agree);
          expect(cardBounds.contains(buttonBounds.topLeft), isTrue);
          expect(cardBounds.contains(buttonBounds.bottomRight), isTrue);
          final disabledCloud = tester.widget<Icon>(
            find.byIcon(Icons.cloud_off_outlined),
          );
          await tester.tap(agree);
          await tester.pumpAndSettle();
          expect(cubit.state.enabled, true);
          expect(agree, findsNothing);
          expect(find.byIcon(Icons.cloud_off_outlined), findsNothing);
          final enabledCloud = tester.widget<Icon>(
            find.byIcon(Icons.cloud_done_rounded),
          );
          expect(enabledCloud.color, isNot(disabledCloud.color));
          await tester.tap(find.text(l['aiQuickAddItem']));
          await tester.pumpAndSettle();
          await tester.tap(find.text(l['aiQuickAddTransaction']));
          await tester.pumpAndSettle();
          expect(
            cubit.state.messages.where((m) => m.isUser).map((m) => m.text),
            [l['aiQuickAddItem'], l['aiQuickAddTransaction']],
          );
          expect(find.textContaining('50'), findsNothing);
          final shortcuts = find.byWidgetPredicate(
            (w) => w is ListView && w.scrollDirection == Axis.horizontal,
          );
          await tester.scrollUntilVisible(
            find.text(l['aiQuickRecurring']),
            300,
            scrollable: find
                .descendant(of: shortcuts, matching: find.byType(Scrollable))
                .first,
          );
          await tester.pumpAndSettle();
          expect(find.text(l['aiQuickRecurring']), findsOneWidget);
          expect(find.text(l['aiQuickImage']), findsNothing);
          await tester.tap(find.byTooltip(l['aiDisableCloud']));
          await tester.pumpAndSettle();
          expect(cubit.state.enabled, false);
          expect(agree, findsOneWidget);
          expect(agree.hitTestable(), findsOneWidget);
          expect(find.byIcon(Icons.cloud_done_rounded), findsNothing);
          expect(find.byIcon(Icons.cloud_off_outlined), findsOneWidget);
          // The agreement action stays outside the scrolling disclosure,
          // including when the keyboard leaves a shorter viewport.
          tester.view.physicalSize = const Size(320, 540);
          await tester.pumpAndSettle();
          expect(agree.hitTestable(), findsOneWidget);
          final compactCard = tester.getRect(card);
          final compactButton = tester.getRect(agree);
          expect(compactCard.contains(compactButton.topLeft), isTrue);
          expect(compactCard.contains(compactButton.bottomRight), isTrue);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await cubit.close();
        }
      },
    );
  }
  test('Arabic history labels keep their original Unicode text', () async {
    final ar = AppLocalizations(const Locale('ar'));
    await ar.load();
    expect(ar['aiHistory'], 'سجل المحادثات');
    expect(ar['aiNewConversation'], 'محادثة جديدة');
    expect(ar['aiHistoryPrivate'], contains('المشفّرة'));
  });
  testWidgets(
    'F avatar, readable Arabic data, history reopen and new conversation work in English UI',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final history = _History();
      history.rows['saved'] = AssistantConversation(
        id: 'saved',
        title: 'Show my spending',
        updatedAt: DateTime(2026, 12, 11),
        messages: [
          const ChatMessage(text: 'Show my spending', isUser: true).toHistory(),
          const ChatMessage(
            text:
                '## ملخص المصروفات\n\n- الإجمالي: **50 جنيه**\n- القهوة: **30 جنيه**\n\n### اقتراح للتوفير\nقلل القهوة بنسبة 10%.',
            isUser: false,
          ).toHistory(),
        ],
      );
      final cubit = AIChatCubit(
        null,
        _Tools(),
        () => 'u',
        () => null,
        () {},
        history: history,
      );
      addTearDown(() async {
        if (!cubit.isClosed) await cubit.close();
      });
      final l = AppLocalizations(const Locale('en'));
      await tester.runAsync(l.load);
      await tester.pumpWidget(
        BlocProvider.value(
          value: cubit,
          child: MaterialApp(
            locale: const Locale('en'),
            supportedLocales: supportedLocales,
            localizationsDelegates: [
              _Translations(l),
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: const TickerMode(enabled: false, child: AIChatScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(FloosyAIAvatar), findsWidgets);
      expect(find.byIcon(Icons.smart_toy_rounded), findsNothing);
      await tester.tap(find.byTooltip('Conversation history'));
      await tester.pumpAndSettle();
      expect(find.text('Show my spending'), findsOneWidget);
      await tester.tap(find.text('Show my spending'));
      await tester.pumpAndSettle();
      expect(cubit.conversationId, 'saved');
      expect(cubit.state.enabled, false);
      final formatted = find.byType(AssistantReadableText).last;
      expect(Directionality.of(tester.element(formatted)), TextDirection.rtl);
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is SelectableText &&
              w.textSpan?.toPlainText() == 'ملخص المصروفات',
        ),
        findsOneWidget,
      );
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is SelectableText &&
              w.textSpan?.toPlainText().contains('**') == true,
        ),
        findsNothing,
      );
      await tester.tap(find.byTooltip('New conversation'));
      await tester.pumpAndSettle();
      expect(cubit.state.messages.where((m) => m.isUser), isEmpty);
      await tester.tap(find.byTooltip('Conversation history'));
      await tester.pumpAndSettle();
      expect(find.text('Show my spending'), findsOneWidget);
      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(find.text('Delete this conversation?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(history.rows, isEmpty);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
      expect(find.text('Your conversations will appear here.'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await cubit.flushHistory();
      await cubit.close();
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
