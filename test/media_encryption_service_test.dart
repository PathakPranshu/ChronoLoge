import 'dart:io';
import 'dart:typed_data';

import 'package:chronologe/core/database/account_storage.dart';
import 'package:chronologe/core/services/media_encryption_service.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as path;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  test('stores encrypted images in the account\'s diary and snippet folders', () async {
    final documents = await Directory.systemTemp.createTemp(
      'chronologe_media_test_',
    );
    addTearDown(() async {
      messenger.setMockMethodCallHandler(channel, null);
      await documents.delete(recursive: true);
    });
    messenger.setMockMethodCallHandler(channel, (_) async => documents.path);
    FlutterSecureStorage.setMockInitialValues({});
    final media = MediaEncryptionService(const AccountStorage('alex'));
    final clear = Uint8List.fromList([1, 2, 3, 4]);
    final image = XFile.fromData(clear, path: 'sample.PNG');
    const date = '2026-12-01';

    for (final forSnippet in [false, true]) {
      final saved = await media.storeDiaryImages(date, [
        image,
      ], forSnippet: forSnippet).single;
      expect(
        path.dirname(saved),
        path.join(
          documents.path,
          'accounts',
          'alex',
          'diary_images',
          date,
          forSnippet ? 'snippets' : null,
        ),
      );
      expect(path.extension(saved), '.png');
      expect(await File(saved).readAsBytes(), isNot(equals(clear)));
      expect(await media.decryptBytes(saved), clear);
    }

    final missing = XFile(path.join(documents.path, 'missing.png'));
    final first = <String>[];
    await expectLater(() async {
      await for (final saved in media.storeDiaryImages(date, [
        image,
        missing,
      ])) {
        first.add(saved);
      }
    }, throwsA(isA<FileSystemException>()));
    // Callers can keep the first image or roll it back if their save needs to.
    expect(first, hasLength(1));
    expect(await media.decryptBytes(first.single), clear);
    final diaryFolder = Directory(path.dirname(first.single));
    expect(await diaryFolder.list().where((file) => file is File).length, 2);
  });
}
