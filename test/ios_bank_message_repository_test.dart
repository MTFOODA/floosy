import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:floosy/core/services/ios_bank_message_bridge.dart';
import 'package:floosy/data/services/ios_bank_message_repository.dart';
import 'package:floosy/data/services/sms_parser_service.dart';
import 'package:floosy/domain/entities/imported_bank_message.dart';

ImportedBankMessage message(String id, {bool review = false}) =>
    ImportedBankMessage(
      id: id,
      sender: 'CIB',
      body: 'Purchase EGP 12.00 card ****6202 at TEST SHOP',
      receivedAt: DateTime(2026, 1, 15, 10),
      needsReview: review,
    );

class Bridge extends IosBankMessageBridge {
  String? owner;
  bool enabled = true, failBinding = false, failAck = false;
  final rows = <String, List<ImportedBankMessage>>{};
  final updates = <(String, String, String)>[];
  @override
  Future<void> bindUser(String? userId) async {
    if (failBinding) throw StateError('binding unavailable');
    owner = userId;
  }

  void check(String userId) {
    if (owner != userId) throw StateError('wrong owner');
  }

  @override
  Future<BankMessageInbox> inbox(String userId) async {
    check(userId);
    return BankMessageInbox(
      enabled: enabled,
      messages: List.of(rows[userId] ?? []),
    );
  }

  @override
  Future<void> setEnabled(String userId, bool value) async {
    check(userId);
    enabled = value;
  }

  @override
  Future<void> addMessage(
    String userId,
    String sender,
    String body,
    DateTime date,
  ) async {
    check(userId);
    (rows[userId] ??= []).add(
      ImportedBankMessage(
        id: 'manual',
        sender: sender,
        body: body,
        receivedAt: date,
      ),
    );
  }

  @override
  Future<void> updateMessage(String userId, String id, String action) async {
    check(userId);
    if (failAck) throw StateError('write unavailable');
    updates.add((userId, id, action));
    final list = rows[userId] ?? [];
    final index = list.indexWhere((m) => m.id == id);
    if (index < 0) return;
    if (action == 'remove' || action == 'processed') {
      list.removeAt(index);
      return;
    }
    final old = list[index];
    list[index] = ImportedBankMessage(
      id: old.id,
      sender: old.sender,
      body: old.body,
      receivedAt: old.receivedAt,
      needsReview: action == 'review',
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Bridge bridge;
  late IosBankMessageRepository repository;
  late Future<bool> Function(String, ImportedBankMessage) process;
  late Future<bool> Function(String, String) processed;
  late int calls, refreshes;
  setUp(() async {
    bridge = Bridge();
    calls = 0;
    refreshes = 0;
    bridge.rows['account-a'] = [message('one')];
    process = (user, msg) async {
      calls++;
      return true;
    };
    processed = (user, hash) async => false;
    repository = IosBankMessageRepository(
      bridge: bridge,
      process: (user, msg) => process(user, msg),
      isProcessed: (user, hash) => processed(user, hash),
      onChanged: () => refreshes++,
    );
    await repository.bindUser('account-a');
  });
  test(
    'old imported message retains received date and enters financial processor',
    () async {
      process = (user, msg) async {
        calls++;
        expect(user, 'account-a');
        expect(msg.receivedAt, DateTime(2026, 1, 15, 10));
        final parsed = await SMSParser.parse(
          smsContent: msg.body,
          sender: msg.sender,
        );
        expect(parsed.amountMinor, 1200);
        expect(parsed.cardLast4, '6202');
        expect(parsed.type?.name, 'purchase');
        return true;
      };
      final result = await repository.scanNow();
      expect(result.transactionsCreated, 1);
      expect(calls, 1);
      expect(refreshes, 1);
      expect(bridge.rows['account-a'], isEmpty);
      expect(bridge.updates.last.$3, 'processed');
    },
  );
  test(
    'known processed message is removed without recording a second transaction',
    () async {
      processed = (_, __) async => true;
      final result = await repository.scanNow();
      expect(result.transactionsCreated, 0);
      expect(calls, 0);
      expect(bridge.rows['account-a'], isEmpty);
      expect(bridge.updates.last.$3, 'processed');
    },
  );
  test('processor failure preserves pending message', () async {
    process = (_, __) async => throw StateError('offline');
    final result = await repository.scanNow();
    expect(result.errors, 1);
    expect(bridge.rows['account-a']!.single.id, 'one');
    expect(bridge.updates, isEmpty);
  });
  test(
    'unresolved message remains reviewable and retry processes it once',
    () async {
      process = (_, __) async {
        calls++;
        return false;
      };
      await repository.scanNow();
      expect(bridge.rows['account-a']!.single.needsReview, true);
      await repository.scanNow();
      expect(calls, 1);
      await repository.retryMessage('one');
      process = (_, __) async {
        calls++;
        return true;
      };
      await repository.scanNow();
      expect(calls, 2);
      expect(refreshes, 1);
    },
  );
  test('concurrent scans join one processor operation', () async {
    final gate = Completer<bool>();
    process = (_, __) {
      calls++;
      return gate.future;
    };
    final first = repository.scanNow(), second = repository.scanNow();
    expect(identical(first, second), true);
    await Future<void>.delayed(Duration.zero);
    expect(calls, 1);
    gate.complete(true);
    await Future.wait([first, second]);
    expect(refreshes, 1);
  });
  test(
    'switching account while processing cannot consume or expose old account queue',
    () async {
      final gate = Completer<bool>();
      process = (_, __) {
        calls++;
        return gate.future;
      };
      final first = repository.scanNow();
      await Future<void>.delayed(Duration.zero);
      await repository.bindUser('account-b');
      gate.complete(true);
      await first;
      expect(bridge.rows['account-a']!.single.id, 'one');
      expect((await repository.getInbox()).messages, isEmpty);
      expect(bridge.updates, isEmpty);
      expect(refreshes, 0);
    },
  );
  test('logout blocks queue access and does not discard it', () async {
    await repository.bindUser(null);
    expect((await repository.scanNow()).scanned, 0);
    await expectLater(repository.getInbox(), throwsStateError);
    expect(bridge.rows['account-a'], hasLength(1));
  });
  test('failed account binding fails closed and can recover', () async {
    bridge.failBinding = true;
    await expectLater(repository.bindUser('account-b'), throwsStateError);
    await expectLater(repository.scanNow(), throwsStateError);
    expect(calls, 0);
    bridge.failBinding = false;
    await repository.bindUser('account-a');
    await repository.scanNow();
    expect(calls, 1);
  });
  test('disabled import leaves pending queue untouched', () async {
    await repository.setEnabled(false);
    expect((await repository.scanNow()).scanned, 0);
    expect(calls, 0);
    expect(bridge.rows['account-a'], hasLength(1));
  });
  test(
    'acknowledgment failure preserves queue and still refreshes recorded transaction',
    () async {
      bridge.failAck = true;
      final result = await repository.scanNow();
      expect(result.errors, 1);
      expect(bridge.rows['account-a'], hasLength(1));
      expect(refreshes, 1);
      bridge.failAck = false;
      processed = (_, __) async => true;
      await repository.scanNow();
      expect(calls, 1);
      expect(bridge.rows['account-a'], isEmpty);
      expect(bridge.updates.last.$3, 'processed');
    },
  );
  test('manual import keeps the selected message timestamp', () async {
    final date = DateTime(2026, 2, 4, 12, 30);
    await repository.addMessage('CIB', 'Test body', date);
    expect(bridge.rows['account-a']!.last.receivedAt, date);
  });
}
