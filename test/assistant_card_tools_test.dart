import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:floosy/app/composition_root.dart';
import 'package:floosy/data/local/database/app_database.dart' as db;
import 'package:floosy/domain/entities/assistant_reply.dart';
import 'package:floosy/domain/entities/detected_card_model.dart';
import 'package:floosy/domain/usecases/assistant_card_tools.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDependencies dependencies;
  late SupabaseClient client;
  late AssistantCardTools tools;
  late DetectedCard cib, other;
  String? owner;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    owner = 'u';
    client = SupabaseClient(
      'https://test.supabase.co',
      'test-key',
      httpClient: MockClient(
        (_) async => throw StateError('No financial HTTP'),
      ),
    );
    dependencies = AppDependencies(
      client: client,
      database: db.AppDatabase(NativeDatabase.memory()),
    );
    dependencies.currentUserId = () => owner;
    cib = await dependencies.detectedCardRepository.upsertCard(
      userId: 'u',
      last4: '1234',
      bankName: 'CIB',
    );
    other = await dependencies.detectedCardRepository.upsertCard(
      userId: 'u',
      last4: '1234',
      bankName: 'NBE',
    );
    tools = AssistantCardTools(
      dependencies.detectedCardRepository,
      dependencies.moneyRepository,
      dependencies.salaryRepository,
      dependencies.transactionRepository,
      () => owner,
    );
  });
  tearDown(() async {
    await dependencies.close();
    await client.dispose();
  });
  AssistantOperation operation(String name, Map<String, dynamic> values) =>
      AssistantOperation(name, {
        'bank_name': 'CIB',
        'card_last4': '1234',
        ...values,
      });
  Future<AssistantExecutionReceipt> save(AssistantOperation op) async {
    final card = await tools.validate('u', op);
    return tools.execute('u', op, card, await tools.snapshot('u', card));
  }

  Future<int> balance(DetectedCard card) async =>
      (await dependencies.moneyRepository.getCardBalance(
        'u',
        card.last4,
        bankName: card.bankName,
      )).myBalanceMinor;

  test(
    'bank and last four are mandatory and must appear in user turns',
    () async {
      for (final args in [
        <String, dynamic>{},
        {'bank_name': 'CIB'},
        {'card_last4': '1234'},
        {'bank_name': 'CIB', 'card_last4': '9999'},
      ]) {
        await expectLater(
          tools.resolve('u', args),
          throwsA(isA<AssistantClarification>()),
        );
      }
      expect(
        () => tools.requireExplicitTarget(cib, ['Add 100', '1234']),
        throwsA(isA<AssistantClarification>()),
      );
      expect(
        () => tools.requireExplicitTarget(cib, ['CIB', '991234']),
        throwsA(isA<AssistantClarification>()),
      );
      tools.requireExplicitTarget(cib, ['ضيف 100 لكارت سي اي بي', '١٢٣٤']);
      tools.requireExplicitTarget(cib, ['CIB', '1234']);
      tools.requireExplicitTarget(cib, ['CIB one two three four']);
      tools.requireExplicitTarget(cib, ['سي اي بي واحد اتنين تلاته اربعه']);
      expect(
        () => tools.requireExplicitTarget(cib, ['CIB one two three four five']),
        throwsA(isA<AssistantClarification>()),
      );
      expect(
        () => tools.requireExplicitTarget(cib, ['CIBX 1234']),
        throwsA(isA<AssistantClarification>()),
      );
    },
  );

  test(
    'add and set balance change only named bank even with identical last four',
    () async {
      final first = await save(
        operation('add_card_balance', {'amount_minor': 10000}),
      );
      expect(await balance(cib), 10000);
      expect(await balance(other), 0);
      expect(first.english, contains('Added 100 EGP'));
      expect(first.arabic, contains('1234'));
      await save(operation('add_card_balance', {'amount_minor': 5000}));
      await save(operation('set_card_balance', {'balance_minor': 7000}));
      expect(await balance(cib), 7000);
      expect(await balance(other), 0);
    },
  );

  test(
    'appearance persists both requested colors without touching another card',
    () async {
      final receipt = await save(
        operation('update_card_appearance', {
          'color_a': '#123456',
          'color_b': '#ABCDEF',
        }),
      );
      final saved = await dependencies.detectedCardRepository.getCardById(
        'u',
        cib.id,
      );
      final untouched = await dependencies.detectedCardRepository.getCardById(
        'u',
        other.id,
      );
      expect(saved!.appearance.colorA, 0xff123456);
      expect(saved.appearance.colorB, 0xffabcdef);
      expect(untouched!.appearance.toJson(), other.appearance.toJson());
      expect(receipt.english, contains('#123456 and #ABCDEF'));
    },
  );

  test(
    'a balance changed after proposal requires a fresh confirmation',
    () async {
      final op = operation('set_card_balance', {'balance_minor': 90000});
      final snapshot = await tools.snapshot('u', cib);
      await save(operation('add_card_balance', {'amount_minor': 3000}));
      await expectLater(
        tools.execute('u', op, cib, snapshot),
        throwsA(isA<AssistantClarification>()),
      );
      expect(await balance(cib), 3000);
    },
  );

  test(
    'credit requires limit and disallows ambiguous balance setting or excess repayment',
    () async {
      await expectLater(
        tools.validate(
          'u',
          operation('configure_card_credit', {'is_credit_card': true}),
        ),
        throwsA(isA<AssistantClarification>()),
      );
      await save(
        operation('configure_card_credit', {
          'is_credit_card': true,
          'credit_limit_minor': 100000,
          'cash_withdrawal_enabled': true,
        }),
      );
      final card = await dependencies.detectedCardRepository.getCardById(
        'u',
        cib.id,
      );
      expect(card!.isCreditCard, true);
      expect(card.cashWithdrawalEnabled, true);
      expect(await balance(card), 100000);
      await expectLater(
        tools.validate(
          'u',
          operation('set_card_balance', {'balance_minor': 50000}),
        ),
        throwsA(isA<AssistantClarification>()),
      );
      await expectLater(
        tools.validate(
          'u',
          operation('add_card_balance', {'amount_minor': 100}),
        ),
        throwsA(isA<AssistantClarification>()),
      );
      expect(
        (await dependencies.detectedCardRepository.getCardById(
          'u',
          other.id,
        ))!.isCreditCard,
        false,
      );
    },
  );

  test(
    'salary asks for missing fields, preserves unchanged settings, creates no income',
    () async {
      await expectLater(
        tools.validate(
          'u',
          operation('configure_salary', {'monthly_salary_minor': 1000000}),
        ),
        throwsA(isA<AssistantClarification>()),
      );
      await save(
        operation('configure_salary', {
          'monthly_salary_minor': 1000000,
          'cycle_start_day': 25,
          'auto_detect_salary': false,
        }),
      );
      final receipt = await save(
        operation('configure_salary', {'monthly_salary_minor': 1200000}),
      );
      final plan = await dependencies.salaryRepository.getPlan(
        'u',
        cardId: cib.id,
      );
      expect(plan!.monthlySalaryMinor, 1200000);
      expect(plan.cycleStartDay, 25);
      expect(plan.autoDetectSalary, false);
      expect(await balance(cib), 0);
      expect(
        await dependencies.salaryRepository.getPlan('u', cardId: other.id),
        isNull,
      );
      expect(receipt.english, contains('did not create an income transaction'));
    },
  );

  test(
    'account change rejects old proposals and unknown fields are never executed',
    () async {
      final op = operation('add_card_balance', {'amount_minor': 5000});
      final snapshot = await tools.snapshot('u', cib);
      owner = 'other-user';
      await expectLater(
        tools.execute('u', op, cib, snapshot),
        throwsStateError,
      );
      owner = 'u';
      await expectLater(
        tools.validate(
          'u',
          operation('add_card_balance', {
            'amount_minor': 5000,
            'card_id': other.id,
          }),
        ),
        throwsFormatException,
      );
      expect(await balance(cib), 0);
    },
  );
}
