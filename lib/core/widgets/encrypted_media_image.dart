import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/media_encryption_provider.dart';
import '../services/media_encryption_service.dart';

/// Shows one of the diary's encrypted photos.
///
/// The photo is decrypted off the UI thread, decoded at about the size it is
/// shown (not the stored 2048 px) and kept in Flutter's image cache by path,
/// so scrolling back to it doesn't decrypt and decode it again.
class EncryptedMediaImage extends ConsumerWidget {
  const EncryptedMediaImage({
    required this.filePath,
    this.fit = BoxFit.cover,
    super.key,
  });

  final String filePath;
  final BoxFit fit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).colorScheme;
    final service = ref.watch(mediaEncryptionServiceProvider);
    return LayoutBuilder(
      builder: (context, constraints) {
        ImageProvider image = EncryptedFileImage(filePath, service);
        final side = [
          constraints.maxWidth,
          constraints.maxHeight,
        ].where((value) => value.isFinite).fold(0.0, max);
        if (side > 0) {
          // Twice the box's longer side, so even a wide photo filling a tall
          // box (BoxFit.cover) stays sharp.
          final pixels = (side * 2 * MediaQuery.devicePixelRatioOf(context))
              .round();
          image = ResizeImage(
            image,
            width: pixels,
            height: pixels,
            policy: ResizeImagePolicy.fit,
          );
        }
        return Image(
          image: image,
          fit: fit,
          gaplessPlayback: true,
          frameBuilder: (context, child, frame, loadedAtOnce) =>
              frame != null || loadedAtOnce
              ? child
              : ColoredBox(
                  color: colors.surfaceContainerLow,
                  child: const Center(
                    child: SizedBox.square(
                      dimension: 22,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                ),
          errorBuilder: (context, error, stackTrace) => ColoredBox(
            color: colors.surfaceContainerHighest,
            child: Icon(
              Icons.broken_image_outlined,
              color: colors.onSurfaceVariant,
              size: 36,
            ),
          ),
        );
      },
    );
  }
}

/// An encrypted photo file as an image source, cached by its path.
@immutable
class EncryptedFileImage extends ImageProvider<EncryptedFileImage> {
  const EncryptedFileImage(this.filePath, this.service);

  final String filePath;
  final MediaEncryptionService service;

  @override
  Future<EncryptedFileImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    EncryptedFileImage key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(
    codec: _decode(decode),
    scale: 1,
    debugLabel: filePath,
  );

  Future<ui.Codec> _decode(ImageDecoderCallback decode) async {
    final bytes = await service.decryptBytes(filePath);
    return decode(await ui.ImmutableBuffer.fromUint8List(bytes));
  }

  // Each saved photo has its own file name, so the path identifies it.
  @override
  bool operator ==(Object other) =>
      other is EncryptedFileImage && other.filePath == filePath;

  @override
  int get hashCode => filePath.hashCode;
}
