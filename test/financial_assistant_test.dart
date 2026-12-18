import 'dart:async';
import 'dart:convert';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:floosy/app/composition_root.dart';
import 'package:floosy/data/local/database/app_database.dart' as db;
import 'package:floosy/data/repositories/financial_assistant_repository.dart';
import 'package:floosy/domain/entities/assistant_reply.dart';
import 'package:floosy/domain/entities/assistant_language.dart';
import 'package:floosy/domain/entities/detected_card_model.dart';
import 'package:floosy/domain/entities/transaction_model.dart';
import 'package:floosy/domain/entities/recurring_item.dart';
import 'package:floosy/domain/repositories/recurring_item_repository.dart';
import 'package:floosy/domain/repositories/financial_assistant_repository.dart';
import 'package:floosy/domain/usecases/assistant_tools.dart';
import 'package:floosy/features/ai/presentation/cubit/ai_chat_cubit.dart';
import 'package:floosy/domain/entities/generated_item_image.dart';
import 'package:floosy/domain/entities/assistant_voice_clip.dart';
import 'package:floosy/domain/repositories/assistant_history_repository.dart';
import 'dart:typed_data';
import 'package:floosy/domain/repositories/assistant_image_repository.dart';
import 'package:floosy/data/services/assistant_image_store.dart';
import 'package:floosy/data/repositories/assistant_history_repository.dart';
import 'package:floosy/features/pocket_cash/presentation/cubit/pocket_cash_cubit.dart';
import 'package:floosy/features/items/presentation/cubit/items_cubit.dart';

const _bitmap =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGPoSHMBAAKsATMwzRKFAAAAAElFTkSuQmCC';
GeneratedItemImage _image() =>
    GeneratedItemImage(base64Decode(_bitmap), 'image/png');

class _Model implements FinancialAssistantRepository, AssistantImageGenerator {
  int calls = 0;
  final imagePrompts = <String>[];
  bool? replyArabic;
  List<Map<String, dynamic>>? history;
  Map<String, dynamic>? facts;
  Future<AssistantReply> Function()? answer;
  Future<GeneratedItemImage> Function()? imageAnswer;
  @override
  Future<GeneratedItemImage> generateItemImage(String prompt) async {
    imagePrompts.add(prompt);
    return imageAnswer?.call() ?? _image();
  }

  @override
  Future<AssistantReply> reply({
    required List<Map<String, dynamic>> messages,
    required Map<String, dynamic> context,
    required bool arabic,
  }) async {
    calls++;
    replyArabic = arabic;
    history = messages;
    facts = context;
    return answer?.call() ?? const AssistantReply('Hello');
  }
}

