import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:floosy/app/composition_root.dart';
import 'package:floosy/core/services/sms_inbox_service.dart';
import 'package:floosy/data/local/database/app_database.dart' as db;
import 'package:floosy/data/services/sms_ingestion_service.dart';
import 'package:floosy/data/services/sms_transaction_processor.dart';
import 'package:floosy/domain/entities/detection_window.dart';
import 'package:floosy/domain/entities/money_model.dart';
import 'package:floosy/domain/entities/user_model.dart';

const _purchase =
    'تمت عملية بمبلغ66.00 EGPببطاقة1234** في02/12/26-14:31 عند TEST RAILWAY Downtown EG للإستفسار 19851';
const _settlement =
    'تم خصم 66.00 EGP من ح 0000*****000 فى06/12/2026 09:51:58 AM رصيدك الحالى 5000.00 EGP';
const _banks = [Bank(id: 'faisal', name: 'Faisal Islamic Bank', code: 'FAIB')];

class _Inbox extends SmsInboxService {
  final messages = <SmsInboxMessage>[];
  @override
  Future<bool> hasPermissions() async => true;
  @override
  Future<List<SmsInboxMessage>> readInbox({
    int maxCount = 200,
    DateTime? sinceDate,
    DateTime? untilDate,
  }) async {
    final rows =
        messages
            .where(
              (m) =>
                  (sinceDate == null || !m.date.isBefore(sinceDate)) &&
                  (untilDate == null || !m.date.isAfter(untilDate)),
            )
            .toList()
          ..sort((a, b) => b.date.compareTo(a.date));
    return rows.take(maxCount).toList();
  }
}

class _CountingProcessor extends SMSTransactionProcessor {
  int calls = 0;
  bool failFirst = false;
  _CountingProcessor(AppDependencies deps)
    : super(
        moneyRepository: deps.moneyRepository,
        detectedCardRepository: deps.detectedCardRepository,
        smsMessageLocalDataSource: deps.smsMessageLocalDataSource,
        processedSmsLocalDataSource: deps.processedSmsLocalDataSource,
        settlementReviews: deps.settlementReviews,
      );
  @override
  Future<bool> process({
    required String userId,
    required String smsContent,
    String? sender,
    List<Bank> knownBanks = const [],
    String? overrideTypeName,
    String? overrideAccountId,
    DateTime? receivedAt,
  }) {
    calls++;
    if (failFirst && calls == 1) throw StateError('Temporary write failure');
    return super.process(
      userId: userId,
      smsContent: smsContent,
      sender: sender,
      knownBanks: knownBanks,
      overrideTypeName: overrideTypeName,
      overrideAccountId: overrideAccountId,
      receivedAt: receivedAt,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDependencies deps;
  late SupabaseClient client;
  late _Inbox inbox;
  late _CountingProcessor processor;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    client = SupabaseClient(
      'https://floosy.supabase.co',
      'key',
      httpClient: MockClient(
        (_) async => throw StateError('No financial network'),
      ),
    );
    deps = AppDependencies(
      client: client,
      database: db.AppDatabase(NativeDatabase.memory()),
    );
    deps.currentUserId = () => 'u';
    await deps.prepareUser('u');
    await deps.moneyLocalDataSource.insertBankAccount(
      const UserBankAccount(
        id: 'account',
        userId: 'u',
        name: 'Account',
        bankId: 'faisal',
        openingBalanceMinor: 1000000,
      ),
    );
    inbox = _Inbox();
    processor = _CountingProcessor(deps);
  });
  tearDown(() async {
    await deps.close();
    await client.dispose();
  });
  SmsIngestionService service() => SmsIngestionService(
    inboxService: inbox,
    processor: processor,
    processedSmsLocalDataSource: deps.processedSmsLocalDataSource,
  );
  void delivery(String body, DateTime date) => inbox.messages.add(
    SmsInboxMessage(sender: 'Faisal', body: body, date: date),
  );

