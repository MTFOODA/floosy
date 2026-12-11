import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:floosy/core/localization/app_localizations.dart';
import 'package:floosy/core/widgets/common/floosy_ai_avatar.dart';
import 'package:floosy/domain/repositories/assistant_history_repository.dart';
import 'package:floosy/domain/usecases/assistant_tools.dart';
import 'package:floosy/features/ai/presentation/cubit/ai_chat_cubit.dart';
import 'package:floosy/features/ai/presentation/screens/ai_chat_screen.dart';
import 'package:floosy/features/ai/presentation/widgets/ai_widgets.dart';

class _Tools extends Fake implements AssistantTools {}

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
            home: const AIChatScreen(),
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
      await tester.tap(find.byTooltip('Delete'));
      await tester.pumpAndSettle();
      expect(find.text('Delete this conversation?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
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
