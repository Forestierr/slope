import 'dart:math' as math;

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slope_mobile/core/dsp/analysis_engine.dart';
import 'package:slope_mobile/core/dsp/live_telemetry.dart';
import 'package:slope_mobile/services/location_service.dart';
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

/// Semantic track color helper shared between OpenSnowMap and ENU views.
Color trackColorForCarving(double? carvingIndex) {
  if (carvingIndex == null) {
    return const Color(0xFF64748B);
  }
  if (carvingIndex >= 0.65) {
    return CorosColors.pillGreenText; // Pure carving
  }
  if (carvingIndex < 0.40) {
    return const Color(0xFFF87171); // Skidding
  }
  return CorosColors.pillAmberText; // Mixed
}

Color trackColorForEdgeAngle(double? edgeDeg) {
  if (edgeDeg == null) {
    return const Color(0xFF64748B);
  }
  if (edgeDeg >= 45.0) {
    return CorosColors.magenta;
  }
  if (edgeDeg >= 25.0) {
    return CorosColors.sky;
  }
  return const Color(0xFF93C5FD);
}

Color trackColorForSpeed(double speedKmh) {
  if (speedKmh >= 65.0) {
    return const Color(0xFFF87171);
  }
  if (speedKmh >= 45.0) {
    return CorosColors.orange;
  }
  if (speedKmh >= 25.0) {
    return CorosColors.pillGreenText;
  }
  return CorosColors.sky;
}

/// Legend entries for a given [TrackColorMode], readable at a glance even by beginners.
List<(Color color, String label)> legendItemsForColorMode(
        TrackColorMode mode) =>
    switch (mode) {
      TrackColorMode.carving => const [
          (CorosColors.pillGreenText, 'Carving'),
          (CorosColors.pillAmberText, 'Mixte'),
          (Color(0xFFF87171), 'Dérapé'),
        ],
      TrackColorMode.edgeAngle => const [
          (Color(0xFF93C5FD), '< 25°'),
          (CorosColors.sky, '25–45°'),
          (CorosColors.magenta, '≥ 45°'),
        ],
      TrackColorMode.speed => const [
          (CorosColors.sky, '< 25'),
          (CorosColors.pillGreenText, '25–45'),
          (CorosColors.orange, '45–65'),
          (Color(0xFFF87171), '≥ 65 km/h'),
        ],
    };

