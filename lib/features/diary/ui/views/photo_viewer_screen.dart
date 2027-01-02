import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gal/gal.dart';

import '../../../../core/services/media_encryption_service.dart';
import '../../../../core/utils/date_formatters.dart';
import '../../data/models/create_diary_models.dart';

class PhotoViewerArgs {
  const PhotoViewerArgs({
    required this.photos,
    this.initialIndex = 0,
  });

  final List<DayPhotoItem> photos;
  final int initialIndex;
}

class PhotoViewerScreen extends ConsumerStatefulWidget {
  const PhotoViewerScreen({
    super.key,
    required this.photos,
    this.initialIndex = 0,
  });

  final List<DayPhotoItem> photos;
  final int initialIndex;

  @override
  ConsumerState<PhotoViewerScreen> createState() => _PhotoViewerScreenState();
}

class _PhotoViewerScreenState extends ConsumerState<PhotoViewerScreen> {
  late final PageController _pageController;
  final Map<String, Future<Uint8List>> _bytesCache = {};

  late int _currentIndex;
  bool _isZoomedIn = false;
  bool _isChromeVisible = true;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.photos.isEmpty
        ? 0
        : widget.initialIndex.clamp(0, widget.photos.length - 1);
    _pageController = PageController(initialPage: _currentIndex);
  }

  @override
  void dispose() {
    _pageController.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  Future<Uint8List> _loadBytes(String filePath) {
    return _bytesCache.putIfAbsent(
      filePath,
      () => ref
          .read(mediaEncryptionServiceProvider)
          .decryptToBytes(filePath)
          .catchError((Object err, StackTrace st) {
            _bytesCache.remove(filePath);
            Error.throwWithStackTrace(err, st);
          }),
    );
  }

  void _toggleChrome() {
    setState(() {
      _isChromeVisible = !_isChromeVisible;
    });
    SystemChrome.setEnabledSystemUIMode(
      _isChromeVisible
          ? SystemUiMode.edgeToEdge
          : SystemUiMode.immersiveSticky,
    );
  }

  void _restoreSystemUi() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }

  Future<void> _saveCurrentPhoto() async {
    if (_isSaving || widget.photos.isEmpty) return;

    setState(() => _isSaving = true);
    try {
      final hasAccess = await Gal.hasPermission(toAlbum: true);
      if (!hasAccess) {
        final granted = await Gal.hasPermission(toAlbum: true);
        if (!granted) {
          _showSnackBar(
            'Gallery permission denied. Enable it in Settings to save photos.',
          );
          return;
        }
      }

      final currentPhoto = widget.photos[_currentIndex];
      final bytes = await _loadBytes(currentPhoto.filePath);

      await Gal.putImageBytes(
        bytes,
        album: 'ChronoLoge',
        name: 'chronologe_${DateTime.now().millisecondsSinceEpoch}',
      );

      HapticFeedback.lightImpact();
      _showSnackBar('Saved to Gallery (ChronoLoge album).');
    } on GalException catch (e) {
      final message = switch (e.type) {
        GalExceptionType.permissionDenied =>
          'Gallery permission denied. Enable it in Settings to save photos.',
        GalExceptionType.notEnoughSpace =>
          'Not enough storage space to save this photo.',
        GalExceptionType.notSupportedFormat =>
          'Unsupported image format.',
        _ => 'Could not save photo to Gallery.',
      };
      _showSnackBar(message);
    } catch (_) {
      _showSnackBar('Could not save photo to Gallery. Please try again.');
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  void _showSnackBar(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    if (widget.photos.isEmpty) {
      return Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          foregroundColor: Colors.white,
        ),
        body: const Center(
          child: Text(
            'No photos to display',
            style: TextStyle(color: Colors.white70),
          ),
        ),
      );
    }

    final currentPhoto = widget.photos[_currentIndex];
    final topPadding = MediaQuery.of(context).padding.top;

    return PopScope(
      onPopInvokedWithResult: (_, _) => _restoreSystemUi(),
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Scaffold(
          backgroundColor: Colors.black,
          extendBody: true,
          extendBodyBehindAppBar: true,
          body: Stack(
            children: [
              PageView.builder(
                controller: _pageController,
                itemCount: widget.photos.length,
                physics: _isZoomedIn
                    ? const NeverScrollableScrollPhysics()
                    : const BouncingScrollPhysics(),
                onPageChanged: (index) {
                  setState(() {
                    _currentIndex = index;
                    _isZoomedIn = false;
                  });
                },
                itemBuilder: (context, index) {
                  final photo = widget.photos[index];
                  return _ZoomableEncryptedPhoto(
                    key: ValueKey(photo.filePath),
                    bytesFuture: _loadBytes(photo.filePath),
                    onTap: _toggleChrome,
                    onZoomChanged: (isZoomed) {
                      if (_isZoomedIn != isZoomed && mounted) {
                        setState(() => _isZoomedIn = isZoomed);
                      }
                    },
                  );
                },
              ),

              // Top overlay chrome (back, counter, moment timestamp, download)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: IgnorePointer(
                  ignoring: !_isChromeVisible,
                  child: AnimatedOpacity(
                    opacity: _isChromeVisible ? 1.0 : 0.0,
                    duration: const Duration(milliseconds: 200),
                    curve: Curves.easeOut,
                    child: Container(
                      padding: EdgeInsets.fromLTRB(4, topPadding + 4, 8, 20),
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Color(0xB3000000),
                            Color(0x00000000),
                          ],
                        ),
                      ),
                      child: Row(
                        children: [
                          IconButton(
                            tooltip: 'Back',
                            onPressed: () {
                              _restoreSystemUi();
                              Navigator.of(context).pop();
                            },
                            icon: const Icon(
                              Icons.arrow_back_rounded,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  '${_currentIndex + 1} / ${widget.photos.length}',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                if (currentPhoto.isFromMoment)
                                  Text(
                                    currentPhoto.capturedAt != null
                                        ? 'Moment · ${AppDateFormatters.clock(currentPhoto.capturedAt!)}'
                                        : 'Moment photo',
                                    style: const TextStyle(
                                      color: Colors.white70,
                                      fontSize: 12,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: 'Save to Gallery',
                            onPressed: _isSaving ? null : _saveCurrentPhoto,
                            icon: _isSaving
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Icon(
                                    Icons.save_alt_rounded,
                                    color: Colors.white,
                                  ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ZoomableEncryptedPhoto extends StatefulWidget {
  const _ZoomableEncryptedPhoto({
    super.key,
    required this.bytesFuture,
    required this.onTap,
    required this.onZoomChanged,
  });

  final Future<Uint8List> bytesFuture;
  final VoidCallback onTap;
  final ValueChanged<bool> onZoomChanged;

  @override
  State<_ZoomableEncryptedPhoto> createState() =>
      _ZoomableEncryptedPhotoState();
}

class _ZoomableEncryptedPhotoState extends State<_ZoomableEncryptedPhoto>
    with SingleTickerProviderStateMixin {
  final TransformationController _transformationController =
      TransformationController();
  late final AnimationController _zoomAnimController;
  Animation<Matrix4>? _zoomAnimation;

  Offset _doubleTapPosition = Offset.zero;
  bool _isZoomed = false;

  @override
  void initState() {
    super.initState();
    _zoomAnimController =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 220),
        )..addListener(() {
          final anim = _zoomAnimation;
          if (anim != null) {
            _transformationController.value = anim.value;
          }
        });
    _transformationController.addListener(_handleMatrixChanged);
  }

  @override
  void dispose() {
    _transformationController.removeListener(_handleMatrixChanged);
    _transformationController.dispose();
    _zoomAnimController.dispose();
    super.dispose();
  }

  void _handleMatrixChanged() {
    final scale = _transformationController.value.getMaxScaleOnAxis();
    final nowZoomed = scale > 1.02;
    if (nowZoomed != _isZoomed) {
      _isZoomed = nowZoomed;
      widget.onZoomChanged(nowZoomed);
    }
  }

  void _handleDoubleTap(Size viewportSize) {
    final currentScale = _transformationController.value.getMaxScaleOnAxis();
    final Matrix4 targetMatrix;

    if (currentScale > 1.05) {
      targetMatrix = Matrix4.identity();
    } else {
      const targetScale = 2.5;
      final dx = (-_doubleTapPosition.dx * (targetScale - 1))
          .clamp(viewportSize.width * (1 - targetScale), 0.0);
      final dy = (-_doubleTapPosition.dy * (targetScale - 1))
          .clamp(viewportSize.height * (1 - targetScale), 0.0);

      targetMatrix = Matrix4.identity()
        ..setEntry(0, 0, targetScale)
        ..setEntry(1, 1, targetScale)
        ..setEntry(0, 3, dx)
        ..setEntry(1, 3, dy);
    }

    _zoomAnimation = Matrix4Tween(
      begin: _transformationController.value,
      end: targetMatrix,
    ).animate(
      CurvedAnimation(
        parent: _zoomAnimController,
        curve: Curves.easeOutCubic,
      ),
    );
    _zoomAnimController.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List>(
      future: widget.bytesFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(
            child: CircularProgressIndicator(color: Colors.white),
          );
        }

        final bytes = snapshot.data;
        if (snapshot.hasError || bytes == null) {
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.broken_image_outlined,
                    size: 48,
                    color: Colors.white54,
                  ),
                  SizedBox(height: 12),
                  Text(
                    'Unable to open photo',
                    style: TextStyle(color: Colors.white70),
                  ),
                ],
              ),
            ),
          );
        }

        return LayoutBuilder(
          builder: (context, constraints) {
            final viewportSize = Size(
              constraints.maxWidth,
              constraints.maxHeight,
            );
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onTap,
              onDoubleTapDown: (details) {
                _doubleTapPosition = details.localPosition;
              },
              onDoubleTap: () => _handleDoubleTap(viewportSize),
              child: InteractiveViewer(
                transformationController: _transformationController,
                minScale: 1.0,
                maxScale: 4.0,
                panEnabled: _isZoomed,
                scaleEnabled: true,
                child: SizedBox(
                  width: viewportSize.width,
                  height: viewportSize.height,
                  child: Center(
                    child: Image.memory(
                      bytes,
                      fit: BoxFit.contain,
                      gaplessPlayback: true,
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}