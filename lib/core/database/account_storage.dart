import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

/// Everything this phone keeps for one account: its encrypted diary, the keys
/// for the diary and its media, and its photos and voice memos. Accounts never
/// share any data, so signing in as someone else shows their own diary.
class AccountStorage {
  const AccountStorage(this.userId);

  /// Safe fallback scope when no user is signed in 
  static const guestUserId = 'guest';

  factory AccountStorage.forUser(String? userId) {
    final trimmed = userId?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      return const AccountStorage(guestUserId);
    }
    return AccountStorage(trimmed);
  }

  final String userId;

  bool get isGuest => userId == guestUserId;

  static const _secure = FlutterSecureStorage(
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.first_unlock_this_device,
    ),
  );
  static const _activeKey = 'chronologe_active_account';

  String get databaseKeyName => 'chronologe_database_key_$userId';
  String get mediaKeyName => 'chronologe_media_key_$userId';

  Future<String> get databasePath async =>
      path.join(await getDatabasesPath(), 'chronologe_$userId.db');

  Future<Directory> get _root async => Directory(
    path.join(
      (await getApplicationDocumentsDirectory()).path,
      'accounts',
      userId,
    ),
  );

  /// This account's folder for one kind of file, e.g. `photos`, `thumbnails`,
  /// `voice_memos`, or `audio`.
  Future<Directory> folder(String name) async {
    final directory = Directory(path.join((await _root).path, name));
    await directory.create(recursive: true);
    return directory;
  }

  /// Removes this account's diary, keys and files from the phone. [files]
  /// are media paths the diary lists, in case any live outside the account's
  /// folder. The diary must be closed first.
  Future<void> erase({Iterable<String> files = const []}) async {
    await deleteDatabase(await databasePath);
    await _secure.delete(key: databaseKeyName);
    await _secure.delete(key: mediaKeyName);
    for (final file in files.map(File.new)) {
      if (await file.exists()) await file.delete();
    }
    final root = await _root;
    if (await root.exists()) await root.delete(recursive: true);
    if (await activeUserId() == userId) await setActive(null);
  }

  /// The account whose diary the background worker opens; null when signed
  /// out, so the worker then does nothing.
  static Future<String?> activeUserId() => _secure.read(key: _activeKey);

  static Future<void> setActive(String? userId) => userId == null
      ? _secure.delete(key: _activeKey)
      : _secure.write(key: _activeKey, value: userId);
}