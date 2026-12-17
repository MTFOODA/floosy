import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../../../core/localization/app_localizations.dart';
import '../../../../core/widgets/common/floosy_ai_avatar.dart';
import '../../../../domain/repositories/assistant_history_repository.dart';
import '../cubit/ai_chat_cubit.dart';

/// سجل مستقل يحتفظ بطلب القراءة حتى لا يعيد جلب المحادثات مع كل تحديث إطار.
class AIHistorySheet extends StatefulWidget {
  final AIChatCubit cubit;
  final Future<void> Function(AssistantConversation) rename;
  const AIHistorySheet({super.key, required this.cubit, required this.rename});
  @override
  State<AIHistorySheet> createState() => _AIHistorySheetState();
}

/// يعيد القراءة فقط بعد تغيير الاسم أو الحذف الصريح.
class _AIHistorySheetState extends State<AIHistorySheet> {
  late Future<List<AssistantConversation>> rows = widget.cubit.history();
  void reload() {
    if (mounted) {
      setState(() {
        rows = widget.cubit.history();
      });
    }
  }

  /// الحذف يخص المحادثة وحدها ولا يصل إلى العناصر أو المعاملات.
  Future<void> action(String value, AssistantConversation row) async {
    final l = AppLocalizations.s(context);
    try {
      if (value == 'rename') {
        await widget.rename(row);
      } else {
        final agree = await showDialog<bool>(
          context: context,
          builder: (dialog) => AlertDialog(
            title: Text(l['aiDeleteConversation']),
            content: Text(l['aiDeleteConversationNotice']),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog, false),
                child: Text(l['cancel']),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialog, true),
                child: Text(l['delete']),
              ),
            ],
          ),
        );
        if (agree != true) return;
        await widget.cubit.deleteConversation(row.id, l['aiWelcome']);
      }
      reload();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(l['aiHistoryError'])));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.s(context);
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .72,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
              child: Text(
                l['aiHistory'],
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text(l['aiHistoryPrivate']),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: FilledButton.icon(
                icon: const Icon(Icons.add_comment_outlined),
                label: Text(l['aiNewConversation']),
                onPressed: () {
                  widget.cubit.newConversation(l['aiWelcome']);
                  Navigator.pop(context);
                },
              ),
            ),
            Expanded(
              child: FutureBuilder<List<AssistantConversation>>(
                future: rows,
                builder: (_, snapshot) {
                  if (snapshot.hasError) {
                    return Center(
                      child: TextButton(
                        onPressed: reload,
                        child: Text(l['aiHistoryError']),
                      ),
                    );
                  }
                  if (!snapshot.hasData) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (snapshot.data!.isEmpty) {
                    return Center(child: Text(l['aiHistoryEmpty']));
                  }
                  return ListView.builder(
                    itemCount: snapshot.data!.length,
                    itemBuilder: (_, i) {
                      final row = snapshot.data![i];
                      return ListTile(
                        leading: const FloosyAIAvatar(size: 34),
                        selected: row.id == widget.cubit.conversationId,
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
                            await widget.cubit.openConversation(row.id);
                            if (context.mounted) Navigator.pop(context);
                          } catch (_) {
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(l['aiHistoryError'])),
                              );
                            }
                          }
                        },
                        trailing: PopupMenuButton<String>(
                          onSelected: (value) => action(value, row),
                          itemBuilder: (_) => [
                            PopupMenuItem(
                              value: 'rename',
                              child: Text(l['aiRename']),
                            ),
                            PopupMenuItem(
                              value: 'delete',
                              child: Text(l['delete']),
                            ),
                          ],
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
  }
}
