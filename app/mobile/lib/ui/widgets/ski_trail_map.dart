import 'dart:math' as math;

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slope_mobile/core/dsp/analysis_engine.dart';
import 'package:slope_mobile/theme/coros_theme.dart';
import 'package:slope_mobile/ui/widgets/coros_charts.dart';

/// Selectable map rendering modes for ski sessions (all 100% free, 0 API key).
enum SkiMapStyle {
  darkPistes('Pistes Dark'),
  snowRelief('Topo Neige'),
  satellite('Satellite'),
  radarEnu('Radar ENU');

  const SkiMapStyle(this.label);

  final String label;
}

/// Verified open tile servers requiring zero API key.
abstract final class SkiMapTiles {
  static const String openTopoUrl =
      'https://tile.opentopomap.org/{z}/{x}/{y}.png';
  static const String esriSatelliteUrl =
      'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}';
  static const String openSnowPistesUrl =
      'https://tiles.opensnowmap.org/pistes/{z}/{x}/{y}.png';
  static const String userAgentPackage = 'com.slope.mobile';

  /// Converts bright OpenTopoMap alpine tiles into COROS dark-slate relief
  /// (`#101927` background with crisp silver contour lines).
  static const ColorFilter corosDarkTopoFilter = ColorFilter.matrix(<double>[
    -0.25, -0.49, -0.10, 0, 230, // R
    -0.24, -0.48, -0.09, 0, 232, // G
    -0.23, -0.46, -0.09, 0, 238, // B
    0, 0, 0, 1, 0, // A
  ]);

  static TileProvider createSafeTileProvider() => NetworkTileProvider(
        silenceExceptions: true,
        headers: <String, String>{
          'User-Agent': 'SlopeSkiTelemetry/0.4 (https://opensnowmap.org)',
        },
      );
}

/// Computes safe WGS84 [LatLngBounds] with minimum ~60 m span to avoid NaN zoom.
LatLngBounds boundsForGeoMap(GeoMapData data) {
  const minSpan = 0.0006;
  var minLat = data.minLat;
  var maxLat = data.maxLat;
  var minLon = data.minLon;
  var maxLon = data.maxLon;
  if ((maxLat - minLat) < minSpan) {
    final c = 0.5 * (minLat + maxLat);
    minLat = c - minSpan * 0.5;
    maxLat = c + minSpan * 0.5;
  }
  if ((maxLon - minLon) < minSpan) {
    final c = 0.5 * (minLon + maxLon);
    minLon = c - minSpan * 0.5;
    maxLon = c + minSpan * 0.5;
  }
  return LatLngBounds(LatLng(minLat, minLon), LatLng(maxLat, maxLon));
}

/// Computes safe WGS84 [LatLngBounds] for a single ski run.
LatLngBounds boundsForGeoRun(GeoRunTrack run) {
  const minSpan = 0.0005;
  var minLat = run.startLat;
  var maxLat = run.startLat;
  var minLon = run.startLon;
  var maxLon = run.startLon;
  for (final (lat, lon) in run.points) {
    minLat = math.min(minLat, lat);
    maxLat = math.max(maxLat, lat);
    minLon = math.min(minLon, lon);
    maxLon = math.max(maxLon, lon);
  }
  if ((maxLat - minLat) < minSpan) {
    final c = 0.5 * (minLat + maxLat);
    minLat = c - minSpan * 0.5;
    maxLat = c + minSpan * 0.5;
  }
  if ((maxLon - minLon) < minSpan) {
    final c = 0.5 * (minLon + maxLon);
    minLon = c - minSpan * 0.5;
    maxLon = c + minSpan * 0.5;
  }
  return LatLngBounds(LatLng(minLat, minLon), LatLng(maxLat, maxLon));
}

