import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/themes/app_tokens.dart';
import '../../places/services/place_search_service.dart';
import '../../places/viewmodels/saved_places_view_model.dart';

/// Asks where the user really was when GPS got it wrong: they search Google
/// for the place, near where the phone thought they were.
Future<ChosenPlace?> showLocationPicker(
  BuildContext context, {
  required String currentName,
  LatLng? near,
}) {
  return showDialog<ChosenPlace>(
    context: context,
    builder: (context) =>
        _LocationPickerDialog(currentName: currentName, near: near),
  );
}

class _LocationPickerDialog extends ConsumerStatefulWidget {
  const _LocationPickerDialog({required this.currentName, this.near});

  final String currentName;
  final LatLng? near;

  @override
  ConsumerState<_LocationPickerDialog> createState() =>
      _LocationPickerDialogState();
}

class _LocationPickerDialogState extends ConsumerState<_LocationPickerDialog> {
  final _search = TextEditingController();
  Timer? _searchDelay;
  List<PlaceSuggestion> _suggestions = const [];
  bool _busy = false;
  bool _noMatches = false;
  String? _error;

  PlaceSearchService get _places => ref.read(placeSearchServiceProvider);

  @override
  void dispose() {
    _searchDelay?.cancel();
    _search.dispose();
    super.dispose();
  }

  // Waits for a pause in typing, then asks Google.
  void _onSearchChanged(String text) {
    _searchDelay?.cancel();
    if (text.trim().length < 2) {
      setState(() {
        _suggestions = const [];
        _noMatches = false;
      });
      return;
    }
    _searchDelay = Timer(const Duration(milliseconds: 400), () async {
      setState(() {
        _busy = true;
        _error = null;
      });
      try {
        final found = await _places.search(
          text,
          latitude: widget.near?.latitude,
          longitude: widget.near?.longitude,
        );
        if (mounted && _search.text == text) {
          setState(() {
            _suggestions = found;
            _noMatches = found.isEmpty;
          });
        }
      } catch (_) {
        if (mounted) {
          setState(() => _error = 'Search is unavailable right now.');
        }
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    });
  }

  // Typed names work without Google: the stop keeps its spot and the card's
  // photo is looked up by the new name.
  void _useTypedName() {
    final near = widget.near;
    final name = _search.text.trim();
    if (near == null || name.length < 2) return;
    Navigator.of(context).pop<ChosenPlace>((
      googlePlaceId: null,
      name: name,
      address: '',
      latitude: near.latitude,
      longitude: near.longitude,
    ));
  }

  Future<void> _choose(PlaceSuggestion suggestion) async {
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final place = await _places.locate(suggestion.placeId);
      if (!mounted) return;
      if (place == null) {
        setState(() => _error = 'Google has no location for that place.');
        return;
      }
      Navigator.of(context).pop<ChosenPlace>((
        googlePlaceId: suggestion.placeId,
        name: suggestion.title,
        address: suggestion.subtitle.isNotEmpty
            ? suggestion.subtitle
            : place.address,
        latitude: place.latitude,
        longitude: place.longitude,
      ));
    } catch (_) {
      if (mounted) setState(() => _error = 'That place couldn’t be loaded.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return AlertDialog(
      title: const Text('Where were you?'),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.currentName.isNotEmpty)
              Text(
                'Saved as ${widget.currentName}. Search for the right place '
                'and the card and its photo will change to it.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _search,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              onChanged: (text) {
                setState(() {});
                _onSearchChanged(text);
              },
              decoration: InputDecoration(
                hintText: 'Search for a place',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _busy
                    ? const Padding(
                        padding: EdgeInsets.all(AppSpacing.md),
                        child: SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      )
                    : null,
              ),
            ),
            if (_noMatches && _error == null && !_busy) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(
                'No places found. Try the name and area, e.g. '
                '“Third Wave Coffee Indiranagar”.',
                style: theme.textTheme.bodySmall,
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(
                _error!,
                style: theme.textTheme.bodySmall?.copyWith(color: colors.error),
              ),
            ],
            const SizedBox(height: AppSpacing.sm),
            // Takes the room the keyboard leaves and scrolls inside it.
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  if (widget.near != null && _search.text.trim().length >= 2)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.edit_outlined, color: colors.primary),
                      title: Text('Use “${_search.text.trim()}” as the name'),
                      onTap: _busy ? null : _useTypedName,
                    ),
                  for (final suggestion in _suggestions)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        Icons.location_on_outlined,
                        color: colors.primary,
                      ),
                      title: Text(suggestion.title),
                      subtitle: suggestion.subtitle.isEmpty
                          ? null
                          : Text(
                              suggestion.subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                      onTap: _busy ? null : () => _choose(suggestion),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}