  for (final history in [false, true]) {
    test(
      '${history ? 'history import' : 'live scan'} skips same bank SMS repeated seconds apart without a second processing or alert',
      () async {
        delivery(_purchase, DateTime(2026, 12, 2, 14, 31));
        delivery(_purchase, DateTime(2026, 12, 2, 14, 31, 3));
        final result = history
            ? await service().scanRangeExpansion(
                userId: 'u',
                knownBanks: _banks,
                window: DetectionWindow(
                  DateTime(2026, 12),
                  DateTime(2026, 12, 8),
                ),
              )
            : await service().scanAndProcess(userId: 'u', knownBanks: _banks);
        expect(result.transactionsCreated, 1);
        expect(result.alreadyProcessed, 1);
        expect(result.parseFailures, 0);
        expect(result.errors, 0);
        expect(processor.calls, 1);
        expect(
          (await deps.transactionRepository.getTransactions(
            userId: 'u',
          )).length,
          1,
        );
        expect(
          await deps.moneyLocalDataSource.getBankAccountBalance('account'),
          993400,
        );
        expect(await deps.settlementReviews.reviews('u'), isEmpty);
        // A fresh scan also knows the successful identity, offline and after restart.
        final again = await service().scanAndProcess(
          userId: 'u',
          knownBanks: _banks,
        );
        expect(again.transactionsCreated, 0);
        expect(processor.calls, 1);
        expect(
          (await deps.smsMessageLocalDataSource.linkedMessages('u')).length,
          1,
        );
      },
    );
  }

  test(
    'two genuine purchases with the same bank, card and amount both count',
    () async {
      delivery(_purchase, DateTime(2026, 12, 2, 14, 31));
      delivery(
        _purchase.replaceFirst('14:31', '14:32'),
        DateTime(2026, 12, 2, 14, 32),
      );
      final result = await service().scanAndProcess(
        userId: 'u',
        knownBanks: _banks,
      );
      expect(result.transactionsCreated, 2);
      expect(processor.calls, 2);
      expect(
        await deps.moneyLocalDataSource.getBankAccountBalance('account'),
        986800,
      );
      expect(await deps.settlementReviews.reviews('u'), isEmpty);
    },
  );

  test(
    'duplicate purchase and settlement deliveries produce one debit and only one settlement review',
    () async {
      for (final seconds in [0, 3]) {
        delivery(_purchase, DateTime(2026, 12, 2, 14, 31, seconds));
        delivery(_settlement, DateTime(2026, 12, 6, 9, 52, seconds));
      }
      final result = await service().scanAndProcess(
        userId: 'u',
        knownBanks: _banks,
      );
      expect(result.transactionsCreated, 2);
      expect(result.alreadyProcessed, 2);
      expect(result.parseFailures, 0);
      expect(processor.calls, 2);
      expect((await deps.settlementReviews.reviews('u')).length, 1);
      expect(
        await deps.moneyLocalDataSource.getBankAccountBalance('account'),
        993400,
      );
    },
  );

  test(
    'duplicate delivery on the next history page remains idempotent',
    () async {
      delivery(_purchase, DateTime(2026, 12, 2, 14, 31));
      delivery(_purchase, DateTime(2026, 12, 2, 14, 31, 3));
      final result = await service().scanRangeExpansion(
        userId: 'u',
        knownBanks: _banks,
        window: DetectionWindow(DateTime(2026, 12), DateTime(2026, 12, 8)),
        pageSize: 1,
      );
      expect(result.transactionsCreated, 1);
      expect(result.alreadyProcessed, 1);
      expect(processor.calls, 1);
      expect(
        await deps.moneyLocalDataSource.getBankAccountBalance('account'),
        993400,
      );
    },
  );

  test(
    'a failed delivery is retried rather than suppressing its successful duplicate',
    () async {
      processor.failFirst = true;
      delivery(_purchase, DateTime(2026, 12, 2, 14, 31));
      delivery(_purchase, DateTime(2026, 12, 2, 14, 31, 3));
      final result = await service().scanAndProcess(
        userId: 'u',
        knownBanks: _banks,
      );
      expect(result.transactionsCreated, 1);
      expect(result.errors, 1);
      expect(processor.calls, 2);
      expect(
        await deps.moneyLocalDataSource.getBankAccountBalance('account'),
        993400,
      );
    },
  );
}