/// Builds the [TileLayer] stack for [style] (OpenTopoMap Dark/Light or Esri
/// Satellite + OpenSnowMap transparent ski pistes & lifts overlay).
List<Widget> buildSkiTileLayers({
  required SkiMapStyle style,
  required TileProvider tileProvider,
  bool showPistesOverlay = true,
}) {
  final isSatellite = style == SkiMapStyle.satellite;
  final isDarkTopo = style == SkiMapStyle.darkPistes;

  return [
    TileLayer(
      urlTemplate:
          isSatellite ? SkiMapTiles.esriSatelliteUrl : SkiMapTiles.openTopoUrl,
      userAgentPackageName: SkiMapTiles.userAgentPackage,
      tileProvider: tileProvider,
      maxNativeZoom: isSatellite ? 18 : 17,
      tileBuilder: isDarkTopo
          ? (context, tileWidget, tile) => ColorFiltered(
                colorFilter: SkiMapTiles.corosDarkTopoFilter,
                child: tileWidget,
              )
          : null,
    ),
    if (showPistesOverlay)
      TileLayer(
        urlTemplate: SkiMapTiles.openSnowPistesUrl,
        userAgentPackageName: SkiMapTiles.userAgentPackage,
        tileProvider: tileProvider,
        maxNativeZoom: 18,
      ),
  ];
}

/// Builds polylines (muted lifts/bg + glowing neon ski runs) and run markers.
List<Widget> buildSkiTrackLayers({
  required GeoMapData geoData,
  int? selectedRunIndex,
  bool isLightBase = false,
}) {
  final bgPts = [for (final (lat, lon) in geoData.background) LatLng(lat, lon)];
  final polylines = <Polyline>[
    if (bgPts.length >= 2)
      Polyline(
        points: bgPts,
        strokeWidth: 2.0,
        color: isLightBase
            ? const Color(0xFF334155).withValues(alpha: 0.48)
            : const Color(0xFF94A3B8).withValues(alpha: 0.42),
      ),
  ];

  final markers = <Marker>[];
  for (final r in geoData.runs) {
    final isSelected = selectedRunIndex == null || selectedRunIndex == r.index;
    final pts = [for (final (lat, lon) in r.points) LatLng(lat, lon)];
    if (pts.length >= 2) {
      polylines.add(
        Polyline(
          points: pts,
          strokeWidth: isSelected ? 3.8 : 2.2,
          color: isSelected
              ? (isLightBase ? const Color(0xFFE62E2D) : CorosColors.gpsFluo)
              : CorosColors.sky.withValues(alpha: 0.35),
          borderStrokeWidth: isSelected ? 1.4 : 0.0,
          borderColor: const Color(0xFF0D111A).withValues(alpha: 0.85),
        ),
      );
    }
    markers.add(
      Marker(
        point: LatLng(r.startLat, r.startLon),
        width: 24,
        height: 24,
        child: Container(
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: isSelected
                ? (isLightBase ? CorosColors.corosRed : CorosColors.gpsFluo)
                : CorosColors.cardElev.withValues(alpha: 0.85),
            border: Border.all(
              color: const Color(0xFF0D111A),
              width: 1.8,
            ),
          ),
          child: Text(
            '${r.index}',
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              color: isSelected && !isLightBase
                  ? const Color(0xFF0D111A)
                  : CorosColors.text,
            ),
          ),
        ),
      ),
    );
  }

  return [
    PolylineLayer(polylines: polylines),
    MarkerLayer(markers: markers),
  ];
}

/// Embedded COROS ski trail map card backed by OpenSnowMap pistes & lifts,
/// with quick style toggle (`Pistes Dark` / `Neige` / `Radar ENU`) and
/// tap-to-fullscreen inspection.
class CorosSkiTrailMap extends StatefulWidget {
  const CorosSkiTrailMap({
    required this.geoData,
    required this.onExpandFullscreen,
    this.fallbackEnuData,
    this.height = 265,
    super.key,
  });

  final GeoMapData geoData;
  final EnuMapData? fallbackEnuData;
  final void Function(SkiMapStyle style) onExpandFullscreen;
  final double height;

  @override
  State<CorosSkiTrailMap> createState() => _CorosSkiTrailMapState();
}

class _CorosSkiTrailMapState extends State<CorosSkiTrailMap> {
  SkiMapStyle _style = SkiMapStyle.darkPistes;
  late final TileProvider _tileProvider;

