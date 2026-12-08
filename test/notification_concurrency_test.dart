import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:floosy/app/composition_root.dart';
import 'package:floosy/data/local/database/app_database.dart' as db;
import 'package:floosy/domain/entities/recurring_item.dart';
import 'package:floosy/domain/entities/transaction_model.dart';
import 'package:floosy/data/repositories/recurring_item_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final legacyCopy in [false, true]) {
    test(
      'separate workers debit once with ${legacyCopy ? 'different legacy IDs' : 'the same notification ID'}',
      () async {
        SharedPreferences.setMockInitialValues({});
        tzdata.initializeTimeZones();
        final directory = await Directory.systemTemp.createTemp(
          'floosy-notification-test-',
        );
        final file = File(
          '${directory.path}${Platform.pathSeparator}ledger.db',
        );
        final clients = <SupabaseClient>[];
        final connections = <AppDependencies>[];
        addTearDown(() async {
          for (final connection in connections) {
            await connection.appDatabase.close();
          }
          for (final client in clients) {
            await client.dispose();
          }
          final parent = Directory.systemTemp.absolute.path;
          if (!directory.absolute.path.startsWith(
            '$parent${Platform.pathSeparator}floosy-notification-test-',
          )) {
            throw StateError('Unexpected test directory');
          }
          await directory.delete(recursive: true);
        });
        AppDependencies open() {
          final client = SupabaseClient(
            'https://local.invalid',
            'local-only',
            httpClient: MockClient(
              (_) async => throw StateError('No networking allowed'),
            ),
          );
          clients.add(client);
          final connection = AppDependencies(
            client: client,
            database: db.AppDatabase(
              NativeDatabase.createInBackground(
                file,
                setup: (raw) => raw.execute('PRAGMA busy_timeout=10000'),
              ),
            ),
          )..currentUserId = () => 'u';
          connections.add(connection);
          return connection;
        }

        final first = open();
        await first.appDatabase.customSelect('SELECT 1').get();
        final card = await first.detectedCardRepository.upsertCard(
          userId: 'u',
          last4: '1234',
          bankName: 'CIB',
        );
        final item = await first.itemRepository.createItem(
          userId: 'u',
          name: 'Transport',
          nameAr: null,
          priceMinor: 2000,
          currency: 'EGP',
        );
        final due = DateTime.now().toUtc().subtract(const Duration(minutes: 1));
        for (final entry in {
          TransactionType.income: 100000,
          TransactionType.atm_withdrawal: 10000,
        }.entries) {
          await first.moneyRepository.recordSmsTransaction(
            userId: 'u',
            transaction: Transaction(
              id: entry.key.name,
              userId: 'u',
              type: entry.key,
              source: TransactionSource.manual,
              amountMinor: entry.value,
              transactionDate: due,
              fingerprint: entry.key.name,
              cardId: card.id,
              cardLast4: card.last4,
            ),
          );
        }
        await first.notificationSession.bind('u');
        await first.recurringItems.save(
          RecurringItem(
            itemId: item.id,
            revision: 'v',
            timeZone: 'UTC',
            cardId: card.id,
            startDate: due,
            hour: due.hour,
            minute: due.minute,
          ),
        );
        final occurrence = ItemOccurrence(
          id: 'shared-occurrence',
          userId: 'u',
          itemId: item.id,
          revision: 'v',
          name: 'Transport',
          currency: 'EGP',
          cardId: card.id,
          due: due,
          amountMinor: 2000,
          notificationId: 21,
          payWithCash: true,
        );
        await first.privateRecords.put(
          LocalRecurringItemRepository.occurrenceKind,
          occurrence.toJson(),
        );
        if (legacyCopy) {
          await first.privateRecords
              .put(LocalRecurringItemRepository.occurrenceKind, {
                ...occurrence.toJson(),
                'id': 'legacy-copy',
                'notification_id': 22,
                'revision': 'old',
              });
        }
        final second = open();
        await second.appDatabase.customSelect('SELECT 1').get();
        await Future.wait([
          first.recurringItems.resolve(occurrence.id),
          second.recurringItems.resolve(
            legacyCopy ? 'legacy-copy' : occurrence.id,
          ),
        ]);
        expect(
          (await first.transactionRepository.getTransactions(
            userId: 'u',
          )).where((t) => t.id == occurrence.id || t.id == 'legacy-copy').length,
          1,
        );
        expect(
          await first.moneyRepository.getPocketCashForCard(
            'u',
            '1234',
            bankName: 'CIB',
          ),
          8000,
        );
        expect((await second.recurringItems.history()).single.status, 'paid');
      },
    );
  }
}