/// Builds color-coded polylines (Carving/Skidding, Edge Angle, or Speed),
/// non-overlapping run start markers, jump/fall pins, and optional clickable
/// turn apex pins when inspecting a descent.
List<Widget> buildSkiTrackLayers({
  required GeoMapData geoData,
  TrackColorMode colorMode = TrackColorMode.carving,
  int? selectedRunIndex,
  bool isLightBase = false,
  bool compactMarkers = false,
  double clusterRadiusMeters = 0.0,
  bool showEventPins = true,
  bool showTurnPins = false,
  int? selectedTurnIndex,
  void Function(GeoTurnPin pin)? onTapTurnPin,
  void Function(GeoEventPin pin)? onTapEventPin,
}) {
  final effectiveMode = (!geoData.hasTechniqueOverlay &&
          (colorMode == TrackColorMode.carving ||
              colorMode == TrackColorMode.edgeAngle))
      ? TrackColorMode.speed
      : colorMode;
  final hasImuRuns = geoData.hasTechniqueOverlay;

  final bgPts = [for (final (lat, lon) in geoData.background) LatLng(lat, lon)];
  final polylines = <Polyline>[
    if (bgPts.length >= 2)
      Polyline(
        points: bgPts,
        strokeWidth: 1.8,
        color: isLightBase
            ? const Color(0xFF334155).withValues(alpha: 0.40)
            : const Color(0xFF94A3B8).withValues(alpha: 0.34),
      ),
  ];

  // Draw non-selected / non-IMU runs first, then highlighted colored runs on top.
  final orderedRuns = [...geoData.runs]..sort((a, b) {
      final aPri =
          (selectedRunIndex == a.index ? 2 : 0) + (a.hasImuData ? 1 : 0);
      final bPri =
          (selectedRunIndex == b.index ? 2 : 0) + (b.hasImuData ? 1 : 0);
      return aPri.compareTo(bPri);
    });

  for (final r in orderedRuns) {
    final isSelected = selectedRunIndex == null || selectedRunIndex == r.index;
    final pts = [for (final (lat, lon) in r.points) LatLng(lat, lon)];
    if (pts.length < 2) {
      continue;
    }

    final dimNonImu = selectedRunIndex == null &&
        hasImuRuns &&
        !r.hasImuData &&
        effectiveMode != TrackColorMode.speed;

    if (!isSelected || dimNonImu) {
      polylines.add(
        Polyline(
          points: pts,
          strokeWidth: 2.2,
          color: isLightBase
              ? const Color(0xFF475569).withValues(alpha: 0.42)
              : CorosColors.sky.withValues(alpha: dimNonImu ? 0.32 : 0.24),
        ),
      );
      continue;
    }

    // Color-code contiguous segments of the run by technique/speed.
    Color segmentColor(int idx) {
      switch (effectiveMode) {
        case TrackColorMode.carving:
          final c =
              idx < r.carvingIndices.length ? r.carvingIndices[idx] : null;
          if (c == null) {
            return isLightBase
                ? const Color(0xFF475569).withValues(alpha: 0.65)
                : CorosColors.sky.withValues(alpha: 0.45);
          }
          return trackColorForCarving(c);
        case TrackColorMode.edgeAngle:
          final e = idx < r.edgeAnglesDeg.length ? r.edgeAnglesDeg[idx] : null;
          if (e == null) {
            return isLightBase
                ? const Color(0xFF475569).withValues(alpha: 0.65)
                : CorosColors.sky.withValues(alpha: 0.45);
          }
          return trackColorForEdgeAngle(e);
        case TrackColorMode.speed:
          final v = idx < r.speedsKmh.length ? r.speedsKmh[idx] : r.maxSpeedKmh;
          return trackColorForSpeed(v);
      }
    }

    final strokeW = selectedRunIndex != null ? 4.8 : 4.2;
    var segStart = 0;
    var curColor = segmentColor(0);
    for (var i = 1; i < pts.length; i++) {
      final nextColor = segmentColor(i);
      if (nextColor != curColor) {
        polylines.add(
          Polyline(
            points: pts.sublist(segStart, i + 1),
            strokeWidth: strokeW,
            color: curColor,
            borderStrokeWidth: 1.4,
            borderColor: const Color(0xD80D111A),
          ),
        );
        segStart = i;
        curColor = nextColor;
      }
    }
    if (segStart < pts.length - 1) {
      polylines.add(
        Polyline(
          points: pts.sublist(segStart),
          strokeWidth: strokeW,
          color: curColor,
          borderStrokeWidth: 1.4,
          borderColor: const Color(0xD80D111A),
        ),
      );
    }
  }

  final markers = <Marker>[];
  final useDots =
      compactMarkers && selectedRunIndex == null && geoData.runs.length > 4;

  if (useDots) {
    final placed = <(double lat, double lon)>[];
    for (final r in orderedRuns.reversed) {
      final tooClose = placed.any(
        (p) => _approxMeters(p.$1, p.$2, r.startLat, r.startLon) < 55.0,
      );
      if (tooClose) {
        continue;
      }
      placed.add((r.startLat, r.startLon));
      final dotColor = r.hasImuData
          ? trackColorForCarving(
              r.meanCarvingPct != null ? r.meanCarvingPct! / 100.0 : null,
            )
          : (isLightBase ? CorosColors.corosRed : CorosColors.sky);
      markers.add(
        Marker(
          point: LatLng(r.startLat, r.startLon),
          width: r.hasImuData ? 12 : 9,
          height: r.hasImuData ? 12 : 9,
          child: Container(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: dotColor,
              border: Border.all(color: const Color(0xFF0D111A), width: 1.5),
            ),
          ),
        ),
      );
    }
  } else if (selectedRunIndex == null &&
      clusterRadiusMeters > 0.0 &&
      geoData.runs.length > 1) {
    // Iterative centroid clustering so ×N cluster pills never collide visually.
    final clusters = <List<GeoRunTrack>>[];
    for (final r in geoData.runs) {
      List<GeoRunTrack>? match;
      var bestDist = double.infinity;
      for (final c in clusters) {
        final avgLat = c.fold<double>(0.0, (s, x) => s + x.startLat) / c.length;
        final avgLon = c.fold<double>(0.0, (s, x) => s + x.startLon) / c.length;
        final d = _approxMeters(avgLat, avgLon, r.startLat, r.startLon);
        if (d <= clusterRadiusMeters && d < bestDist) {
          bestDist = d;
          match = c;
        }
      }
      if (match != null) {
        match.add(r);
      } else {
        clusters.add(<GeoRunTrack>[r]);
      }
    }
    // Second pass: merge any two cluster centroids closer than clusterRadiusMeters * 1.15.
    var merged = true;
    while (merged && clusters.length > 1) {
      merged = false;
      for (var i = 0; i < clusters.length && !merged; i++) {
        final latA = clusters[i].fold<double>(0.0, (s, x) => s + x.startLat) /
            clusters[i].length;
        final lonA = clusters[i].fold<double>(0.0, (s, x) => s + x.startLon) /
            clusters[i].length;
        for (var j = i + 1; j < clusters.length; j++) {
          final latB = clusters[j].fold<double>(0.0, (s, x) => s + x.startLat) /
              clusters[j].length;
          final lonB = clusters[j].fold<double>(0.0, (s, x) => s + x.startLon) /
              clusters[j].length;
          if (_approxMeters(latA, lonA, latB, lonB) <=
              clusterRadiusMeters * 1.15) {
            clusters[i].addAll(clusters[j]);
            clusters.removeAt(j);
            merged = true;
            break;
          }
        }
      }
    }
    for (final c in clusters) {
      final avgLat = c.fold<double>(0.0, (s, r) => s + r.startLat) / c.length;
      final avgLon = c.fold<double>(0.0, (s, r) => s + r.startLon) / c.length;
      final isCluster = c.length > 1;
      final hasImuInCluster = c.any((r) => r.hasImuData);
      final accent = hasImuInCluster
          ? CorosColors.pillGreenText
          : (isLightBase ? CorosColors.corosRed : CorosColors.gpsFluo);
      markers.add(
        Marker(
          point: LatLng(avgLat, avgLon),
          width: isCluster ? 30 : 24,
          height: 24,
          child: Container(
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              color: isCluster ? const Color(0xEB0D111A) : accent,
              border: Border.all(
                color: isCluster ? accent : const Color(0xFF0D111A),
                width: 1.8,
              ),
            ),
            child: Text(
              isCluster ? '×${c.length}' : '${c.first.index}',
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w800,
                color: isCluster
                    ? accent
                    : (!isLightBase
                        ? const Color(0xFF0D111A)
                        : CorosColors.text),
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      );
    }
  } else {
    for (final r in geoData.runs) {
      final isSelected =
          selectedRunIndex == null || selectedRunIndex == r.index;
      if (selectedRunIndex != null && !isSelected) {
        continue;
      }
      final accent = r.hasImuData
          ? CorosColors.pillGreenText
          : (isLightBase ? CorosColors.corosRed : CorosColors.gpsFluo);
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
                  ? accent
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
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      );
    }
  }

  // Optional clickable turn apex dots (when inspecting a single run / zoomed).
  if (showTurnPins && geoData.turnPins.isNotEmpty) {
    final visiblePins = [
      for (final p in geoData.turnPins)
        if (selectedRunIndex == null || p.runIndex == selectedRunIndex) p,
    ];
    final step = math.max(1, visiblePins.length ~/ 65);
    for (var i = 0; i < visiblePins.length; i += step) {
      final p = visiblePins[i];
      final isSel = selectedTurnIndex == p.turnIndex;
      final pinColor = effectiveMode == TrackColorMode.edgeAngle
          ? trackColorForEdgeAngle(p.maxEdgeAngleDeg)
          : trackColorForCarving(p.carvingIndex);
      final sz = isSel ? 22.0 : 14.0;
      markers.add(
        Marker(
          point: LatLng(p.lat, p.lon),
          width: sz + 8,
          height: sz + 8,
          child: GestureDetector(
            onTap: onTapTurnPin != null ? () => onTapTurnPin(p) : null,
            child: Center(
              child: Container(
                width: sz,
                height: sz,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: pinColor,
                  border: Border.all(
                    color: isSel ? Colors.white : const Color(0xFF0D111A),
                    width: isSel ? 2.2 : 1.5,
                  ),
                ),
                child: isSel
                    ? Text(
                        p.direction == 'right' ? '→' : '←',
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0D111A),
                        ),
                      )
                    : null,
              ),
            ),
          ),
        ),
      );
    }
  }

  // Punctual jump & fall markers on the slope.
  if (showEventPins && geoData.eventPins.isNotEmpty) {
    for (final ev in geoData.eventPins) {
      if (selectedRunIndex != null &&
          ev.runIndex != null &&
          ev.runIndex != selectedRunIndex) {
        continue;
      }
      final isFall = ev.kind == GeoEventKind.fall;
      final bg = isFall ? CorosColors.corosRed : CorosColors.sky;
      markers.add(
        Marker(
          point: LatLng(ev.lat, ev.lon),
          width: 24,
          height: 24,
          child: GestureDetector(
            onTap: onTapEventPin != null ? () => onTapEventPin(ev) : null,
            child: Container(
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: bg,
                border: Border.all(color: Colors.white, width: 1.6),
              ),
              child: Icon(
                isFall ? Icons.warning_amber_rounded : Icons.bolt_rounded,
                size: 13,
                color: isFall ? Colors.white : const Color(0xFF0D111A),
              ),
            ),
          ),
        ),
      );
    }
  }

  return [
    PolylineLayer(polylines: polylines),
    MarkerLayer(markers: markers),
  ];
}

