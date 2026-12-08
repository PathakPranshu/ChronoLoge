import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/themes/app_tokens.dart';
import '../../../core/widgets/app_layout.dart';
import '../models/saved_place.dart';
import '../viewmodels/saved_places_view_model.dart';
import 'saved_place_editor_page.dart';

extension SavedPlaceKindIcon on SavedPlaceKind {
  IconData get icon => switch (this) {
    SavedPlaceKind.home => Icons.home_outlined,
    SavedPlaceKind.work => Icons.work_outline_rounded,
    SavedPlaceKind.school => Icons.school_outlined,
    SavedPlaceKind.custom => Icons.place_outlined,
  };
}

/// The Saved places settings page: the user's places, and buttons to add
/// Home, Work, School or a custom place.
class SavedPlacesSettings extends ConsumerWidget {
  const SavedPlacesSettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final places = ref.watch(savedPlacesProvider).value ?? const [];
    final savedKinds = places.map((place) => place.kind).toSet();
    final addable = [
      for (final kind in SavedPlaceKind.values)
        if (kind == SavedPlaceKind.custom || !savedKinds.contains(kind)) kind,
    ];

    void open(SavedPlaceKind kind, [SavedPlace? place]) =>
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => SavedPlaceEditorPage(kind: kind, existing: place),
          ),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.md),
          child: Text(
            'Your diary uses these names when you’re there, instead of the '
            'nearest street or business.',
            style: theme.textTheme.bodyMedium,
          ),
        ),
        for (final place in places)
          Card(
            child: ListTile(
              leading: Icon(place.kind.icon),
              title: Text(place.name),
              subtitle: Text(
                place.address.isNotEmpty
                    ? place.address
                    : '${place.latitude.toStringAsFixed(5)}, '
                          '${place.longitude.toStringAsFixed(5)}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => open(place.kind, place),
            ),
          ),
        const SectionHeading(
          'Add a place',
          icon: Icons.add_location_alt_outlined,
        ),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: [
            for (final kind in addable)
              ActionChip(
                avatar: Icon(kind.icon, size: 18),
                label: Text(
                  kind == SavedPlaceKind.custom
                      ? 'Other place'
                      : kind.defaultName,
                ),
                onPressed: () => open(kind),
              ),
          ],
        ),
      ],
    );
  }
}
