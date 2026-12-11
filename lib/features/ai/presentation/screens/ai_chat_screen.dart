import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import '../../../../core/widgets/common/floosy_ai_avatar.dart';
import '../../../../domain/repositories/assistant_history_repository.dart';
import 'package:floosy/features/ai/presentation/cubit/ai_chat_cubit.dart';
import '../../../../core/localization/app_localizations.dart';
import '../../../../core/theme/app_design_system.dart';
import '../widgets/ai_widgets.dart';
import '../widgets/assistant_cards.dart';

class AIChatScreen extends StatefulWidget {
  const AIChatScreen({super.key});

  @override
  State<AIChatScreen> createState() => _AIChatScreenState();
}

class _AIChatScreenState extends State<AIChatScreen> {
  final _inputController = TextEditingController();
  final _chatScroll = ScrollController();
  int _lastMessageCount = 0;
  bool _lastTyping = false;
  String? _lastConversationId;
  List<ChatMessage> get _messages => context.read<AIChatCubit>().state.messages;
  bool get _isTyping => context.read<AIChatCubit>().state.typing;

  List<String> get _suggestions => [
    AppLocalizations.s(context)['aiQuickPlan'],
    AppLocalizations.s(context)['aiQuickWithdrawals'],
    AppLocalizations.s(context)['aiQuickMonth'],
    AppLocalizations.s(context)['aiQuickBalances'],
    AppLocalizations.s(context)['aiQuickAddTransaction'],
    AppLocalizations.s(context)['aiQuickAddItem'],
    AppLocalizations.s(context)['aiQuickRecurring'],
    AppLocalizations.s(context)['aiQuickImage'],
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final l = AppLocalizations.s(context);
      context.read<AIChatCubit>().greet(l['aiWelcome']);
    });
  }

  @override
  void dispose() {
    _inputController.dispose();
    _chatScroll.dispose();
    super.dispose();
  }

  Future<void> _sendMessage(String text) async {
    final cubit = context.read<AIChatCubit>();
    if (!cubit.state.enabled || cubit.state.typing || text.trim().isEmpty) {
      return;
    }
    _inputController.clear();
    await cubit.send(
      text,
      errorText: AppLocalizations.s(context)['aiError'],
      arabic: AppLocalizations.s(context).isArabic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AIChatCubit>().state;
    final conversationId = context.read<AIChatCubit>().conversationId;
    if (_lastConversationId != conversationId ||
        _lastMessageCount != state.messages.length ||
        _lastTyping != state.typing) {
      _lastMessageCount = state.messages.length;
      _lastConversationId = conversationId;
      _lastTyping = state.typing;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _chatScroll.hasClients) _chatScroll.jumpTo(0);
      });
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxHeight < 540;
        return Scaffold(
          backgroundColor: context.fc.background,
          body: SafeArea(
            child: Padding(
              padding: FloosyDesign.horizontalPadding(
                context,
              ).copyWith(top: 16),
              child: Column(
                children: [
                  _buildHeader(compact: compact),
                  const SizedBox(height: 20),
                  Expanded(
                    child: Column(
                      children: [
                        if (!state.enabled)
                          Flexible(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxHeight: 170),
                              child: SingleChildScrollView(
                                child: _buildConsent(),
                              ),
                            ),
                          ),
                        Expanded(child: _buildChatArea()),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (!compact) _buildSuggestions(),
                  const SizedBox(height: 12),
                  _buildInput(),
                  const SizedBox(height: 16),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _showHistory() async {
    final cubit = context.read<AIChatCubit>();
    final l = AppLocalizations.s(context);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, update) {
          return SafeArea(
            child: SizedBox(
              height: MediaQuery.sizeOf(sheetContext).height * .72,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 8,
                    ),
                    child: Text(
                      l['aiHistory'],
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Text(
                      l['aiHistoryPrivate'],
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: FilledButton.icon(
                      icon: const Icon(Icons.add_comment_outlined),
                      label: Text(l['aiNewConversation']),
                      onPressed: () {
                        cubit.newConversation(l['aiWelcome']);
                        Navigator.pop(sheetContext);
                      },
                    ),
                  ),
                  Expanded(
                    child: FutureBuilder<List<AssistantConversation>>(
                      future: cubit.history(),
                      builder: (_, snapshot) {
                        if (snapshot.hasError) {
                          return Center(child: Text(l['aiHistoryError']));
                        }
                        if (!snapshot.hasData) {
                          return const Center(
                            child: CircularProgressIndicator(),
                          );
                        }
                        final rows = snapshot.data!;
                        if (rows.isEmpty) {
                          return Center(child: Text(l['aiHistoryEmpty']));
                        }
                        return ListView.builder(
                          itemCount: rows.length,
                          itemBuilder: (_, i) {
                            final row = rows[i];
                            return ListTile(
                              leading: const FloosyAIAvatar(size: 34),
                              selected: row.id == cubit.conversationId,
                              title: Text(
                                row.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                DateFormat.yMMMd(
                                  l.locale.languageCode,
                                ).add_jm().format(row.updatedAt.toLocal()),
                              ),
                              onTap: () async {
                                try {
                                  await cubit.openConversation(row.id);
                                  if (sheetContext.mounted) {
                                    Navigator.pop(sheetContext);
                                  }
                                } catch (_) {
                                  if (mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(l['aiHistoryError']),
                                      ),
                                    );
                                  }
                                }
                              },
                              trailing: IconButton(
                                tooltip: l['delete'],
                                icon: const Icon(Icons.delete_outline),
                                onPressed: () async {
                                  final remove = await showDialog<bool>(
                                    context: sheetContext,
                                    builder: (dialogContext) => AlertDialog(
                                      title: Text(l['aiDeleteConversation']),
                                      content: Text(
                                        l['aiDeleteConversationNotice'],
                                      ),
                                      actions: [
                                        TextButton(
                                          onPressed: () => Navigator.pop(
                                            dialogContext,
                                            false,
                                          ),
                                          child: Text(l['cancel']),
                                        ),
                                        FilledButton(
                                          onPressed: () => Navigator.pop(
                                            dialogContext,
                                            true,
                                          ),
                                          child: Text(l['delete']),
                                        ),
                                      ],
                                    ),
                                  );
                                  if (remove != true) return;
                                  try {
                                    await cubit.deleteConversation(
                                      row.id,
                                      l['aiWelcome'],
                                    );
                                    if (sheetContext.mounted) update(() {});
                                  } catch (_) {
                                    if (mounted) {
                                      ScaffoldMessenger.of(
                                        context,
                                      ).showSnackBar(
                                        SnackBar(
                                          content: Text(l['aiHistoryError']),
                                        ),
                                      );
                                    }
                                  }
                                },
                              ),
                            );
                          },
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildHeader({required bool compact}) {
    final l = AppLocalizations.s(context);
    return Column(
      children: [
        Row(
          children: [
            const FloosyAIAvatar(size: 44),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l['aiHello'],
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                      color: context.fc.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  if (!compact)
                    Text(
                      l['aiHelp'],
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.4,
                        color: context.fc.textSecondary,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: FloosyDesign.positive.withValues(alpha: .15),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                l['aiCloudModel'],
                style: const TextStyle(
                  fontSize: 12,
                  color: FloosyDesign.positive,
                ),
              ),
            ),
            const Spacer(),
            IconButton(
              tooltip: l['aiHistory'],
              icon: const Icon(Icons.history_rounded),
              onPressed: _isTyping ? null : _showHistory,
            ),
            IconButton(
              tooltip: l['aiNewConversation'],
              icon: const Icon(Icons.add_comment_outlined),
              onPressed: _isTyping
                  ? null
                  : () => context.read<AIChatCubit>().newConversation(
                      l['aiWelcome'],
                    ),
            ),
            if (context.read<AIChatCubit>().state.enabled)
              IconButton(
                tooltip: l['aiDisableCloud'],
                icon: const Icon(Icons.cloud_off_outlined),
                onPressed: _isTyping
                    ? null
                    : () {
                        final cubit = context.read<AIChatCubit>();
                        cubit.reset();
                        cubit.greet(l['aiWelcome']);
                      },
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildChatArea() {
    if (_messages.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.chat_bubble_outline,
              size: 48,
              color: context.fc.textMuted,
            ),
            const SizedBox(height: 12),
            Text(
              AppLocalizations.s(context)['aiAsk'],
              style: TextStyle(color: context.fc.textMuted),
            ),
          ],
        ),
      );
    }
    return ListView.builder(
      controller: _chatScroll,
      reverse: true,
      itemCount: _messages.length + (_isTyping ? 1 : 0),
      itemBuilder: (_, i) {
        if (_isTyping && i == 0) return const AITypingIndicator();
        final msgIndex = _isTyping ? i - 1 : i;
        if (msgIndex < 0 || msgIndex >= _messages.length) {
          return const SizedBox();
        }
        final msg = _messages[_messages.length - 1 - msgIndex];
        final index = _messages.length - 1 - msgIndex;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AIMessageBubble(text: msg.text, isUser: msg.isUser),
            if (msg.statistics != null)
              AssistantStatisticsCard(statistics: msg.statistics!),
            if (msg.action != null)
              AssistantActionCard(
                message: msg,
                busy: _isTyping,
                confirm: () => context.read<AIChatCubit>().confirm(
                  index,
                  arabic: AppLocalizations.s(context).isArabic,
                ),
                reject: () => context.read<AIChatCubit>().reject(index),
              ),
          ],
        );
      },
    );
  }

  Widget _buildSuggestions() {
    return SizedBox(
      height: 24 + MediaQuery.textScalerOf(context).scale(16),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: _suggestions.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (_, i) {
          return GestureDetector(
            onTap: () => _sendMessage(_suggestions[i]),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(
                color: context.fc.chatBubbleUser,
                borderRadius: BorderRadius.circular(FloosyDesign.radiusPill),
                border: Border.all(color: context.fc.borderSubtle),
              ),
              child: Center(
                child: Text(
                  _suggestions[i],
                  style: TextStyle(
                    fontSize: 13,
                    color: context.fc.textSecondary,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildInput() {
    return Container(
      height: 40 + MediaQuery.textScalerOf(context).scale(18),
      decoration: BoxDecoration(
        color: context.fc.primarySurface,
        borderRadius: BorderRadius.circular(FloosyDesign.radiusInput),
        border: Border.all(color: context.fc.borderSubtle),
      ),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              enabled: context.read<AIChatCubit>().state.enabled,
              maxLength: 2000,
              controller: _inputController,
              style: TextStyle(color: context.fc.textPrimary),
              decoration: InputDecoration(
                counterText: '',
                hintText: AppLocalizations.s(context)['aiInputHint'],
                hintStyle: TextStyle(color: context.fc.textMuted),
                border: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(horizontal: 18),
              ),
              onSubmitted: _sendMessage,
            ),
          ),
          GestureDetector(
            onTap: () => _sendMessage(_inputController.text),
            child: Container(
              width: 48,
              height: 48,
              margin: const EdgeInsets.all(5),
              decoration: const BoxDecoration(
                gradient: FloosyDesign.purpleGradient,
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.send_rounded,
                color: Colors.white,
                size: 20,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildConsent() {
    final l = AppLocalizations.s(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l['aiCloudDisclosure'], style: const TextStyle(fontSize: 12)),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: () => context.read<AIChatCubit>().enable(),
              child: Text(l['aiEnableCloud']),
            ),
          ],
        ),
      ),
    );
  }
}
