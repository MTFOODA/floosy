import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:floosy/data/services/egypt_work_calendar_service.dart';
import 'package:floosy/data/services/sms_parser_service.dart';
import 'package:floosy/domain/entities/egypt_work_calendar.dart';
import 'package:floosy/domain/entities/salary_plan.dart';
import 'package:floosy/domain/entities/transaction_model.dart';
import 'package:floosy/domain/entities/user_model.dart';
import 'package:floosy/domain/usecases/resolve_salary_cycle.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late EgyptWorkCalendar calendar;
  late Map<String, dynamic> data;
  setUpAll(() async {
    data =
        jsonDecode(
              await rootBundle.loadString(
                'assets/data/egypt_work_calendar.json',
              ),
            )
            as Map<String, dynamic>;
    calendar = EgyptWorkCalendar.fromJson(data);
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));
  SalaryPlan plan({
    int day = 25,
    SalaryDetectionSettings detection = const SalaryDetectionSettings(),
  }) => SalaryPlan(
    cardId: 'card',
    monthlySalaryMinor: 200031,
    cycleStartDay: day,
    startingBalanceMinor: 0,
    autoDetectSalary: true,
    effectiveFrom: DateTime(2026, 1, 1),
    detection: detection,
  );
  Transaction payment(
    String id,
    DateTime date, {
    String? notes,
    int amount = 200031,
  }) => Transaction(
    id: id,
    userId: 'u',
    cardId: 'card',
    type: TransactionType.transfer_in,
    source: TransactionSource.sms,
    amountMinor: amount,
    transactionDate: date,
    fingerprint: id,
    notes: notes,
  );
  ResolvedSalaryCycle resolve(
    SalaryPlan p,
    List<Transaction> tx,
    DateTime at,
  ) => ResolveSalaryCycle(calendar)(
    at: at,
    active: p,
    history: [p],
    transactions: tx,
    messages: {},
  );

  test(
    'observed official holiday replaces nominal date; Friday and Saturday are closed',
    () {
      expect(calendar.isWorkingDay(DateTime(2026, 10, 6)), true);
      expect(calendar.isWorkingDay(DateTime(2026, 10, 8)), false);
      expect(
        calendar.previousWorkingDay(DateTime(2026, 10, 8)),
        DateTime(2026, 10, 7),
      );
      expect(
        calendar.previousWorkingDay(DateTime(2026, 12, 25)),
        DateTime(2026, 12, 24),
      );
      expect(
        calendar.previousWorkingDay(DateTime(2026, 12, 26)),
        DateTime(2026, 12, 24),
      );
      expect(
        calendar.previousWorkingDay(DateTime(2026, 1, 1)),
        DateTime(2025, 12, 31),
      );
    },
  );
  test(
    'a multi-day Eid closure advances payroll across the entire closure',
    () {
      expect(
        calendar.previousWorkingDay(DateTime(2026, 5, 27)),
        DateTime(2026, 5, 25),
      );
      expect(
        calendar.isEstimate(DateTime(2027, 1, 20), DateTime(2027, 1, 25)),
        true,
      );
      expect(
        calendar.isEstimate(DateTime(2026, 5, 25), DateTime(2026, 5, 27)),
        false,
      );
    },
  );
  test(
    'generic bank SMS has no salary word and keeps its account separate from a card',
    () async {
      const body =
          'تم إضافة 2000.31 EGP\nإلى ح\n9000*****123\nفى25/11/2026 08:08:52 AM';
      final parsed = await SMSParser.parse(
        smsContent: body,
        sender: 'Faisal',
        knownBanks: const [
          Bank(id: 'faisal', name: 'Faisal Islamic Bank', code: 'FAIB'),
        ],
      );
      expect(parsed.amountMinor, 200031);
      expect(parsed.type?.isIncoming, true);
      expect(parsed.cardLast4, isNull);
      final p = plan();
      final result = resolve(p, [
        payment('salary', DateTime(2026, 11, 25, 8, 8, 52)),
      ], DateTime(2026, 12, 2));
      expect(result.payment?.id, 'salary');
      expect(result.start, DateTime(2026, 11, 25));
      expect(result.predicted, DateTime(2026, 12, 24));
    },
  );
  test(
    'an otherwise unique salary outside the configured dates starts the actual new cycle',
    () {
      final p = plan();
      final result = resolve(p, [
        payment('nov', DateTime(2026, 11, 25)),
        payment('dec', DateTime(2026, 12, 20), amount: 199900),
      ], DateTime(2026, 12, 21));
      expect(result.start, DateTime(2026, 12, 20));
      expect(result.payment?.amountMinor, 199900);
      expect(result.outsideWindow, true);
    },
  );
  test(
    'repeated actual salary dates teach the next expected date without rewriting configuration',
    () {
      final p = plan();
      final result = resolve(p, [
        payment('oct', DateTime(2026, 10, 20)),
        payment('nov', DateTime(2026, 11, 20)),
        payment('dec', DateTime(2026, 12, 20)),
      ], DateTime(2026, 12, 22));
      expect(result.predicted, DateTime(2027, 1, 20));
      expect(p.cycleStartDay, 25);
    },
  );
  test(
    'an early holiday salary is not shifted back into the previous cycle',
    () {
      final p = plan();
      final tx = [
        payment('nov', DateTime(2026, 11, 25)),
        payment('dec', DateTime(2026, 12, 24)),
      ];
      expect(
        resolve(p, tx, DateTime(2026, 12, 23)).start,
        DateTime(2026, 11, 25),
      );
      expect(
        resolve(p, tx, DateTime(2026, 12, 24)).start,
        DateTime(2026, 12, 24),
      );
    },
  );
  test('late salary does not hide spending after a missed predicted date', () {
    final result = resolve(plan(), [
      payment('nov', DateTime(2026, 11, 25)),
    ], DateTime(2026, 12, 29));
    expect(result.start, DateTime(2026, 11, 25));
    expect(result.endExclusive, DateTime(2026, 12, 30));
    expect(result.predicted, DateTime(2026, 12, 24));
  });
  test(
    'learning payday 5 across months stays on day 5 through February instead of drifting by added days',
    () {
      final p = plan(
        detection: const SalaryDetectionSettings(paymentWindowEndDay: 5),
      );
      final tx = [
        payment('dec', DateTime(2027, 1, 5)),
        payment('jan', DateTime(2027, 2, 4)),
      ];
      final result = resolve(p, tx, DateTime(2027, 2, 6));
      expect(
        result.predicted,
        calendar.previousWorkingDay(DateTime(2027, 3, 5)),
      );
      expect(result.estimate, true);
    },
  );
  test('ambiguous deposits do not automatically open a new cycle', () {
    final result = resolve(plan(), [
      payment('nov', DateTime(2026, 11, 25)),
      payment('a', DateTime(2026, 12, 25)),
      payment('b', DateTime(2026, 12, 25)),
    ], DateTime(2026, 12, 27));
    expect(result.start, DateTime(2026, 11, 25));
    expect(result.candidates, 2);
  });
  test(
    'calendar synchronization sends only a public URL and caches validated data for offline use',
    () async {
      final requests = <http.Request>[];
      final client = MockClient((request) async {
        requests.add(request);
        return http.Response(
          jsonEncode(data),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      var refreshes = 0;
      final service = EgyptWorkCalendarService(
        client,
        now: () => DateTime(2026, 12, 17),
        onChanged: () => refreshes++,
      );
      await service.current();
      await service.refresh();
      expect(requests, hasLength(1));
      expect(refreshes, 1);
      expect(requests.single.url, EgyptWorkCalendarService.feed);
      expect(requests.single.body, isEmpty);
      expect(requests.single.url.query, isEmpty);
      expect(
        (await SharedPreferences.getInstance()).getString(
          EgyptWorkCalendarService.cacheKey,
        ),
        isNotNull,
      );
      final offline = EgyptWorkCalendarService(
        MockClient((_) async => throw StateError('offline')),
      );
      expect(
        (await offline.current()).isWorkingDay(DateTime(2026, 10, 8)),
        false,
      );
      client.close();
    },
  );
  test('invalid remote calendar cannot replace working bundled data', () async {
    final client = MockClient((_) async => http.Response('{"version":9}', 200));
    final service = EgyptWorkCalendarService(client);
    await service.current();
    await service.refresh();
    expect((await service.latest()).isWorkingDay(DateTime(2026, 10, 8)), false);
    expect(
      (await SharedPreferences.getInstance()).getString(
        EgyptWorkCalendarService.cacheKey,
      ),
      isNull,
    );
    client.close();
  });
}
