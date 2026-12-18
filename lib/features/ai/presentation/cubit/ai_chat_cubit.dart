import 'dart:convert';
import '../../../../domain/repositories/app_preferences_repository.dart';
import 'package:uuid/uuid.dart';
import '../../../../domain/repositories/assistant_history_repository.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../domain/entities/recurring_item.dart';
import '../../../../domain/entities/assistant_reply.dart';
import '../../../../domain/entities/assistant_language.dart';
import '../../../../domain/entities/detected_card_model.dart';
import '../../../../domain/entities/item_model.dart';
import '../../../../domain/repositories/financial_assistant_repository.dart';
import '../../../../domain/usecases/assistant_tools.dart';
import '../../../../domain/entities/generated_item_image.dart';
import '../../../../domain/repositories/assistant_image_repository.dart';
import '../../../../domain/usecases/assistant_card_tools.dart';
import '../../../../domain/entities/assistant_voice_clip.dart';
import '../../../../domain/repositories/assistant_audio_repository.dart';

enum ChatActionStatus { pending, completed, rejected, failed }

enum ChatWorkStage { thinking, generatingImage, saving }

class ChatMessage {
  final String text;
  final bool isUser;
  final AssistantOperation? action;
  final ChatActionStatus? actionStatus;
  final DetectedCard? card;
  final Map<String, dynamic>? statistics;
  final List<Map<String, dynamic>>? recent;
  final bool includeInHistory;
  final AssistantVoiceClip? voice;
  final String? itemName;
  final String? itemNameAr;
  final bool? replyArabic;
  final int? itemPriceMinor;
  final GeneratedItemImage? image;
  final String? expectedImageReference;
  final String? expectedCardSnapshot;
  const ChatMessage({
    required this.text,
    required this.isUser,
    this.action,
    this.actionStatus,
    this.card,
    this.statistics,
    this.recent,
    this.includeInHistory = true,
    this.voice,
    this.itemName,
    this.itemNameAr,
    this.replyArabic,
    this.itemPriceMinor,
    this.image,
    this.expectedImageReference,
    this.expectedCardSnapshot,
  });
  ChatMessage withStatus(ChatActionStatus status) => ChatMessage(
    text: text,
    isUser: isUser,
    action: action,
    actionStatus: status,
    card: card,
    statistics: statistics,
    recent: recent,
    includeInHistory: includeInHistory,
    voice: voice,
    itemName: itemName,
    itemNameAr: itemNameAr,
    replyArabic: replyArabic,
    itemPriceMinor: itemPriceMinor,
    image: image,
    expectedImageReference: expectedImageReference,
    expectedCardSnapshot: expectedCardSnapshot,
  );

  Map<String, dynamic> toHistory() => {
    'text': text,
    'is_user': isUser,
    'include_in_history': includeInHistory,
    if (voice != null) 'voice': voice!.toJson(),
    'reply_arabic': replyArabic,
    'action': action?.toJson(),
    'status': actionStatus?.name,
    'card': card?.toJson(),
    'statistics': statistics,
    'recent': recent,
    'item_name': itemName,
    'item_name_ar': itemNameAr,
    'item_price_minor': itemPriceMinor,
    if (image != null)
      'image': {
        'image_base64': base64Encode(image!.bytes),
        'mime_type': image!.mimeType,
      },
  };
  factory ChatMessage.fromHistory(Map<String, dynamic> json) {
    final status = ChatActionStatus.values
        .where((s) => s.name == json['status'])
        .firstOrNull;
    return ChatMessage(
      text: json['text'] as String,
      isUser: json['is_user'] == true,
      includeInHistory: json['include_in_history'] != false,
      voice: json['voice'] == null
          ? null
          : AssistantVoiceClip.fromJson(
              Map<String, dynamic>.from(json['voice'] as Map),
            ),
      replyArabic: json['reply_arabic'] as bool?,
      action: json['action'] == null
          ? null
          : AssistantOperation.fromJson(
              Map<String, dynamic>.from(json['action'] as Map),
            ),
      // Restored proposals never regain a commit button. Re-validate in a fresh turn.
      actionStatus: status == ChatActionStatus.pending
          ? ChatActionStatus.rejected
          : status,
      card: json['card'] == null
          ? null
          : DetectedCard.fromJson(
              Map<String, dynamic>.from(json['card'] as Map),
            ),
      statistics: json['statistics'] == null
          ? null
          : Map<String, dynamic>.from(json['statistics'] as Map),
      recent: (json['recent'] as List?)
          ?.map((row) => Map<String, dynamic>.from(row as Map))
          .toList(),
      itemName: json['item_name'] as String?,
      itemNameAr: json['item_name_ar'] as String?,
      itemPriceMinor: json['item_price_minor'] as int?,
      image: json['image'] == null
          ? null
          : GeneratedItemImage.fromJson(
              Map<String, dynamic>.from(json['image'] as Map),
            ),
    );
  }
}