class _Reminders extends Fake implements RecurringItemRepository {
  final rows = <RecurringItem>[];
  bool permission = true;
  @override
  Future<List<RecurringItem>> schedules() async => rows;
  @override
  Future<bool> requestPermission() async => permission;
  @override
  Future<String> deviceTimeZone() async => 'Africa/Cairo';
  @override
  Future<void> save(RecurringItem schedule) async => rows.add(schedule);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDependencies dependencies;
  late SupabaseClient client;
  late AssistantTools tools;
  late DetectedCard card;
  late _Model model;
  late AIChatCubit cubit;
  late ItemsCubit publishedItems;
  String? owner;
  var changes = 0;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    owner = 'u';
    changes = 0;
    client = SupabaseClient(
      'https://test.supabase.co',
      'test-key',
      httpClient: MockClient(
        (_) async => throw StateError('Unexpected financial HTTP'),
      ),
    );
    dependencies = AppDependencies(
      client: client,
      database: db.AppDatabase(NativeDatabase.memory()),
    );
    dependencies.currentUserId = () => owner;
    card = await dependencies.detectedCardRepository.upsertCard(
      userId: 'u',
      last4: '1234',
      bankName: 'CIB',
    );
    tools = AssistantTools(
      transactions: dependencies.transactionRepository,
      items: dependencies.itemRepository,
      money: dependencies.moneyRepository,
      queries: dependencies.queries,
      recurring: null,
      cards: dependencies.detectedCardRepository,
      currentUser: () => owner,
      imageStore: LocalAssistantImageStore(
        dependencies.privateRecords,
        dependencies.itemRepository,
      ),
    );
    model = _Model();
    publishedItems = ItemsCubit(
      dependencies.itemRepository,
      dependencies.queries,
      () => owner,
      () {},
    );
    cubit = AIChatCubit(
      model,
      tools,
      () => owner,
      () => card,
      () => changes++,
      onItemCommitted: publishedItems.applyCommittedItem,
      history: LocalAssistantHistoryRepository(dependencies.privateRecords),
    );
  });
  tearDown(() async {
    await cubit.close();
    await publishedItems.close();
    await dependencies.close();
    await client.dispose();
  });

  Future<List<Transaction>> records() =>
      dependencies.transactionRepository.getTransactions(userId: 'u');

  AssistantOperation cash({int amount = 5000}) =>
      AssistantOperation('create_transaction', {
        'type': 'cash_expense',
        'amount_minor': amount,
        'note': 'Coffee',
        'note_ar': 'قهوة',
        'date': assistantDay(DateTime.now()),
        'time': '14:35',
        'payment_source': 'none',
      });

  test(
    'voice history keeps audio encrypted separately and deletion removes its private media',
    () async {
      final history = LocalAssistantHistoryRepository(
        dependencies.privateRecords,
      );
      final bytes = Uint8List(48);
      final clip = AssistantVoiceClip(bytes, const Duration(milliseconds: 1), [
        .1,
        .4,
      ]);
      await history.save(
        'u',
        AssistantConversation(
          id: 'voice-thread',
          title: 'Voice',
          updatedAt: DateTime.now(),
          messages: [
            ChatMessage(text: 'Coffee', isUser: true, voice: clip).toHistory(),
          ],
        ),
      );
      final body = await dependencies.privateRecords.get(
        'assistant_thread_messages',
        'voice-thread',
      );
      final stored = (body!['messages'] as List).single as Map;
      expect(stored['voice'], isNull);
      expect(stored['voice_ref'], 'voice-thread/0');
      final restored = (await history.get('u', 'voice-thread'))!;
      expect(
        ChatMessage.fromHistory(restored.messages.single).voice!.bytes,
        bytes,
      );
      await history.delete('u', 'voice-thread');
      expect(
        await dependencies.privateRecords.get(
          'assistant_chat_audio',
          'voice-thread/0',
        ),
        isNull,
      );
      expect(await records(), isEmpty);
    },
  );

  test('renamed history keeps its title after later replies', () async {
    model.answer = () async => const AssistantReply('Hello', null);
    await cubit.enable();
    await cubit.send('Hello', errorText: 'error');
    await cubit.flushHistory();
    final id = cubit.conversationId;
    await cubit.renameConversation(id, 'My spending plan');
    await cubit.send('Tell me more', errorText: 'error');
    await cubit.flushHistory();
    expect((await cubit.history()).single.title, 'My spending plan');
    expect(await records(), isEmpty);
  });

  test(
    'stopping a model request cannot publish a late proposal or create an item',
    () async {
      final response = Completer<AssistantReply>();
      model.answer = () => response.future;
      await cubit.enable();
      final sending = cubit.send('Coffee', errorText: 'error');
      while (model.calls == 0) {
        await Future<void>.delayed(Duration.zero);
      }
      cubit.stopReply();
      response.complete(
        AssistantReply(
          'Review',
          AssistantOperation('create_item', {
            'name': 'Coffee',
            'name_ar': 'قهوة',
            'price_minor': 5000,
          }),
        ),
      );
      await sending;
      expect(cubit.state.typing, false);
      expect(cubit.state.messages.any((m) => m.action != null), false);
      expect(await dependencies.itemRepository.getAllItems('u'), isEmpty);
    },
  );

  test(
    'recent transaction read returns actual records without bank message or full card data',
    () async {
      await tools.execute('u', cash(), null);
      model.answer = () async =>
          AssistantReply('', AssistantOperation('recent_transactions', {}));
      await cubit.enable();
      await cubit.send('Show recent transactions', errorText: 'error');
      final row = cubit.state.messages.last.recent!.single;
      expect(row['amount_minor'], cash().arguments['amount_minor']);
      expect(row.keys, isNot(contains('raw_reference')));
      expect(row.keys, isNot(contains('card_last4')));
      expect(await records(), hasLength(1));
      expect(changes, 0);
    },
  );

  test(
    'item and image reach the visible list before the assistant announces success',
    () async {
      final generating = Completer<void>();
      final image = Completer<GeneratedItemImage>();
      model.answer = () async => AssistantReply(
        'Review',
        AssistantOperation('create_item', {
          'name': 'Breakfast',
          'name_ar': 'فطار',
          'price_minor': 7000,
        }),
      );
      model.imageAnswer = () {
        generating.complete();
        return image.future;
      };
      await cubit.enable();
      final request = cubit.send(
        'ضيف عنصر فطار بسبعين جنيه',
        errorText: 'error',
        arabic: true,
      );
      await generating.future;
      expect(cubit.state.workStage, ChatWorkStage.generatingImage);
      expect(cubit.state.typing, true);
      expect(publishedItems.state.value?.active ?? [], isEmpty);
      expect(await dependencies.itemRepository.getActiveItems('u'), isEmpty);
      image.complete(_image());
      await request;
      expect(publishedItems.state.value?.active ?? [], isEmpty);
      var visibleOnSuccess = false;
      final subscription = cubit.stream.listen((state) {
        if (!state.typing &&
            state.messages.any(
              (m) => m.actionStatus == ChatActionStatus.completed,
            )) {
          visibleOnSuccess =
              publishedItems.state.value?.active.single.imageUrl?.startsWith(
                'vault-media:',
              ) ==
              true;
        }
      });
      await cubit.confirm(cubit.state.messages.length - 1, arabic: true);
      await Future<void>.delayed(Duration.zero);
      await subscription.cancel();
      expect(visibleOnSuccess, true);
      final visible = publishedItems.state.value!.active.single;
      expect(visible.nameAr, 'فطار');
      expect(
        await dependencies.queries.resolveImage(visible.imageUrl!),
        isNotNull,
      );
      expect(cubit.state.messages.last.text, contains('أضفت العنصر'));
      expect(changes, 1);
    },
  );

  test(
    'card change asks for explicit identity despite a model-invented target',
    () async {
      model.answer = () async => AssistantReply(
        'Done',
        AssistantOperation('add_card_balance', {
          'bank_name': 'CIB',
          'card_last4': '1234',
          'amount_minor': 5000,
        }),
      );
      await cubit.enable();
      await cubit.send('Add 50 to my card', errorText: 'Error', arabic: false);
      expect(cubit.state.messages.last.action, isNull);
      expect(cubit.state.messages.last.text, contains('bank and last four'));
      expect(
        await dependencies.moneyRepository.getMyBalanceForCard(
          'u',
          '1234',
          bankName: 'CIB',
        ),
        0,
      );
      await cubit.send('CIB 1234', errorText: 'Error', arabic: false);
      expect(cubit.state.messages.last.actionStatus, ChatActionStatus.pending);
      final index = cubit.state.messages.length - 1;
      await cubit.confirm(index, arabic: false);
      await cubit.confirm(index, arabic: false);
      expect(cubit.state.messages.last.text, contains('Added 50 EGP'));
      expect(
        await dependencies.moneyRepository.getMyBalanceForCard(
          'u',
          '1234',
          bankName: 'CIB',
        ),
        5000,
      );
      await cubit.send('Add another 50', errorText: 'Error', arabic: false);
      expect(cubit.state.messages.last.action, isNull);
      expect(cubit.state.messages.last.text, contains('bank and last four'));
    },
  );

  test(
    'card proposal selects its explicit bank rather than the current selected card',
    () async {
      final target = await dependencies.detectedCardRepository.upsertCard(
        userId: 'u',
        last4: '1234',
        bankName: 'NBE',
      );
      model.answer = () async => AssistantReply(
        'Review',
        AssistantOperation('set_card_balance', {
          'bank_name': 'NBE',
          'card_last4': '1234',
          'balance_minor': 60000,
        }),
      );
      await cubit.enable();
      await cubit.send(
        'Set NBE 1234 balance to 600 EGP',
        errorText: 'Error',
        arabic: false,
      );
      expect(cubit.state.messages.last.card!.id, target.id);
      await cubit.confirm(cubit.state.messages.length - 1, arabic: false);
      expect(cubit.state.messages.last.text, contains('600 EGP'));
      expect(
        await dependencies.moneyRepository.getMyBalanceForCard(
          'u',
          '1234',
          bankName: 'NBE',
        ),
        60000,
      );
      expect(
        await dependencies.moneyRepository.getMyBalanceForCard(
          'u',
          '1234',
          bankName: 'CIB',
        ),
        0,
      );
    },
  );

  test(
    'received salary needs an explicit target and credits that card only',
    () async {
      await dependencies.detectedCardRepository.upsertCard(
        userId: 'u',
        last4: '5678',
        bankName: 'NBE',
      );
      final args = <String, dynamic>{
        'type': 'income',
        'amount_minor': 30000,
        'note': 'Salary',
        'note_ar': 'راتب',
        'date': assistantDay(DateTime.now()),
        'time': '09:15',
        'payment_source': 'selected',
      };
      model.answer = () async => AssistantReply(
        'Review',
        AssistantOperation('create_transaction', args),
      );
      await cubit.enable();
      await cubit.send(
        'Record salary 300 EGP on my card today',
        errorText: 'error',
        arabic: false,
      );
      expect(cubit.state.messages.last.action, isNull);
      expect(cubit.state.messages.last.text, contains('bank and last four'));
      args.addAll({'bank_name': 'NBE', 'card_last4': '5678'});
      await cubit.send('NBE 5678', errorText: 'error', arabic: false);
      expect(cubit.state.messages.last.actionStatus, ChatActionStatus.pending);
      await cubit.confirm(cubit.state.messages.length - 1, arabic: false);
      expect(cubit.state.messages.last.text, contains('300 EGP'));
      expect(cubit.state.messages.last.text, contains('5678'));
      expect(
        await dependencies.moneyRepository.getMyBalanceForCard(
          'u',
          '5678',
          bankName: 'NBE',
        ),
        30000,
      );
      expect(
        await dependencies.moneyRepository.getMyBalanceForCard(
          'u',
          '1234',
          bankName: 'CIB',
        ),
        0,
      );
    },
  );

  test(
    'removing an item image deletes its generated versions without touching other items',
    () async {
      final images = LocalAssistantImageStore(
        dependencies.privateRecords,
        dependencies.itemRepository,
      );
      await images.save(
        userId: 'u',
        image: _image(),
        name: 'A',
        priceMinor: 100,
      );
      final first = (await dependencies.itemRepository.getActiveItems(
        'u',
      )).single;
      await images.save(
        userId: 'u',
        image: _image(),
        itemId: first.id,
        expectedImageReference: first.imageUrl,
      );
      final updated = (await dependencies.itemRepository.getItem(first.id))!;
      await images.save(
        userId: 'u',
        image: _image(),
        name: 'B',
        priceMinor: 100,
      );
      final other = (await dependencies.itemRepository.getActiveItems(
        'u',
      )).singleWhere((i) => i.name == 'B');
      await dependencies.queries.deleteImage(userId: 'u', itemId: first.id);
      expect(await dependencies.queries.resolveImage(first.imageUrl!), isNull);
      expect(
        await dependencies.queries.resolveImage(updated.imageUrl!),
        isNull,
      );
      expect(
        await dependencies.queries.resolveImage(other.imageUrl!),
        isNotNull,
      );
    },
  );

  for (final arabic in [false, true]) {
    test(
      'missing transaction time asks a localized question and saves the supplied follow-up ($arabic)',
      () async {
        final arguments = <String, dynamic>{...cash().arguments}
          ..remove('time');
        model.answer = () async => AssistantReply(
          'Review',
          AssistantOperation('create_transaction', arguments),
        );
        await cubit.enable();
        await cubit.send(
          arabic
              ? 'سجّل مصروف قهوة كاش 50 جنيه النهارده'
              : 'Record a cash coffee expense for 50 EGP today',
          errorText: 'error',
          arabic: arabic,
        );
        expect(cubit.state.messages.last.action, isNull);
        expect(
          cubit.state.messages.last.text,
          contains(arabic ? 'الساعة كام' : 'What time'),
        );
        expect(await records(), isEmpty);
        expect(model.facts!['transaction_time_required'], true);
        expect(model.facts!['now_local'], isA<String>());
        arguments['time'] = '15:30';
        await cubit.send(
          arabic ? 'الساعة تلاتة ونص بعد الظهر' : 'At 3:30 PM',
          errorText: 'error',
          arabic: arabic,
        );
        expect(
          cubit.state.messages.last.actionStatus,
          ChatActionStatus.pending,
        );
        expect(cubit.state.messages.last.action!.arguments['time'], '15:30');
        expect(await records(), isEmpty);
        await cubit.confirm(cubit.state.messages.length - 1, arabic: arabic);
        final row = (await records()).single;
        expect(row.transactionDate.hour, 15);
        expect(row.transactionDate.minute, 30);
        expect(assistantDay(row.transactionDate), arguments['date']);
        expect(cubit.state.messages.last.text, contains('15:30'));
      },
    );
  }

  test(
    'a transaction cannot default to midnight or silently accept an invalid clock',
    () async {
      for (final time in [
        null,
        '',
        '3',
        '3 PM',
        '24:00',
        '12:60',
        '15:30Z',
        '15:30:00',
      ]) {
        final arguments = <String, dynamic>{...cash().arguments, 'time': time};
        await expectLater(
          tools.execute(
            'u',
            AssistantOperation('create_transaction', arguments),
            null,
          ),
          throwsA(isA<AssistantClarification>()),
        );
      }
      expect(await records(), isEmpty);
      await tools.execute(
        'u',
        AssistantOperation('create_transaction', {
          ...cash().arguments,
          'time': '00:00',
        }),
        null,
      );
      final row = (await records()).single;
      expect(row.transactionDate.hour, 0);
      expect(row.transactionDate.minute, 0);
    },
  );

  test(
    'history persists images and messages across restart without reviving pending writes',
    () async {
      cubit.enable();
      model.answer = () async => AssistantReply(
        'Review',
        AssistantOperation('create_item', {
          'name': 'Coffee',
          'name_ar': 'قهوة',
          'price_minor': 5000,
          'image_prompt': 'A coffee cup',
        }),
      );
      await cubit.send('Add coffee with an image', errorText: 'error');
      final firstId = cubit.conversationId;
      await cubit.flushHistory();
      await cubit.close();
      cubit = AIChatCubit(
        model,
        tools,
        () => owner,
        () => card,
        () => changes++,
        history: LocalAssistantHistoryRepository(dependencies.privateRecords),
      );
      expect((await cubit.history()).single.title, 'Add coffee with an image');
      await cubit.openConversation(firstId);
      expect(cubit.state.enabled, false);
      expect(cubit.state.messages.last.actionStatus, ChatActionStatus.rejected);
      expect(cubit.state.messages.last.image!.bytes, _image().bytes);
      cubit.enable();
      await cubit.confirm(cubit.state.messages.length - 1, arabic: false);
      expect(await dependencies.itemRepository.getActiveItems('u'), isEmpty);
      cubit.newConversation('Hello');
      model.answer = () async => const AssistantReply('Second conversation');
      await cubit.send('Another question', errorText: 'error');
      expect(await cubit.history(), hasLength(2));
      await cubit.deleteConversation(firstId, 'Hello');
      expect(await cubit.history(), hasLength(1));
      final images = await dependencies.privateRecords.list(
        'assistant_chat_images',
      );
      expect(images, isEmpty);
      expect(await records(), isEmpty);
    },
  );

  test(
    'history is isolated by account and deleting it preserves committed records',
    () async {
      cubit.enable();
      model.answer = () async => AssistantReply('Review', cash());
      await cubit.send('Record coffee', errorText: 'error');
      await cubit.confirm(cubit.state.messages.length - 1, arabic: false);
      final id = cubit.conversationId;
      await cubit.flushHistory();
      owner = 'other';
      cubit.reset();
      expect(await cubit.history(), isEmpty);
      await expectLater(
        LocalAssistantHistoryRepository(
          dependencies.privateRecords,
        ).get('u', id),
        throwsStateError,
      );
      owner = 'u';
      await cubit.deleteConversation(id, 'Hello');
      expect(await cubit.history(), isEmpty);
      expect(await records(), hasLength(1));
      expect((await records()).single.amountMinor, 5000);
    },
  );

  test(
    'chat language follows each message, not the app, and numbers keep it',
    () async {
      cubit.enable();
      await cubit.send(
        'سجل مصروف قهوة النهارده',
        errorText: 'error',
        arabic: false,
      );
      expect(model.replyArabic, isTrue);
      expect(model.facts!['app_language'], 'en');
      await cubit.send('50', errorText: 'error', arabic: false);
      expect(model.replyArabic, isTrue);
      await cubit.send(
        'Show my spending today',
        errorText: 'error',
        arabic: true,
      );
      expect(model.replyArabic, isFalse);
      expect(model.facts!['app_language'], 'ar');
      expect(
        assistantUsesArabic('Add قهوة for 50 EGP', fallback: true),
        isFalse,
      );
      expect(
        assistantUsesArabic('ضيف coffee بخمسين جنيه', fallback: false),
        isTrue,
      );
    },
  );

  test(
    'confirmed bilingual expense persists both descriptions and Arabic search works',
    () async {
      cubit.enable();
      model.answer = () async => AssistantReply('راجع المصروف', cash());
      await cubit.send('سجل مصروف قهوة', errorText: 'error', arabic: false);
      await cubit.confirm(cubit.state.messages.length - 1, arabic: false);
      final row = (await records()).single;
      expect(row.notes, 'Coffee');
      expect(row.notesAr, 'قهوة');
      expect(row.displayDescription(arabic: true), 'قهوة');
      expect(row.displayDescription(arabic: false), 'Coffee');
      expect(cubit.state.messages.last.text, startsWith('سجّلت حركة: قهوة'));
      final stats = assistantStatistics(
        [row],
        DateTime(2000),
        DateTime(2100),
        query: 'قهوة',
      );
      expect(stats['confirmed_count'], 1);
      expect((stats['top_merchants'] as List).single['label_ar'], 'قهوة');
      expect(
        row.copyWith(notesAr: null).localizedNotes(arabic: true),
        'Coffee',
      );
      final json = row.toJson();
      expect(Transaction.fromJson(json).notesAr, 'قهوة');
      final pocket = PocketCashCubit(
        dependencies.cashWalletRepository,
        () => owner,
        () {},
        transactions: dependencies.transactionRepository,
      );
      addTearDown(pocket.close);
      await pocket.reload();
      final movement = (await pocket.getMovements('u')).single;
      expect(pocket.movementDescription(movement, arabic: true), 'قهوة');
      expect(pocket.movementDescription(movement, arabic: false), 'Coffee');
    },
  );

  test(
    'ordinary item requests automatically generate images and persist both languages',
    () async {
      model.answer = () async => AssistantReply(
        'Review',
        AssistantOperation('create_item', {
          'name': 'Internet',
          'name_ar': 'إنترنت',
          'price_minor': 5000,
        }),
      );
      cubit.enable();
      await cubit.send('Add internet item', errorText: 'error', arabic: true);
      expect(model.imagePrompts, ['An illustration representing Internet']);
      expect(cubit.state.messages.last.image, isNotNull);
      expect(await dependencies.itemRepository.getActiveItems('u'), isEmpty);
      await cubit.confirm(cubit.state.messages.length - 1, arabic: true);
      final item = (await dependencies.itemRepository.getActiveItems(
        'u',
      )).single;
      expect(item.name, 'Internet');
      expect(item.nameAr, 'إنترنت');
      expect(item.imageUrl, startsWith('vault-media:'));
      expect(cubit.state.messages.last.text, contains('Added item Internet'));
    },
  );

  test(
    'automatic picture failure cannot create a pictureless item or confirmation',
    () async {
      final operation = AssistantOperation('create_item', {
        'name': 'Coffee',
        'name_ar': 'قهوة',
        'price_minor': 5000,
      });
      model.answer = () async => AssistantReply('Review', operation);
      model.imageAnswer = () async =>
          throw const AssistantException(AssistantFailure.imageUnavailable);
      await cubit.enable();
      await cubit.send(
        'Add coffee for 50 EGP',
        errorText: 'error',
        arabic: false,
      );
      expect(model.imagePrompts, ['An illustration representing Coffee']);
      expect(cubit.state.messages.last.action, isNull);
      expect(await dependencies.itemRepository.getActiveItems('u'), isEmpty);
      await expectLater(tools.execute('u', operation, card), throwsStateError);
      expect(await dependencies.itemRepository.getActiveItems('u'), isEmpty);
    },
  );

  test(
    'revising a pending automatic image creates only one item on confirmation',
    () async {
      final arguments = <String, dynamic>{
        'name': 'Coffee',
        'name_ar': 'قهوة',
        'price_minor': 5000,
      };
      model.answer = () async => AssistantReply(
        'Review',
        AssistantOperation('create_item', arguments),
      );
      await cubit.enable();
      await cubit.send(
        'Add coffee for 50 EGP',
        errorText: 'error',
        arabic: false,
      );
      final oldIndex = cubit.state.messages.length - 1;
      arguments['image_prompt'] = 'A red cup filled with coffee';
      await cubit.send(
        'Make the cup in the picture red',
        errorText: 'error',
        arabic: false,
      );
      expect(model.imagePrompts.last, 'A red cup filled with coffee');
      await cubit.confirm(oldIndex, arabic: false);
      expect(await dependencies.itemRepository.getActiveItems('u'), isEmpty);
      await cubit.confirm(cubit.state.messages.length - 1, arabic: false);
      final items = await dependencies.itemRepository.getActiveItems('u');
      expect(items, hasLength(1));
      expect(items.single.priceMinor, 5000);
      expect(items.single.imageUrl, startsWith('vault-media:'));
    },
  );

  test(
    'Arabic automatic-image receipt names the saved item and keeps Arabic Unicode',
    () async {
      model.answer = () async => AssistantReply(
        'راجع',
        AssistantOperation('create_item', {
          'name': 'Coffee',
          'name_ar': 'قهوة',
          'price_minor': 5000,
        }),
      );
      await cubit.enable();
      await cubit.send(
        'ضيف عنصر قهوة بخمسين جنيه',
        errorText: 'خطأ',
        arabic: true,
      );
      await cubit.confirm(cubit.state.messages.length - 1, arabic: true);
      expect(cubit.state.messages.last.text, startsWith('أضفت العنصر قهوة'));
      expect(cubit.state.messages.last.text, contains('مع الصورة'));
      expect(cubit.state.messages.last.text, isNot(contains('????')));
      expect(
        (await dependencies.itemRepository.getActiveItems('u')).single.imageUrl,
        startsWith('vault-media:'),
      );
    },
  );

  test(
    'no cloud call before opt-in; no write before confirmation; repeat taps save once',
    () async {
      model.answer = () async =>
          AssistantReply('Saved the expense already', cash());
      await cubit.send('coffee', errorText: 'error');
      expect(model.calls, 0);
      cubit.enable();
      await cubit.send('coffee', errorText: 'error');
      expect(await records(), isEmpty);
      expect(cubit.state.messages.last.text, contains('confirm to save'));
      expect(cubit.state.messages.last.text, isNot(contains('already')));
      final index = cubit.state.messages.length - 1;
      await Future.wait([
        cubit.confirm(index, arabic: false),
        cubit.confirm(index, arabic: false),
      ]);
      final rows = await records();
      expect(rows, hasLength(1));
      expect(rows.single.source, TransactionSource.ai_assisted);
      expect(rows.single.amountMinor, 5000);
      expect(
        await dependencies.moneyLocalDataSource.getCashBalance('u'),
        -5000,
      );
      expect(changes, 1);
      await cubit.confirm(index, arabic: false);
      expect(await records(), hasLength(1));
    },
  );

  test(
    'generated image is previewed, rejected safely, then saved atomically with a new item',
    () async {
      model.answer = () async => AssistantReply(
        'Review item and picture',
        AssistantOperation('create_item', {
          'name': 'Coffee',
          'price_minor': 5000,
          'image_prompt': 'A cup of coffee',
          'name_ar': 'قهوة',
        }),
      );
      cubit.enable();
      await cubit.send('add coffee with picture', errorText: 'error');
      expect(cubit.state.messages.last.image, isNotNull);
      expect(await dependencies.itemRepository.getActiveItems('u'), isEmpty);
      cubit.reject(cubit.state.messages.length - 1);
      expect(await dependencies.itemRepository.getActiveItems('u'), isEmpty);
      await cubit.send('add coffee with picture', errorText: 'error');
      final index = cubit.state.messages.length - 1;
      await cubit.confirm(index, arabic: false);
      final item = (await dependencies.itemRepository.getActiveItems(
        'u',
      )).single;
      expect(item.imageUrl, startsWith('vault-media:item-images/u/'));
      expect(item.nameAr, 'قهوة');
      expect(item.icon, 'coffee');
      final assignment = (await dependencies.recurringItems.schedules()).single;
      expect(assignment.itemId, item.id);
      expect(assignment.cardId, card.id);
      expect(assignment.enabled, false);
      final resolved = await dependencies.queries.resolveImage(item.imageUrl!);
      expect(resolved, 'data:image/png;base64,$_bitmap');
      expect(await records(), isEmpty);
      await cubit.confirm(index, arabic: false);
      expect(
        await dependencies.itemRepository.getActiveItems('u'),
        hasLength(1),
      );
    },
  );
  test(
    'item image and card assignment roll back together when assignment cannot be stored',
    () async {
      await dependencies.appDatabase.customStatement(
        "CREATE TRIGGER reject_item_card BEFORE INSERT ON private_records WHEN NEW.kind='recurring_items' BEGIN SELECT RAISE(ABORT, 'fixture failure'); END",
      );
      await expectLater(
        tools.execute(
          'u',
          AssistantOperation('create_item', {
            'name': 'Tea',
            'name_ar': 'شاي',
            'price_minor': 5000,
            'image_prompt': 'Tea cup',
          }),
          card,
          image: _image(),
        ),
        throwsA(anything),
      );
      expect(await dependencies.itemRepository.getActiveItems('u'), isEmpty);
      final media = await dependencies.appDatabase
          .customSelect('SELECT COUNT(*) AS n FROM private_media')
          .getSingle();
      expect(media.read<int>('n'), 0);
      expect(await records(), isEmpty);
    },
  );

  test(
    'failed image generation creates no empty item or pending confirmation',
    () async {
      model.answer = () async => AssistantReply(
        'Review',
        AssistantOperation('create_item', {
          'name': 'Coffee',
          'price_minor': 5000,
          'image_prompt': 'Coffee',
        }),
      );
      model.imageAnswer = () async =>
          throw const AssistantException(AssistantFailure.imageNotConfigured);
      cubit.enable();
      await cubit.send('add coffee image', errorText: 'error');
      expect(
        cubit.state.messages.last.text,
        contains('Image generation is currently unavailable'),
      );
      expect(cubit.state.messages.last.action, isNull);
      expect(await dependencies.itemRepository.getActiveItems('u'), isEmpty);
    },
  );

  test(
    'existing item image replacement preserves price and rejects changed previews',
    () async {
      final item = await dependencies.itemRepository.createItem(
        userId: 'u',
        name: 'Coffee',
        nameAr: null,
        priceMinor: 5000,
        currency: 'EGP',
      );
      model.answer = () async => AssistantReply(
        'Review photo',
        AssistantOperation('generate_item_image', {
          'item_id': item.id,
          'image_prompt': 'A cup of coffee',
        }),
      );
      cubit.enable();
      await cubit.send('picture for coffee', errorText: 'error');
      expect(
        (await dependencies.itemRepository.getItem(item.id))!.imageUrl,
        isNull,
      );
      await cubit.confirm(cubit.state.messages.length - 1, arabic: false);
      var saved = (await dependencies.itemRepository.getItem(item.id))!;
      expect(saved.priceMinor, 5000);
      expect(saved.imageUrl, startsWith('vault-media:'));
      final firstImage = saved.imageUrl;
      model.answer = () async => AssistantReply(
        'Review replacement',
        AssistantOperation('generate_item_image', {
          'item_id': item.id,
          'image_prompt': 'A red cup filled with coffee',
        }),
      );
      await cubit.send('Change the cup to red', errorText: 'error');
      expect(model.imagePrompts.last, 'A red cup filled with coffee');
      expect(
        (await dependencies.itemRepository.getItem(item.id))!.imageUrl,
        firstImage,
      );
      await cubit.confirm(cubit.state.messages.length - 1, arabic: false);
      saved = (await dependencies.itemRepository.getItem(item.id))!;
      expect(saved.imageUrl, isNot(firstImage));
      expect(saved.name, item.name);
      expect(saved.priceMinor, item.priceMinor);
      expect(
        await dependencies.itemRepository.getActiveItems('u'),
        hasLength(1),
      );
      await cubit.send('a different picture', errorText: 'error');
      final pending = cubit.state.messages.length - 1;
      await dependencies.itemRepository.updateItem(
        saved.copyWith(imageUrl: 'newer-photo'),
      );
      await cubit.confirm(pending, arabic: false);
      expect(
        cubit.state.messages[pending].actionStatus,
        ChatActionStatus.failed,
      );
      expect(
        (await dependencies.itemRepository.getItem(item.id))!.imageUrl,
        'newer-photo',
      );
    },
  );

  test('late image generation cannot cross an account change', () async {
    final called = Completer<void>();
    final image = Completer<GeneratedItemImage>();
    model.answer = () async => AssistantReply(
      'Review',
      AssistantOperation('create_item', {
        'name': 'Coffee',
        'price_minor': 5000,
        'image_prompt': 'Coffee',
      }),
    );
    model.imageAnswer = () {
      called.complete();
      return image.future;
    };
    cubit.enable();
    final request = cubit.send('coffee image', errorText: 'error');
    await called.future;
    owner = 'someone-else';
    cubit.reset();
    image.complete(_image());
    await request;
    expect(cubit.state.messages, isEmpty);
    owner = 'u';
    expect(await dependencies.itemRepository.getActiveItems('u'), isEmpty);
  });

  test(
    'image gateway decodes a real bitmap and never sends financial context',
    () async {
      final gateway = HostedFinancialAssistant(
        client: MockClient((request) async {
          expect(jsonDecode(request.body), {
            'mode': 'image',
            'prompt': 'Coffee cup',
          });
          expect(request.headers['Authorization'], 'Bearer session');
          return http.Response(
            jsonEncode({'image_base64': _bitmap, 'mime_type': 'image/png'}),
            200,
          );
        }),
        endpoint: Uri.parse(
          'https://test.supabase.co/functions/v1/financial-assistant',
        ),
        publishableKey: 'public',
        accessToken: () => 'session',
      );
      addTearDown(gateway.client.close);
      final image = await gateway.generateItemImage('Coffee cup');
      expect(image.mimeType, 'image/png');
      expect(image.bytes, base64Decode(_bitmap));
      expect(() => image.bytes[0] = 0, throwsUnsupportedError);
    },
  );

  test(
    'image gateway rejects malformed data and unavailable image provider',
    () async {
      for (final status in [200, 503]) {
        final gateway = HostedFinancialAssistant(
          client: MockClient(
            (request) async => http.Response(
              jsonEncode({
                'image_base64': base64Encode([1, 2, 3]),
                'mime_type': 'image/png',
              }),
              status,
            ),
          ),
          endpoint: Uri.parse(
            'https://test.supabase.co/functions/v1/financial-assistant',
          ),
          publishableKey: 'public',
          accessToken: () => 'session',
        );
        await expectLater(
          gateway.generateItemImage('Coffee'),
          throwsA(
            isA<AssistantException>().having(
              (e) => e.reason,
              'reason',
              status == 503
                  ? AssistantFailure.imageNotConfigured
                  : AssistantFailure.invalidResponse,
            ),
          ),
        );
        gateway.client.close();
      }
    },
  );

  test('rejection and a new request invalidate pending proposals', () async {
    model.answer = () async => AssistantReply('Review', cash());
    cubit.enable();
    await cubit.send('coffee', errorText: 'error');
    final first = cubit.state.messages.length - 1;
    cubit.reject(first);
    await cubit.confirm(first, arabic: false);
    await cubit.send('coffee', errorText: 'error');
    final second = cubit.state.messages.length - 1;
    await cubit.send('make it 30 instead', errorText: 'error');
    await cubit.confirm(second, arabic: false);
    expect(await records(), isEmpty);
  });

  test('late model response cannot cross an account change or reset', () async {
    final response = Completer<AssistantReply>();
    final called = Completer<void>();
    model.answer = () {
      called.complete();
      return response.future;
    };
    cubit.enable();
    final sending = cubit.send('coffee', errorText: 'error');
    await called.future;
    owner = 'other-user';
    cubit.reset();
    response.complete(AssistantReply('Old account', cash()));
    await sending;
    expect(cubit.state.messages, isEmpty);
    expect(cubit.state.enabled, isFalse);
  });

  test(
    'invalid amounts, dates, extra currency and missing payment cards cannot write',
    () async {
      for (final op in [
        cash(amount: 0),
        cash(amount: -100),
        AssistantOperation('create_transaction', {
          ...cash().arguments,
          'currency': 'USD',
        }),
        AssistantOperation('create_transaction', {
          ...cash().arguments,
          'date': '2026-02-30',
        }),
        AssistantOperation('create_transaction', {
          ...cash().arguments,
          'type': 'purchase',
        }),
      ]) {
        await expectLater(tools.execute('u', op, card), throwsFormatException);
      }
      expect(await records(), isEmpty);
    },
  );

  test(
    'item proposals save reusable items without recording spending',
    () async {
      model.answer = () async => AssistantReply(
        'Review item',
        AssistantOperation('create_item', {
          'name': 'Coffee',
          'price_minor': 3500,
        }),
      );
      cubit.enable();
      await cubit.send('add coffee item', errorText: 'error');
      expect(await dependencies.itemRepository.getActiveItems('u'), isEmpty);
      await cubit.confirm(cubit.state.messages.length - 1, arabic: false);
      expect(
        (await dependencies.itemRepository.getActiveItems(
          'u',
        )).single.priceMinor,
        3500,
      );
      expect(await records(), isEmpty);
    },
  );

  test(
    'recurring proposal needs permission, saves correct anchor and never deducts',
    () async {
      final reminders = _Reminders();
      final scheduler = AssistantTools(
        transactions: dependencies.transactionRepository,
        items: dependencies.itemRepository,
        money: dependencies.moneyRepository,
        queries: dependencies.queries,
        recurring: reminders,
        cards: dependencies.detectedCardRepository,
        currentUser: () => owner,
      );
      final item = await dependencies.itemRepository.createItem(
        userId: 'u',
        name: 'Internet',
        nameAr: null,
        priceMinor: 25000,
        currency: 'EGP',
      );
      final operation = AssistantOperation('schedule_item', {
        'item_id': item.id,
        'start_date': '2027-01-31',
        'hour': 9,
        'minute': 30,
        'repeat': 'monthly',
        'weekdays': <int>[],
        'pay_with_cash': false,
      });
      reminders.permission = false;
      await expectLater(
        scheduler.execute('u', operation, card),
        throwsStateError,
      );
      expect(reminders.rows, isEmpty);
      reminders.permission = true;
      await scheduler.execute('u', operation, card);
      expect(reminders.rows.single.startDate, DateTime(2027, 1, 31));
      expect(reminders.rows.single.timeZone, 'Africa/Cairo');
      expect(reminders.rows.single.cardId, card.id);
      expect(reminders.rows.single.payWithCash, isFalse);
      expect(await records(), isEmpty);
      await expectLater(
        scheduler.execute('u', operation, card),
        throwsFormatException,
      );
      expect(reminders.rows, hasLength(1));
    },
  );

  test(
    'mixed-currency balances are withheld rather than relabeled as EGP',
    () async {
      await dependencies.transactionRepository.createTransaction(
        transaction: Transaction(
          id: 'usd',
          userId: 'u',
          type: TransactionType.income,
          source: TransactionSource.manual,
          amountMinor: 10000,
          currency: 'USD',
          transactionDate: DateTime.now(),
          fingerprint: 'usd',
        ),
      );
      final facts = await tools.context('u', card);
      expect(facts['balances_egp_minor'], isNull);
      expect(facts['selected_card_salary_cycle'], isNull);
      expect((facts['this_month'] as Map)['totals_by_currency_minor'], {
        'USD': {'income': 10000},
      });
    },
  );

  test('merchant recurrence uses distinct dates and reports an inference', () {
    final rows = [
      for (final day in [1, 8, 15])
        Transaction(
          id: '$day',
          userId: 'u',
          type: TransactionType.purchase,
          source: TransactionSource.sms,
          amountMinor: 5000,
          merchantName: 'Coffee',
          transactionDate: DateTime(2026, 1, day),
          fingerprint: '$day',
        ),
    ];
    final stats = assistantStatistics(
      rows,
      DateTime(2026, 1),
      DateTime(2026, 2),
    );
    final recurrence = (stats['possible_recurring'] as List).single as Map;
    expect(recurrence['median_gap_days'], 7);
    expect(recurrence['inferred_only'], isTrue);
    expect(recurrence['amount_minor'], 15000);
  });

  test(
    'statistics tool is executed locally then supplied to model with visible evidence',
    () async {
      final start = DateTime(2026, 1);
      final end = DateTime(2026, 2);
      for (var i = 0; i < 250; i++) {
        await dependencies.transactionRepository.createTransaction(
          transaction: Transaction(
            id: 't$i',
            userId: 'u',
            type: TransactionType.purchase,
            source: TransactionSource.manual,
            amountMinor: 100,
            merchantName: 'Coffee',
            transactionDate: DateTime(2026, 1, 15),
            fingerprint: 'f$i',
          ),
        );
      }
      model.answer = () async => model.calls == 1
          ? AssistantReply(
              '',
              AssistantOperation('statistics', {
                'start_date': assistantDay(start),
                'end_date_exclusive': assistantDay(end),
                'query': 'Coffee',
              }),
            )
          : const AssistantReply('250 EGP in January');
      cubit.enable();
      await cubit.send('January coffee spending', errorText: 'error');
      expect(model.calls, 2);
      final stats = cubit.state.messages.last.statistics!;
      expect(stats['confirmed_count'], 250);
      expect(stats['totals_by_currency_minor'], {
        'EGP': {'purchase': 25000},
      });
      expect(model.facts!['tool_results'], hasLength(1));
      expect(jsonEncode(model.facts), isNot(contains('fingerprint')));
      expect(jsonEncode(model.facts), isNot(contains('1234')));
    },
  );

  test(
    'statistics separate ATM, refunds and currencies, exclude pending and exclusive end',
    () {
      Transaction row(
        String id,
        TransactionType type, {
        String currency = 'EGP',
        TransactionStatus status = TransactionStatus.confirmed,
        int day = 1,
      }) => Transaction(
        id: id,
        userId: 'u',
        type: type,
        source: TransactionSource.manual,
        amountMinor: 100,
        currency: currency,
        status: status,
        transactionDate: DateTime(2026, 1, day),
        merchantName: 'Shop',
        fingerprint: id,
      );
      final result = assistantStatistics(
        [
          row('a', TransactionType.purchase),
          row('b', TransactionType.cash_expense),
          row('c', TransactionType.atm_withdrawal),
          row('d', TransactionType.refund),
          row('e', TransactionType.purchase, currency: 'USD'),
          row('p', TransactionType.purchase, status: TransactionStatus.pending),
          row('end', TransactionType.purchase, day: 3),
        ],
        DateTime(2026, 1),
        DateTime(2026, 1, 3),
      );
      expect(result['confirmed_count'], 5);
      expect(result['totals_by_currency_minor'], {
        'EGP': {
          'purchase': 100,
          'cash_expense': 100,
          'atm_withdrawal': 100,
          'refund': 100,
        },
        'USD': {'purchase': 100},
      });
    },
  );

  for (final failExplanation in [false, true]) {
    test(
      'statistics evidence survives ${failExplanation ? 'a failed explanation' : 'repeated model tool requests'}',
      () async {
        final operation = AssistantOperation('statistics', {
          'start_date': '2026-01-01',
          'end_date_exclusive': '2026-02-01',
        });
        model.answer = () async {
          if (failExplanation && model.calls > 1) {
            throw const AssistantException(AssistantFailure.providerBusy);
          }
          return AssistantReply('Read statistics', operation);
        };
        cubit.enable();
        await cubit.send('Show January statistics', errorText: 'error');
        expect(model.calls, 2);
        final reply = cubit.state.messages.last;
        expect(reply.statistics!['confirmed_count'], 0);
        expect(reply.action, isNull);
        expect(
          reply.text,
          contains(
            failExplanation
                ? 'explanation is unavailable'
                : 'statistics calculated',
          ),
        );
        expect(await records(), isEmpty);
      },
    );
  }

  test(
    'gateway passes session JWT; maps quota and missing setup; rejects unknown tools',
    () async {
      final endpoint = Uri.parse(
        'https://test.supabase.co/functions/v1/financial-assistant',
      );
      for (final status in [429, 503, 401]) {
        final gateway = HostedFinancialAssistant(
          client: MockClient((r) async {
            expect(r.headers['Authorization'], 'Bearer session');
            expect(r.headers['apikey'], 'public');
            return http.Response('{}', status);
          }),
          endpoint: endpoint,
          publishableKey: 'public',
          accessToken: () => 'session',
        );
        await expectLater(
          gateway.reply(messages: [], context: {}, arabic: false),
          throwsA(
            isA<AssistantException>().having(
              (e) => e.reason,
              'reason',
              {
                429: AssistantFailure.rateLimited,
                503: AssistantFailure.notConfigured,
                401: AssistantFailure.signedOut,
              }[status],
            ),
          ),
        );
        gateway.client.close();
      }
      expect(
        () => AssistantReply.fromJson({
          'text': 'x',
          'operation': {'name': 'delete_everything', 'arguments': {}},
        }),
        throwsFormatException,
      );
    },
  );

  test(
    'provider errors remain distinguishable from a phone network failure',
    () async {
      final cases = {
        'provider_timeout': AssistantFailure.timedOut,
        'provider_busy': AssistantFailure.providerBusy,
        'provider_configuration': AssistantFailure.notConfigured,
        'invalid_response': AssistantFailure.invalidResponse,
        'response_blocked': AssistantFailure.responseBlocked,
      };
      for (final entry in cases.entries) {
        final gateway = HostedFinancialAssistant(
          client: MockClient(
            (_) async => http.Response(jsonEncode({'error': entry.key}), 502),
          ),
          endpoint: Uri.parse(
            'https://test.supabase.co/functions/v1/financial-assistant',
          ),
          publishableKey: 'public',
          accessToken: () => 'session',
        );
        await expectLater(
          gateway.reply(messages: [], context: {}, arabic: false),
          throwsA(
            isA<AssistantException>().having(
              (e) => e.reason,
              'reason',
              entry.value,
            ),
          ),
        );
        gateway.client.close();
      }
    },
  );

  test(
    'token refresh keeps a response but account or session changes discard it',
    () async {
      String jwt(String user, String session, int expires) =>
          'header.${base64Url.encode(utf8.encode(jsonEncode({'sub': user, 'session_id': session, 'exp': expires})))}.signature';
      for (final next in [
        jwt('u', 's', 2),
        jwt('other', 's', 2),
        jwt('u', 'new', 2),
      ]) {
        var token = jwt('u', 's', 1);
        final gateway = HostedFinancialAssistant(
          client: MockClient((_) async {
            token = next;
            return http.Response(
              jsonEncode({'text': 'Hello', 'operation': null}),
              200,
            );
          }),
          endpoint: Uri.parse(
            'https://test.supabase.co/functions/v1/financial-assistant',
          ),
          publishableKey: 'public',
          accessToken: () => token,
        );
        if (next == jwt('u', 's', 2)) {
          expect(
            (await gateway.reply(
              messages: [],
              context: {},
              arabic: false,
            )).text,
            'Hello',
          );
        } else {
          await expectLater(
            gateway.reply(messages: [], context: {}, arabic: false),
            throwsA(
              isA<AssistantException>().having(
                (e) => e.reason,
                'reason',
                AssistantFailure.signedOut,
              ),
            ),
          );
        }
        gateway.client.close();
      }
    },
  );
}
