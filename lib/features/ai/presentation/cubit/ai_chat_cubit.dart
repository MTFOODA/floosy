import 'dart:convert';
import 'package:uuid/uuid.dart';
import '../../../../domain/repositories/assistant_history_repository.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../domain/entities/assistant_reply.dart';
import '../../../../domain/entities/assistant_language.dart';
import '../../../../domain/entities/detected_card_model.dart';
import '../../../../domain/repositories/financial_assistant_repository.dart';
import '../../../../domain/usecases/assistant_tools.dart';
import '../../../../domain/entities/generated_item_image.dart';
import '../../../../domain/repositories/assistant_image_repository.dart';

enum ChatActionStatus { pending, completed, rejected, failed }

class ChatMessage {
  final String text;
  final bool isUser;
  final AssistantOperation? action;
  final ChatActionStatus? actionStatus;
  final DetectedCard? card;
  final Map<String, dynamic>? statistics;
  final bool includeInHistory;
  final String? itemName;
  final String? itemNameAr;
  final bool? replyArabic;
  final int? itemPriceMinor;
  final GeneratedItemImage? image;
  final String? expectedImageReference;
  const ChatMessage({
    required this.text,
    required this.isUser,
    this.action,
    this.actionStatus,
    this.card,
    this.statistics,
    this.includeInHistory = true,
    this.itemName,
    this.itemNameAr,
    this.replyArabic,
    this.itemPriceMinor,
    this.image,
    this.expectedImageReference,
  });
  ChatMessage withStatus(ChatActionStatus status) => ChatMessage(
    text: text,
    isUser: isUser,
    action: action,
    actionStatus: status,
    card: card,
    statistics: statistics,
    includeInHistory: includeInHistory,
    itemName: itemName,
    itemNameAr: itemNameAr,
    replyArabic: replyArabic,
    itemPriceMinor: itemPriceMinor,
    image: image,
    expectedImageReference: expectedImageReference,
  );

  Map<String, dynamic> toHistory() => {
    'text': text,
    'is_user': isUser,
    'include_in_history': includeInHistory,
    'reply_arabic': replyArabic,
    'action': action?.toJson(),
    'status': actionStatus?.name,
    'card': card?.toJson(),
    'statistics': statistics,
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
  const FinancialChatState({
    this.messages = const [],
    this.typing = false,
    this.enabled = false,
  });
}

class AIChatCubit extends Cubit<FinancialChatState> {
  final FinancialAssistantRepository? _assistant;
  final AssistantTools _tools;
  final String? Function() _userId;
  final DetectedCard? Function() _selectedCard;
  final void Function() _onChanged;
  int _generation = 0;
  final AssistantHistoryRepository? _history;
  String _conversationId = const Uuid().v4();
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
    AssistantHistoryRepository? history,
  }) : _history = history,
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
      title: first.text.length > 80
          ? '${first.text.substring(0, 80)}…'
          : first.text,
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

  void enable() =>
      emit(FinancialChatState(messages: state.messages, enabled: true));
  void reset() {
    _generation++;
    _conversationId = const Uuid().v4();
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
      ChatMessage(text: text, isUser: true, replyArabic: arabic),
    ];
    emit(
      FinancialChatState(
        messages: List.unmodifiable(messages),
        typing: true,
        enabled: true,
      ),
    );
    Map<String, dynamic>? statistics;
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
        final operation = reply.operation;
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
        if (operation != null) await _tools.validate(user, operation, card);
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
                card: card,
                statistics: statistics,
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
      if (statistics != null) {
        showStatistics(explanationUnavailable: true);
        return;
      }
      final key = error is AssistantException ? error.reason : null;
      final reply = switch (key) {
        AssistantFailure.notConfigured =>
          arabic
              ? 'المساعد مش متاح حاليًا. جرّب لاحقًا أو تواصل مع دعم فلوسي.'
              : 'The assistant is currently unavailable. Try later or contact Floosy support.',
        AssistantFailure.rateLimited =>
          arabic
              ? 'وصلنا لحد الاستخدام المجاني مؤقتًا. جرّب كمان شوية؛ ما تمش حفظ أي إضافة.'
              : 'The free usage limit was reached. Try again later; no action was saved.',
        AssistantFailure.signedOut =>
          arabic ? 'سجّل دخولك مرة تانية علشان نكمل.' : 'Please sign in again.',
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
      FinancialChatState(enabled: true, typing: true, messages: state.messages),
    );
    var saved = false;
    try {
      await _tools.execute(
        user,
        proposal.action!,
        proposal.card,
        image: proposal.image,
        expectedImageReference: proposal.expectedImageReference,
      );
      saved = true;
      _onChanged();
    } catch (_) {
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
            ? (arabic
                  ? 'تم الحفظ. بياناتك اتحدّثت في فلوسي.'
                  : 'Saved. Your Floosy data has been updated.')
            : (arabic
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