class FinancialChatState {
  final List<ChatMessage> messages;
  final bool typing;
  final bool enabled;
  final ChatWorkStage workStage;
  final bool failed;
  const FinancialChatState({
    this.messages = const [],
    this.typing = false,
    this.enabled = false,
    this.workStage = ChatWorkStage.thinking,
    this.failed = false,
  });
}

class AIChatCubit extends Cubit<FinancialChatState> {
  final FinancialAssistantRepository? _assistant;
  final AssistantTools _tools;
  final String? Function() _userId;
  final DetectedCard? Function() _selectedCard;
  final void Function() _onChanged;
  final void Function(Item)? _onItemCommitted;
  final void Function(RecurringItem)? _onScheduleCommitted;
  int _generation = 0;
  final AssistantHistoryRepository? _history;
  final AppPreferencesRepository? _preferences;
  int _consentGeneration = 0;
  Future<void> _consentWrites = Future.value();
  String _conversationId = const Uuid().v4();
  String? _conversationTitle;
  String get conversationId => _conversationId;
  Future<void> _historyWrites = Future.value();
  Object? _historyError;
  final _historySnapshots = Expando<Map<String, dynamic>>();

  AIChatCubit(
    this._assistant,
    this._tools,
    this._userId,
    this._selectedCard,
    this._onChanged, {
    void Function(Item)? onItemCommitted,
    void Function(RecurringItem)? onScheduleCommitted,
    AssistantHistoryRepository? history,
    AppPreferencesRepository? preferences,
  }) : _onScheduleCommitted = onScheduleCommitted,
       _onItemCommitted = onItemCommitted,
       _history = history,
       _preferences = preferences,
       super(const FinancialChatState());

  @override
  void onChange(Change<FinancialChatState> change) {
    super.onChange(change);
    if (!identical(change.currentState.messages, change.nextState.messages)) {
      _saveHistory(change.nextState.messages);
    }
  }

  void _saveHistory(List<ChatMessage> messages) {
    final user = _userId();
    final first = messages.where((m) => m.isUser).firstOrNull;
    if (_history == null || user == null || first == null) return;
    final snapshot = AssistantConversation(
      id: _conversationId,
      title:
          _conversationTitle ??
          (first.text.length > 80
              ? '${first.text.substring(0, 80)}…'
              : first.text),
      updatedAt: DateTime.now(),
      messages: messages
          .map((m) => _historySnapshots[m] ??= m.toHistory())
          .toList(),
    );
    _historyWrites = _historyWrites.then((_) async {
      try {
        await _history.save(user, snapshot);
        _historyError = null;
      } catch (error) {
        if (user == _userId()) _historyError = error;
      }
    });
  }

  Future<void> flushHistory() async {
    await _historyWrites;
    if (_historyError != null) throw StateError('History could not be saved');
  }

  @override
  Future<void> close() async {
    _generation++;
    _consentGeneration++;
    await _consentWrites;
    await _historyWrites;
    return super.close();
  }

