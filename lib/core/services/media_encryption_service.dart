import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import '../database/account_storage.dart';
import '../database/database_key_provider.dart';
import '../database/database_providers.dart';

enum MediaCategory {
  photo('photos'),
  thumbnail('thumbnails'),
  voiceMemo('voice_memos'),
  audioFile('audio');

  const MediaCategory(this.folderName);

  final String folderName;
}

final mediaEncryptionServiceProvider = Provider<MediaEncryptionService>((ref) {
  final accountStorage = ref.watch(accountStorageProvider);
  final keyProvider = ref.watch(databaseKeyProvider);
  return MediaEncryptionService(
    accountStorage: accountStorage,
    keyProvider: keyProvider,
  );
});

/// Encrypts and decrypts per-account media files at rest using AES-256-GCM.
class MediaEncryptionService {
  MediaEncryptionService({
    required AccountStorage accountStorage,
    required DatabaseKeyProvider keyProvider,
  }) : _accountStorage = accountStorage,
       _keyProvider = keyProvider;

  static const _tempPlaybackDirName = 'chronologe_decrypted_media';
  static const List<int> _magicHeader = [0x43, 0x4C, 0x4D, 0x31]; 

  final AccountStorage _accountStorage;
  final DatabaseKeyProvider _keyProvider;
  final AesGcm _algorithm = AesGcm.with256bits();
  final Random _random = Random.secure();

  SecretKey? _cachedKey;

  Future<SecretKey> _getSecretKey() async {
    final existing = _cachedKey;
    if (existing != null) return existing;

    final encodedKey = await _keyProvider.getOrCreateMediaKey();
    final keyBytes = base64Url.decode(encodedKey);
    final key = SecretKey(keyBytes);
    _cachedKey = key;
    return key;
  }

  /// Encrypts [sourceFile] into this account's isolated folder and returns the
  /// stored `.enc` file path. Deletes the temporary [sourceFile] by default.
  Future<String> encryptFile({
    required File sourceFile,
    required MediaCategory category,
    String? fileName,
    bool deleteSource = true,
  }) async {
    final bytes = await sourceFile.readAsBytes();
    final encryptedPath = await encryptBytes(
      bytes: bytes,
      category: category,
      fileName: fileName,
    );

    if (deleteSource && await sourceFile.exists()) {
      await sourceFile.delete();
    }

    return encryptedPath;
  }

  /// Encrypts raw [bytes] into this account's isolated folder and returns the
  /// stored `.enc` file path.
  Future<String> encryptBytes({
    required Uint8List bytes,
    required MediaCategory category,
    String? fileName,
  }) async {
    final secretKey = await _getSecretKey();
    final secretBox = await _algorithm.encrypt(bytes, secretKey: secretKey);

    final encryptedPayload = secretBox.concatenation();
    final output = BytesBuilder(copy: false)
      ..add(_magicHeader)
      ..add(encryptedPayload);

    final folder = await _accountStorage.folder(category.folderName);
    final resolvedName = _ensureEncExtension(
      fileName ?? _generateFileName(category.folderName),
    );
    final targetFile = File(path.join(folder.path, resolvedName));

    await targetFile.writeAsBytes(output.toBytes(), flush: true);
    return targetFile.path;
  }

  /// Decrypts an encrypted file directly into memory (ideal for `Image.memory`
  /// so plaintext photos are never written to disk).
  Future<Uint8List> decryptToBytes(String encryptedPath) async {
    final file = File(encryptedPath);
    if (!await file.exists()) {
      throw FileSystemException('Encrypted media file not found.', encryptedPath);
    }

    final rawBytes = await file.readAsBytes();
    final minLength =
        _magicHeader.length +
        _algorithm.nonceLength +
        _algorithm.macAlgorithm.macLength;

    if (rawBytes.length < minLength || !_hasValidHeader(rawBytes)) {
      throw const FormatException('Invalid or corrupted encrypted media file.');
    }

    final payload = Uint8List.sublistView(rawBytes, _magicHeader.length);
    final secretBox = SecretBox.fromConcatenation(
      payload,
      nonceLength: _algorithm.nonceLength,
      macLength: _algorithm.macAlgorithm.macLength,
    );

    final secretKey = await _getSecretKey();
    final clearBytes = await _algorithm.decrypt(
      secretBox,
      secretKey: secretKey,
    );
    return Uint8List.fromList(clearBytes);
  }

  /// Decrypts an encrypted audio file into a temporary file for playback.
  /// Always call [deleteTempFile] once the audio player closes.
  Future<File> decryptToTempFile(
    String encryptedPath, {
    String extension = '.m4a',
  }) async {
    final clearBytes = await decryptToBytes(encryptedPath);
    final tempDir = await _tempPlaybackDir();
    if (!await tempDir.exists()) {
      await tempDir.create(recursive: true);
    }

    final normalizedExt = extension.startsWith('.') ? extension : '.$extension';
    final tempFile = File(
      path.join(tempDir.path, '${_generateFileName('play')}$normalizedExt'),
    );
    await tempFile.writeAsBytes(clearBytes, flush: true);
    return tempFile;
  }

  /// Deletes a temporary decrypted playback file.
  Future<void> deleteTempFile(File tempFile) async {
    if (await tempFile.exists()) {
      await tempFile.delete();
    }
  }

  /// Permanently deletes an encrypted media file from disk (e.g. Trash cleaned).
  Future<void> deleteEncryptedFile(String encryptedPath) async {
    final file = File(encryptedPath);
    if (await file.exists()) {
      await file.delete();
    }
  }

  /// Startup sweep that removes any orphaned decrypted temporary audio files
  /// left behind if the app was force-closed during playback.
  static Future<void> cleanupTempDecryptedMedia() async {
    final tempDir = await _tempPlaybackDir();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  }

  static Future<Directory> _tempPlaybackDir() async {
    final baseTemp = await getTemporaryDirectory();
    return Directory(path.join(baseTemp.path, _tempPlaybackDirName));
  }

  bool _hasValidHeader(Uint8List bytes) {
    for (var i = 0; i < _magicHeader.length; i++) {
      if (bytes[i] != _magicHeader[i]) return false;
    }
    return true;
  }

  String _ensureEncExtension(String name) {
    return name.endsWith('.enc') ? name : '$name.enc';
  }

  String _generateFileName(String prefix) {
    final timestamp = DateTime.now().toUtc().microsecondsSinceEpoch;
    final suffix = _random.nextInt(1 << 32).toRadixString(16).padLeft(8, '0');
    return '${prefix}_${timestamp}_$suffix';
  }
}