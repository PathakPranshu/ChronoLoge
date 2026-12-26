import 'dart:convert';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'account_storage.dart';

class DatabaseKeyProvider {
  DatabaseKeyProvider({
    AccountStorage? accountStorage,
    FlutterSecureStorage? storage,
  }) : _accountStorage = accountStorage ?? AccountStorage.forUser(null),
       _storage =
           storage ??
           const FlutterSecureStorage(
             iOptions: IOSOptions(
               accessibility: KeychainAccessibility.first_unlock_this_device,
             ),
           );

  static const _keyLengthBytes = 32;

  final AccountStorage _accountStorage;
  final FlutterSecureStorage _storage;

  /// Returns the stored SQLCipher key for this account, or creates one for a
  /// brand-new database.
  Future<String> getOrCreateKey({required bool hasExistingDatabase}) async {
    final storageKey = _accountStorage.databaseKeyName;
    final existingKey = await _storage.read(key: storageKey);
    if (existingKey != null && existingKey.isNotEmpty) return existingKey;

    if (hasExistingDatabase) {
      throw StateError(
        'The database exists for account "${_accountStorage.userId}", '
        'but its encryption key is missing. '
        'Restore the key or explicitly migrate/reset the database.',
      );
    }

    final newKey = _generateRandomKey();
    await _storage.write(key: storageKey, value: newKey);
    return newKey;
  }

  /// Returns the stored 256-bit AES-GCM media key for this account, or creates
  /// one if it does not exist yet.
  Future<String> getOrCreateMediaKey() async {
    final storageKey = _accountStorage.mediaKeyName;
    final existingKey = await _storage.read(key: storageKey);
    if (existingKey != null && existingKey.isNotEmpty) return existingKey;

    final newKey = _generateRandomKey();
    await _storage.write(key: storageKey, value: newKey);
    return newKey;
  }

  /// Deletes both the database and media encryption keys for this account.
  Future<void> deleteKeys() async {
    await _storage.delete(key: _accountStorage.databaseKeyName);
    await _storage.delete(key: _accountStorage.mediaKeyName);
  }

  String _generateRandomKey() {
    final random = Random.secure();
    final keyBytes = List<int>.generate(
      _keyLengthBytes,
      (_) => random.nextInt(256),
      growable: false,
    );
    return base64UrlEncode(keyBytes);
  }
}