import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../../core/localization/app_localizations.dart';
import '../../../../domain/entities/imported_bank_message.dart';

class IosBankSetupCard extends StatelessWidget {
  final int iosMajor;
  final BankMessageInbox? inbox;
  final Future<void> Function() openShortcuts;
  const IosBankSetupCard({
    super.key,
    required this.iosMajor,
    required this.inbox,
    required this.openShortcuts,
  });
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.s(context);
    // Exact names from the external Shortcuts UI are parameters, rather than
    // untranslated application labels in the Arabic translation catalogue.
    String guide(String key) => l.t(key, const {
      'setupPath': 'Shortcuts → Automation → + → Message',
      'condition': 'Message Contains',
      'currency': 'EGP',
      'runImmediately': 'Run Immediately',
      'newAction': 'New Blank Automation / Create New Shortcut',
      'importAction': 'Floosy → Import Bank SMS',
      'messageMapping': 'Message text ← Shortcut Input → Content',
      'senderMapping': 'Bank sender ← Shortcut Input → Sender',
      'receivedAt': 'Received at',
      'editorAutomation': 'Automation',
      'messageTrigger': 'Message',
      'testAction': 'Floosy → Test Bank SMS Connection',
    });
    final modern = iosMajor >= 27;
    String stamp(DateTime? value) => value == null
        ? l['iosSmsNotYet']
        : value.toLocal().toString().substring(0, 16);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              l['iosSmsSetup'],
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text(l['iosSmsModels']),
            const SizedBox(height: 8),
            Text(
              '${l['iosSmsSystem']}: ${iosMajor == 0 ? l['iosSmsNotDetected'] : 'iOS $iosMajor'}',
            ),
            const SizedBox(height: 12),
            if (iosMajor > 0 && iosMajor < 17)
              Text(l['iosSmsNeedsConfirmation']),
            SelectableText(guide(modern ? 'iosSmsSteps27' : 'iosSmsSteps17')),
            const SizedBox(height: 12),
            Text(l['iosSmsCurrencyHelp']),
            Wrap(
              spacing: 8,
              children: [
                for (final code in ['EGP', 'ج.م', 'L.E', 'USD', 'SAR', 'AED'])
                  ActionChip(
                    label: Text(code),
                    tooltip: l['iosSmsCopyCurrency'],
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: code));
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('${l['iosSmsCopied']}: $code'),
                          ),
                        );
                      }
                    },
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(l['iosSmsFilterHelp']),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: openShortcuts,
              icon: const Icon(Icons.shortcut_rounded),
              label: Text(l['iosSmsOpenShortcuts']),
            ),
            const SizedBox(height: 12),
            Text(
              l['iosSmsConnectionTest'],
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 6),
            SelectableText(guide('iosSmsConnectionTestSteps')),
            const SizedBox(height: 12),
            Text('${l['iosSmsLastTest']}: ${stamp(inbox?.lastTestAt)}'),
            Text('${l['iosSmsLastReceived']}: ${stamp(inbox?.lastReceivedAt)}'),
            Text(
              '${l['iosSmsLastProcessed']}: ${stamp(inbox?.lastProcessedAt)}',
            ),
            Text(
              '${l['iosSmsFiltered']}: ${inbox?.filtered ?? 0} · ${l['iosSmsDuplicates']}: ${inbox?.duplicates ?? 0}',
            ),
            const SizedBox(height: 8),
            Text(
              l['iosSmsSetupBoundary'],
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}