double _approxMeters(double lat1, double lon1, double lat2, double lon2) {
  final meanLatRad = ((lat1 + lat2) * 0.5) * math.pi / 180.0;
  final dLatM = (lat2 - lat1) * 111320.0;
  final dLonM = (lon2 - lon1) * 111320.0 * math.cos(meanLatRad);
  return math.sqrt(dLatM * dLatM + dLonM * dLonM);
}

/// Embedded COROS ski trail map card backed by OpenSnowMap pistes & lifts,
/// colored by Carving/Skidding, Edge Angle, or Speed, with quick style toggle
/// and tap-to-fullscreen inspection.
class CorosSkiTrailMap extends StatefulWidget {
  const CorosSkiTrailMap({
    required this.geoData,
    required this.onExpandFullscreen,
    this.fallbackEnuData,
    this.focusRunIndex,
    this.cursorLatLon,
    this.cursorEnu,
    this.height = 265,
    super.key,
  });

  final GeoMapData geoData;
  final EnuMapData? fallbackEnuData;
  final int? focusRunIndex;
  final (double lat, double lon)? cursorLatLon;
  final (double e, double n)? cursorEnu;
  final void Function(SkiMapStyle style, TrackColorMode colorMode)
      onExpandFullscreen;
  final double height;

  @override
  State<CorosSkiTrailMap> createState() => _CorosSkiTrailMapState();
}

