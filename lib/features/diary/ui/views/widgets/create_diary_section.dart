import 'package:chronologe/core/utils/large_button.dart';
import 'package:flutter/material.dart';

import '../../../../../core/services/voice_memo_service.dart';
import '../../../data/models/create_diary_models.dart';
import '../../../data/models/diary_mood.dart';
import '../../../shared/widgets/mood_face_icon.dart';
import 'audio_waveform_view.dart';
import 'encrypted_photo_tile.dart';

/// Mood and average Temperature pill with Timeline & Moments navigation bar.
class DaySnapshotSection extends StatelessWidget {
  const DaySnapshotSection({
    super.key,
    required this.mood,
    required this.averageTemperatureC,
    required this.locationCount,
    required this.momentCount,
    this.onMoodTap,
    this.onTimelineTap,
    this.readOnly = false,
  });

  final DiaryMood mood;
  final double? averageTemperatureC;
  final int locationCount;
  final int momentCount;
  final VoidCallback? onMoodTap;
  final VoidCallback? onTimelineTap;
  final bool readOnly;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;
    final moodColors = mood.colorsOf(context);
    final isDark = theme.brightness == Brightness.dark;

    final weatherBg = isDark
        ? const Color.fromARGB(255, 130, 199, 255)
        : const Color(0xFFCDE9FF);
    final weatherFg = isDark
        ? const Color.fromARGB(255, 0, 43, 75)
        : const Color(0xFF143047);

