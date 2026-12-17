import 'package:flutter/material.dart';
import '../../../../core/localization/app_localizations.dart';
import '../../../../core/theme/app_design_system.dart';

/// شريط كتابة مستقل؛ الميكروفون يسبق الحقل ويظل ظاهرًا في الاتجاهين.
class AIChatComposer extends StatelessWidget {
  final TextEditingController controller;
  final Widget microphone;
  final bool enabled, recording, finishing, busy;
  final int maxLines;
  final VoidCallback send, attach, stop;
  final ValueChanged<String> onChanged;
  const AIChatComposer({
    super.key,
    required this.controller,
    required this.microphone,
    required this.enabled,
    required this.recording,
    required this.finishing,
    required this.busy,
    required this.maxLines,
    required this.send,
    required this.attach,
    required this.stop,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.s(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        microphone,
        const SizedBox(width: 8),
        Expanded(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: context.fc.primarySurface,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: context.fc.inputBorder),
              boxShadow: [
                BoxShadow(
                  color: FloosyDesign.primaryPurple.withValues(alpha: .04),
                  blurRadius: 14,
                ),
              ],
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                IconButton(
                  tooltip: l['aiAttach'],
                  onPressed: enabled && !recording && !busy ? attach : null,
                  icon: const Icon(Icons.attach_file_rounded, size: 20),
                ),
                Expanded(
                  child: TextField(
                    enabled: enabled,
                    readOnly: recording || finishing,
                    controller: controller,
                    maxLength: 2000,
                    minLines: 1,
                    maxLines: maxLines,
                    keyboardType: TextInputType.multiline,
                    textInputAction: TextInputAction.newline,
                    onChanged: onChanged,
                    style: TextStyle(
                      fontSize: 14,
                      height: 1.5,
                      color: context.fc.textPrimary,
                    ),
                    decoration: InputDecoration(
                      filled: false,
                      counterText: '',
                      hintText: l['aiInputHint'],
                      hintStyle: TextStyle(
                        fontSize: 13,
                        color: context.fc.textMuted,
                      ),
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(
                        vertical: 14,
                        horizontal: 2,
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(4),
                  child: IconButton.filled(
                    tooltip: l[busy ? 'aiStop' : 'aiVoiceSend'],
                    style: IconButton.styleFrom(
                      backgroundColor: FloosyDesign.primaryPurple,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(44, 44),
                    ),
                    onPressed: !enabled || finishing
                        ? null
                        : busy
                        ? stop
                        : send,
                    icon: Icon(
                      busy ? Icons.stop_rounded : Icons.send_rounded,
                      size: 20,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
