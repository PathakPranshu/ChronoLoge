import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/themes/app_tokens.dart';
import '../../../core/widgets/app_layout.dart';
import '../../../core/widgets/confirmation_dialog.dart';
import '../models/saved_place.dart';
import '../services/place_search_service.dart';
import '../viewmodels/saved_places_view_model.dart';

/// Adds or edits one saved place: its name, where it is (found with Google
/// search, the phone's location, or a tap on the map) and how big it is.
class SavedPlaceEditorPage extends ConsumerStatefulWidget {
  const SavedPlaceEditorPage({required this.kind, this.existing, super.key});

  final SavedPlaceKind kind;
  final SavedPlace? existing;

  @override
  ConsumerState<SavedPlaceEditorPage> createState() =>
      _SavedPlaceEditorPageState();
}

class _SavedPlaceEditorPageState extends ConsumerState<SavedPlaceEditorPage> {
  late final _name = TextEditingController(
    text: widget.existing?.name ?? widget.kind.defaultName,
  );
  final _search = TextEditingController();
  final _map = MapController();
  Timer? _searchDelay;

  late LatLng? _point = widget.existing == null
      ? null
      : LatLng(widget.existing!.latitude, widget.existing!.longitude);
  late String _address = widget.existing?.address ?? '';
  late double _radius =
      widget.existing?.radiusMetres ?? SavedPlace.defaultRadiusMetres;

