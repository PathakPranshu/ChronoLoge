import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/neighbourhood.dart';
import '../services/photo_cache.dart';
import '../services/wikimedia_neighbourhood_lookup.dart';
import '../themes/app_tokens.dart';

/// The public place context on a stop's timeline card.
class NeighbourhoodHeader extends StatelessWidget {
  const NeighbourhoodHeader({
    required this.place,
    required this.showPhoto,
    this.isNearby = false,
    super.key,
  });

  final Neighbourhood place;
  final bool showPhoto;
  final bool isNearby;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final photo = showPhoto ? place.photo : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Saved on the phone after the first download, so it shows offline.
        if (photo != null)
          CachedPhoto(
            url: Uri.parse(photo.url),
            headers: const {
              'User-Agent': WikimediaNeighbourhoodLookup.userAgent,
            },
            builder: (context, image) => image == null
                ? const SizedBox.shrink()
                : Image(
                    image: ResizeImage(image, width: 640),
                    width: double.infinity,
                    height: 132,
                    fit: BoxFit.cover,
                    semanticLabel: 'Public photo of ${place.name}',
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    frameBuilder: (context, child, frame, synchronous) {
                      if (frame == null && !synchronous) {
                        return const SizedBox.shrink();
                      }
                      return Padding(
                        padding: const EdgeInsets.only(bottom: AppSpacing.md),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(AppRadius.md),
                          child: Stack(
                            alignment: Alignment.bottomRight,
                            children: [
                              child,
                              Padding(
                                padding: const EdgeInsets.all(AppSpacing.xxs),
                                child: IconButton(
                                  tooltip: 'Public photo credits',
                                  onPressed: () => _showCredit(context, photo),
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
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        Text(
          isNearby ? 'Near ${place.name}' : place.name,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        if (place.description.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.xs),
          Text(
            place.description,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
        const SizedBox(height: AppSpacing.sm),
      ],
    );
  }

  void _showCredit(BuildContext context, NeighbourhoodPhoto photo) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(place.name),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${photo.artist} · ${photo.license}'),
              const SizedBox(height: AppSpacing.sm),
              SelectableText(photo.source),
              if (photo.licenseUrl.isNotEmpty) SelectableText(photo.licenseUrl),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: photo.source));
              Navigator.pop(dialogContext);
            },
            child: const Text('Copy source link'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }
}
