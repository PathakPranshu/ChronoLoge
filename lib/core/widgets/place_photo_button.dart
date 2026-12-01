import 'dart:async';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../features/settings/viewmodels/settings_view_model.dart';
import '../services/place_photo_service.dart';

/// Opens a venue preview from either timeline without loading photos in advance.
class PlacePhotoButton extends ConsumerWidget {
  const PlacePhotoButton({required this.timelineItemId, super.key});

  final int timelineItemId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enabled = ref.watch(
      settingsViewModelProvider.select(
        (settings) => settings.value?.landmarkRecognitionEnabled ?? false,
      ),
    );
    if (!enabled) return const SizedBox.shrink();
    return TextButton.icon(
      icon: const Icon(Icons.photo_outlined, size: 18),
      label: const Text('View place photo'),
      onPressed: () => showDialog<void>(
        context: context,
        builder: (_) => _PlacePhotoDialog(timelineItemId: timelineItemId),
      ),
    );
  }
}

class _PlacePhotoDialog extends ConsumerStatefulWidget {
  const _PlacePhotoDialog({required this.timelineItemId});

  final int timelineItemId;

  @override
  ConsumerState<_PlacePhotoDialog> createState() => _PlacePhotoDialogState();
}

class _PlacePhotoDialogState extends ConsumerState<_PlacePhotoDialog> {
  final _previewImages = <Uri, NetworkImage>{};
  late Future<PlacePhotoResult> _result;

  @override
  void initState() {
    super.initState();
    _result = _loadPhoto();
  }

  Future<PlacePhotoResult> _loadPhoto([String? placeId]) => ref
      .read(placePhotoServiceProvider)
      .load(widget.timelineItemId, selectedPlaceId: placeId);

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
      content: SizedBox(
        width: 420,
        child: FutureBuilder(
          future: _result,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const SizedBox(
                height: 160,
                child: Center(child: CircularProgressIndicator()),
              );
            }
            final error = snapshot.error;
            if (error != null) {
              return Text(
                error is FirebaseFunctionsException &&
                        error.code == 'resource-exhausted'
                    ? 'Today’s photo preview limit has been reached.'
                    : 'Could not load the photo. Please try again.',
              );
            }
            final result = snapshot.requireData;
            final photo = result.photo;
            if (photo != null) return _preview(photo);
            if (result.choices.isEmpty) {
              return const Text('No public photo is available for this stop.');
            }
            return SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Which place did you visit?'),
                  for (final choice in result.choices)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(choice.name),
                      onTap: () => setState(() {
                        _result = _loadPhoto(choice.placeId);
                      }),
                    ),
                  const Text('Google Maps'),
                ],
              ),
            );
          },
        ),
      ),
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
          const SizedBox(height: 8),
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

  NetworkImage _image(Uri uri) =>
      _previewImages.putIfAbsent(uri, () => NetworkImage(uri.toString()));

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