  Future<List<AssistantConversation>> history() async {
    final user = _userId();
    if (user == null || _history == null) return [];
    await flushHistory();
    return _history.list(user);
  }

  void newConversation(String greeting) {
    if (state.typing) return;
    _generation++;
    _conversationId = const Uuid().v4();
    _conversationTitle = null;
    emit(FinancialChatState(enabled: state.enabled));
    greet(greeting);
  }

  Future<void> openConversation(String id) async {
    final user = _userId();
    if (user == null || state.typing || _history == null) return;
    await flushHistory();
    final value = await _history.get(user, id);
    if (isClosed || user != _userId() || state.typing || value == null) return;
    _generation++;
    _conversationId = id;
    _conversationTitle = value.title;
    emit(
      FinancialChatState(
        enabled: state.enabled,
        messages: List.unmodifiable(
          value.messages.map(ChatMessage.fromHistory),
        ),
      ),
    );
  }

  Future<void> deleteConversation(String id, String greeting) async {
    final user = _userId();
    if (user == null || state.typing || _history == null) return;
    await flushHistory();
    await _history.delete(user, id);
    if (!isClosed && user == _userId() && _conversationId == id) {
      newConversation(greeting);
    }
  }

  /// يعيد تسمية المحادثة دون تغيير رسائلها أو أي سجل مالي.
  Future<void> renameConversation(String id, String title) async {
    final user = _userId();
    title = title.trim();
    if (user == null ||
        _history == null ||
        state.typing ||
        title.isEmpty ||
        title.length > 80) {
      return;
    }
    await flushHistory();
    final old = await _history.get(user, id);
    if (old == null || isClosed || user != _userId()) return;
    await _history.save(
      user,
      AssistantConversation(
        id: id,
        title: title,
        updatedAt: old.updatedAt,
        messages: old.messages,
      ),
    );
    if (!isClosed && user == _userId() && id == _conversationId) {
      _conversationTitle = title;
    }
  }

  /// يلغي استقبال الرد فقط؛ لا يسمح بإلغاء عملية حفظ مؤكدة في منتصفها.
  void stopReply() {
    if (!state.typing || state.workStage == ChatWorkStage.saving) return;
    _generation++;
    emit(FinancialChatState(enabled: state.enabled, messages: state.messages));
  }

  /// يعيد آخر سؤال بعد استبعاد رده؛ لا يعيد تنفيذ حفظ مؤكد.
  Future<void> regenerate({
    required String errorText,
    required bool arabic,
  }) async {
    if (state.typing || !state.enabled) return;
    final index = state.messages.lastIndexWhere((m) => m.isUser);
    if (index < 0 ||
        state.messages
            .skip(index + 1)
            .any((m) => m.actionStatus == ChatActionStatus.completed)) {
      return;
    }
    final user = state.messages[index];
    emit(
      FinancialChatState(
        enabled: true,
        messages: List.unmodifiable(state.messages.take(index)),
      ),
    );
    await send(
      user.text,
      errorText: errorText,
      arabic: arabic,
      voice: user.voice,
    );
  }

  /// تفريغ التسجيل طلب مستقل بلا صلاحية لكتابة البيانات المالية.
  Future<String> transcribe(
    AssistantVoiceClip clip, {
    required bool arabic,
  }) async {
    final user = _userId();
    final generation = _generation;
    if (user == null ||
        !state.enabled ||
        state.typing ||
        _assistant is! AssistantAudioRepository) {
      throw const AssistantException(AssistantFailure.notConfigured);
    }
    final text = await (_assistant as AssistantAudioRepository).transcribe(
      clip,
      arabic: arabic,
    );
    if (!_active(generation, user)) {
      throw const AssistantException(AssistantFailure.signedOut);
    }
    return text;
  }

  void greet(String text) {
    if (state.messages.isEmpty) {
      emit(
        FinancialChatState(
          enabled: state.enabled,
          messages: [
            ChatMessage(text: text, isUser: false, includeInHistory: false),
          ],
        ),
      );
    }
  }