    final timelineLabel = _buildTimelineSummary(locationCount, momentCount);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Flexible(
              flex: 5,
              child: Material(
                color: moodColors.backgroundColor.withValues(
                  alpha: isDark ? 0.35 : 0.72,
                ),
                borderRadius: BorderRadius.circular(999),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: onMoodTap,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            'Mood: ${mood.label}',
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.titleSmall?.copyWith(
                              color: isDark
                                  ? moodColors.backgroundColor
                                  : moodColors.iconColor,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        MoodFaceIcon(
                          mood: mood,
                          size: 18,
                          showCircle: false,
                          usePillIcon: true,
                          iconColorOverride: isDark
                              ? moodColors.backgroundColor
                              : moodColors.iconColor,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 6,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: weatherBg,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  averageTemperatureC != null
                      ? (readOnly
                            ? 'Avg. temp.: ${averageTemperatureC!.round()}°C'
                            : "Today's avg. temp.: ${averageTemperatureC!.round()}°C")
                      : (readOnly
                            ? 'No weather recorded'
                            : 'No weather data yet'),
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: textTheme.titleSmall?.copyWith(color: weatherFg),
                ),
              ),
            ),
          ],
        ),
        if (onTimelineTap != null) ...[
          const SizedBox(height: 12),
          Material(
            color: colors.surfaceContainerLow.withValues(
              alpha: isDark ? 0.55 : 0.65,
            ),
            shape: RoundedRectangleBorder(
              side: BorderSide(
                width: 1,
                color: colors.outline.withValues(alpha: 0.5),
              ),
              borderRadius: BorderRadius.circular(14),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTimelineTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 14,
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.timeline_outlined,
                      size: 20,
                      color: colors.onSurface,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        timelineLabel,
                        style: textTheme.bodyLarge?.copyWith(
                          color: colors.onSurface,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      color: colors.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  String _buildTimelineSummary(int locations, int moments) {
    if (locations == 0 && moments == 0) {
      return 'Timeline & Moments';
    }
    final parts = <String>[];
    if (locations > 0) {
      parts.add('$locations${locations == 1 ? 'Location' : 'Locations'}');
    }
    if (moments > 0) {
      parts.add('$moments${moments == 1 ? 'Moment' : 'Moments'}');
    }
    return parts.join(' · ');
  }
}

/// Horizontal strip for encrypted day and moment photos with option to "+ Add" photos.
class AddedPhotosSection extends StatelessWidget {
  const AddedPhotosSection({
    super.key,
    required this.photos,
    required this.onAddPhoto,
    required this.onRemovePhoto,
  });

  final List<DayPhotoItem> photos;
  final VoidCallback onAddPhoto;
  final ValueChanged<DayPhotoItem> onRemovePhoto;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;
    final reversedPhotos = photos.reversed.toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Added Photos',
          style: textTheme.labelLarge?.copyWith(
            color: colors.onSurface,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 82,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: photos.length + 1,
            separatorBuilder: (_, _) => const SizedBox(width: 6),
            itemBuilder: (context, index) {
              if (index == 0) {
                return Material(
                  color: Colors.transparent,
                  borderRadius: BorderRadius.circular(14),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: onAddPhoto,
                    child: Container(
                      width: 82,
                      height: 82,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: colors.outline.withValues(alpha: 0.7),
                          width: 1.2,
                        ),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.add_rounded,
                            size: 24,
                            color: colors.onSurface,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Add',
                            style: textTheme.labelMedium?.copyWith(
                              color: colors.onSurface,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }

              final photo = reversedPhotos[index - 1];
              return EncryptedPhotoTile(
                filePath: photo.filePath,
                size: 82,
                borderRadius: 14,
                showMomentBadge: photo.isFromMoment,
                onRemove: () => onRemovePhoto(photo),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Voice memos list (day inputs + moment memos) with live playback state,
/// optional language badge & delete (hidden when [readOnly] is true).
class VoiceMemosSection extends StatelessWidget {
  const VoiceMemosSection({
    super.key,
    required this.memos,
    required this.playbackState,
    required this.onPlayTap,
    required this.onSeek,
    this.onRemoveMemo,
    this.onChangeLanguage,
    this.readOnly = false,
  });

  final List<DayAudioItem> memos;
  final VoiceMemoPlaybackState playbackState;
  final ValueChanged<DayAudioItem> onPlayTap;
  final void Function(DayAudioItem memo, double progress) onSeek;
  final ValueChanged<DayAudioItem>? onRemoveMemo;
  final void Function(DayAudioItem memo, String language)? onChangeLanguage;
  final bool readOnly;

  @override
  Widget build(BuildContext context) {
    if (readOnly && memos.isEmpty) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Voice Memos',
          style: textTheme.labelLarge?.copyWith(
            color: colors.onSurface,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 10),
        if (memos.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            decoration: BoxDecoration(
              color: colors.surfaceContainerLow,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: colors.outlineVariant.withValues(alpha: 0.6),
              ),
            ),
            child: Text(
              'Tap the mic button below to record a voice memo.',
              style: textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          )
        else
          Column(
            children: [
              for (var i = 0; i < memos.length; i++) ...[
                _VoiceMemoCard(
                  memo: memos[i],
                  playbackState: playbackState,
                  readOnly: readOnly,
                  onPlayTap: () => onPlayTap(memos[i]),
                  onSeek: (progress) => onSeek(memos[i], progress),
                  onRemove: onRemoveMemo == null
                      ? null
                      : () => onRemoveMemo!(memos[i]),
                  onChangeLanguage: onChangeLanguage == null
                      ? null
                      : (lang) => onChangeLanguage!(memos[i], lang),
                ),
                if (i != memos.length - 1) const SizedBox(height: 10),
              ],
            ],
          ),
      ],
    );
  }
}

class _VoiceMemoCard extends StatelessWidget {
  const _VoiceMemoCard({
    required this.memo,
    required this.playbackState,
    required this.onPlayTap,
    required this.onSeek,
    this.onRemove,
    this.onChangeLanguage,
    this.readOnly = false,
  });

  final DayAudioItem memo;
  final VoiceMemoPlaybackState playbackState;
  final VoidCallback onPlayTap;
  final ValueChanged<double> onSeek;
  final VoidCallback? onRemove;
  final ValueChanged<String>? onChangeLanguage;
  final bool readOnly;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;
    final langLabel =
        TranscriptLanguagePresets.codes[memo.transcriptLanguage] ??
        memo.transcriptLanguage.toUpperCase();

    final isActive = playbackState.isActive(memo.filePath);
    final isLoading = isActive && playbackState.isLoading;
    final isPlaying = isActive && playbackState.isPlaying;
    final waveformSamples = memo.waveform;

    final totalDurationMs = (isActive && playbackState.durationMs > 0)
        ? playbackState.durationMs
        : memo.durationMs;
    final durationLabel = isActive
        ? '${_formatDuration(playbackState.positionMs)} / '
              '${_formatDuration(totalDurationMs)}'
        : _formatDuration(totalDurationMs);

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isActive
              ? colors.primary.withValues(alpha: 0.6)
              : colors.outlineVariant.withValues(alpha: 0.7),
        ),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Material(
                color: colors.primaryContainer,
                shape: const CircleBorder(),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: isLoading ? null : onPlayTap,
                  child: SizedBox(
                    width: 40,
                    height: 40,
                    child: Center(
                      child: isLoading
                          ? SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: colors.onPrimaryContainer,
                              ),
                            )
                          : Icon(
                              isPlaying
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                              color: colors.onPrimaryContainer,
                              size: 24,
                            ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: AudioWaveformView(
                  samples: waveformSamples,
                  height: 30,
                  progress: isActive ? playbackState.progress : 0.0,
                  activeColor: colors.primary,
                  inactiveColor: colors.outlineVariant,
                  onSeek: isLoading ? null : onSeek,
                ),
              ),
              if (!readOnly && onRemove != null) ...[
                const SizedBox(width: 12),
                Material(
                  color: colors.errorContainer.withValues(alpha: 0.55),
                  shape: const CircleBorder(),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: onRemove,
                    child: Padding(
                      padding: const EdgeInsets.all(5),
                      child: Icon(
                        Icons.close_rounded,
                        size: 15,
                        color: colors.error,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  '${memo.isFromMoment ? 'Moment Memo' : 'Voice Memo'} · '
                  '$durationLabel',
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelSmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
              if (!readOnly && onChangeLanguage != null) ...[
                Text(
                  'Transcript Language: ',
                  style: textTheme.labelSmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: 'Select transcript language',
                  initialValue: memo.transcriptLanguage,
                  onSelected: onChangeLanguage,
                  itemBuilder: (context) {
                    return TranscriptLanguagePresets.codes.entries
                        .map(
                          (entry) => PopupMenuItem<String>(
                            value: entry.key,
                            child: Text('${entry.value} (${entry.key})'),
                          ),
                        )
                        .toList(growable: false);
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: colors.surface,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: colors.outlineVariant),
                    ),
                    child: Text(
                      langLabel,
                      style: textTheme.labelSmall?.copyWith(
                        color: colors.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
          if (memo.transcript != null &&
              memo.transcript!.trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                memo.transcript!.trim(),
                style: textTheme.bodySmall?.copyWith(
                  color: colors.onSurface,
                  height: 1.4,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  String _formatDuration(int? durationMs) {
    final totalSeconds = ((durationMs ?? 0) / 1000).round();
    final minutes = totalSeconds ~/ 60;
    final seconds = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }
}

/// Preset tags (Grateful, Productive, Calm, Reflective, Tired) + Custom tags.
class DiaryTagsSection extends StatelessWidget {
  const DiaryTagsSection({
    super.key,
    required this.selectedTags,
    required this.onToggleTag,
    required this.onAddCustomTag,
  });

  final List<String> selectedTags;
  final ValueChanged<String> onToggleTag;
  final ValueChanged<String> onAddCustomTag;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;

    final presetLower = DiaryTagPresets.defaults
        .map((t) => t.toLowerCase())
        .toSet();
    final customTags = selectedTags
        .where((tag) => !presetLower.contains(tag.toLowerCase()))
        .toList(growable: false);
    final allDisplayed = [...DiaryTagPresets.defaults, ...customTags];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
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
            for (final tag in allDisplayed)
              _buildTagChip(
                context: context,
                label: tag,
                selected: selectedTags.any(
                  (t) => t.toLowerCase() == tag.toLowerCase(),
                ),
                onTap: () => onToggleTag(tag),
              ),
            ActionChip(
              avatar: Icon(
                Icons.add_rounded,
                size: 16,
                color: colors.onSurfaceVariant,
              ),
              label: const Text('Custom Tags'),
              labelStyle: textTheme.labelMedium?.copyWith(
                color: colors.onSurfaceVariant,
              ),
              backgroundColor: colors.surface,
              side: BorderSide(color: colors.outlineVariant),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
              visualDensity: VisualDensity.compact,
              onPressed: () => _showCustomTagDialog(context),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildTagChip({
    required BuildContext context,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Material(
      color: selected ? colors.tertiaryContainer : colors.surface,
      borderRadius: BorderRadius.circular(8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: selected
                  ? colors.tertiary.withValues(alpha: 0.45)
                  : colors.outlineVariant,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: textTheme.labelMedium?.copyWith(
                  color: selected
                      ? colors.onTertiaryContainer
                      : colors.onSurfaceVariant,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
              if (selected) ...[
                const SizedBox(width: 5),
                Icon(
                  Icons.close_rounded,
                  size: 14,
                  color: colors.onTertiaryContainer,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showCustomTagDialog(BuildContext context) async {
    final controller = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Add Custom Tag'),
          content: TextField(
            controller: controller,
            autofocus: true,
            maxLength: 24,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(
              hintText: 'e.g., Family, Travel, Deep Work',
              border: OutlineInputBorder(),
            ),
            onSubmitted: (value) => Navigator.of(dialogContext).pop(value),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(controller.text),
              child: const Text('Add'),
            ),
          ],
        );
      },
    );
    controller.dispose();

    if (result != null && result.trim().isNotEmpty) {
      onAddCustomTag(result.trim());
    }
  }
}

/// Material 3 split button built with [LargeButton] and [MenuAnchor]:
/// - Leading action: Generate Diary (AI)
/// - Trailing menu: Save Diary (as-is without AI)
/// Automatically disables both segments when [enabled] is false or [isGenerating] is true.
class DiarySubmitSplitButton extends StatelessWidget {
  const DiarySubmitSplitButton({
    super.key,
    required this.enabled,
    required this.isGenerating,
    required this.onGenerate,
    required this.onSaveWithoutAi,
  });

  final bool enabled;
  final bool isGenerating;
  final VoidCallback onGenerate;
  final VoidCallback onSaveWithoutAi;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;
    final isInteractive = enabled && !isGenerating;

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: LargeButton.icon(
              onPressed: isInteractive ? onGenerate : null,
              borderRadius: const BorderRadius.horizontal(
                left: Radius.circular(48),
                right: Radius.circular(10),
              ),
              style: const ButtonStyle(
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              icon: isGenerating
                  ? null
                  : const Icon(Icons.auto_awesome_rounded, size: 20),
              label: isGenerating
                  ? const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        SizedBox(width: 10),
                        Text('Generating...'),
                      ],
                    )
                  : const Text('Generate Diary'),
            ),
          ),
          const SizedBox(width: 2),
          MenuAnchor(
            style: MenuStyle(
              shape: WidgetStatePropertyAll(
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
            ),
            menuChildren: [
              MenuItemButton(
                leadingIcon: const Icon(Icons.save_outlined, size: 20),
                style: MenuItemButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                ),
                onPressed: isInteractive ? onSaveWithoutAi : null,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Save Diary',
                      style: textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      'Save as-is without AI',
                      style: textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
            builder: (context, controller, child) {
              return LargeButton(
                onPressed: isInteractive
                    ? () {
                        if (controller.isOpen) {
                          controller.close();
                        } else {
                          controller.open();
                        }
                      }
                    : null,
                borderRadius: const BorderRadius.horizontal(
                  left: Radius.circular(8),
                  right: Radius.circular(48),
                ),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 0),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 14,
                  ),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Icon(
                  controller.isOpen
                      ? Icons.keyboard_arrow_up_rounded
                      : Icons.keyboard_arrow_down_rounded,
                  size: 24,
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}