  @override
  void initState() {
    super.initState();
    _tileProvider = SkiMapTiles.createSafeTileProvider();
  }

  void _cycleStyle() {
    setState(() {
      _style = switch (_style) {
        SkiMapStyle.darkPistes => SkiMapStyle.snowRelief,
        SkiMapStyle.snowRelief => SkiMapStyle.satellite,
        SkiMapStyle.satellite => widget.fallbackEnuData != null
            ? SkiMapStyle.radarEnu
            : SkiMapStyle.darkPistes,
        SkiMapStyle.radarEnu => SkiMapStyle.darkPistes,
      };
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_style == SkiMapStyle.radarEnu && widget.fallbackEnuData != null) {
      return Stack(
        children: [
          CorosEnuMap(mapData: widget.fallbackEnuData!),
          Positioned(
            bottom: 10,
            right: 10,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _MapActionPill(
                  icon: Icons.layers_outlined,
                  label: _style.label,
                  onTap: _cycleStyle,
                ),
                const SizedBox(width: 6),
                _MapActionPill(
                  icon: Icons.open_in_full,
                  label: 'Plein écran',
                  onTap: () =>
                      widget.onExpandFullscreen(SkiMapStyle.darkPistes),
                ),
              ],
            ),
          ),
        ],
      );
    }

    final bounds = boundsForGeoMap(widget.geoData);
    final isLight = _style == SkiMapStyle.snowRelief;

    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: Container(
        height: widget.height,
        width: double.infinity,
        color: CorosColors.card,
        child: Stack(
          children: [
            Positioned.fill(
              child: FlutterMap(
                options: MapOptions(
                  backgroundColor:
                      isLight ? const Color(0xFFE2E8F0) : CorosColors.bg,
                  initialCameraFit: CameraFit.bounds(
                    bounds: bounds,
                    padding: const EdgeInsets.fromLTRB(28, 46, 28, 44),
                    maxZoom: 16.0,
                  ),
                  interactionOptions: const InteractionOptions(
                    flags: InteractiveFlag.none,
                  ),
                ),
                children: [
                  ...buildSkiTileLayers(
                    style: _style,
                    tileProvider: _tileProvider,
                  ),
                  ...buildSkiTrackLayers(
                    geoData: widget.geoData,
                    isLightBase: isLight,
                  ),
                ],
              ),
            ),
            // Tap anywhere on the preview map to open interactive fullscreen view.
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: () => widget.onExpandFullscreen(_style),
              ),
            ),
            Positioned(
              top: 10,
              left: 10,
              right: 10,
              child: IgnorePointer(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(
                      child: _OverlayPill(widget.geoData.titlePill),
                    ),
                    const SizedBox(width: 8),
                    _OverlayPill(widget.geoData.altPill),
                  ],
                ),
              ),
            ),
            Positioned(
              bottom: 10,
              left: 10,
              right: 10,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Flexible(
                    child: _OverlayPill(
                      '© OSM · OpenSnowMap',
                      fontSize: 9.5,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _MapActionPill(
                        icon: Icons.layers_outlined,
                        label: _style.label,
                        onTap: _cycleStyle,
                      ),
                      const SizedBox(width: 6),
                      _MapActionPill(
                        icon: Icons.open_in_full,
                        label: 'Carte',
                        onTap: () => widget.onExpandFullscreen(_style),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OverlayPill extends StatelessWidget {
  const _OverlayPill(this.text, {this.fontSize = 11.5});

  final String text;
  final double fontSize;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: const Color(0xD80D111A),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
        ),
        child: Text(
          text,
          style: TextStyle(
            fontSize: fontSize,
            color: CorosColors.text,
            fontWeight: FontWeight.w500,
          ),
          overflow: TextOverflow.ellipsis,
        ),
      );
}

class _MapActionPill extends StatelessWidget {
  const _MapActionPill({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          decoration: BoxDecoration(
            color: const Color(0xEB161B26),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: CorosColors.sky.withValues(alpha: 0.55)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 13, color: CorosColors.sky),
              const SizedBox(width: 4),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: CorosColors.sky,
                ),
              ),
            ],
          ),
        ),
      );
}
