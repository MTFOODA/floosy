import 'package:flutter/material.dart';
import '../../../../core/localization/app_localizations.dart';
import '../../../../core/theme/app_design_system.dart';
import '../../../../core/widgets/common/floosy_ai_avatar.dart';
import '../../../../domain/entities/assistant_language.dart';

class AIMessageBubble extends StatelessWidget {
  final String text;
  final bool isUser;
  const AIMessageBubble({super.key, required this.text, required this.isUser});
  @override
  Widget build(BuildContext context) {
    final arabic = assistantUsesArabic(
      text,
      fallback: AppLocalizations.s(context).isArabic,
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (isUser) const SizedBox(width: 36),
          if (!isUser) ...[
            const FloosyAIAvatar(size: 28),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: Align(
              alignment: isUser
                  ? AlignmentDirectional.centerEnd
                  : AlignmentDirectional.centerStart,
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: isUser
                      ? FloosyDesign.primaryPurple.withValues(alpha: .16)
                      : Colors.transparent,
                  borderRadius: BorderRadiusDirectional.only(
                    topStart: const Radius.circular(18),
                    topEnd: const Radius.circular(18),
                    bottomStart: Radius.circular(isUser ? 18 : 4),
                    bottomEnd: Radius.circular(isUser ? 4 : 18),
                  ),
                  border: isUser
                      ? Border.all(
                          color: FloosyDesign.primaryPurple.withValues(
                            alpha: .14,
                          ),
                        )
                      : null,
                ),
                child: Directionality(
                  textDirection: arabic ? TextDirection.rtl : TextDirection.ltr,
                  child: isUser
                      ? SelectableText(
                          text,
                          style: TextStyle(
                            fontSize: 14,
                            height: 1.6,
                            color: context.fc.textPrimary,
                          ),
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              AppLocalizations.s(context)['aiAssistantName'],
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: context.fc.textSecondary,
                              ),
                            ),
                            const SizedBox(height: 8),
                            AssistantReadableText(text: text),
                          ],
                        ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A safe Markdown subset: paragraphs, headings, bold amounts and lists.
class AssistantReadableText extends StatelessWidget {
  final String text;
  const AssistantReadableText({super.key, required this.text});
  List<InlineSpan> _inline(String value, TextStyle style) {
    final result = <InlineSpan>[];
    var offset = 0;
    for (final match in RegExp(r'\*\*(.+?)\*\*').allMatches(value)) {
      result.add(TextSpan(text: value.substring(offset, match.start)));
      result.add(
        TextSpan(
          text: match.group(1),
          style: style.copyWith(fontWeight: FontWeight.w700),
        ),
      );
      offset = match.end;
    }
    result.add(TextSpan(text: value.substring(offset)));
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontSize: 14,
      color: context.fc.textPrimary,
      height: 1.65,
    );
    final blocks = text.trim().split(RegExp(r'\n+'));
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < blocks.length; i++)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : 10),
            child: Builder(
              builder: (_) {
                var line = blocks[i].trim();
                final heading = RegExp(r'^#{1,3}\s+').hasMatch(line);
                final bullet = RegExp(r'^[-*•]\s+').hasMatch(line);
                if (heading) {
                  line = line.replaceFirst(RegExp(r'^#{1,3}\s+'), '');
                }
                if (bullet) line = line.replaceFirst(RegExp(r'^[-*•]\s+'), '');
                final lineStyle = heading
                    ? style.copyWith(fontSize: 15, fontWeight: FontWeight.w700)
                    : style;
                final content = SelectableText.rich(
                  TextSpan(
                    style: lineStyle,
                    children: _inline(line, lineStyle),
                  ),
                );
                return bullet
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('•', style: style),
                          const SizedBox(width: 8),
                          Expanded(child: content),
                        ],
                      )
                    : content;
              },
            ),
          ),
      ],
    );
  }
}

class AITypingIndicator extends StatelessWidget {
  const AITypingIndicator({super.key});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Row(
      children: [
        const FloosyAIAvatar(size: 28),
        const SizedBox(width: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: context.fc.chatBubbleUser,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: context.fc.borderSubtle),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < 3; i++)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(begin: .3, end: 1),
                    duration: Duration(milliseconds: 600 + i * 200),
                    builder: (context, value, _) => Opacity(
                      opacity: value,
                      child: Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: context.fc.textMuted,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    ),
  );
}