  String _consentKey(String user) => 'floosy_ai_cloud_consent_v1_$user';

  Future<void> _saveConsent(String user, bool enabled) {
    final write = _consentWrites.then(
      (_) => _preferences!.write(
        _consentKey(user),
        enabled ? 'granted' : 'revoked',
      ),
    );
    // A storage failure reaches the caller but must not poison later retries.
    _consentWrites = write.catchError((Object _) {});
    return write;
  }

  Future<void> restoreConsent() async {
    final user = _userId();
    if (user == null || _preferences == null) return;
    final generation = ++_consentGeneration;
    var enabled = false;
    try {
      await _consentWrites;
      enabled = await _preferences.read(_consentKey(user)) == 'granted';
    } catch (_) {
      // A failed preference read never enables cloud requests or blocks startup.
    }
    if (isClosed || generation != _consentGeneration || user != _userId()) {
      return;
    }
    emit(FinancialChatState(messages: state.messages, enabled: enabled));
  }

  Future<void> enable() async {
    final user = _userId();
    if (user == null) return;
    final generation = ++_consentGeneration;
    if (_preferences != null) await _saveConsent(user, true);
    if (isClosed || generation != _consentGeneration || user != _userId()) {
      return;
    }
    emit(FinancialChatState(messages: state.messages, enabled: true));
  }

  Future<void> disable() async {
    final user = _userId();
    if (user == null) return;
    final generation = ++_consentGeneration;
    if (_preferences != null) await _saveConsent(user, false);
    if (isClosed || generation != _consentGeneration || user != _userId()) {
      return;
    }
    reset();
  }

  void reset() {
    _generation++;
    _consentGeneration++;
    _conversationId = const Uuid().v4();
    _conversationTitle = null;
    _historyError = null;
    emit(const FinancialChatState());
  }

  bool _active(int generation, String user) =>
      !isClosed &&
      generation == _generation &&
      user == _userId() &&
      state.enabled;

