import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../../core/services/media_encryption_service.dart';

class EncryptedPhotoTile extends ConsumerStatefulWidget {
  const EncryptedPhotoTile({
    super.key,
    required this.filePath,
    this.size = 78,
    this.borderRadius = 14,
    this.showMomentBadge = false,
    this.onRemove,
    this.onTap,
  });

  final String filePath;
  final double size;
  final double borderRadius;
  final bool showMomentBadge;
  final VoidCallback? onRemove;
  final VoidCallback? onTap;

  @override
  ConsumerState<EncryptedPhotoTile> createState() => _EncryptedPhotoTileState();
}

class _EncryptedPhotoTileState extends ConsumerState<EncryptedPhotoTile> {
  late Future<Uint8List> _bytesFuture;

  @override
  void initState() {
    super.initState();
    _bytesFuture = _loadBytes();
  }

  @override
  void didUpdateWidget(covariant EncryptedPhotoTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.filePath != widget.filePath) {
      _bytesFuture = _loadBytes();
    }
  }

  Future<Uint8List> _loadBytes() {
    return ref
        .read(mediaEncryptionServiceProvider)
        .decryptToBytes(widget.filePath);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(widget.borderRadius),
              child: Material(
                color: colors.surfaceContainerHighest,
                shape: RoundedRectangleBorder(
                  side: BorderSide(width: 0.5, color: colors.outlineVariant),
                  borderRadius: BorderRadius.circular(widget.borderRadius)
                ),
                child: InkWell(
                  onTap: widget.onTap,
                  child: FutureBuilder<Uint8List>(
                    future: _bytesFuture,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState == ConnectionState.waiting) {
                        return Center(
                          child: SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: colors.primary,
                            ),
                          ),
                        );
                      }

                      final bytes = snapshot.data;
                      if (snapshot.hasError || bytes == null) {
                        return Center(
                          child: Icon(
                            Icons.broken_image_outlined,
                            size: 24,
                            color: colors.onSurfaceVariant,
                          ),
                        );
                      }

                      return Image.memory(
                        bytes,
                        fit: BoxFit.cover,
                        gaplessPlayback: true,
                      );
                    },
                  ),
                ),
              ),
            ),
          ),

          if (widget.showMomentBadge)
            Positioned(
              left: 6,
              bottom: 6,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Icon(
                  Icons.bolt_rounded,
                  size: 12,
                  color: Colors.white,
                ),
              ),
            ),

          if (widget.onRemove != null)
            Positioned(
              top: 5,
              right: 5,
              child: Material(
                color: colors.surface.withValues(alpha: 0.92),
                shape: const CircleBorder(),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: widget.onRemove,
                  child: Padding(
                    padding: const EdgeInsets.all(3),
                    child: Icon(
                      Icons.close_rounded,
                      size: 13,
                      color: colors.error,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}