import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../themes/app_tokens.dart';

/// A small, local overview remains visible until street tiles cover it.
/// Coastlines are from Natural Earth's public-domain 1:110m land dataset:
/// https://www.naturalearthdata.com/downloads/110m-physical-vectors/110m-land/
class RouteBackdrop extends StatelessWidget {
  const RouteBackdrop({super.key});

  static final _land = _loadLand();

  static Future<List<List<List<LatLng>>>> _loadLand() async {
    final json = await rootBundle.loadString(
      'assets/map/natural_earth_land.json',
    );
    return [
      for (final polygon in jsonDecode(json) as List)
        [
          for (final ring in polygon as List)
            [
              for (final pair in ring as List)
                LatLng(
                  (pair[1] as num).toDouble(),
                  (pair[0] as num).toDouble(),
                ),
            ],
        ],
    ];
  }

  // The same polygon list each frame (one per colour), so panning doesn't
  // rebuild ~130 polygons and the layer can keep its projected copies.
  static final _polygons = <Color, Future<List<Polygon<Object>>>>{};

  static Future<List<Polygon<Object>>> _landPolygons(Color color) =>
      _polygons[color] ??= _land.then(
        (land) => [
          for (final rings in land)
            Polygon(
              points: rings.first,
              holePointsList: rings.skip(1).toList(),
              color: color,
            ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final overview = MapCamera.of(context).zoom <= 6;
    final land = dark ? const Color(0xff425650) : const Color(0xffd9e1cf);
    final paper = dark ? const Color(0xff213634) : const Color(0xffe4efed);
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: paper),
          if (overview)
            FutureBuilder(
              future: _landPolygons(land),
              builder: (context, snapshot) => PolygonLayer(
                polygons: snapshot.data ?? const <Polygon<Object>>[],
              ),
            ),
          GridPaper(
            color: (dark ? Colors.white : Colors.black).withValues(alpha: .075),
            interval: 40,
            divisions: 1,
            subdivisions: 1,
          ),
          Align(
            alignment: Alignment.topLeft,
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Text(
                overview ? 'World overview' : 'Route overview',
                style: Theme.of(context).textTheme.labelMedium,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
