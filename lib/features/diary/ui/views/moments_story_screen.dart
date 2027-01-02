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
import '../../shared/widgets/mood_face_icon.dart';
import 'photo_viewer_screen.dart';
import 'widgets/create_diary_section.dart';

class MomentsStoryArgs {
  const MomentsStoryArgs({
    required this.date,
    required this.moments,
    this.initialIndex = 0,
  });

  final String date;
  final List<DayMomentItem> moments;
  final int initialIndex;
}

class MomentsStoryScreen extends ConsumerStatefulWidget {
  const MomentsStoryScreen({
    super.key,
    required this.date,
    required this.moments,
    this.initialIndex = 0,
  });

  final String date;
  final List<DayMomentItem> moments;
  final int initialIndex;

  @override
  ConsumerState<MomentsStoryScreen> createState() => _MomentsStoryScreenState();
}

class _MomentsStoryScreenState extends ConsumerState<MomentsStoryScreen> {
  late final PageController _pageController;
  late final VoiceMemoPlayerController _audioPlayer;
  final Map<String, Future<Uint8List>> _photoCache = {};

  late int _currentIndex;
  String? _lastAudioError;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.moments.isEmpty
        ? 0
        : widget.initialIndex.clamp(0, widget.moments.length - 1);
    _pageController = PageController(initialPage: _currentIndex);
    _audioPlayer = VoiceMemoPlayerController(
      mediaEncryption: ref.read(mediaEncryptionServiceProvider),
    )..addListener(_onAudioStateChanged);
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
    _pageController.dispose();
    _audioPlayer
      ..removeListener(_onAudioStateChanged)
      ..dispose();
    super.dispose();
  }

  Future<Uint8List> _loadPhotoBytes(String filePath) {
    return _photoCache.putIfAbsent(
      filePath,
      () => ref
          .read(mediaEncryptionServiceProvider)
          .decryptToBytes(filePath)
          .catchError((Object err, StackTrace st) {
            _photoCache.remove(filePath);
            Error.throwWithStackTrace(err, st);
          }),
    );
  }

  void _jumpToPage(int index) {
    if (index < 0 || index >= widget.moments.length || index == _currentIndex) {
      return;
    }
    HapticFeedback.selectionClick();
    _pageController.animateToPage(
      index,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _openMomentPhotoViewer(
    DayMomentItem moment,
    int initialIndex,
  ) async {
    await _audioPlayer.stopAndCleanup();
    if (!mounted) return;

    final photoItems = moment.photos
        .map(
          (media) => DayPhotoItem(
            filePath: media.filePath,
            source: CreateDiaryMediaSource.moment,
            momentId: moment.id,
            momentMediaId: media.id,
            capturedAt: moment.capturedAt,
          ),
        )
        .toList(growable: false);

    await context.push(
      Routes.photoViewer,
      extra: PhotoViewerArgs(photos: photoItems, initialIndex: initialIndex),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;
    final isDark = theme.brightness == Brightness.dark;

    if (widget.moments.isEmpty) {
      return Scaffold(
        backgroundColor: colors.surface,
        appBar: AppBar(title: const Text('Moments')),
        body: const Center(child: Text('No moments captured for this day.')),
      );
    }

    final diaryFont =
        ref.watch(preferencesViewModelProvider).value ??
        DiaryFontStyle.fraunces;
    final parsedDate = DateTime.tryParse(widget.date) ?? DateTime.now();
    final activeMoment = widget.moments[_currentIndex];
    final activeMood = activeMoment.mood;
    final topColor =
        activeMood?.colorsOf(context).glowColor ?? colors.surfaceContainerHigh;

    return PopScope(
      onPopInvokedWithResult: (_, _) {
        _audioPlayer.stopAndCleanup();
      },
      child: Scaffold(
        backgroundColor: colors.surface,
        body: AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [topColor, colors.surface],
              stops: const [0.0, 0.52],
            ),
          ),
          child: SafeArea(
            child: Column(
              children: [
                // Top segmented story bars (tappable)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                  child: Row(
                    children: [
                      for (var i = 0; i < widget.moments.length; i++) ...[
                        Expanded(
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => _jumpToPage(i),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 220),
                                height: 3.5,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(999),
                                  color: i <= _currentIndex
                                      ? colors.onSurface.withValues(alpha: 0.85)
                                      : colors.onSurface.withValues(
                                          alpha: 0.22,
                                        ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (i != widget.moments.length - 1)
                          const SizedBox(width: 6),
                      ],
                    ],
                  ),
                ),

                // Story header (date, timestamp, close)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 2, 10, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              AppDateFormatters.clock(activeMoment.capturedAt),
                              style: textTheme.titleMedium?.copyWith(
                                color: colors.onSurface,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              '${AppDateFormatters.shortDate(parsedDate)} · '
                              'Moment ${_currentIndex + 1} of ${widget.moments.length}',
                              style: textTheme.labelMedium?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (activeMood != null) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: activeMood
                                .colorsOf(context)
                                .backgroundColor
                                .withValues(alpha: isDark ? 0.35 : 0.78),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                activeMood.label,
                                style: textTheme.labelMedium?.copyWith(
                                  color: isDark
                                      ? activeMood
                                            .colorsOf(context)
                                            .backgroundColor
                                      : activeMood.colorsOf(context).iconColor,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(width: 6),
                              MoodFaceIcon(
                                mood: activeMood,
                                size: 16,
                                showCircle: false,
                                usePillIcon: true,
                                iconColorOverride: isDark
                                    ? activeMood
                                          .colorsOf(context)
                                          .backgroundColor
                                    : activeMood.colorsOf(context).iconColor,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 4),
                      ],
                      IconButton(
                        tooltip: 'Close',
                        onPressed: () {
                          _audioPlayer.stopAndCleanup();
                          Navigator.of(context).pop();
                        },
                        icon: Icon(
                          Icons.close_rounded,
                          color: colors.onSurface,
                        ),
                      ),
                    ],
                  ),
                ),

                // Swipeable Moment flashcards
                Expanded(
                  child: PageView.builder(
                    controller: _pageController,
                    itemCount: widget.moments.length,
                    onPageChanged: (index) {
                      _audioPlayer.stopAndCleanup();
                      setState(() => _currentIndex = index);
                    },
                    itemBuilder: (context, index) {
                      final moment = widget.moments[index];
                      return _MomentFlashcardPage(
                        moment: moment,
                        diaryFont: diaryFont,
                        audioPlayer: _audioPlayer,
                        loadPhotoBytes: _loadPhotoBytes,
                        onPhotoTap: (photoIdx) =>
                            _openMomentPhotoViewer(moment, photoIdx),
                      );
                    },
                  ),
                ),

                // Bottom prev / next navigation bar
                if (widget.moments.length > 1)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        IconButton.filledTonal(
                          tooltip: 'Previous moment',
                          onPressed: _currentIndex > 0
                              ? () => _jumpToPage(_currentIndex - 1)
                              : null,
                          icon: const Icon(Icons.chevron_left_rounded),
                        ),
                        Text(
                          'Swipe to browse moments',
                          style: textTheme.labelMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                        IconButton.filledTonal(
                          tooltip: 'Next moment',
                          onPressed: _currentIndex < widget.moments.length - 1
                              ? () => _jumpToPage(_currentIndex + 1)
                              : null,
                          icon: const Icon(Icons.chevron_right_rounded),
                        ),
                      ],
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

class _MomentFlashcardPage extends StatelessWidget {
  const _MomentFlashcardPage({
    required this.moment,
    required this.diaryFont,
    required this.audioPlayer,
    required this.loadPhotoBytes,
    required this.onPhotoTap,
  });

  final DayMomentItem moment;
  final DiaryFontStyle diaryFont;
  final VoiceMemoPlayerController audioPlayer;
  final Future<Uint8List> Function(String filePath) loadPhotoBytes;
  final ValueChanged<int> onPhotoTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;
    final photos = moment.photos;
    final voiceMemos = moment.voiceMemos
        .map(
          (media) => DayAudioItem(
            id: media.id,
            filePath: media.filePath,
            source: CreateDiaryMediaSource.moment,
            createdAt: media.createdAt,
            durationMs: media.durationMs,
            transcript: media.transcript,
            transcriptLanguage: media.transcriptLanguage,
            momentId: moment.id,
            waveform: media.waveform,
          ),
        )
        .toList(growable: false);

    final hasNote = moment.note != null && moment.note!.trim().isNotEmpty;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: colors.surfaceContainerLowest.withValues(alpha: 0.92),
          borderRadius: BorderRadius.circular(28),
          border: Border.all(
            color: colors.outlineVariant.withValues(alpha: 0.65),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (photos.isNotEmpty) ...[
              _MomentStoryPhotos(
                photos: photos,
                loadPhotoBytes: loadPhotoBytes,
                onPhotoTap: onPhotoTap,
              ),
              if (hasNote || voiceMemos.isNotEmpty) const SizedBox(height: 20),
            ],

            if (hasNote) ...[
              SelectableText(
                moment.note!.trim(),
                style: diaryFont.bodyStyle(
                  textTheme.bodyLarge?.copyWith(
                    color: colors.onSurface,
                    fontSize: 17,
                    height: 1.65,
                  ),
                ),
              ),
              if (voiceMemos.isNotEmpty) const SizedBox(height: 20),
            ],

            if (voiceMemos.isNotEmpty)
              ListenableBuilder(
                listenable: audioPlayer,
                builder: (context, _) {
                  return VoiceMemosSection(
                    readOnly: true,
                    memos: voiceMemos,
                    playbackState: audioPlayer.state,
                    onPlayTap: (memo) => audioPlayer.togglePlayback(
                      encryptedPath: memo.filePath,
                      fallbackDurationMs: memo.durationMs,
                    ),
                    onSeek: (memo, progress) => audioPlayer.seekToProgress(
                      encryptedPath: memo.filePath,
                      progress: progress,
                      fallbackDurationMs: memo.durationMs,
                    ),
                  );
                },
              ),

            if (!hasNote && photos.isEmpty && voiceMemos.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 28),
                child: Center(
                  child: Text(
                    moment.mood != null
                        ? 'Checked in feeling ${moment.mood!.label.toLowerCase()}.'
                        : 'Moment captured at ${AppDateFormatters.clock(moment.capturedAt)}.',
                    textAlign: TextAlign.center,
                    style: textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _MomentStoryPhotos extends StatelessWidget {
  const _MomentStoryPhotos({
    required this.photos,
    required this.loadPhotoBytes,
    required this.onPhotoTap,
  });

  final List<MomentMediaItem> photos;
  final Future<Uint8List> Function(String filePath) loadPhotoBytes;
  final ValueChanged<int> onPhotoTap;

  @override
  Widget build(BuildContext context) {
    final borderColor = Theme.of(
      context,
    ).colorScheme.outlineVariant.withValues(alpha: 0.55);

    if (photos.length == 1) {
      return GestureDetector(
        onTap: () => onPhotoTap(0),
        child: Container(
          height: 250,
          width: double.infinity,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: borderColor),
          ),
          clipBehavior: Clip.antiAlias,
          child: _DecryptedMomentImage(
            bytesFuture: loadPhotoBytes(photos.first.filePath),
          ),
        ),
      );
    }

    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: photos.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
        childAspectRatio: 1.0,
      ),
      itemBuilder: (context, index) {
        return GestureDetector(
          onTap: () => onPhotoTap(index),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: borderColor),
            ),
            clipBehavior: Clip.antiAlias,
            child: _DecryptedMomentImage(
              bytesFuture: loadPhotoBytes(photos[index].filePath),
            ),
          ),
        );
      },
    );
  }
}

class _DecryptedMomentImage extends StatelessWidget {
  const _DecryptedMomentImage({required this.bytesFuture});

  final Future<Uint8List> bytesFuture;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return FutureBuilder<Uint8List>(
      future: bytesFuture,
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