  Future<void> send(
    String text, {
    required String errorText,
    bool arabic = false,
    AssistantVoiceClip? voice,
  }) async {
    final user = _userId();
    text = text.trim();
    if (user == null || text.isEmpty || state.typing || !state.enabled) return;
    final appArabic = arabic;
    final previous = state.messages.where((m) => m.isUser).lastOrNull;
    arabic = assistantUsesArabic(
      text,
      fallback: previous?.replyArabic ?? appArabic,
    );
    final generation = ++_generation;
    final messages = [
      for (final m in state.messages)
        m.actionStatus == ChatActionStatus.pending
            ? m.withStatus(ChatActionStatus.rejected)
            : m,
      ChatMessage(text: text, isUser: true, replyArabic: arabic, voice: voice),
    ];
    emit(
      FinancialChatState(
        messages: List.unmodifiable(messages),
        typing: true,
        enabled: true,
      ),
    );
    Map<String, dynamic>? statistics;
    List<Map<String, dynamic>>? recent;
    void showRecent() => emit(
      FinancialChatState(
        enabled: true,
        messages: List.unmodifiable([
          ...state.messages,
          ChatMessage(
            isUser: false,
            recent: recent,
            text: arabic
                ? 'دي آخر معاملاتك المؤكدة المسجلة في فلوسي.'
                : 'Here are your latest confirmed transactions recorded in Floosy.',
          ),
        ]),
      ),
    );
    void showStatistics({bool explanationUnavailable = false}) {
      emit(
        FinancialChatState(
          enabled: true,
          messages: List.unmodifiable([
            ...state.messages,
            ChatMessage(
              isUser: false,
              statistics: statistics,
              text: explanationUnavailable
                  ? (arabic
                        ? 'الإحصائية اتحسبت من معاملاتك المؤكدة. الشرح مش متاح حاليًا؛ التفاصيل موجودة في البطاقة.'
                        : 'Your statistics were calculated from confirmed transactions. The explanation is unavailable; see the evidence card.')
                  : (arabic
                        ? 'دي الإحصائية المحسوبة من معاملاتك المؤكدة. التفاصيل موجودة في البطاقة.'
                        : 'Here are the statistics calculated from your confirmed transactions. See the evidence card.'),
            ),
          ]),
        ),
      );
    }

    try {
      if (text.length > 2000) throw const FormatException('Message too long');
      if (_assistant == null) {
        throw const AssistantException(AssistantFailure.notConfigured);
      }
      final card = _selectedCard();
      final context = await _tools.context(user, card);
      context['app_language'] = appArabic ? 'ar' : 'en';
      if (!_active(generation, user)) return;
      final input = <Map<String, dynamic>>[];
      var historyLength = 0;
      for (final message in messages.reversed.where(
        (m) => m.includeInHistory,
      )) {
        final content = message.action == null
            ? message.text
            : '${message.text}\n${jsonEncode(message.action!.toJson())}\nStatus: ${message.actionStatus?.name}';
        if (input.length >= 16 || historyLength + content.length > 18000) break;
        input.insert(0, {
          'role': message.isUser ? 'user' : 'assistant',
          'content': content,
        });
        historyLength += content.length;
      }
      for (var step = 0; step < 3; step++) {
        if (!_active(generation, user)) return;
        final reply = await _assistant.reply(
          messages: input,
          context: context,
          arabic: arabic,
        );
        if (!_active(generation, user)) return;
        var operation = reply.operation;
        if (operation?.name == 'recent_transactions') {
          if (operation!.arguments.isNotEmpty) {
            throw const FormatException('Invalid recent query');
          }
          if (recent != null) {
            showRecent();
            return;
          }
          recent = await _tools.recentTransactions(user);
          if (!_active(generation, user)) return;
          (context.putIfAbsent('tool_results', () => <dynamic>[]) as List).add({
            'operation': operation.toJson(),
            'result': recent,
          });
          continue;
        }
        // Every AI-created item has an image, even if the model omits its
        // description. Only the item name is used; no ledger or chat is sent.
        if (operation?.name == 'create_item' &&
            !operation!.arguments.containsKey('image_prompt') &&
            operation.arguments['name'] is String) {
          operation = AssistantOperation('create_item', {
            ...operation.arguments,
            'image_prompt':
                'An illustration representing ${operation.arguments['name']}',
          });
        }
        if (operation?.name == 'statistics') {
          if (statistics != null) {
            showStatistics();
            return;
          }
          statistics = await _tools.statistics(user, operation!.arguments);
          if (!_active(generation, user)) return;
          final results =
              context.putIfAbsent('tool_results', () => <dynamic>[]) as List;
          results.add({'operation': operation.toJson(), 'result': statistics});
          continue;
        }
        DetectedCard? targetCard = card;
        String? cardSnapshot;
        if (operation != null) {
          if (AssistantCardTools.needsIdentity(operation)) {
            targetCard = await _tools.cardTools.resolve(
              user,
              operation.arguments,
            );
            final boundary = messages.lastIndexWhere(
              (m) => !m.isUser && m.action != null,
            );
            final requestTurns = messages
                .skip(boundary + 1)
                .where((m) => m.isUser)
                .map((m) => m.text);
            _tools.cardTools.requireExplicitTarget(targetCard, requestTurns);
            cardSnapshot = await _tools.cardTools.snapshot(user, targetCard);
          }
          await _tools.validate(user, operation, targetCard);
        }
        final item =
            (operation?.name == 'schedule_item' ||
                operation?.name == 'generate_item_image')
            ? await _tools.items.getItem(
                operation!.arguments['item_id'] as String,
              )
            : null;
        GeneratedItemImage? image;
        if (operation?.arguments.containsKey('image_prompt') ?? false) {
          if (_assistant is! AssistantImageGenerator) {
            throw const AssistantException(AssistantFailure.imageNotConfigured);
          }
          emit(
            FinancialChatState(
              enabled: true,
              typing: true,
              messages: state.messages,
              workStage: ChatWorkStage.generatingImage,
            ),
          );
          image = await (_assistant as AssistantImageGenerator)
              .generateItemImage(
                operation!.arguments['image_prompt'] as String,
              );
        }
        if (!_active(generation, user)) return;
        emit(
          FinancialChatState(
            enabled: true,
            messages: List.unmodifiable([
              ...state.messages,
              ChatMessage(
                // A provider may claim completion despite its instructions.
                // Only the local commit below can announce a successful save.
                text: operation == null
                    ? reply.text
                    : (arabic
                          ? 'جهّزت لك الطلب. راجع التفاصيل واضغط تأكيد علشان يتحفظ.'
                          : 'Your request is ready. Review the details and confirm to save it.'),
                isUser: false,
                action: operation,
                actionStatus: operation == null
                    ? null
                    : ChatActionStatus.pending,
                card: targetCard,
                expectedCardSnapshot: cardSnapshot,
                statistics: statistics,
                recent: recent,
                itemName: item?.name,
                itemNameAr: item?.nameAr,
                replyArabic: arabic,
                itemPriceMinor: item?.priceMinor,
                image: image,
                expectedImageReference: item?.imageUrl,
              ),
            ]),
          ),
        );
        return;
      }
      throw const AssistantException(AssistantFailure.invalidResponse);
    } catch (error) {
      if (!_active(generation, user)) return;
      if (recent != null) {
        showRecent();
        return;
      }
      if (statistics != null) {
        showStatistics(explanationUnavailable: true);
        return;
      }
      final key = error is AssistantException ? error.reason : null;
      final reply = error is AssistantClarification
          ? error.message(arabic)
          : switch (key) {
              AssistantFailure.notConfigured =>
                arabic
                    ? 'المساعد مش متاح حاليًا. جرّب لاحقًا أو تواصل مع دعم فلوسي.'
                    : 'The assistant is currently unavailable. Try later or contact Floosy support.',
              AssistantFailure.rateLimited =>
                arabic
                    ? 'وصلنا لحد الاستخدام المجاني مؤقتًا. جرّب كمان شوية؛ ما تمش حفظ أي إضافة.'
                    : 'The free usage limit was reached. Try again later; no action was saved.',
              AssistantFailure.signedOut =>
                arabic
                    ? 'سجّل دخولك مرة تانية علشان نكمل.'
                    : 'Please sign in again.',
              AssistantFailure.imageNotConfigured =>
                arabic
                    ? 'توليد الصور مش متاح حاليًا. ما اتغيرش أي عنصر؛ تقدر تضيفه من غير صورة أو تختار صورة من المعرض.'
                    : 'Image generation is currently unavailable. No item was changed; add it without an image or choose a gallery photo.',
              AssistantFailure.timedOut =>
                arabic
                    ? 'المساعد اتأخر في الرد رغم إعادة المحاولة. جرّب بعد شوية؛ ما تمش حفظ أي إضافة.'
                    : 'The assistant took too long, even after retrying. Try shortly; no action was saved.',
              AssistantFailure.providerBusy =>
                arabic
                    ? 'خدمة الموديل مشغولة مؤقتًا رغم إعادة المحاولة. جرّب بعد شوية؛ بياناتك ما اتغيرتش.'
                    : 'The model service is temporarily busy, even after retrying. Try shortly; your data is unchanged.',
              AssistantFailure.invalidResponse =>
                arabic
                    ? 'المساعد رجّع رد غير مكتمل أو تفاصيل غير صالحة. ما تمش حفظ أي إضافة؛ وضّح الطلب وجرّب تاني.'
                    : 'The assistant returned an incomplete or invalid response. Nothing was saved; clarify the request and try again.',
              AssistantFailure.imageUnavailable =>
                arabic
                    ? 'حصلت مشكلة في توليد الصورة. العنصر ما اتحفظش؛ جرّب تاني أو اطلب إضافته من غير صورة.'
                    : 'The picture could not be generated. The item was not saved; retry or request it without a picture.',
              AssistantFailure.responseBlocked =>
                arabic
                    ? 'الموديل ما قدرش يرد على الصياغة دي. جرّب توضح الطلب بطريقة مختلفة؛ ما تمش حفظ أي إضافة.'
                    : 'The model could not answer that wording. Rephrase the request; no action was saved.',
              _ =>
                error is FormatException
                    ? (arabic
                          ? 'محتاج تفاصيل أوضح علشان أجهّز الطلب بأمان. حدّد المبلغ والتاريخ وطريقة الدفع، وللتذكير اختار عنصر موجود وبطاقة.'
                          : 'Please clarify the amount, date and payment source. Reminders need an existing item and selected card.')
                    : (arabic
                          ? 'تعذّر الاتصال بالمساعد. جرّب مرة تانية؛ ما تمش حفظ أي إضافة.'
                          : 'Could not reach the assistant. Try again; no action was saved.'),
            };
      emit(
        FinancialChatState(
          enabled: true,
          messages: List.unmodifiable([
            ...state.messages,
            ChatMessage(text: reply, isUser: false, includeInHistory: false),
          ]),
          failed: error is! AssistantClarification,
        ),
      );
    }
  }

