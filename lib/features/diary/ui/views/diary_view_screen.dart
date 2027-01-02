import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/routing/routes.dart';
import '../../../../core/services/media_encryption_service.dart';
import '../../../../core/services/voice_memo_service.dart';
import '../../../../core/utils/date_formatters.dart';
import '../../../settings/shared/diary_font_style.dart';
import '../../../settings/shared/providers/diary_font_provider.dart';
import '../../data/models/create_diary_models.dart';
import '../viewmodels/diary_view_viewmodel.dart';
import 'photo_viewer_screen.dart';
import 'widgets/create_diary_section.dart';

class DiaryViewScreen extends ConsumerStatefulWidget {
  const DiaryViewScreen({super.key, required this.date});

  final String date;

  @override
  ConsumerState<DiaryViewScreen> createState() => _DiaryViewScreenState();
}

class _DiaryViewScreenState extends ConsumerState<DiaryViewScreen> {
  final CarouselController _carouselController = CarouselController();
  late final VoiceMemoPlayerController _audioPlayer;
  String? _lastAudioError;

  @override
  void initState() {
    super.initState();
    _audioPlayer = VoiceMemoPlayerController(
      mediaEncryption: ref.read(mediaEncryptionServiceProvider),
    )..addListener(_onAudioStateChanged);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(diaryViewViewModelProvider.notifier).load(widget.date);
    });
  }

  void _onAudioStateChanged() {
    final err = _audioPlayer.state.errorMessage;
    if (err != null && err != _lastAudioError && mounted) {
      _lastAudioError = err;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(err)));
    } else if (err == null) {
      _lastAudioError = null;
    }
  }

  @override
  void dispose() {
    _carouselController.dispose();
    _audioPlayer
      ..removeListener(_onAudioStateChanged)
      ..dispose();
    super.dispose();
  }

  Future<void> _onTimelineTap() async {
    await _audioPlayer.stopAndCleanup();
    if (!mounted) return;
    await context.push(
      '${Routes.dayTimeline}?date=${widget.date}&readOnly=true',
    );
  }

  Future<void> _onPhotoTap(List<DayPhotoItem> photos, int index) async {
    await _audioPlayer.stopAndCleanup();
    if (!mounted) return;
    await context.push(
      Routes.photoViewer,
      extra: PhotoViewerArgs(photos: photos, initialIndex: index),
    );
  }

  // TODO: wire with (Diary Editor screen).
  Future<void> _onEditTap() async {
    HapticFeedback.selectionClick();
    await _audioPlayer.stopAndCleanup();
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(content: Text('Diary Editor will be wired soon.')),
      );
  }

  Future<void> _onDeleteSelected() async {
    await _audioPlayer.stopAndCleanup();
    if (!mounted) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final colors = Theme.of(dialogContext).colorScheme;
        return AlertDialog(
          title: const Text('Move Diary to Recycle Bin?'),
          content: const Text(
            'This diary entry will be moved to the Recycle Bin and kept for '
            '30 days before permanent deletion. You can restore it anytime '
            'within 30 days.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: colors.error,
                foregroundColor: colors.onError,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Move to Trash'),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted) return;

    final deleted = await ref
        .read(diaryViewViewModelProvider.notifier)
        .softDeleteDiary();

    if (deleted && mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Diary moved to Recycle Bin.')),
        );
      if (context.canPop()) {
        context.pop(true);
      } else {
        context.go(Routes.home);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;

    final state = ref.watch(diaryViewViewModelProvider);
    final notifier = ref.read(diaryViewViewModelProvider.notifier);
    final diaryFont =
        ref.watch(preferencesViewModelProvider).value ??
        DiaryFontStyle.fraunces;

    ref.listen<DiaryViewState>(diaryViewViewModelProvider, (prev, next) {
      if (next.errorMessage != null &&
          next.errorMessage != prev?.errorMessage) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(next.errorMessage!)));
      }
    });

    final parsedDate = DateTime.tryParse(widget.date) ?? DateTime.now();
    final entry = state.entry;
    final glowColor = entry?.mood.colorsOf(context).glowColor ?? colors.surface;

    return PopScope(
      onPopInvokedWithResult: (_, _) {
        _audioPlayer.stopAndCleanup();
      },
      child: Scaffold(
        backgroundColor: colors.surface,
        appBar: AppBar(
          backgroundColor: glowColor.withValues(alpha: 0.7),
          surfaceTintColor: Colors.transparent,
          bottomOpacity: 0,
          titleSpacing: 0,
          title: Text(AppDateFormatters.headerDate(parsedDate)),
          actions: [
            if (entry != null) ...[
              IconButton(
                tooltip: entry.isFavorite
                    ? 'Remove from favorites'
                    : 'Add to favorites',
                onPressed: state.isBusy
                    ? null
                    : () {
                        HapticFeedback.selectionClick();
                        notifier.toggleFavorite();
                      },
                icon: Icon(
                  entry.isFavorite
                      ? Icons.favorite_rounded
                      : Icons.favorite_border_rounded,
                  color: entry.isFavorite
                      ? colors.error
                      : colors.onSurfaceVariant,
                ),
              ),
              PopupMenuButton<String>(
                enabled: !state.isBusy,
                tooltip: 'More options',
                onSelected: (value) {
                  if (value == 'delete') _onDeleteSelected();
                },
                itemBuilder: (context) => [
                  PopupMenuItem<String>(
                    value: 'delete',
                    child: Row(
                      children: [
                        Icon(
                          Icons.delete_outline_rounded,
                          size: 20,
                          color: colors.error,
                        ),
                        const SizedBox(width: 12),
                        Text(
                          'Move to Recycle Bin',
                          style: textTheme.bodyMedium?.copyWith(
                            color: colors.error,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
        floatingActionButton: entry == null || state.isLoading
            ? null
            : FloatingActionButton.extended(
                elevation: 1,
                shape: const StadiumBorder(),
                enableFeedback: true,
                tooltip: "Edit Diary",
                onPressed: state.isBusy ? null : _onEditTap,
                icon: const Icon(Icons.edit_outlined),
                label: const Text('Edit'),
              ),
        body: state.isLoading
            ? const Center(child: CircularProgressIndicator())
            : Container(
                width: double.infinity,
                height: double.infinity,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [glowColor.withValues(alpha: 0.7), colors.surface],
                    stops: const [0.0, 0.48],
                  ),
                ),
                child: SafeArea(
                  top: false,
                  child: state.notFound || entry == null
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(32),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.menu_book_outlined,
                                  size: 48,
                                  color: colors.onSurfaceVariant.withValues(
                                    alpha: 0.6,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  'No diary found for this date',
                                  style: textTheme.titleMedium?.copyWith(
                                    color: colors.onSurface,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      : Column(
                          children: [
                            if (state.isBusy)
                              const LinearProgressIndicator(minHeight: 2),
                            Expanded(
                              child: SingleChildScrollView(
                                padding: const EdgeInsets.fromLTRB(
                                  20,
                                  8,
                                  20,
                                  104,
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      entry.title.isNotEmpty
                                          ? entry.title
                                          : AppDateFormatters.shortDate(
                                              parsedDate,
                                            ),
                                      style: diaryFont.titleStyle(
                                        textTheme.displaySmall?.copyWith(
                                          color: colors.onSurface,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 20),

                                    DaySnapshotSection(
                                      readOnly: true,
                                      mood: entry.mood,
                                      averageTemperatureC:
                                          entry.averageTemperatureC,
                                      locationCount: entry.locations.length,
                                      momentCount: entry.moments.length,
                                      onMoodTap: null,
                                      onTimelineTap: _onTimelineTap,
                                    ),

                                    if (entry.content.isNotEmpty) ...[
                                      const SizedBox(height: 22),
                                      SelectableText(
                                        entry.content,
                                        style: diaryFont.bodyStyle(
                                          textTheme.bodyLarge?.copyWith(
                                            color: colors.onSurface,
                                            height: 1.65,
                                          ),
                                        ),
                                      ),
                                    ],

                                    if (entry.photos.isNotEmpty) ...[
                                      const SizedBox(height: 24),
                                      Text(
                                        'Photos',
                                        style: textTheme.labelLarge?.copyWith(
                                          color: colors.onSurface,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      const SizedBox(height: 10),
                                      _DiaryPhotoCarousel(
                                        controller: _carouselController,
                                        photos: entry.photos,
                                        onTap: (index) =>
                                            _onPhotoTap(entry.photos, index),
                                      ),
                                    ],

                                    if (entry.voiceMemos.isNotEmpty) ...[
                                      const SizedBox(height: 24),
                                      ListenableBuilder(
                                        listenable: _audioPlayer,
                                        builder: (context, _) {
                                          return VoiceMemosSection(
                                            readOnly: true,
                                            memos: entry.voiceMemos,
                                            playbackState: _audioPlayer.state,
                                            onPlayTap: (memo) =>
                                                _audioPlayer.togglePlayback(
                                                  encryptedPath: memo.filePath,
                                                  fallbackDurationMs:
                                                      memo.durationMs,
                                                ),
                                            onSeek: (memo, progress) =>
                                                _audioPlayer.seekToProgress(
                                                  encryptedPath: memo.filePath,
                                                  progress: progress,
                                                  fallbackDurationMs:
                                                      memo.durationMs,
                                                ),
                                          );
                                        },
                                      ),
                                    ],

                                    if (entry.tags.isNotEmpty) ...[
                                      const SizedBox(height: 24),
                                      Text(
                                        'Tags',
                                        style: textTheme.labelLarge?.copyWith(
                                          color: colors.onSurface,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      const SizedBox(height: 10),
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 8,
                                        children: [
                                          for (final tag in entry.tags)
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 12,
                                                    vertical: 7,
                                                  ),
                                              decoration: BoxDecoration(
                                                color: colors.tertiaryContainer,
                                                borderRadius:
                                                    BorderRadius.circular(8),
                                                border: Border.all(
                                                  color: colors.tertiary
                                                      .withValues(alpha: 0.45),
                                                ),
                                              ),
                                              child: Text(
                                                tag,
                                                style: textTheme.labelMedium
                                                    ?.copyWith(
                                                      color: colors
                                                          .onTertiaryContainer,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                    ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                ),
              ),
      ),
    );
  }
}

class _DiaryPhotoCarousel extends StatelessWidget {
  const _DiaryPhotoCarousel({
    required this.controller,
    required this.photos,
    required this.onTap,
  });

  final CarouselController controller;
  final List<DayPhotoItem> photos;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final borderColor = Theme.of(context).colorScheme.outlineVariant
        .withValues(alpha: 0.6);

    if (photos.length == 1) {
      return GestureDetector(
        onTap: () => onTap(0),
        child: Container(
          height: 220,
          width: double.infinity,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: borderColor),
          ),
          clipBehavior: Clip.antiAlias,
          child: _EncryptedCarouselImage(filePath: photos.first.filePath),
        ),
      );
    }

    final weights = photos.length == 2
        ? const <int>[5, 2]
        : const <int>[4, 2, 1];

    return SizedBox(
      height: 200,
      child: CarouselView.weighted(
        controller: controller,
        itemClipBehavior: Clip.antiAlias,
        onTap: onTap,
        flexWeights: weights,
        itemSnapping: true,
        shrinkExtent: 76,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: BorderSide(color: borderColor),
        ),
        padding: const EdgeInsets.only(right: 8),
        children: [
          for (final photo in photos)
            OverflowBox(
              minWidth: 250,
              maxWidth: 250,
              maxHeight: 200,
              minHeight: 200,
              alignment: Alignment.center,
              child: _EncryptedCarouselImage(
                key: ValueKey(photo.filePath),
                filePath: photo.filePath,
              ),
            ),
        ],
      ),
    );
  }
}

class _EncryptedCarouselImage extends ConsumerStatefulWidget {
  const _EncryptedCarouselImage({super.key, required this.filePath});

  final String filePath;

  @override
  ConsumerState<_EncryptedCarouselImage> createState() =>
      _EncryptedCarouselImageState();
}

class _EncryptedCarouselImageState
    extends ConsumerState<_EncryptedCarouselImage> {
  static final Map<String, Future<Uint8List>> _cache = {};

  late Future<Uint8List> _bytesFuture;

  @override
  void initState() {
    super.initState();
    _bytesFuture = _load(widget.filePath);
  }

  @override
  void didUpdateWidget(covariant _EncryptedCarouselImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.filePath != widget.filePath) {
      _bytesFuture = _load(widget.filePath);
    }
  }

  Future<Uint8List> _load(String path) {
    return _cache.putIfAbsent(
      path,
      () => ref
          .read(mediaEncryptionServiceProvider)
          .decryptToBytes(path)
          .catchError((Object err, StackTrace st) {
            _cache.remove(path);
            Error.throwWithStackTrace(err, st);
          }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return FutureBuilder<Uint8List>(
      future: _bytesFuture,
      builder: (context, snapshot) {
        if (snapshot.hasData) {
          return Image.memory(
            snapshot.data!,
            fit: BoxFit.cover,
            width: double.infinity,
            height: double.infinity,
            gaplessPlayback: true,
          );
        }
        if (snapshot.hasError) {
          return Container(
            color: colors.surfaceContainerHighest,
            child: Icon(
              Icons.broken_image_outlined,
              color: colors.onSurfaceVariant,
            ),
          );
        }
        return Container(
          color: colors.surfaceContainerHigh,
          child: const Center(
            child: SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        );
      },
    );
  }
}
