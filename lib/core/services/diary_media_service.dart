import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import 'media_encryption_service.dart';

final diaryMediaServiceProvider = Provider<DiaryMediaService>((ref) {
  return DiaryMediaService(
    mediaEncryption: ref.watch(mediaEncryptionServiceProvider),
  );
});

class DiaryMediaService {
  DiaryMediaService({
    required this._mediaEncryption,
    ImagePicker? picker,
  }) : _picker = picker ?? ImagePicker();

  static const double _maxPhotoWidth = 1920;
  static const int _photoQuality = 90;
  static const int _thumbnailMaxWidth = 320;

  final MediaEncryptionService _mediaEncryption;
  final ImagePicker _picker;

  /// Picks multiple photos from the gallery, resizes them via ImagePicker,
  /// encrypts each at rest, and deletes the temporary picker files immediately.
  Future<List<String>> pickAndEncryptGalleryPhotos({int? limit}) async {
    final picked = await _picker.pickMultiImage(
      maxWidth: _maxPhotoWidth,
      imageQuality: _photoQuality,
      limit: limit,
    );
    if (picked.isEmpty) return const [];

    return _encryptPickedFiles(picked);
  }

  /// Captures a single photo from the camera, resizes it via ImagePicker,
  /// encrypts it at rest, and deletes the temporary file immediately.
  Future<String?> captureAndEncryptCameraPhoto() async {
    final picked = await _picker.pickImage(
      source: ImageSource.camera,
      maxWidth: _maxPhotoWidth,
      imageQuality: _photoQuality,
    );
    if (picked == null) return null;

    final encrypted = await _encryptPickedFiles([picked]);
    return encrypted.isEmpty ? null : encrypted.first;
  }

  /// Recovers any photos captured right before Android reclaimed the activity
  /// under memory pressure.
  Future<List<String>> recoverLostPhotos() async {
    if (!Platform.isAndroid) return const [];
    final response = await _picker.retrieveLostData();
    if (response.isEmpty) return const [];

    final files =
        response.files ??
        (response.file != null ? [response.file!] : const <XFile>[]);
    if (files.isEmpty) return const [];

    return _encryptPickedFiles(files);
  }

  /// Generates a low-resolution encrypted thumbnail from an already-encrypted
  /// diary photo (decrypted strictly in memory, never written as plaintext).
  Future<String> generateEncryptedThumbnail(
    String encryptedPhotoPath, {
    int targetWidth = _thumbnailMaxWidth,
  }) async {
    final sourceBytes = await _mediaEncryption.decryptToBytes(
      encryptedPhotoPath,
    );
    final thumbnailBytes = await _downscaleToPng(
      sourceBytes,
      targetWidth: targetWidth,
    );

    return _mediaEncryption.encryptBytes(
      bytes: thumbnailBytes,
      category: MediaCategory.thumbnail,
    );
  }

  Future<void> deleteEncryptedMedia(String encryptedPath) {
    return _mediaEncryption.deleteEncryptedFile(encryptedPath);
  }

  Future<List<String>> _encryptPickedFiles(List<XFile> pickedFiles) async {
    final encryptedPaths = <String>[];

    for (final xFile in pickedFiles) {
      final sourceFile = File(xFile.path);
      if (!await sourceFile.exists()) continue;

      final encryptedPath = await _mediaEncryption.encryptFile(
        sourceFile: sourceFile,
        category: MediaCategory.photo,
        deleteSource: true,
      );
      encryptedPaths.add(encryptedPath);
    }

    return encryptedPaths;
  }

  Future<Uint8List> _downscaleToPng(
    Uint8List sourceBytes, {
    required int targetWidth,
  }) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(sourceBytes);
    try {
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      try {
        final shouldResize = descriptor.width > targetWidth;
        final codec = await descriptor.instantiateCodec(
          targetWidth: shouldResize ? targetWidth : null,
        );
        try {
          final frame = await codec.getNextFrame();
          try {
            final byteData = await frame.image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            if (byteData == null) return sourceBytes;
            return byteData.buffer.asUint8List();
          } finally {
            frame.image.dispose();
          }
        } finally {
          codec.dispose();
        }
      } finally {
        descriptor.dispose();
      }
    } finally {
      buffer.dispose();
    }
  }
}