  void reject(int index) {
    if (state.typing ||
        index < 0 ||
        index >= state.messages.length ||
        state.messages[index].actionStatus != ChatActionStatus.pending) {
      return;
    }
    final messages = [...state.messages];
    messages[index] = messages[index].withStatus(ChatActionStatus.rejected);
    emit(
      FinancialChatState(
        enabled: state.enabled,
        messages: List.unmodifiable(messages),
      ),
    );
  }

  Future<void> confirm(int index, {required bool arabic}) async {
    final user = _userId();
    if (user == null ||
        !state.enabled ||
        state.typing ||
        index < 0 ||
        index >= state.messages.length) {
      return;
    }
    final proposal = state.messages[index];
    arabic = proposal.replyArabic ?? arabic;
    if (proposal.actionStatus != ChatActionStatus.pending ||
        proposal.action == null) {
      return;
    }
    final generation = ++_generation;
    emit(
      FinancialChatState(
        enabled: true,
        typing: true,
        messages: state.messages,
        workStage: ChatWorkStage.saving,
      ),
    );
    var saved = false;
    AssistantExecutionReceipt? receipt;
    AssistantClarification? clarification;
    try {
      receipt = await _tools.execute(
        user,
        proposal.action!,
        proposal.card,
        image: proposal.image,
        expectedImageReference: proposal.expectedImageReference,
        expectedCardSnapshot: proposal.expectedCardSnapshot,
      );
      saved = true;
      if (!_active(generation, user)) return;
      final item = receipt?.committedItem;
      final schedule = receipt?.committedSchedule;
      if (schedule != null) _onScheduleCommitted?.call(schedule);
      if (item != null) _onItemCommitted?.call(item);
      _onChanged();
    } catch (error) {
      if (error is AssistantClarification) clarification = error;
      // Do not retry an uncertain commit from the same confirmation button.
    }
    if (!_active(generation, user)) return;
    final messages = [...state.messages];
    messages[index] = proposal.withStatus(
      saved ? ChatActionStatus.completed : ChatActionStatus.failed,
    );
    messages.add(
      ChatMessage(
        text: saved
            ? receipt?.message(arabic) ??
                  (arabic
                      ? 'تم الحفظ. بياناتك اتحدّثت في فلوسي.'
                      : 'Saved. Your Floosy data has been updated.')
            : clarification?.message(arabic) ??
                  (arabic
                      ? 'تعذّر إتمام الطلب. راجع بياناتك وصلاحية الإشعارات قبل ما تطلب الإضافة تاني.'
                      : 'Could not complete the request. Check your records and notification permission before trying again.'),
        isUser: false,
      ),
    );
    emit(
      FinancialChatState(enabled: true, messages: List.unmodifiable(messages)),
    );
  }
}
