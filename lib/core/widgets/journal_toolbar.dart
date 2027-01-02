import 'package:flutter/material.dart';

import '../themes/app_tokens.dart';
import 'encrypted_media_image.dart';
import 'mood_picker.dart';
import 'voice_memo_player.dart';

/// The mood, voice memo and photo buttons below every diary text.
///
/// A null callback disables its button.
class JournalToolbar extends StatelessWidget {
  const JournalToolbar({
    required this.mood,
    required this.onMoodSelected,
    required this.onRecordVoiceMemo,
    required this.onPickImages,
    this.isAddingImages = false,
    super.key,
  });

  final String mood;
  final ValueChanged<String> onMoodSelected;
  final VoidCallback? onRecordVoiceMemo;
  final VoidCallback? onPickImages;
  final bool isAddingImages;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return Row(
      children: [
        MoodPicker(selectedMood: mood, onSelected: onMoodSelected),
        const SizedBox(width: AppSpacing.md),
        IconButton.filledTonal(
          tooltip: 'Record voice memo',
          onPressed: onRecordVoiceMemo,
          icon: Icon(Icons.mic_none_rounded, color: color),
        ),
        const SizedBox(width: AppSpacing.md),
        IconButton.filledTonal(
          tooltip: 'Add images',
          onPressed: isAddingImages ? null : onPickImages,
          icon: isAddingImages
              ? SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: color,
                  ),
                )
              : Icon(Icons.add_photo_alternate_outlined, color: color),
        ),
      ],
    );
  }
}

/// The voice memos and photos that belong to a day's text.
///
/// Without the delete callbacks they can only be played and looked at.
class JournalAttachments extends StatelessWidget {
  const JournalAttachments({
    required this.voiceMemos,
    required this.images,
    this.onDeleteVoiceMemo,
    this.onDeleteImage,
    super.key,
  });

  final List<String> voiceMemos;
  final List<String> images;
  final ValueChanged<String>? onDeleteVoiceMemo;
  final ValueChanged<String>? onDeleteImage;

  @override
  Widget build(BuildContext context) {
    final heading = Theme.of(context).textTheme.titleLarge;
    final deleteMemo = onDeleteVoiceMemo;
    final deleteImage = onDeleteImage;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (voiceMemos.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.xxl),
          Text('Voice memos', style: heading),
          for (final (index, memo) in voiceMemos.indexed)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.sm),
              child: VoiceMemoPlayer(
                audioLocation: memo,
                memoNumber: index + 1,
                showProgress: true,
                onDelete: deleteMemo == null ? null : () => deleteMemo(memo),
              ),
            ),
        ],
        if (images.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.xxl),
          Text('Photos', style: heading),
          const SizedBox(height: AppSpacing.md),
          SizedBox(
            height: 190,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: images.length,
              separatorBuilder: (_, _) => const SizedBox(width: AppSpacing.md),
              itemBuilder: (_, index) => _Photo(
                location: images[index],
                onDelete: deleteImage == null
                    ? null
                    : () => deleteImage(images[index]),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _Photo extends StatelessWidget {
  const _Photo({required this.location, required this.onDelete});

  final String location;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 280,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: EncryptedMediaImage(filePath: location),
          ),
          if (onDelete != null)
            Positioned(
              top: AppSpacing.sm,
              right: AppSpacing.sm,
              child: IconButton.filled(
                tooltip: 'Delete image',
                onPressed: onDelete,
                style: IconButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.scrim
                      .withValues(alpha: 0.62),
                  foregroundColor: Colors.white,
                ),
                icon: const Icon(Icons.close_rounded),
              ),
            ),
        ],
      ),
    );
  }
}
