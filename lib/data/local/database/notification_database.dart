import 'dart:io';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../security/encrypted_vault.dart';
import '../security/vault_key_store.dart';
import 'app_database.dart';

/// A headless engine can only open the vault already created and protected by
/// the app. It never creates, resets, migrates legacy files, or rotates keys.
AppDatabase openNotificationDatabase() => AppDatabase(
  LazyDatabase(() async {
    final support = await getApplicationSupportDirectory();
    final file = File(
      p.join(support.path, 'FloosyVault', 'floosy-vault-v2.db'),
    );
    if (!await file.exists()) {
      throw const VaultAccessException('vault_unavailable');
    }
    final key = await loadVaultKey(
      const DeviceVaultKeyStore(),
      encryptedDataExists: true,
    );
    return NativeDatabase.createInBackground(
      file,
      setup: (raw) => unlockVault(raw, key),
    );
  }),
);