class _CorosSkiTrailMapState extends State<CorosSkiTrailMap> {
  SkiMapStyle _style = SkiMapStyle.darkPistes;
  late TrackColorMode _colorMode;
  late final TileProvider _tileProvider;

  @override
  void initState() {
    super.initState();
    _tileProvider = SkiMapTiles.createSafeTileProvider();
    _colorMode = widget.geoData.hasTechniqueOverlay
        ? TrackColorMode.carving
        : TrackColorMode.speed;
  }

  @override
  void didUpdateWidget(covariant CorosSkiTrailMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.geoData != widget.geoData &&
        !widget.geoData.hasTechniqueOverlay &&
        _colorMode != TrackColorMode.speed) {
      _colorMode = TrackColorMode.speed;
    }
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

  void _cycleColorMode() {
    if (!widget.geoData.hasTechniqueOverlay) {
      return;
    }
    setState(() {
      _colorMode = switch (_colorMode) {
        TrackColorMode.carving => TrackColorMode.edgeAngle,
        TrackColorMode.edgeAngle => TrackColorMode.speed,
        TrackColorMode.speed => TrackColorMode.carving,
      };
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_style == SkiMapStyle.radarEnu && widget.fallbackEnuData != null) {
      return Stack(
        children: [
          CorosEnuMap(
            mapData: widget.fallbackEnuData!,
            focusRunIndex: widget.focusRunIndex,
            cursorEnu: widget.cursorEnu,
            height: widget.height,
          ),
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
                  label: 'Carte',
                  onTap: () => widget.onExpandFullscreen(
                    SkiMapStyle.darkPistes,
                    _colorMode,
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }

    GeoRunTrack? focusedRun;
    if (widget.focusRunIndex != null) {
      for (final r in widget.geoData.runs) {
        if (r.index == widget.focusRunIndex) {
          focusedRun = r;
          break;
        }
      }
    }
    final bounds = focusedRun != null
        ? boundsForGeoRun(focusedRun)
        : boundsForGeoMap(widget.geoData);
    final isLight = _style == SkiMapStyle.snowRelief;
    final legendItems = legendItemsForColorMode(_colorMode);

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
                    padding: const EdgeInsets.fromLTRB(28, 48, 28, 56),
                    maxZoom: focusedRun != null ? 17.2 : 16.0,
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
                    colorMode: _colorMode,
                    selectedRunIndex: widget.focusRunIndex,
                    isLightBase: isLight,
                    compactMarkers: widget.focusRunIndex == null,
                    showTurnPins: focusedRun != null && focusedRun.hasImuData,
                  ),
                  if (widget.cursorLatLon != null)
                    MarkerLayer(
                      markers: [
                        Marker(
                          point: LatLng(
                            widget.cursorLatLon!.$1,
                            widget.cursorLatLon!.$2,
                          ),
                          width: 28,
                          height: 28,
                          child: Container(
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: CorosColors.cyan.withValues(alpha: 0.30),
                            ),
                            alignment: Alignment.center,
                            child: Container(
                              width: 14,
                              height: 14,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: CorosColors.cyan,
                                border: Border.all(
                                  color: Colors.white,
                                  width: 2.2,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
            // Tap anywhere on the preview map to open interactive fullscreen view.
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: () => widget.onExpandFullscreen(_style, _colorMode),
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
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: _ColorLegendPill(items: legendItems),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Flexible(
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (widget.geoData.hasTechniqueOverlay) ...[
                                _MapActionPill(
                                  icon: Icons.palette_outlined,
                                  label: _colorMode.label,
                                  onTap: _cycleColorMode,
                                ),
                                const SizedBox(width: 6),
                              ],
                              _MapActionPill(
                                icon: Icons.layers_outlined,
                                label: _style.label,
                                onTap: _cycleStyle,
                              ),
                              const SizedBox(width: 6),
                              _MapActionPill(
                                icon: Icons.open_in_full,
                                label: 'Carte',
                                onTap: () => widget.onExpandFullscreen(
                                  _style,
                                  _colorMode,
                                ),
                              ),
                            ],
                          ),
                        ),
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

class _ColorLegendPill extends StatelessWidget {
  const _ColorLegendPill({required this.items});

  final List<(Color color, String label)> items;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: const Color(0xE00D111A),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
        ),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < items.length; i++) ...[
                if (i > 0) const SizedBox(width: 7),
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: items[i].$1,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 3),
                Text(
                  items[i].$2,
                  style: const TextStyle(
                    fontSize: 10,
                    color: CorosColors.titleText,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
        ),
      );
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
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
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

/// Real-time ski trail map + live telemetry HUD displayed on the Skier tab
/// whenever a recording session is active.
class LiveSessionMapCard extends StatefulWidget {
  const LiveSessionMapCard({
    required this.disciplineLabel,
    required this.elapsed,
    required this.fixes,
    required this.gpsEnabled,
    this.speedKmh,
    this.altitudeM,
    this.verticalDropM = 0.0,
    this.distanceKm = 0.0,
    this.vibMg,
    this.loadG,
    this.isAutoPaused = false,
    this.useOpenSkiMap = true,
    this.mapHeight = 220,
    this.customHudReadings,
    this.tileProvider,
    super.key,
  });

  final String disciplineLabel;
  final Duration elapsed;
  final List<GpsFix> fixes;
  final bool gpsEnabled;
  final double? speedKmh;
  final double? altitudeM;
  final double verticalDropM;
  final double distanceKm;
  final int? vibMg;
  final double? loadG;
  final bool isAutoPaused;
  final bool useOpenSkiMap;
  final double mapHeight;
  final List<LiveMetricReading>? customHudReadings;
  final TileProvider? tileProvider;

  @override
  State<LiveSessionMapCard> createState() => _LiveSessionMapCardState();
}

class _LiveSessionMapCardState extends State<LiveSessionMapCard> {
  static const LatLng _defaultAlpsCenter = LatLng(45.8326, 6.8652);

  final MapController _mapController = MapController();
  late final TileProvider _tileProvider;
  SkiMapStyle _style = SkiMapStyle.darkPistes;
  bool _followUser = true;
  bool _mapReady = false;

  @override
  void initState() {
    super.initState();
    _tileProvider = widget.tileProvider ?? SkiMapTiles.createSafeTileProvider();
  }

  @override
  void didUpdateWidget(covariant LiveSessionMapCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_followUser &&
        _mapReady &&
        widget.fixes.isNotEmpty &&
        widget.fixes.length != oldWidget.fixes.length) {
      final last = widget.fixes.last;
      final targetZoom =
          oldWidget.fixes.isEmpty ? 15.0 : _mapController.camera.zoom;
      _mapController.move(LatLng(last.latDeg, last.lonDeg), targetZoom);
    }
  }

  String _formatElapsed(Duration d) {
    final totalS = math.max(0, d.inSeconds);
    final h = totalS ~/ 3600;
    final m = (totalS % 3600) ~/ 60;
    final s = totalS % 60;
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  void _cycleStyle() {
    setState(() {
      _style = switch (_style) {
        SkiMapStyle.darkPistes => SkiMapStyle.snowRelief,
        SkiMapStyle.snowRelief => SkiMapStyle.satellite,
        _ => SkiMapStyle.darkPistes,
      };
    });
  }

  @override
  Widget build(BuildContext context) {
    final pts = [
      for (final f in widget.fixes) LatLng(f.latDeg, f.lonDeg),
    ];
    final hasFix = pts.isNotEmpty;
    final center = hasFix ? pts.last : _defaultAlpsCenter;
    final isLightBase = _style == SkiMapStyle.snowRelief;

    return CorosCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
            child: Row(
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: widget.isAutoPaused
                        ? CorosColors.amber
                        : CorosColors.corosRed,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${widget.disciplineLabel} · En direct',
                    style: CorosText.cardTitle,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Text(
                  _formatElapsed(widget.elapsed),
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: CorosColors.text,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            height: widget.mapHeight,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: Stack(
                children: [
                  FlutterMap(
                    mapController: _mapController,
                    options: MapOptions(
                      initialCenter: center,
                      initialZoom: hasFix ? 15.0 : 12.0,
                      minZoom: 4,
                      maxZoom: 18,
                      backgroundColor: isLightBase
                          ? const Color(0xFFE5EEF5)
                          : const Color(0xFF0E1521),
                      onMapReady: () => _mapReady = true,
                      onPositionChanged: (camera, hasGesture) {
                        if (hasGesture && _followUser) {
                          setState(() => _followUser = false);
                        }
                      },
                    ),
                    children: [
                      ...buildSkiTileLayers(
                        style: _style,
                        tileProvider: _tileProvider,
                        showPistesOverlay: widget.useOpenSkiMap,
                      ),
                      if (pts.length >= 2)
                        PolylineLayer(
                          polylines: [
                            Polyline(
                              points: pts,
                              strokeWidth: 4.0,
                              color: isLightBase
                                  ? const Color(0xFFE62E2D)
                                  : CorosColors.gpsFluo,
                              borderStrokeWidth: 1.5,
                              borderColor: const Color(0xD80D111A),
                            ),
                          ],
                        ),
                      if (hasFix)
                        MarkerLayer(
                          markers: [
                            Marker(
                              point: pts.last,
                              width: 24,
                              height: 24,
                              child: Container(
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color:
                                      CorosColors.cyan.withValues(alpha: 0.28),
                                ),
                                alignment: Alignment.center,
                                child: Container(
                                  width: 12,
                                  height: 12,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: CorosColors.cyan,
                                    border: Border.all(
                                      color: Colors.white,
                                      width: 2,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                  Positioned(
                    top: 8,
                    left: 8,
                    child: _OverlayPill(
                      !widget.gpsEnabled
                          ? 'GPS désactivé · IMU seul'
                          : hasFix
                              ? 'GPS actif · ${pts.length} pts · '
                                  '${widget.distanceKm.toStringAsFixed(2)} km'
                              : 'Acquisition signal GPS...',
                      fontSize: 10.5,
                    ),
                  ),
                  Positioned(
                    top: 8,
                    right: 8,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (hasFix && !_followUser) ...[
                          _MapActionPill(
                            icon: Icons.my_location,
                            label: 'Suivre',
                            onTap: () {
                              setState(() => _followUser = true);
                              _mapController.move(
                                pts.last,
                                _mapController.camera.zoom,
                              );
                            },
                          ),
                          const SizedBox(width: 6),
                        ],
                        _MapActionPill(
                          icon: Icons.layers_outlined,
                          label: _style.label,
                          onTap: _cycleStyle,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
            child: widget.customHudReadings != null &&
                    widget.customHudReadings!.isNotEmpty
                ? Row(
                    children: [
                      for (final r in widget.customHudReadings!)
                        Expanded(
                          child: _LiveHudCell(
                            label: r.label,
                            value: r.value,
                            unit: r.unit,
                          ),
                        ),
                    ],
                  )
                : Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: _LiveHudCell(
                              label: 'Vitesse',
                              value: widget.speedKmh != null
                                  ? widget.speedKmh!.toStringAsFixed(1)
                                  : '--',
                              unit: 'km/h',
                            ),
                          ),
                          Expanded(
                            child: _LiveHudCell(
                              label: 'Altitude',
                              value: widget.altitudeM != null
                                  ? widget.altitudeM!.round().toString()
                                  : '--',
                              unit: 'm',
                            ),
                          ),
                          Expanded(
                            child: _LiveHudCell(
                              label: 'Dénivelé',
                              value: widget.verticalDropM >= 1.0
                                  ? '-${widget.verticalDropM.round()}'
                                  : '0',
                              unit: 'm',
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      const Divider(height: 1, color: CorosColors.grid),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: _LiveHudCell(
                              label: 'Distance',
                              value: widget.distanceKm.toStringAsFixed(2),
                              unit: 'km',
                            ),
                          ),
                          Expanded(
                            child: _LiveHudCell(
                              label: 'Vibration',
                              value: widget.vibMg != null
                                  ? '${widget.vibMg}'
                                  : '--',
                              unit: 'mg',
                            ),
                          ),
                          Expanded(
                            child: _LiveHudCell(
                              label: 'Charge',
                              value: widget.loadG != null
                                  ? widget.loadG!.toStringAsFixed(2)
                                  : '--',
                              unit: 'g',
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

class _LiveHudCell extends StatelessWidget {
  const _LiveHudCell({
    required this.label,
    required this.value,
    required this.unit,
  });

  final String label;
  final String value;
  final String unit;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: CorosText.subLabel),
          const SizedBox(height: 2),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                value,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: CorosColors.text,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: 3),
              Text(
                unit,
                style: const TextStyle(
                  fontSize: 11,
                  color: CorosColors.muted,
                ),
              ),
            ],
          ),
        ],
      );
}
