import 'dart:convert';
import 'package:drift/drift.dart';
import '../local/database/app_database.dart';
import '../local/datasources/private_record_store.dart';

/// Device-local permission for the narrowly scoped notification actions.
/// Kept in the encrypted vault, outside account backups and notification payloads.
class NotificationSessionStore {
  final AppDatabase database;
  const NotificationSessionStore(this.database);
  static const _kind = 'notification_access';

  Future<void> bind(String? userId) => database.transaction(() async {
    await database.customStatement(
      '''INSERT INTO private_records(owner,kind,id,payload)
      VALUES('_device',?,'active',?) ON CONFLICT(owner,kind,id)
      DO UPDATE SET payload=excluded.payload''',
      [
        _kind,
        packPrivateData(utf8.encode(jsonEncode({'user_id': userId}))),
      ],
    );
  });

  Future<String?> activeUser() async {
    final row = await database
        .customSelect(
          "SELECT payload FROM private_records WHERE owner='_device' AND kind=? AND id='active'",
          variables: [const Variable(_kind)],
        )
        .getSingleOrNull();
    if (row == null) return null;
    return (jsonDecode(
              utf8.decode(unpackPrivateData(row.read<Uint8List>('payload'))),
            )
            as Map)['user_id']
        as String?;
  }

  /// This must be the first statement in the ledger transaction. It acquires
  /// the SQLite write lock before reads, serializing separate Flutter engines.
  Future<void> authorize(String userId) async {
    await database.customStatement(
      "UPDATE private_records SET payload=payload WHERE owner='_device' AND kind=? AND id='active'",
      [_kind],
    );
    if (await activeUser() != userId) {
      throw StateError('Notification session expired');
    }
  }
}
