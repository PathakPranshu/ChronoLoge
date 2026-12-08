import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import '../database/account_storage.dart';
import '../utils/file_helpers.dart';

/// Encrypts one account's diary files and creates short-lived clear copies for
/// playback.
class MediaEncryptionService {
  MediaEncryptionService(this._account, {FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  final AccountStorage _account;
  String get _storageKey => _account.mediaKeyName;
  static const _keyLengthBytes = 32;
  static const _fileHeader = <int>[0x43, 0x4c, 0x4d, 0x31]; // CLM1

  final FlutterSecureStorage _storage;
  final Random _random = Random.secure();
  Future<SecretKey>? _keyFuture;
  Future<void>? _playbackCleanup;

  // Yields each imported image after it is saved and encrypted.
  Stream<String> storeDiaryImages(
    String dateKey,
    List<XFile> images, {
    bool forSnippet = false,
  }) async* {
    if (images.isEmpty) return;
    final imagesFolder = await _account.folder('diary_images');
    final directory = Directory(
      path.join(imagesFolder.path, dateKey, forSnippet ? 'snippets' : null),
    );
    await directory.create(recursive: true);

    for (var index = 0; index < images.length; index++) {
      final image = images[index];
      final extension = path.extension(image.path).toLowerCase();
      final fileName =
          '${DateTime.now().microsecondsSinceEpoch}_$index'
          '${extension.isEmpty ? '.jpg' : extension}';
      final destination = path.join(directory.path, fileName);
      try {
        await image.saveTo(destination);
        await encryptFile(destination);
      } catch (_) {
        await deleteFileIfPresent(destination);
        rethrow;
      }
      yield destination;
    }
  }

  // Encrypts a media file in place, leaving already encrypted files untouched.
  Future<void> encryptFile(String filePath) async {
    final file = File(filePath);
    if (!await file.exists() || await _hasEncryptedHeader(file)) return;

    final key = await (await _getOrCreateKey()).extractBytes();
    await _encryptInBackground(filePath, key);
  }

  // AES here is plain Dart, so it runs on a background isolate: on the UI
  // thread a photo would freeze the screen for a noticeable moment. These are
  // static so the closures carry only the path and key.
  static Future<void> _encryptInBackground(String filePath, List<int> key) =>
      Isolate.run(() => _encryptFile(filePath, key));

  static Future<Uint8List> _decryptInBackground(
    String filePath,
    List<int> key,
  ) => Isolate.run(() => _decryptFile(filePath, key));

  static Future<void> _encryptFile(String filePath, List<int> key) async {
    final file = File(filePath);
    final algorithm = AesGcm.with256bits();
    final box = await algorithm.encrypt(
      await file.readAsBytes(),
      secretKey: SecretKey(key),
    );
    final encrypted = BytesBuilder(copy: false)
      ..add(_fileHeader)
      ..add(box.nonce)
      ..add(box.cipherText)
      ..add(box.mac.bytes);
    await file.writeAsBytes(encrypted.takeBytes(), flush: true);
  }

  static Future<Uint8List> _decryptFile(String filePath, List<int> key) async {
    final stored = await File(filePath).readAsBytes();
    if (!_startsWithHeader(stored)) return stored;
    final algorithm = AesGcm.with256bits();
    final box = SecretBox.fromConcatenation(
      Uint8List.sublistView(stored, _fileHeader.length),
      nonceLength: algorithm.nonceLength,
      macLength: algorithm.macAlgorithm.macLength,
    );
    final clear = await algorithm.decrypt(box, secretKey: SecretKey(key));
    return clear is Uint8List ? clear : Uint8List.fromList(clear);
  }

  // Encrypts each existing file in a collection for plaintext migration.
  Future<void> encryptFiles(Iterable<String> filePaths) async {
    for (final filePath in filePaths.toSet()) {
      await encryptFile(filePath);
    }
  }

  // Returns clear media bytes without writing them back to persistent storage.
  Future<Uint8List> decryptBytes(String filePath) async {
    final key = await (await _getOrCreateKey()).extractBytes();
    return _decryptInBackground(filePath, key);
  }

  // Returns the media key for the signed-in user's cloud backup.
  Future<String> exportKey() async {
    final keyBytes = await (await _getOrCreateKey()).extractBytes();
    return base64UrlEncode(keyBytes);
  }

  // Restores the media key before downloaded files are displayed or played.
  Future<void> importKey(String encodedKey) async {
    List<int> keyBytes;
    try {
      keyBytes = base64Url.decode(encodedKey);
    } on FormatException {
      throw StateError('The backup contains an invalid media key.');
    }
    if (keyBytes.length != _keyLengthBytes) {
      throw StateError('The backup contains an invalid media key.');
    }
    await _storage.write(key: _storageKey, value: encodedKey);
    _keyFuture = Future.value(SecretKey(keyBytes));
  }

  // Creates a temporary clear copy for players that require a file path.
  Future<String> createPlaybackCopy(String encryptedFilePath) async {
    final temporaryDirectory = await getTemporaryDirectory();
    final playbackDirectory = Directory(
      path.join(temporaryDirectory.path, 'chronologe_media_playback'),
    );
    await playbackDirectory.create(recursive: true);
    await _clearStalePlaybackFiles(playbackDirectory);
    final extension = path.extension(encryptedFilePath);
    final fileName =
        '${DateTime.now().microsecondsSinceEpoch}_${_random.nextInt(1 << 32)}'
        '$extension';
    final playbackFile = File(path.join(playbackDirectory.path, fileName));
    await playbackFile.writeAsBytes(
      await decryptBytes(encryptedFilePath),
      flush: true,
    );
    return playbackFile.path;
  }

  Future<void> _clearStalePlaybackFiles(Directory directory) async {
    return _playbackCleanup ??= _deleteStalePlaybackFiles(directory);
  }

  Future<void> _deleteStalePlaybackFiles(Directory directory) async {
    await for (final entity in directory.list()) {
      if (entity is File) {
        try {
          await entity.delete();
        } on FileSystemException {
          // A locked stale preview can be retried on a later launch.
        }
      }
    }
  }

  Future<SecretKey> _getOrCreateKey() async {
    return _keyFuture ??= _loadOrCreateKey();
  }

  Future<SecretKey> _loadOrCreateKey() async {
    final storedKey = await _storage.read(key: _storageKey);
    final keyBytes = storedKey == null || storedKey.isEmpty
        ? List<int>.generate(
            _keyLengthBytes,
            (_) => _random.nextInt(256),
            growable: false,
          )
        : base64Url.decode(storedKey);
    if (keyBytes.length != _keyLengthBytes) {
      throw StateError('The stored media encryption key is invalid.');
    }
    if (storedKey == null || storedKey.isEmpty) {
      await _storage.write(key: _storageKey, value: base64UrlEncode(keyBytes));
    }
    return SecretKey(keyBytes);
  }

  Future<bool> _hasEncryptedHeader(File file) async {
    final handle = await file.open();
    try {
      return _startsWithHeader(await handle.read(_fileHeader.length));
    } finally {
      await handle.close();
    }
  }

  static bool _startsWithHeader(List<int> bytes) {
    if (bytes.length < _fileHeader.length) return false;
    for (var index = 0; index < _fileHeader.length; index++) {
      if (bytes[index] != _fileHeader[index]) return false;
    }
    return true;
  }
}
