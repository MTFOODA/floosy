import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:floosy/core/services/ios_bank_message_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/floosy-bank-import');
  const bridge = IosBankMessageBridge(channel: channel);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('older queue without diagnostics remains readable', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.arguments, {'userId': 'test-owner'});
      return {'enabled': true, 'messages': <Object>[]};
    });
    final inbox = await bridge.inbox('test-owner');
    expect(inbox.enabled, true);
    expect(inbox.filtered, 0);
    expect(inbox.processed, 0);
    expect(inbox.lastTestAt, isNull);
  });

  test(
    'diagnostics preserve receipt, test and processing times separately',
    () async {
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => {
          'enabled': true,
          'messages': [
            {
              'id': 'one',
              'sender': 'TESTBANK',
              'body': 'Paid EGP 10',
              'receivedAt': 1700000000000,
              'needsReview': true,
            },
          ],
          'diagnostics': {
            'accepted': 5,
            'filtered': 3,
            'duplicates': 2,
            'processed': 4,
            'lastReceivedAt': 1700000001000,
            'lastQueuedAt': 1700000002000,
            'lastTestAt': 1700000003000,
            'lastProcessedAt': 1700000004000,
          },
        },
      );
      final inbox = await bridge.inbox('test-owner');
      expect(inbox.messages.single.needsReview, true);
      expect(
        inbox.messages.single.receivedAt.millisecondsSinceEpoch,
        1700000000000,
      );
      expect(
        [inbox.accepted, inbox.filtered, inbox.duplicates, inbox.processed],
        [5, 3, 2, 4],
      );
      expect(inbox.lastReceivedAt!.millisecondsSinceEpoch, 1700000001000);
      expect(inbox.lastQueuedAt!.millisecondsSinceEpoch, 1700000002000);
      expect(inbox.lastTestAt!.millisecondsSinceEpoch, 1700000003000);
      expect(inbox.lastProcessedAt!.millisecondsSinceEpoch, 1700000004000);
    },
  );

  test('opening Shortcuts sends no account or message data', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'openShortcuts');
      expect(call.arguments, isNull);
      return true;
    });
    expect(await bridge.openShortcuts(), true);
  });

  test('setup chooses system information, not hardware model', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'setupInfo');
      expect(call.arguments, isNull);
      return {
        'iosMajor': 27,
        'profile': 'ios27plus',
        'canRunImmediately': true,
      };
    });
    expect((await bridge.setupInfo())['iosMajor'], 27);
  });
}