  LatLng? _phone; // Biases search results towards where the user is.
  List<PlaceSuggestion> _suggestions = const [];
  bool _searching = false;
  bool _locating = false;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _name.addListener(() => setState(() {}));
    unawaited(
      Geolocator.getLastKnownPosition()
          .then((position) {
            if (position != null && mounted) {
              setState(
                () => _phone = LatLng(position.latitude, position.longitude),
              );
            }
          })
          .catchError((Object _) {}),
    );
  }

  @override
  void dispose() {
    _searchDelay?.cancel();
    _name.dispose();
    _search.dispose();
    super.dispose();
  }

  PlaceSearchService get _places => ref.read(placeSearchServiceProvider);

  // Waits for a pause in typing, then asks Google.
  void _onSearchChanged(String text) {
    _searchDelay?.cancel();
    if (text.trim().length < 2) {
      setState(() => _suggestions = const []);
      return;
    }
    _searchDelay = Timer(const Duration(milliseconds: 400), () async {
      setState(() {
        _searching = true;
        _error = null;
      });
      try {
        final found = await _places.search(
          text,
          latitude: _phone?.latitude,
          longitude: _phone?.longitude,
        );
        if (mounted && _search.text == text) {
          setState(() => _suggestions = found);
        }
      } catch (_) {
        if (mounted) {
          setState(() => _error = 'Search is unavailable right now.');
        }
      } finally {
        if (mounted) setState(() => _searching = false);
      }
    });
  }

  Future<void> _choose(PlaceSuggestion suggestion) async {
    FocusScope.of(context).unfocus();
    setState(() {
      _suggestions = const [];
      _searching = true;
      _error = null;
    });
    try {
      final place = await _places.locate(suggestion.placeId);
      if (!mounted) return;
      if (place == null) {
        setState(() => _error = 'Google has no location for that place.');
        return;
      }
      _search.text = suggestion.title;
      _setPoint(
        LatLng(place.latitude, place.longitude),
        address: place.address.isNotEmpty
            ? place.address
            : [suggestion.title, suggestion.subtitle].join(', '),
      );
      // A custom place without a name yet takes the one it was found by.
      if (_name.text.trim().isEmpty) _name.text = suggestion.title;
    } catch (_) {
      if (mounted) setState(() => _error = 'That place couldn’t be loaded.');
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  Future<void> _useCurrentLocation() async {
    setState(() {
      _locating = true;
      _error = null;
    });
    try {
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 15),
        ),
      );
      if (!mounted) return;
      _setPoint(
        LatLng(position.latitude, position.longitude),
        address: 'Your location when saved',
      );
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              'Your location isn’t available. Check location permission.',
        );
      }
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  void _setPoint(LatLng point, {required String address}) {
    setState(() {
      _point = point;
      _address = address;
    });
    _map.move(point, 16.5);
  }

  Future<void> _save() async {
    final point = _point;
    final name = _name.text.trim();
    if (point == null || name.isEmpty) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref
          .read(savedPlacesProvider.notifier)
          .save(
            SavedPlace(
              id: widget.existing?.id,
              kind: widget.kind,
              name: name,
              latitude: point.latitude,
              longitude: point.longitude,
              radiusMetres: _radius,
              address: _address,
            ),
          );
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = 'The place couldn’t be saved. Please try again.';
        });
      }
    }
  }

  Future<void> _delete() async {
    final id = widget.existing?.id;
    if (id == null) return;
    final confirmed = await showConfirmationDialog(
      context,
      title: 'Remove ${widget.existing!.name}?',
      message: 'Your diary will stop using this name. Past entries stay as they are.',
      confirmLabel: 'Remove',
      icon: Icons.delete_outline_rounded,
      isDestructive: true,
    );
    if (!confirmed || !mounted) return;
    await ref.read(savedPlacesProvider.notifier).delete(id);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final point = _point;
    final busy = _saving || _locating;
    final title = widget.existing != null
        ? widget.existing!.name
        : widget.kind == SavedPlaceKind.custom
        ? 'New place'
        : widget.kind.defaultName;

    return AppPage(
      title: title,
      children: [
        AppSection(
          icon: Icons.badge_outlined,
          title: 'Name',
          children: [
            TextField(
              controller: _name,
              enabled: !busy,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                hintText: 'e.g. Grandma’s house, Gym',
              ),
            ),
          ],
        ),
        AppSection(
          icon: Icons.map_outlined,
          title: 'Location',
          error: _error,
          children: [
            TextField(
              controller: _search,
              enabled: !busy,
              textInputAction: TextInputAction.search,
              onChanged: _onSearchChanged,
              decoration: InputDecoration(
                hintText: 'Search Google Maps',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _searching
                    ? const Padding(
                        padding: EdgeInsets.all(AppSpacing.md),
                        child: SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      )
                    : null,
              ),
            ),
            if (_suggestions.isNotEmpty)
              Column(
                children: [
                  for (final suggestion in _suggestions)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.place_outlined),
                      title: Text(suggestion.title),
                      subtitle: suggestion.subtitle.isEmpty
                          ? null
                          : Text(suggestion.subtitle),
                      onTap: () => _choose(suggestion),
                    ),
                ],
              ),
            OutlinedButton.icon(
              onPressed: busy ? null : _useCurrentLocation,
              icon: _locating
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.my_location_outlined),
              label: const Text('Use my current location'),
            ),
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.md),
              child: SizedBox(
                height: 240,
                child: FlutterMap(
                  mapController: _map,
                  options: MapOptions(
                    initialCenter: point ?? _phone ?? const LatLng(20, 78),
                    initialZoom: point != null ? 16.5 : 4,
                    interactionOptions: const InteractionOptions(
                      flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
                    ),
                    // Tapping the map moves the pin there.
                    onTap: busy
                        ? null
                        : (_, tapped) => setState(() {
                            _point = tapped;
                            _address = 'Pin placed on the map';
                          }),
                  ),
                  children: [
                    TileLayer(
                      urlTemplate:
                          'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                      userAgentPackageName: 'com.example.chronologe',
                      maxNativeZoom: 19,
                    ),
                    if (point != null) ...[
                      CircleLayer(
                        circles: [
                          CircleMarker(
                            point: point,
                            radius: _radius,
                            useRadiusInMeter: true,
                            color: colors.primary.withValues(alpha: .15),
                            borderColor: colors.primary,
                            borderStrokeWidth: 2,
                          ),
                        ],
                      ),
                      MarkerLayer(
                        markers: [
                          Marker(
                            point: point,
                            width: 40,
                            height: 40,
                            alignment: Alignment.topCenter,
                            child: Icon(
                              Icons.location_on,
                              size: 40,
                              color: colors.primary,
                            ),
                          ),
                        ],
                      ),
                    ],
                    SimpleAttributionWidget(
                      source: const Text('OpenStreetMap contributors'),
                      onTap: () => launchUrl(
                        Uri.parse('https://www.openstreetmap.org/copyright'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Text(
              point == null
                  ? 'Search for the place, use your location, or tap the map.'
                  : _address.isNotEmpty
                  ? '$_address · tap the map to fine-tune the pin.'
                  : 'Tap the map to fine-tune the pin.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ),
        AppSection(
          icon: Icons.radar_outlined,
          title: 'Size',
          children: [
            Text(
              'How close counts as being here. Use a bigger area for '
              'campuses or large offices.',
              style: theme.textTheme.bodyMedium,
            ),
            SegmentedButton<double>(
              showSelectedIcon: false,
              segments: [
                for (final radius in SavedPlace.radiusChoices)
                  ButtonSegment(
                    value: radius,
                    label: Text('${radius.round()} m'),
                  ),
              ],
              selected: {_radius},
              onSelectionChanged: busy
                  ? null
                  : (choice) => setState(() => _radius = choice.single),
            ),
          ],
        ),
        FilledButton(
          onPressed: busy || point == null || _name.text.trim().isEmpty
              ? null
              : _save,
          child: _saving
              ? const SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Save place'),
        ),
        if (widget.existing != null) ...[
          const SizedBox(height: AppSpacing.sm),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: colors.error),
            onPressed: busy ? null : _delete,
            child: const Text('Remove this place'),
          ),
        ],
      ],
    );
  }
}
