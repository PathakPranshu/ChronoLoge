import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../features/settings/viewmodels/settings_view_model.dart';
import '../services/place_photo_service.dart';
import '../themes/app_tokens.dart';

// The card's photo from the phone, or one Google lookup the first time ever,
// which is then saved; kept in memory for the session as well. Shared by the
// timeline cards and the Today banner, keyed by card ID and place name.
final placePhotoProvider =
    FutureProvider.family<PlacePhotoResult, ({int id, String? name})>((
      ref,
      card,
    ) {
      // Turning "Place names & photos" on tries again for every card.
      ref.watch(
        settingsViewModelProvider.select(
          (settings) => settings.value?.landmarkRecognitionEnabled,
        ),
      );
      return ref
          .read(placePhotoServiceProvider)
          .loadCached(card.id, placeName: card.name);
    });

// Saved photos are files on the phone; others still come from the web.
ImageProvider placePhotoImage(Uri uri) => uri.scheme == 'file'
    ? FileImage(File.fromUri(uri))
    : NetworkImage(uri.toString());

/// Loads the Google Maps photo of the place on its own and shows it at the top
/// of the card, like a Wikimedia photo. If no photo can be found, the card
/// simply has none: there is no button and nothing to choose.
class PlacePhoto extends ConsumerWidget {
  const PlacePhoto({required this.timelineItemId, this.placeName, super.key});

  final int timelineItemId;

  /// The name on the card, e.g. "Vidhana Soudha", searched near the stop when
  /// the exact venue can't be matched from the location alone.
  final String? placeName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enabled = ref.watch(
      settingsViewModelProvider.select(
        (settings) => settings.value?.landmarkRecognitionEnabled ?? false,
      ),
    );
    if (!enabled) return const SizedBox.shrink();
    final result = ref.watch(
      placePhotoProvider((id: timelineItemId, name: placeName)),
    );
    final photo = result.value?.photo;
    if (photo == null) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: Stack(
          alignment: Alignment.bottomRight,
          children: [
            Image(
              image: ResizeImage(placePhotoImage(photo.image), width: 640),
              width: double.infinity,
              height: 132,
              fit: BoxFit.cover,
              semanticLabel: 'Public place photo from Google Maps',
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
              frameBuilder: (context, child, frame, synchronous) =>
                  frame == null && !synchronous
                  ? const SizedBox(height: 132)
                  : child,
            ),
            // Google requires showing where the photo comes from.
            Padding(
              padding: const EdgeInsets.all(AppSpacing.xxs),
              child: IconButton(
                tooltip: 'Photo credits',
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => _PhotoCreditsDialog(photo: photo),
                ),
                icon: const CircleAvatar(
                  radius: 13,
                  backgroundColor: Colors.black54,
                  child: Icon(
                    Icons.info_outline,
                    size: 16,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
            const Positioned(
              left: AppSpacing.sm,
              bottom: AppSpacing.sm,
              child: _GoogleMapsBadge(),
            ),
          ],
        ),
      ),
    );
  }
}

class _GoogleMapsBadge extends StatelessWidget {
  const _GoogleMapsBadge();

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.black54,
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: const Padding(
        padding: EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: AppSpacing.xxs,
        ),
        child: Text(
          'Google Maps',
          style: TextStyle(color: Colors.white, fontSize: 11),
        ),
      ),
    );
  }
}

/// Shows who took the photo on the card and links to it on Google Maps, as
/// Google requires. Uses the photo already on the card; nothing is looked up.
class _PhotoCreditsDialog extends StatefulWidget {
  const _PhotoCreditsDialog({required this.photo});

  final PlacePhotoPreview photo;

  @override
  State<_PhotoCreditsDialog> createState() => _PhotoCreditsDialogState();
}

class _PhotoCreditsDialogState extends State<_PhotoCreditsDialog> {
  final _previewImages = <Uri, ImageProvider>{};

  @override
  void dispose() {
    for (final image in _previewImages.values) {
      unawaited(image.evict());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Place photo'),
      content: SizedBox(width: 420, child: _preview(widget.photo)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }

  Widget _preview(PlacePhotoPreview photo) {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Image(
              image: _image(photo.image),
              width: double.infinity,
              height: 220,
              fit: BoxFit.contain,
              semanticLabel: 'Public place photo from Google Maps',
              errorBuilder: (_, _, _) =>
                  const Text('Could not load the image.'),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          const Text('Google Maps'),
          for (final author in photo.authors)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: author.avatar == null
                  ? null
                  : CircleAvatar(backgroundImage: _image(author.avatar!)),
              title: Text(author.name),
              trailing: author.profile == null
                  ? null
                  : const Icon(Icons.open_in_new, size: 16),
              onTap: author.profile == null
                  ? null
                  : () => _open(author.profile!),
            ),
          TextButton.icon(
            icon: const Icon(Icons.open_in_new, size: 16),
            label: const Text('Open in Google Maps'),
            onPressed: () => _open(photo.source),
          ),
        ],
      ),
    );
  }

  ImageProvider _image(Uri uri) =>
      _previewImages.putIfAbsent(uri, () => placePhotoImage(uri));

  Future<void> _open(Uri uri) async {
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // The app handles unavailable external handlers below.
    }
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Could not open this link.')));
  }
}
