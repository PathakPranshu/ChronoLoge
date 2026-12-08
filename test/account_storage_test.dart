import 'dart:io';

import 'package:chronologe/core/database/account_storage.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
  const sqlCipher = MethodChannel('com.davidmartos96.sqflite_sqlcipher');
  const secure = FlutterSecureStorage();
  late Directory documents;
  late Directory databases;

  // One folder pair for the whole file: the SQLCipher plugin remembers the
  // databases folder after its first lookup.
  setUpAll(() async {
    documents = await Directory.systemTemp.createTemp('chronologe_docs_');
    databases = await Directory.systemTemp.createTemp('chronologe_db_');
  });

  tearDownAll(() async {
    await documents.delete(recursive: true);
    await databases.delete(recursive: true);
  });

  setUp(() async {
    for (final folder in [documents, databases]) {
      await for (final entry in folder.list()) {
        await entry.delete(recursive: true);
      }
    }
    FlutterSecureStorage.setMockInitialValues({});
    messenger.setMockMethodCallHandler(
      pathProvider,
      (_) async => documents.path,
    );
    // Stands in for the SQLCipher plugin: where diaries live, and deleting one.
    messenger.setMockMethodCallHandler(sqlCipher, (call) async {
      switch (call.method) {
        case 'getDatabasesPath':
          return databases.path;
        case 'deleteDatabase':
          final file = File((call.arguments as Map)['path'] as String);
          if (await file.exists()) await file.delete();
          return null;
      }
      return null;
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(pathProvider, null);
    messenger.setMockMethodCallHandler(sqlCipher, null);
  });

  test('each account has its own diary file, keys and folders', () async {
    const alex = AccountStorage('alex');
    const sam = AccountStorage('sam');
    expect(await alex.databasePath, isNot(await sam.databasePath));
    expect(alex.databaseKeyName, isNot(sam.databaseKeyName));
    expect(alex.mediaKeyName, isNot(sam.mediaKeyName));
    expect(
      (await alex.folder('diary_images')).path,
      path.join(documents.path, 'accounts', 'alex', 'diary_images'),
    );
  });

  test('erasing removes only that account\'s diary, keys and files', () async {
    const alex = AccountStorage('alex');
    const sam = AccountStorage('sam');
    for (final account in [alex, sam]) {
      await File(await account.databasePath).writeAsString('diary');
      await secure.write(key: account.databaseKeyName, value: 'key');
      final photos = await account.folder('diary_images');
      await File(path.join(photos.path, 'photo.jpg')).writeAsString('x');
    }
    // A media file the diary lists outside the account's folder.
    final older = File(path.join(documents.path, 'elsewhere', 'old.jpg'));
    await older.create(recursive: true);
    await AccountStorage.setActive('alex');

    await alex.erase(files: [older.path]);

    expect(await File(await alex.databasePath).exists(), isFalse);
    expect(await secure.read(key: alex.databaseKeyName), isNull);
    expect(
      await Directory(path.join(documents.path, 'accounts', 'alex')).exists(),
      isFalse,
    );
    expect(await older.exists(), isFalse);
    expect(await AccountStorage.activeUserId(), isNull);
    // Sam's diary is untouched.
    expect(await File(await sam.databasePath).exists(), isTrue);
    expect(await secure.read(key: sam.databaseKeyName), 'key');
  });
}
