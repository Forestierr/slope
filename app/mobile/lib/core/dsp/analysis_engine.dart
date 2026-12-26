import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:slope_mobile/core/dsp/calibration.dart';
import 'package:slope_mobile/core/dsp/discipline_insights.dart';
import 'package:slope_mobile/core/dsp/metrics.dart';
import 'package:slope_mobile/core/dsp/simulator.dart';
import 'package:slope_mobile/core/formats/gps_formats.dart';
import 'package:slope_mobile/core/math/vec3.dart';
import 'package:slope_mobile/core/models/ski_session.dart';
import 'package:slope_mobile/core/protocol/slope_protocol.dart';

/// Category of an analyzed Slope report (matches PWA `watch`, `imu`, `slp`).
enum AnalysisKind { watch, imu, slp }

/// Single cell rendered inside the COROS 3-column KPI grid.
class KpiGridItem {
  const KpiGridItem({
    required this.value,
    required this.label,
    this.unit = '',
    this.badgeText,
    this.badgeTone,
  });

  final String value;
  final String unit;
  final String label;
  final String? badgeText;
  final String? badgeTone; // 'green' | 'amber' | 'red'
}

/// Shaded horizontal threshold band drawn behind a telemetry line chart
/// (e.g. Carving < 100 mg, Mixte 100-250 mg, Dérapage > 250 mg).
class ChartThresholdBand {
  const ChartThresholdBand({
    required this.minY,
    required this.maxY,
    required this.colorHex,
    required this.label,
  });

  final double minY;
  final double maxY;
  final int colorHex;
  final String label;
}

/// Series data for a COROS line chart (supports fullscreen inspection,
/// carving color-coding, L/R reference lines, threshold bands & P95 capping).
class ChartSeriesData {
  const ChartSeriesData({
    required this.title,
    required this.statsLabel,
    required this.xs,
    required this.ys,
    required this.xUnit,
    required this.colorHex,
    this.yUnit = '',
    this.yMin,
    this.yMax,
    this.xOriginLocal,
    this.pointCarvingIndices,
    this.refPositiveMean,
    this.refNegativeMean,
    this.refPositiveLabel,
    this.refNegativeLabel,
    this.thresholdBands = const [],
    this.peakOverflowLabel,
  });

  final String title;
  final String statsLabel;
  final List<double> xs;
  final List<double> ys;
  final String xUnit;
  final String yUnit;
  final int colorHex;
  final double? yMin;
  final double? yMax;
  final DateTime? xOriginLocal;

  /// Optional per-sample carving index (`0..1`) to color-code line segments
  /// directly in Green (Carving) / Amber (Mixte) / Coral Red (Dérapé).
  final List<double?>? pointCarvingIndices;

  /// Optional bipolar reference lines (e.g. mean Right / mean Left edge angle)
  /// replacing the meaningless `~0°` global mean on signed series.
  final double? refPositiveMean;
  final double? refNegativeMean;
  final String? refPositiveLabel;
  final String? refNegativeLabel;

  /// Optional shaded horizontal zone bands (e.g. Carving / Mixte / Dérapage).
  final List<ChartThresholdBand> thresholdBands;

  /// Optional badge shown when isolated spikes exceed the P95 Y-axis ceiling.
  final String? peakOverflowLabel;
}

/// Color-coding modes for georeferenced ski trail visualization.
enum TrackColorMode {
  carving('Carving'),
  edgeAngle('Carre'),
  speed('Vitesse');

  const TrackColorMode(this.label);

  final String label;
}

/// Normalized 0%..100% average turn profile comparing Left vs Right turns
/// (edge angle curve + carving purity across Entrée / Apex / Sortie phases).
class AverageTurnProfile {
  const AverageTurnProfile({
    required this.leftEdgeDeg,
    required this.rightEdgeDeg,
    required this.leftCarving,
    required this.rightCarving,
    required this.leftCount,
    required this.rightCount,
    required this.leftPeakDeg,
    required this.rightPeakDeg,
    required this.leftApexPct,
    required this.rightApexPct,
    required this.entryCarving,
    required this.apexCarving,
    required this.exitCarving,
  });

  final List<double> leftEdgeDeg;
  final List<double> rightEdgeDeg;
  final List<double> leftCarving;
  final List<double> rightCarving;
  final int leftCount;
  final int rightCount;
  final double leftPeakDeg;
  final double rightPeakDeg;
  final double leftApexPct;
  final double rightApexPct;
  final double entryCarving;
  final double apexCarving;
  final double exitCarving;

  bool get hasData => leftCount > 0 || rightCount > 0;

  /// Plain-French coaching takeaway readable by beginners and experts alike.
  String get insightSummary {
    final parts = <String>[];
    if (leftCount > 0 && rightCount > 0) {
      final diff = leftPeakDeg - rightPeakDeg;
      if (diff.abs() >= 4.0) {
        final stronger = diff > 0 ? 'gauches' : 'droits';
        final weaker = diff > 0 ? 'droits' : 'gauches';
        parts.add(
          'Tes virages $stronger prennent +${diff.abs().round()}° d\'angle de plus que tes $weaker.',
        );
      } else {
        parts.add(
          'Très bel équilibre gauche / droite (${leftPeakDeg.round()}° vs ${rightPeakDeg.round()}°).',
        );
      }
    }
    if (entryCarving - exitCarving >= 0.12 && exitCarving < 0.55) {
      parts.add(
          'L\'accroche est bonne en entrée mais dérape en sortie de courbe.');
    } else if (exitCarving - entryCarving >= 0.12 && entryCarving < 0.55) {
      parts
          .add('Début de virage un peu hésitant : engage tes carres plus tôt.');
    } else if (apexCarving < 0.40) {
      parts.add('Dérapage marqué au cœur du virage (apex).');
    } else if (apexCarving >= 0.65) {
      parts.add('Accroche propre et solide à l\'apex.');
    }
    return parts.isEmpty
        ? 'Profil moyen calculé sur ${leftCount + rightCount} virages.'
        : parts.join(' ');
  }
}

/// ENU map run polyline with optional per-point carving index (`0..1`) and
/// aligned relative timestamps (`timesS`) for live curve↔map replay.
class MapRunTrack {
  const MapRunTrack({
    required this.index,
    required this.start,
    required this.points,
    this.carvingIndices = const [],
    this.timesS = const [],
  });

  final int index;
  final (double, double) start;
  final List<(double, double)> points;
  final List<double?> carvingIndices;
  final List<double> timesS;

  bool get hasImuData => carvingIndices.any((v) => v != null);

  (double, double)? positionAtTime(double tRelS) {
    final len = math.min(points.length, timesS.length);
    if (len == 0) {
      return null;
    }
    if (len == 1 || tRelS <= timesS.first) {
      return points.first;
    }
    if (tRelS >= timesS[len - 1]) {
      return points[len - 1];
    }
    var lo = 0;
    var hi = len - 1;
    while (hi - lo > 1) {
      final mid = (lo + hi) >> 1;
      if (timesS[mid] <= tRelS) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    final span = timesS[hi] - timesS[lo];
    final f = span > 1e-6 ? ((tRelS - timesS[lo]) / span).clamp(0.0, 1.0) : 0.0;
    return (
      points[lo].$1 + f * (points[hi].$1 - points[lo].$1),
      points[lo].$2 + f * (points[hi].$2 - points[lo].$2),
    );
  }
}

/// Topographic ENU map payload (background lifts + technique-colored ski runs).
class EnuMapData {
  const EnuMapData({
    required this.titlePill,
    required this.altPill,
    required this.background,
    required this.runs,
  });

  final String titlePill;
  final String altPill;
  final List<(double, double)> background;
  final List<MapRunTrack> runs;

  bool get hasTechniqueOverlay => runs.any((r) => r.hasImuData);
}

/// Projected turn apex marker on a WGS84 ski trail.
class GeoTurnPin {
  const GeoTurnPin({
    required this.turnIndex,
    required this.lat,
    required this.lon,
    required this.direction,
    required this.carvingIndex,
    required this.maxEdgeAngleDeg,
    required this.tStartS,
    required this.tEndS,
    this.runIndex,
  });

  final int turnIndex;
  final double lat;
  final double lon;
  final String direction; // 'left' | 'right'
  final double carvingIndex;
  final double maxEdgeAngleDeg;
  final double tStartS;
  final double tEndS;
  final int? runIndex;

  String get sideFr => direction == 'right' ? 'Droite' : 'Gauche';
}

/// Type of punctual event projected onto the ski trail map.
enum GeoEventKind { jump, fall }

/// Georeferenced jump or fall marker on a ski trail.
class GeoEventPin {
  const GeoEventPin({
    required this.kind,
    required this.lat,
    required this.lon,
    required this.label,
    required this.detail,
    this.runIndex,
  });

  final GeoEventKind kind;
  final double lat;
  final double lon;
  final String label;
  final String detail;
  final int? runIndex;
}

/// WGS84 ski run polyline & technique summary for OpenSnowMap / OpenSkiMap rendering.
class GeoRunTrack {
  const GeoRunTrack({
    required this.index,
    required this.startLat,
    required this.startLon,
    required this.points,
    this.maxSpeedKmh = 0.0,
    this.verticalDropM = 0.0,
    this.distanceM = 0.0,
    this.meanSlopeDeg = 0.0,
    this.carvingIndices = const [],
    this.edgeAnglesDeg = const [],
    this.speedsKmh = const [],
    this.timesS = const [],
    this.turnsCount = 0,
    this.slopeScore,
    this.meanCarvingPct,
    this.meanEdgeDeg,
    this.carvedFrac = 0.0,
    this.mixedFrac = 0.0,
    this.skiddedFrac = 0.0,
  });

  final int index;
  final double startLat;
  final double startLon;
  final List<(double lat, double lon)> points;
  final double maxSpeedKmh;
  final double verticalDropM;
  final double distanceM;
  final double meanSlopeDeg;
  final List<double?> carvingIndices;
  final List<double?> edgeAnglesDeg;
  final List<double> speedsKmh;
  final List<double> timesS;
  final int turnsCount;
  final double? slopeScore;
  final double? meanCarvingPct;
  final double? meanEdgeDeg;
  final double carvedFrac;
  final double mixedFrac;
  final double skiddedFrac;

  bool get hasImuData => turnsCount > 0 || carvingIndices.any((v) => v != null);

  /// Linearly interpolates `(lat, lon, speedKmh)` at relative timestamp [tRelS].
  ({double lat, double lon, double speedKmh})? positionAtTime(double tRelS) {
    final len = math.min(points.length, timesS.length);
    if (len == 0) {
      return null;
    }
    double spdAt(int i) => i < speedsKmh.length ? speedsKmh[i] : 0.0;
    if (len == 1 || tRelS <= timesS.first) {
      return (lat: points.first.$1, lon: points.first.$2, speedKmh: spdAt(0));
    }
    if (tRelS >= timesS[len - 1]) {
      return (
        lat: points[len - 1].$1,
        lon: points[len - 1].$2,
        speedKmh: spdAt(len - 1),
      );
    }
    var lo = 0;
    var hi = len - 1;
    while (hi - lo > 1) {
      final mid = (lo + hi) >> 1;
      if (timesS[mid] <= tRelS) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    final span = timesS[hi] - timesS[lo];
    final f = span > 1e-6 ? ((tRelS - timesS[lo]) / span).clamp(0.0, 1.0) : 0.0;
    return (
      lat: points[lo].$1 + f * (points[hi].$1 - points[lo].$1),
      lon: points[lo].$2 + f * (points[hi].$2 - points[lo].$2),
      speedKmh: spdAt(lo) + f * (spdAt(hi) - spdAt(lo)),
    );
  }
}

/// WGS84 geodetic map payload for interactive OpenSnowMap / OpenSkiMap views.
class GeoMapData {
  const GeoMapData({
    required this.titlePill,
    required this.altPill,
    required this.background,
    required this.runs,
    required this.minLat,
    required this.maxLat,
    required this.minLon,
    required this.maxLon,
    this.turnPins = const [],
    this.eventPins = const [],
    this.primaryRunIndex,
  });

  final String titlePill;
  final String altPill;
  final List<(double lat, double lon)> background;
  final List<GeoRunTrack> runs;
  final double minLat;
  final double maxLat;
  final double minLon;
  final double maxLon;
  final List<GeoTurnPin> turnPins;
  final List<GeoEventPin> eventPins;
  final int? primaryRunIndex;

  bool get hasTechniqueOverlay => runs.any((r) => r.hasImuData);
  int get imuRunsCount => runs.where((r) => r.hasImuData).length;
}

/// Unified analysis payload displayed in the COROS Session Detail view.
class AnalysisReport {
  const AnalysisReport({
    required this.kind,
    required this.title,
    required this.subtitle,
    required this.heroValue,
    required this.heroUnit,
    required this.heroLabel,
    required this.gridItems,
    required this.chart1,
    required this.chart2,
    this.extraSeries = const [],
    this.mapData,
    this.geoMapData,
    this.coachTips = const [],
    this.jumps = const [],
    this.falls = const [],
    this.walkSteps,
    this.turns = const [],
    this.runs = const [],
    this.stravaSummary,
    this.sourceTrack,
    this.sourceSlpBytes,
    this.summaryCache,
    this.timeOriginS = 0.0,
    this.recordingStartLocal,
    this.sessionSummary,
    this.pisteDiagnostic,
    this.disciplineInsights,
    this.runSeriesByRunIndex = const {},
    this.averageTurnProfile,
    this.runTurnProfilesByRunIndex = const {},
  });

  final AnalysisKind kind;
  final String title;
  final String subtitle;
  final String heroValue;
  final String heroUnit;
  final String heroLabel;
  final List<KpiGridItem> gridItems;
  final ChartSeriesData chart1;
  final ChartSeriesData chart2;
  final List<ChartSeriesData> extraSeries;
  final EnuMapData? mapData;
  final GeoMapData? geoMapData;
  final List<CoachTip> coachTips;
  final List<JumpEvent> jumps;
  final List<FallEvent> falls;
  final WalkStepSummary? walkSteps;
  final List<TurnMetrics> turns;
  final List<SkiRunSegment> runs;
  final String? stravaSummary;
  final GpsTrack? sourceTrack;
  final Uint8List? sourceSlpBytes;
  final SessionSummaryCache? summaryCache;
  final double timeOriginS;
  final DateTime? recordingStartLocal;
  final SessionSummary? sessionSummary;
  final PisteDiagnostic? pisteDiagnostic;
  final DisciplineInsightsBundle? disciplineInsights;

  /// High-definition (~10–15 Hz) per-descent chart series keyed by `runIndex`,
  /// eliminating chairlift dead time and 320-point distortion on turn zoom.
  final Map<int, List<ChartSeriesData>> runSeriesByRunIndex;

  /// Session-wide normalized Left vs Right average turn profile (`0..100%`).
  final AverageTurnProfile? averageTurnProfile;

  /// Per-descent normalized Left vs Right average turn profiles keyed by `runIndex`.
  final Map<int, AverageTurnProfile> runTurnProfilesByRunIndex;

  /// All aligned time series available for overlay comparison in fullscreen chart.
  List<ChartSeriesData> get allSeries => [chart1, chart2, ...extraSeries];

  /// Returns HD series for [runIndex] when available, otherwise global [allSeries].
  List<ChartSeriesData> seriesForRun(int? runIndex) {
    if (runIndex != null) {
      final list = runSeriesByRunIndex[runIndex];
      if (list != null && list.length >= 2) {
        return list;
      }
    }
    return allSeries;
  }

  /// Returns the normalized L/R average turn profile for [runIndex], or session-wide.
  AverageTurnProfile? turnProfileForRun(int? runIndex) {
    if (runIndex != null) {
      final p = runTurnProfilesByRunIndex[runIndex];
      if (p != null && p.hasData) {
        return p;
      }
    }
    return averageTurnProfile;
  }

  /// Finds the run index containing GPS timestamp [tGpsS], if any.
  int? findRunIndexForTime(double tGpsS) {
    for (final r in runs) {
      if (tGpsS >= r.tStartS - 3.0 && tGpsS <= r.tStartS + r.durationS + 3.0) {
        return r.runIndex;
      }
    }
    return null;
  }
}

const List<ChartThresholdBand> _vibrationThresholdBands = <ChartThresholdBand>[
  ChartThresholdBand(
    minY: 0.0,
    maxY: 100.0,
    colorHex: 0xFF4ADE80,
    label: 'Carving',
  ),
  ChartThresholdBand(
    minY: 100.0,
    maxY: 250.0,
    colorHex: 0xFFFCD34D,
    label: 'Mixte',
  ),
  ChartThresholdBand(
    minY: 250.0,
    maxY: double.infinity,
    colorHex: 0xFFF87171,
    label: 'Dérapage',
  ),
];

/// Computes a robust P95 Y-axis ceiling for snow vibration (mg) so isolated
/// landing shocks (e.g. 2300 mg) never crush the 0–400 mg carving/skidding zone.
({double yMax, String? peakOverflowLabel}) _computeVibrationYCap(
  List<double> vibMg,
) {
  if (vibMg.isEmpty) {
    return (yMax: 500.0, peakOverflowLabel: null);
  }
  final finite = <double>[
    for (final v in vibMg)
      if (v.isFinite && v >= 0.0) v,
  ];
  if (finite.isEmpty) {
    return (yMax: 500.0, peakOverflowLabel: null);
  }
  finite.sort();
  final rawMax = finite.last;
  final p95Idx =
      ((finite.length - 1) * 0.95).round().clamp(0, finite.length - 1);
  final p95 = finite[p95Idx];
  final target = math.max(400.0, p95 * 1.25);

  const niceCaps = <double>[
    400.0,
    500.0,
    600.0,
    800.0,
    1000.0,
    1200.0,
    1500.0,
    2000.0,
    2500.0,
    3000.0,
    4000.0,
    5000.0,
  ];
  var chosen = niceCaps.last;
  for (final c in niceCaps) {
    if (c >= target) {
      chosen = c;
      break;
    }
  }
  // Never overshoot far above rawMax if rawMax itself is small.
  if (rawMax < chosen && rawMax >= 400.0) {
    for (final c in niceCaps) {
      if (c >= rawMax) {
        chosen = c;
        break;
      }
    }
  }
  final overflow = rawMax > chosen * 1.05 ? '▲ Pic ${rawMax.round()} mg' : null;
  return (yMax: chosen, peakOverflowLabel: overflow);
}

({double? rightPos, double? leftNeg}) _computeLeftRightEdgeMeans(
  List<TurnMetrics> turns,
) {
  var rSum = 0.0;
  var rCnt = 0;
  var lSum = 0.0;
  var lCnt = 0;
  for (final t in turns) {
    if (t.direction == 'right') {
      rSum += t.maxEdgeAngleDeg;
      rCnt++;
    } else {
      lSum += t.maxEdgeAngleDeg;
      lCnt++;
    }
  }
  return (
    rightPos: rCnt > 0 ? rSum / rCnt : null,
    leftNeg: lCnt > 0 ? -(lSum / lCnt) : null,
  );
}

double _instantCarvingFromVibMg(double vibMg) {
  if (!vibMg.isFinite || vibMg <= 0.0) {
    return 0.85;
  }
  if (vibMg <= 100.0) {
    return (0.88 - 0.23 * (vibMg / 100.0)).clamp(0.65, 0.95);
  }
  if (vibMg <= 250.0) {
    return (0.65 - 0.25 * ((vibMg - 100.0) / 150.0)).clamp(0.40, 0.65);
  }
  return (0.40 - 0.35 * ((vibMg - 250.0) / 350.0)).clamp(0.05, 0.40);
}

/// Resamples all turns onto a normalized 25-bin phase grid (`0%..100%`) and
/// averages Left vs Right edge-angle magnitude and carving purity.
AverageTurnProfile? _computeAverageTurnProfile(
  List<double> imuTimeS,
  List<double> edgeDeg,
  List<double> vibRmsMps2,
  List<TurnMetrics> turns,
) {
  final n = imuTimeS.length;
  if (n < 10 || turns.isEmpty) {
    return null;
  }
  const bins = 25;
  final leftEdgeSum = Float64List(bins);
  final rightEdgeSum = Float64List(bins);
  final leftCarveSum = Float64List(bins);
  final rightCarveSum = Float64List(bins);
  var leftCount = 0;
  var rightCount = 0;

  int lowerBound(double target) {
    var lo = 0;
    var hi = n - 1;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (imuTimeS[mid] < target) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  for (final turn in turns) {
    final dur = turn.tEndS - turn.tStartS;
    if (dur < 0.25 || dur > 10.0) {
      continue;
    }
    final i0 = lowerBound(turn.tStartS);
    if (i0 >= n - 1) {
      continue;
    }
    final isRight = turn.direction == 'right';
    // Calibrate per-bin carving purity against the exact load & speed-normalized
    // turn carvingIndex from metrics.dart so Entrée/Apex/Sortie match the Hero KPI.
    final double denomG;
    if (turn.meanVibRmsG > 1e-3 && turn.carvingIndex < 0.98) {
      denomG = math.max(
        0.25,
        turn.meanVibRmsG / math.max(0.02, 1.0 - turn.carvingIndex),
      );
    } else {
      denomG = math.max(0.45, 1.2 * math.max(1.0, turn.meanLoadG));
    }
    var cursor = i0;
    for (var b = 0; b < bins; b++) {
      final u = b / (bins - 1);
      final tTarget = turn.tStartS + u * dur;
      while (cursor + 1 < n - 1 && imuTimeS[cursor + 1] < tTarget) {
        cursor++;
      }
      final iNext = math.min(n - 1, cursor + 1);
      final span = imuTimeS[iNext] - imuTimeS[cursor];
      final f = span > 1e-6
          ? ((tTarget - imuTimeS[cursor]) / span).clamp(0.0, 1.0)
          : 0.0;
      final e0 = edgeDeg[cursor].isFinite ? edgeDeg[cursor].abs() : 0.0;
      final e1 = edgeDeg[iNext].isFinite ? edgeDeg[iNext].abs() : 0.0;
      final eVal = e0 + f * (e1 - e0);

      final v0G = (cursor < vibRmsMps2.length && vibRmsMps2[cursor].isFinite)
          ? vibRmsMps2[cursor] / SlopeProtocol.gravityMps2
          : 0.0;
      final v1G = (iNext < vibRmsMps2.length && vibRmsMps2[iNext].isFinite)
          ? vibRmsMps2[iNext] / SlopeProtocol.gravityMps2
          : 0.0;
      final vibG = v0G + f * (v1G - v0G);
      final carve = (1.0 - vibG / denomG).clamp(0.0, 1.0);

      if (isRight) {
        rightEdgeSum[b] += eVal;
        rightCarveSum[b] += carve;
      } else {
        leftEdgeSum[b] += eVal;
        leftCarveSum[b] += carve;
      }
    }
    if (isRight) {
      rightCount++;
    } else {
      leftCount++;
    }
  }

  if (leftCount == 0 && rightCount == 0) {
    return null;
  }

  final leftEdge = [
    for (var b = 0; b < bins; b++)
      leftCount > 0 ? leftEdgeSum[b] / leftCount : 0.0,
  ];
  final rightEdge = [
    for (var b = 0; b < bins; b++)
      rightCount > 0 ? rightEdgeSum[b] / rightCount : 0.0,
  ];
  final leftCarve = [
    for (var b = 0; b < bins; b++)
      leftCount > 0 ? leftCarveSum[b] / leftCount : 0.0,
  ];
  final rightCarve = [
    for (var b = 0; b < bins; b++)
      rightCount > 0 ? rightCarveSum[b] / rightCount : 0.0,
  ];

  var lPeak = 0.0;
  var lPeakIdx = 12;
  var rPeak = 0.0;
  var rPeakIdx = 12;
  for (var b = 0; b < bins; b++) {
    if (leftEdge[b] > lPeak) {
      lPeak = leftEdge[b];
      lPeakIdx = b;
    }
    if (rightEdge[b] > rPeak) {
      rPeak = rightEdge[b];
      rPeakIdx = b;
    }
  }

  double meanCarveSlice(int start, int end) {
    var sum = 0.0;
    var cnt = 0;
    for (var b = start; b <= end; b++) {
      if (leftCount > 0) {
        sum += leftCarve[b] * leftCount;
        cnt += leftCount;
      }
      if (rightCount > 0) {
        sum += rightCarve[b] * rightCount;
        cnt += rightCount;
      }
    }
    return cnt > 0 ? sum / cnt : 0.5;
  }

  return AverageTurnProfile(
    leftEdgeDeg: leftEdge,
    rightEdgeDeg: rightEdge,
    leftCarving: leftCarve,
    rightCarving: rightCarve,
    leftCount: leftCount,
    rightCount: rightCount,
    leftPeakDeg: lPeak,
    rightPeakDeg: rPeak,
    leftApexPct: lPeakIdx * 100.0 / (bins - 1),
    rightApexPct: rPeakIdx * 100.0 / (bins - 1),
    entryCarving: meanCarveSlice(0, 7),
    apexCarving: meanCarveSlice(8, 16),
    exitCarving: meanCarveSlice(17, bins - 1),
  );
}

List<double> _downsample(List<double> values, {int maxPoints = 320}) {
  final n = values.length;
  if (n <= maxPoints) {
    return [for (final v in values) v.isFinite ? v : 0.0];
  }
  final step = math.max(1, n ~/ maxPoints);
  return <double>[
    for (var i = 0; i < n; i += step) values[i].isFinite ? values[i] : 0.0,
  ];
}

String formatDurationCompact(double seconds) {
  final s = math.max(0, seconds.round());
  final h = s ~/ 3600;
  final m = (s % 3600) ~/ 60;
  final r = s % 60;
  final mm = m.toString().padLeft(2, '0');
  final rr = r.toString().padLeft(2, '0');
  return h > 0 ? '$h:$mm:$rr' : '$m:$rr';
}

/// High-level analysis engine executing DSP pipelines in background Dart Isolates.
abstract final class AnalysisEngine {
  static Future<AnalysisReport> runSimulation(String mode) =>
      Isolate.run(() => buildSimulationReport(mode));

  static Future<AnalysisReport> analyzeSlp(Uint8List rawBytes, String title) =>
      Isolate.run(() => buildSlpReport(rawBytes, title));

  static Future<AnalysisReport> analyzeWatchFile({
    required Uint8List bytes,
    required String filename,
  }) =>
      Isolate.run(() => buildWatchReportFromBytes(bytes, filename));

  static Future<AnalysisReport> analyzeFused({
    required Uint8List slpBytes,
    required String slpName,
    required Uint8List watchBytes,
    required String watchName,
  }) =>
      Isolate.run(
        () => buildFusedReport(
          slpBytes: slpBytes,
          slpName: slpName,
          watchBytes: watchBytes,
          watchName: watchName,
        ),
      );

  static Future<AnalysisReport> analyzeDualSlp({
    required Uint8List rightBytes,
    required String rightName,
    required Uint8List leftBytes,
    Uint8List? watchBytes,
    String? watchName,
  }) =>
      Isolate.run(
        () => buildDualSlpReport(
          rightBytes: rightBytes,
          rightName: rightName,
          leftBytes: leftBytes,
          watchBytes: watchBytes,
          watchName: watchName,
        ),
      );

  static AnalysisReport buildSimulationReport(String mode) {
    final safeMode =
        (mode == 'carving' || mode == 'skidding' || mode == 'mixed')
            ? mode
            : 'mixed';
    final sim = simulateSkiRun(mode: safeMode);
    final out = runOfflinePipeline(sim.imu104, sim.gps1Hz);
    final vGps = [
      for (final v in sim.gps1Hz.velEnuMps) math.sqrt(v.x * v.x + v.y * v.y),
    ];
    final speed104 = linearInterp(sim.imu104.tS, sim.gps1Hz.tS, vGps);

    return _buildImuReport(
      title: 'Simulation 3D · ${safeMode.toUpperCase()}',
      subtitle: 'Piste 22° · Auto-calibration PCA · 104 Hz',
      imu: sim.imu104,
      out: out,
      speed104: speed104,
      meanSlopeDeg: 22.0,
      sourceTrack: sim.gps1Hz,
      sourceSlpBytes: encodeSlpBlocks(sim.imu104),
    );
  }

  static List<double> _monotonicRelativeTime(List<double> rawT) {
    if (rawT.isEmpty) {
      return const [];
    }
    const nominalDt = 1.0 / SlopeProtocol.streamOdrHz;
    final out = List<double>.filled(rawT.length, 0.0);
    var acc = 0.0;
    for (var i = 1; i < rawT.length; i++) {
      final dt = rawT[i] - rawT[i - 1];
      if (dt > 0.0 && dt < 2.0) {
        acc += dt;
      } else {
        acc += nominalDt;
      }
      out[i] = acc;
    }
    return out;
  }

  static ({
    List<double> altM,
    double meanHpa,
    double minAltM,
    double maxAltM,
    double gainM,
    double dropM,
  })? _extractBaroSeries(List<double>? pressurePa) {
    if (pressurePa == null || pressurePa.isEmpty) {
      return null;
    }
    var sumPa = 0.0;
    var validCount = 0;
    double? lastValidAlt;
    for (final p in pressurePa) {
      if (p.isFinite && p > 30000.0 && p < 120000.0) {
        lastValidAlt ??= 44330.0 * (1.0 - math.pow(p / 101325.0, 0.19029495));
        sumPa += p;
        validCount++;
      }
    }
    if (validCount == 0 || lastValidAlt == null) {
      return null;
    }
    final altM = List<double>.filled(pressurePa.length, lastValidAlt);
    var curAlt = lastValidAlt;
    for (var i = 0; i < pressurePa.length; i++) {
      final p = pressurePa[i];
      if (p.isFinite && p > 30000.0 && p < 120000.0) {
        curAlt = 44330.0 * (1.0 - math.pow(p / 101325.0, 0.19029495));
      }
      altM[i] = curAlt;
    }
    var minAlt = altM.first;
    var maxAlt = altM.first;
    var gain = 0.0;
    var drop = 0.0;
    var anchor = altM.first;
    for (final a in altM) {
      if (a < minAlt) {
        minAlt = a;
      }
      if (a > maxAlt) {
        maxAlt = a;
      }
      final delta = a - anchor;
      if (delta.abs() >= 0.4) {
        if (delta > 0) {
          gain += delta;
        } else {
          drop += -delta;
        }
        anchor = a;
      }
    }
    return (
      altM: altM,
      meanHpa: (sumPa / validCount) / 100.0,
      minAltM: minAlt,
      maxAltM: maxAlt,
      gainM: gain,
      dropM: drop,
    );
  }

  static AnalysisReport buildSlpReport(
    Uint8List rawBytes,
    String title, {
    DualSessionSummary? dual,
  }) {
    final (stream, _) = sanitizeImuStream(decodeSlpBytes(rawBytes));
    final tRel = _monotonicRelativeTime(stream.tS);
    final vibMg = [
      for (final v in stream.vibRmsMps2) v / SlopeProtocol.gravityMps2 * 1000.0,
    ];
    final loadG = [
      for (final a in stream.accelMps2) a.norm / SlopeProtocol.gravityMps2,
    ];
    final gyroRollDps = [for (final g in stream.gyroRads) radToDeg(g.x)];

    final carveCount = vibMg.where((v) => v < 120.0).length;
    final carvePct =
        vibMg.isEmpty ? 0 : (carveCount * 100.0 / vibMg.length).round();
    final vibMin = vibMg.isEmpty ? 0 : vibMg.reduce(math.min).round();
    final vibMax = vibMg.isEmpty ? 0 : vibMg.reduce(math.max).round();
    final maxLoad = loadG.isEmpty ? 0.0 : loadG.reduce(math.max);
    final durS = tRel.isEmpty ? 0.0 : tRel.last;

    // Auto-calibrate into boot frame so discipline-specific IMU metrics
    // (Freeride, Freestyle, Rando, Nordic Classic/Skating) work even on
    // `.slp`-only recordings without a `.fit`/`.gpx` trace. Note: we NEVER
    // expose naive lateral roll as an exact 3D slope-corrected Alpine edge angle.
    List<Vec3> accelB = stream.accelMps2;
    List<Vec3> gyroB = stream.gyroRads;
    if (stream.length >= 20) {
      final cal = calibrateSensorToBoot(stream.accelMps2, stream.gyroRads);
      final rotated = applyBootCalibration(
        stream.accelMps2,
        stream.gyroRads,
        cal,
      );
      accelB = rotated.$1;
      gyroB = rotated.$2;
    }
    final tiltRad = [
      for (final a in accelB) math.atan2(a.y, math.max(2.0, a.z.abs())),
    ];
    final tiltDeg = [for (final r in tiltRad) radToDeg(r)];
    final slpTurnSummary = stream.length >= 20
        ? segmentTurnsAndScore(tRel, tiltRad, accelB, stream.vibRmsMps2)
        : SessionSummary.empty;
    final jumps = stream.length >= 20
        ? detectJumpsAndTricks(
            tRel,
            accelB,
            gyroB,
            vibRmsMps2: stream.vibRmsMps2,
          )
        : const <JumpEvent>[];
    final falls = stream.length >= 20
        ? detectFalls(
            tRel,
            accelB,
            gyroB,
            vibRmsMps2: stream.vibRmsMps2,
          )
        : const <FallEvent>[];
    final walkSteps = stream.length >= 30
        ? detectWalkingSteps(
            tRel,
            accelB,
            gyroB,
            vibRmsMps2: stream.vibRmsMps2,
          )
        : WalkStepSummary.empty;
    final disciplineInsights = stream.length >= 20
        ? computeDisciplineInsights(
            tRelS: tRel,
            accelBMps2: accelB,
            gyroBRads: gyroB,
            vibRmsMps2: stream.vibRmsMps2,
            edgeAngleDeg: tiltDeg,
            summary: slpTurnSummary,
            jumps: jumps,
            falls: falls,
            pressurePa: stream.pressurePa,
          )
        : null;

    final baro = _extractBaroSeries(stream.pressurePa);

    final grid = <KpiGridItem>[
      KpiGridItem(value: '${rawBytes.length ~/ 256}', label: 'Blocs Flash'),
      KpiGridItem(value: '${stream.length}', label: 'Échantillons'),
      KpiGridItem(value: '$carvePct', unit: '%', label: 'Zone Carving'),
      KpiGridItem(value: '$vibMin', unit: 'mg', label: 'Vib min'),
      KpiGridItem(value: '$vibMax', unit: 'mg', label: 'Vib max'),
      KpiGridItem(
        value: maxLoad.toStringAsFixed(2),
        unit: 'g',
        label: 'Charge max',
      ),
      if (walkSteps.estimatedStepsCount > 0)
        KpiGridItem(
          value: '${walkSteps.estimatedStepsCount}',
          label: 'Pas (marche)',
          badgeText: '${walkSteps.meanCadenceSpm.round()} ppm',
        ),
      if (baro != null) ...[
        KpiGridItem(
          value: baro.meanHpa.toStringAsFixed(1),
          unit: 'hPa',
          label: 'Pression baro',
        ),
        KpiGridItem(
          value: '${baro.altM.last.round()}',
          unit: 'm',
          label: 'Alt. baro ISA',
        ),
        KpiGridItem(
          value: baro.dropM >= baro.gainM
              ? '-${baro.dropM.round()}'
              : '+${baro.gainM.round()}',
          unit: 'm',
          label: baro.dropM >= baro.gainM ? 'D− baro' : 'D+ baro',
        ),
      ],
    ];

    if (dual != null) {
      grid.addAll([
        KpiGridItem(
          value: dual.meanEdgeSimilarityPct.toStringAsFixed(1),
          unit: '%',
          label: 'Similarité carres',
        ),
        KpiGridItem(
          value: dual.meanParallelScorePct.toStringAsFixed(1),
          unit: '%',
          label: 'Parallélisme',
        ),
        KpiGridItem(
          value: dual.meanOutsideBalancePct.toStringAsFixed(1),
          unit: '%',
          label: 'Appui ski ext.',
        ),
      ]);
    }

    return AnalysisReport(
      kind: AnalysisKind.slp,
      title: title,
      subtitle:
          '${stream.length} éch. @ 104 Hz · Côté ${stream.bootSide.code} · '
          '${stream.isSimulated ? 'SIM' : 'LSM6DS3'}',
      heroValue: durS.toStringAsFixed(1),
      heroUnit: 's',
      heroLabel: 'Durée enregistrée (.slp CRC-16 OK)',
      gridItems: grid,
      disciplineInsights: disciplineInsights,
      jumps: jumps,
      falls: falls,
      walkSteps: walkSteps,
      chart1: () {
        final vibDs = _downsample(vibMg, maxPoints: 600);
        final cap = _computeVibrationYCap(vibMg);
        return ChartSeriesData(
          title: 'Vibration Neige 50–190 Hz (mg)',
          statsLabel: 'Min $vibMin · Max $vibMax',
          xs: _downsample(tRel, maxPoints: 600),
          ys: vibDs,
          xUnit: 's',
          yUnit: 'mg',
          colorHex: 0xFFFF9500,
          yMin: 0,
          yMax: cap.yMax,
          thresholdBands: _vibrationThresholdBands,
          peakOverflowLabel: cap.peakOverflowLabel,
        );
      }(),
      chart2: ChartSeriesData(
        title: 'Vitesse de roulis Gyro X (°/s)',
        statsLabel: 'Charge ${maxLoad.toStringAsFixed(2)} g',
        xs: _downsample(tRel),
        ys: _downsample(gyroRollDps),
        xUnit: 's',
        yUnit: '°/s',
        colorHex: 0xFF38BDF8,
      ),
      extraSeries: [
        ChartSeriesData(
          title: 'Charge centrifuge (g)',
          statsLabel: 'Max ${maxLoad.toStringAsFixed(2)} g',
          xs: _downsample(tRel),
          ys: _downsample(loadG),
          xUnit: 's',
          yUnit: 'g',
          colorHex: 0xFFE93B77,
          yMin: 0,
        ),
        if (baro != null)
          ChartSeriesData(
            title: 'Altitude barométrique capteur (m)',
            statsLabel: '${baro.minAltM.round()} m → ${baro.maxAltM.round()} m '
                '· ${baro.meanHpa.toStringAsFixed(1)} hPa',
            xs: _downsample(tRel),
            ys: _downsample(baro.altM),
            xUnit: 's',
            yUnit: 'm',
            colorHex: 0xFFD4FF00,
          ),
      ],
      sourceSlpBytes: rawBytes,
      summaryCache: SessionSummaryCache(
        kind: 'slp',
        carvingPct: carvePct.toDouble(),
        jumpsCount: jumps.length,
        fallsCount: falls.length,
        durationS: durS,
      ),
    );
  }

  static GpsTrack _parseWatchBytes(Uint8List bytes, String filename) {
    final lower = filename.toLowerCase();
    if (lower.endsWith('.fit')) {
      return parseFitBytes(bytes);
    }
    if (lower.endsWith('.gpx')) {
      return parseGpxString(String.fromCharCodes(bytes));
    }
    throw FormatException('Format montre non supporté ($filename).');
  }

  static AnalysisReport buildWatchReportFromBytes(
    Uint8List bytes,
    String filename,
  ) {
    final track = _parseWatchBytes(bytes, filename);
    return buildWatchReport(track, filename);
  }

  static AnalysisReport buildWatchReport(GpsTrack trk, String displayName) {
    final (runs, stats) = segmentWatchDay(trk);
    final alt = trk.altM ?? [for (final p in trk.posEnuM) p.z];

    final n = trk.length;
    final vKmh = List<double>.filled(n, 0.0);
    for (var i = 0; i < n; i++) {
      if (trk.speedWatchMps != null && trk.speedWatchMps![i].isFinite) {
        vKmh[i] = trk.speedWatchMps![i] * 3.6;
      } else if (i > 0) {
        final dt = trk.tS[i] - trk.tS[i - 1];
        if (dt > 0 && dt <= 5.0) {
          final dp = trk.posEnuM[i] - trk.posEnuM[i - 1];
          vKmh[i] = math.sqrt(dp.x * dp.x + dp.y * dp.y) / dt * 3.6;
        }
      }
    }

    final hr = trk.hrBpm ?? List<double>.filled(n, 0.0);
    final validHr = [
      for (final h in hr)
        if (h.isFinite && h > 30) h,
    ];
    final avgHr = validHr.isEmpty
        ? 0
        : (validHr.reduce((a, b) => a + b) / validHr.length).round();
    final maxHr = validHr.isEmpty ? 0 : validHr.reduce(math.max).round();

    final (enuMap, geoMap) = _buildMapsFromTrack(trk, runs);

    final skiVAvg = runs.isEmpty
        ? 0.0
        : runs.fold<double>(0, (s, r) => s + r.avgSpeedKmh) / runs.length;
    final skiVMax = runs.isEmpty
        ? 0.0
        : runs.fold<double>(0, (m, r) => math.max(m, r.maxSpeedKmh));
    final meanSlope = runs.isEmpty
        ? 0.0
        : runs.fold<double>(0, (s, r) => s + r.meanSlopeDeg) / runs.length;
    final altMin = alt.reduce(math.min).round();
    final altMax = alt.reduce(math.max).round();

    final startDt = DateTime.fromMillisecondsSinceEpoch(
      (trk.startUnixS * 1000).round(),
      isUtc: true,
    );
    final startLocal = trk.startUnixS > 1000000000.0 ? startDt.toLocal() : null;
    final dateStr = DateFormat('dd MMM yyyy · HH:mm').format(startDt);

    return AnalysisReport(
      kind: AnalysisKind.watch,
      title: displayName,
      subtitle: dateStr,
      heroValue: stats.totalSkiDistKm.toStringAsFixed(2),
      heroUnit: 'km',
      heroLabel: 'Distance de descente',
      mapData: enuMap,
      geoMapData: geoMap,
      recordingStartLocal: startLocal,
      gridItems: [
        KpiGridItem(
          value: '${runs.length}',
          label: runs.length <= 1 ? 'Descente' : 'Descentes',
        ),
        KpiGridItem(
          value: formatDurationCompact(stats.skiTimeS),
          label: 'Temps descente',
        ),
        KpiGridItem(
          value: skiVAvg.toStringAsFixed(1),
          unit: 'km/h',
          label: 'Vitesse moy',
        ),
        KpiGridItem(
          value: skiVMax.toStringAsFixed(1),
          unit: 'km/h',
          label: 'Vitesse Max',
        ),
        KpiGridItem(
          value: meanSlope.toStringAsFixed(1),
          unit: '°',
          label: 'Pente moy',
        ),
        KpiGridItem(
          value: '${stats.totalDropM.round()}',
          unit: 'm',
          label: 'D-',
        ),
        KpiGridItem(value: '$avgHr', unit: 'bpm', label: 'FC moy'),
        KpiGridItem(value: '$maxHr', unit: 'bpm', label: 'FC Max'),
        KpiGridItem(
          value: formatDurationCompact(stats.liftTimeS),
          label: 'Remontées',
        ),
      ],
      chart1: ChartSeriesData(
        title: 'Vitesse (km/h)',
        statsLabel:
            'Max ${skiVMax.toStringAsFixed(1)} · Moy ${skiVAvg.toStringAsFixed(1)}',
        xs: _downsample([for (final t in trk.tS) t / 60.0]),
        ys: _downsample(vKmh),
        xUnit: 'm',
        yUnit: 'km/h',
        colorHex: 0xFF4CE14C,
        yMin: 0,
        xOriginLocal: startLocal,
      ),
      chart2: ChartSeriesData(
        title: 'Fréquence cardiaque (bpm)',
        statsLabel: 'Max $maxHr · Moy $avgHr',
        xs: _downsample([for (final t in trk.tS) t / 60.0]),
        ys: _downsample(hr),
        xUnit: 'm',
        yUnit: 'bpm',
        colorHex: 0xFF38BDF8,
        yMin: 60,
        yMax: math.max(185, maxHr + 10).toDouble(),
        xOriginLocal: startLocal,
      ),
      extraSeries: [
        ChartSeriesData(
          title: 'Altitude (m)',
          statsLabel: '$altMin m → $altMax m',
          xs: _downsample([for (final t in trk.tS) t / 60.0]),
          ys: _downsample(alt),
          xUnit: 'm',
          yUnit: 'm',
          colorHex: 0xFFD4FF00,
          xOriginLocal: startLocal,
        ),
      ],
      runs: runs,
      sourceTrack: trk,
      disciplineInsights: computeWatchOnlyDisciplineInsights(trk),
      summaryCache: SessionSummaryCache(
        kind: 'watch',
        runsCount: runs.length,
        dropM: stats.totalDropM,
        distKm: stats.totalSkiDistKm,
        maxSpeedKmh: skiVMax,
        durationS: stats.skiTimeS,
      ),
    );
  }

  static AnalysisReport buildFusedReport({
    required Uint8List slpBytes,
    required String slpName,
    required Uint8List watchBytes,
    required String watchName,
  }) {
    final (imuRaw, _) = sanitizeImuStream(decodeSlpBytes(slpBytes));
    final gps = _parseWatchBytes(watchBytes, watchName);

    final (offsetS, corrScore) = alignImuToGpsByActivity(
      imuRaw.tS,
      imuRaw.gyroRads,
      gps.tS,
      gps.velEnuMps,
    );
    final imuAligned = imuRaw.withTimeOffset(offsetS);
    final out = runOfflinePipeline(
      imuAligned,
      gps,
      alreadySanitized: true,
      retainDenseArrays: false,
    );

    final vGps = [
      for (final v in gps.velEnuMps) math.sqrt(v.x * v.x + v.y * v.y),
    ];
    final speed104 = Float64List.fromList(
      linearInterp(imuAligned.tS, gps.tS, vGps),
    );
    final meanSlope = out.meanSlopeDeg;

    final sign = offsetS >= 0 ? '+' : '';
    return _buildImuReport(
      title: 'Fusion · $slpName + $watchName',
      subtitle: 'Alignement Δt=$sign${offsetS.toStringAsFixed(1)}s '
          '(corr ${corrScore.toStringAsFixed(2)}) · '
          'Pente moy ${meanSlope.toStringAsFixed(1)}°',
      imu: imuAligned,
      out: out,
      speed104: speed104,
      meanSlopeDeg: meanSlope,
      sourceTrack: gps,
      sourceSlpBytes: slpBytes,
    );
  }

  static AnalysisReport buildDualSlpReport({
    required Uint8List rightBytes,
    required String rightName,
    required Uint8List leftBytes,
    Uint8List? watchBytes,
    String? watchName,
  }) {
    final imuR = decodeSlpBytes(rightBytes);
    final imuL = decodeSlpBytes(leftBytes);
    final gps = (watchBytes != null && watchName != null)
        ? _parseWatchBytes(watchBytes, watchName)
        : null;
    final dual = analyzeDualBoot(imuL, imuR, gps: gps);
    return buildSlpReport(
      rightBytes,
      'Bi-capteur R+L ($rightName)',
      dual: dual,
    );
  }

  static AnalysisReport _buildImuReport({
    required String title,
    required String subtitle,
    required ImuStream imu,
    required PipelineOutput out,
    List<double>? speed104,
    double? meanSlopeDeg,
    GpsTrack? sourceTrack,
    Uint8List? sourceSlpBytes,
  }) {
    final List<Vec3> accelB;
    final List<Vec3> gyroB;
    if (out.accelB != null && out.gyroB != null) {
      accelB = out.accelB!;
      gyroB = out.gyroB!;
    } else {
      final calibrated = applyBootCalibration(
        imu.accelMps2,
        imu.gyroRads,
        out.calibration,
      );
      accelB = calibrated.$1;
      gyroB = calibrated.$2;
    }
    final n = imu.length;
    final edgeDeg = Float64List(out.edgeAngleRad.length);
    for (var i = 0; i < out.edgeAngleRad.length; i++) {
      edgeDeg[i] = radToDeg(out.edgeAngleRad[i]);
    }
    final t0 = imu.tS.isNotEmpty ? imu.tS.first : 0.0;
    final tRel = Float64List(n);
    for (var i = 0; i < n; i++) {
      tRel[i] = imu.tS[i] - t0;
    }
    DateTime? recordingStartLocal;
    if (sourceTrack != null && sourceTrack.startUnixS > 1000000000.0) {
      recordingStartLocal = DateTime.fromMillisecondsSinceEpoch(
        ((sourceTrack.startUnixS + t0) * 1000.0).round(),
        isUtc: true,
      ).toLocal();
    }

    final skiMask = out.states.length == imu.length
        ? [for (final st in out.states) st == ActivityState.skiing]
        : null;
    final walkMask = out.states.length == imu.length
        ? [
            for (final st in out.states)
              st == ActivityState.walk || st == ActivityState.idle,
          ]
        : null;

    final jumps = detectJumpsAndTricks(
      tRel,
      accelB,
      gyroB,
      speedMps: speed104,
      vibRmsMps2: imu.vibRmsMps2,
      activeMask: skiMask,
    );
    final falls = detectFalls(
      tRel,
      accelB,
      gyroB,
      vibRmsMps2: imu.vibRmsMps2,
      speedMps: speed104,
      activeMask: skiMask,
    );
    final walkStepsRaw = detectWalkingSteps(
      tRel,
      accelB,
      gyroB,
      vibRmsMps2: imu.vibRmsMps2,
      speedMps: speed104,
      walkMask: walkMask,
    );
    // Strip the dense O(N) sample mask before retaining in AnalysisReport.
    final walkSteps = WalkStepSummary(
      stridesCount: walkStepsRaw.stridesCount,
      estimatedStepsCount: walkStepsRaw.estimatedStepsCount,
      walkDurationS: walkStepsRaw.walkDurationS,
      meanCadenceSpm: walkStepsRaw.meanCadenceSpm,
      meanHeelStrikeG: walkStepsRaw.meanHeelStrikeG,
      events: walkStepsRaw.events,
      walkMask: const [],
    );
    final tips = generateCoachTips(
      out.summary,
      jumps: jumps,
      falls: falls,
      meanSlopeDeg: meanSlopeDeg,
      recordingStartLocal: recordingStartLocal,
    );
    final stravaTxt = formatStravaSummary(
      title,
      out.summary,
      jumps: jumps,
      falls: falls,
      walkSteps: walkSteps,
    );

    final s = out.summary;
    final diag = diagnosePisteRun(
      s,
      quality: computePisteQuality(
        s.turns.length,
        gpsQuality: sourceTrack != null ? 0.9 : 0.75,
        slopeSource: sourceTrack != null ? 'gps_regression' : 'fallback',
      ),
    );
    final carvePct = (s.meanCarvingIndex * 100.0).round();
    final (carveBadge, carveTone) = carvePct >= 65
        ? ('Pur', 'green')
        : carvePct < 40
            ? ('Dérapé', 'red')
            : ('Mixte', 'amber');

    final baro = _extractBaroSeries(imu.pressurePa);
    var maxSpdKmh = 0.0;
    if (speed104 != null) {
      for (var i = 0; i < speed104.length; i++) {
        final vKmh = speed104[i] * 3.6;
        if (vKmh.isFinite && vKmh > maxSpdKmh) {
          maxSpdKmh = vKmh;
        }
      }
    }
    EnuMapData? enuMap;
    GeoMapData? geoMap;
    var detectedRuns = const <SkiRunSegment>[];
    if (sourceTrack != null && sourceTrack.length >= 2) {
      final (runsSeg, _) = segmentWatchDay(sourceTrack);
      detectedRuns = runsSeg;
      final (eMap, gMap) = _buildMapsFromTrack(
        sourceTrack,
        detectedRuns,
        turns: s.turns,
        jumps: jumps,
        falls: falls,
        imuTimeS: imu.tS,
        imuEdgeDeg: edgeDeg,
        imuVibRmsMps2: imu.vibRmsMps2,
        timeOriginS: t0,
      );
      enuMap = eMap;
      geoMap = gMap;
    }

    // Helper to build a full aligned chart bundle on any index slice [iStart..iEnd]
    // with carving-colored Edge Angle, L/R reference lines, and P95-capped Vibration.
    List<ChartSeriesData> buildChartBundle({
      required int iStart,
      required int iEnd,
      required int maxPoints,
      required List<TurnMetrics> sliceTurns,
      required double sliceMeanEdgeDeg,
      required int sliceCarvePct,
    }) {
      final len = math.max(0, iEnd - iStart + 1);
      final step = math.max(1, len ~/ maxPoints);
      final xs = <double>[];
      final edgeYs = <double>[];
      final edgeCarves = <double?>[];
      final vibYs = <double>[];
      final loadYs = <double>[];
      final spdYs = speed104 != null ? <double>[] : null;
      final baroYs = baro != null ? <double>[] : null;

      var tCursor = 0;
      var sliceMaxLoad = 0.0;
      var sliceMaxSpd = 0.0;
      var sliceMinAlt = double.infinity;
      var sliceMaxAlt = double.negativeInfinity;

      void sampleAt(int idx) {
        final tGps = imu.tS[idx];
        xs.add(tRel[idx]);
        final e = edgeDeg[idx].isFinite ? edgeDeg[idx] : 0.0;
        edgeYs.add(e);

        final vMg =
            (idx < imu.vibRmsMps2.length && imu.vibRmsMps2[idx].isFinite)
                ? imu.vibRmsMps2[idx] / SlopeProtocol.gravityMps2 * 1000.0
                : 0.0;
        vibYs.add(vMg);

        // Attach turn carvingIndex when inside a segmented turn, else instant vib proxy.
        while (tCursor < sliceTurns.length &&
            sliceTurns[tCursor].tEndS + 0.15 < tGps) {
          tCursor++;
        }
        double carveIdx;
        if (tCursor < sliceTurns.length &&
            tGps >= sliceTurns[tCursor].tStartS - 0.15 &&
            tGps <= sliceTurns[tCursor].tEndS + 0.15) {
          carveIdx = sliceTurns[tCursor].carvingIndex;
        } else {
          carveIdx = _instantCarvingFromVibMg(vMg);
        }
        edgeCarves.add(carveIdx);

        final lg = accelB[idx].norm / SlopeProtocol.gravityMps2;
        if (lg > sliceMaxLoad) {
          sliceMaxLoad = lg;
        }
        loadYs.add(lg);

        if (spdYs != null && idx < speed104!.length) {
          final vKmh = speed104[idx].isFinite ? speed104[idx] * 3.6 : 0.0;
          if (vKmh > sliceMaxSpd) {
            sliceMaxSpd = vKmh;
          }
          spdYs.add(vKmh);
        }
        if (baroYs != null && idx < baro!.altM.length) {
          final a = baro.altM[idx].isFinite ? baro.altM[idx] : 0.0;
          if (a < sliceMinAlt) {
            sliceMinAlt = a;
          }
          if (a > sliceMaxAlt) {
            sliceMaxAlt = a;
          }
          baroYs.add(a);
        }
      }

      for (var i = iStart; i <= iEnd; i += step) {
        sampleAt(i);
      }
      if (iEnd > iStart && (iEnd - iStart) % step != 0) {
        sampleAt(iEnd);
      }

      final lrMeans = _computeLeftRightEdgeMeans(sliceTurns);
      final vibCap = _computeVibrationYCap(vibYs);

      return <ChartSeriesData>[
        ChartSeriesData(
          title: 'Angle de Carre 3D (°)',
          statsLabel: 'Moy max ${sliceMeanEdgeDeg.toStringAsFixed(1)}°',
          xs: xs,
          ys: edgeYs,
          xUnit: 's',
          yUnit: '°',
          colorHex: 0xFF38BDF8,
          yMin: -80,
          yMax: 80,
          xOriginLocal: recordingStartLocal,
          pointCarvingIndices: edgeCarves,
          refPositiveMean: lrMeans.rightPos,
          refNegativeMean: lrMeans.leftNeg,
          refPositiveLabel: lrMeans.rightPos != null
              ? 'D +${lrMeans.rightPos!.round()}°'
              : null,
          refNegativeLabel:
              lrMeans.leftNeg != null ? 'G ${lrMeans.leftNeg!.round()}°' : null,
        ),
        ChartSeriesData(
          title: 'Vibration Neige 50–190 Hz (mg)',
          statsLabel: 'Carving $sliceCarvePct%',
          xs: xs,
          ys: vibYs,
          xUnit: 's',
          yUnit: 'mg',
          colorHex: 0xFFFF9500,
          yMin: 0,
          yMax: vibCap.yMax,
          xOriginLocal: recordingStartLocal,
          thresholdBands: _vibrationThresholdBands,
          peakOverflowLabel: vibCap.peakOverflowLabel,
        ),
        ChartSeriesData(
          title: 'Charge centrifuge (g)',
          statsLabel: 'Max ${sliceMaxLoad.toStringAsFixed(2)} g',
          xs: xs,
          ys: loadYs,
          xUnit: 's',
          yUnit: 'g',
          colorHex: 0xFFE93B77,
          yMin: 0,
          xOriginLocal: recordingStartLocal,
        ),
        if (spdYs != null)
          ChartSeriesData(
            title: 'Vitesse (km/h)',
            statsLabel: 'Max ${sliceMaxSpd.toStringAsFixed(1)} km/h',
            xs: xs,
            ys: spdYs,
            xUnit: 's',
            yUnit: 'km/h',
            colorHex: 0xFF4CE14C,
            yMin: 0,
            xOriginLocal: recordingStartLocal,
          ),
        if (baroYs != null && sliceMinAlt.isFinite && sliceMaxAlt.isFinite)
          ChartSeriesData(
            title: 'Altitude barométrique capteur (m)',
            statsLabel: '${sliceMinAlt.round()} m → ${sliceMaxAlt.round()} m '
                '· ${baro!.meanHpa.toStringAsFixed(1)} hPa',
            xs: xs,
            ys: baroYs,
            xUnit: 's',
            yUnit: 'm',
            colorHex: 0xFFD4FF00,
            xOriginLocal: recordingStartLocal,
          ),
      ];
    }

    // Global session series (higher resolution for short clips, 640 pts for full days).
    final globalMaxPts = (tRel.isNotEmpty && tRel.last <= 120.0) ? 1000 : 640;
    final globalSeries = n >= 2
        ? buildChartBundle(
            iStart: 0,
            iEnd: n - 1,
            maxPoints: globalMaxPts,
            sliceTurns: s.turns,
            sliceMeanEdgeDeg: s.meanMaxEdgeDeg,
            sliceCarvePct: carvePct,
          )
        : <ChartSeriesData>[
            const ChartSeriesData(
              title: 'Angle de Carre 3D (°)',
              statsLabel: 'Moy max 0.0°',
              xs: [],
              ys: [],
              xUnit: 's',
              yUnit: '°',
              colorHex: 0xFF38BDF8,
              yMin: -80,
              yMax: 80,
            ),
            const ChartSeriesData(
              title: 'Vibration Neige 50–190 Hz (mg)',
              statsLabel: 'Carving 0%',
              xs: [],
              ys: [],
              xUnit: 's',
              yUnit: 'mg',
              colorHex: 0xFFFF9500,
              yMin: 0,
              yMax: 500,
              thresholdBands: _vibrationThresholdBands,
            ),
          ];

    // High-definition (~10–15 Hz, up to 1000 pts) series & average L/R turn
    // profiles per active ski descent (zero chairlift dead time).
    final averageTurnProfile = _computeAverageTurnProfile(
      imu.tS,
      edgeDeg,
      imu.vibRmsMps2,
      s.turns,
    );
    final runSeriesByRunIndex = <int, List<ChartSeriesData>>{};
    final runTurnProfilesByRunIndex = <int, AverageTurnProfile>{};
    if (n >= 2 && detectedRuns.isNotEmpty) {
      int lowerBoundTime(double target) {
        var lo = 0;
        var hi = n - 1;
        while (lo < hi) {
          final mid = (lo + hi) >> 1;
          if (imu.tS[mid] < target) {
            lo = mid + 1;
          } else {
            hi = mid;
          }
        }
        return lo;
      }

      for (final r in detectedRuns) {
        final tRunStart = r.tStartS - 1.5;
        final tRunEnd = r.tStartS + r.durationS + 1.5;
        if (tRunEnd < imu.tS.first || tRunStart > imu.tS.last) {
          continue;
        }
        final iStart = lowerBoundTime(tRunStart);
        var iEnd = lowerBoundTime(tRunEnd);
        if (iEnd >= n) {
          iEnd = n - 1;
        }
        if (iEnd - iStart < 15) {
          continue;
        }
        final runTurns = [
          for (final t in s.turns)
            if (t.tApexS >= r.tStartS - 3.0 &&
                t.tApexS <= r.tStartS + r.durationS + 3.0)
              t,
        ];
        final runMeanEdge = runTurns.isNotEmpty
            ? runTurns.fold<double>(0.0, (acc, t) => acc + t.maxEdgeAngleDeg) /
                runTurns.length
            : s.meanMaxEdgeDeg;
        final runCarvePct = runTurns.isNotEmpty
            ? (runTurns.fold<double>(0.0, (acc, t) => acc + t.carvingIndex) /
                    runTurns.length *
                    100.0)
                .round()
            : carvePct;
        runSeriesByRunIndex[r.runIndex] = buildChartBundle(
          iStart: iStart,
          iEnd: iEnd,
          maxPoints: 1000,
          sliceTurns: runTurns,
          sliceMeanEdgeDeg: runMeanEdge,
          sliceCarvePct: runCarvePct,
        );
        final runProfile = _computeAverageTurnProfile(
          imu.tS,
          edgeDeg,
          imu.vibRmsMps2,
          runTurns,
        );
        if (runProfile != null) {
          runTurnProfilesByRunIndex[r.runIndex] = runProfile;
        }
      }
    }

    final disciplineInsights = computeDisciplineInsights(
      tRelS: tRel,
      accelBMps2: accelB,
      gyroBRads: gyroB,
      vibRmsMps2: imu.vibRmsMps2,
      edgeAngleDeg: edgeDeg,
      summary: s,
      jumps: jumps,
      falls: falls,
      speedMps: speed104,
      track: sourceTrack,
      pressurePa: imu.pressurePa,
    );

    return AnalysisReport(
      kind: AnalysisKind.imu,
      title: title,
      subtitle: subtitle,
      heroValue: s.slopeScore.toStringAsFixed(1),
      heroUnit: '/100',
      heroLabel: 'Score Slope',
      sessionSummary: s,
      pisteDiagnostic: diag,
      disciplineInsights: disciplineInsights,
      mapData: enuMap,
      geoMapData: geoMap,
      gridItems: [
        KpiGridItem(
          value: '${s.turns.length}',
          label: s.turns.length <= 1 ? 'Virage' : 'Virages',
        ),
        KpiGridItem(
          value: s.meanMaxEdgeDeg.toStringAsFixed(1),
          unit: '°',
          label: 'Carre Max moy',
        ),
        KpiGridItem(
          value: '$carvePct',
          unit: '%',
          label: 'Carving',
          badgeText: carveBadge,
          badgeTone: carveTone,
        ),
        KpiGridItem(
          value: '${(s.symmetryScore * 100).round()}',
          unit: '%',
          label: 'Symétrie G/D',
        ),
        KpiGridItem(
          value: '${jumps.length}',
          label: jumps.length <= 1 ? 'Saut' : 'Sauts',
        ),
        KpiGridItem(
          value: '${falls.length}',
          label: falls.length <= 1 ? 'Chute' : 'Chutes',
        ),
      ],
      chart1: globalSeries[0],
      chart2: globalSeries[1],
      extraSeries: globalSeries.length > 2 ? globalSeries.sublist(2) : const [],
      runSeriesByRunIndex: runSeriesByRunIndex,
      averageTurnProfile: averageTurnProfile,
      runTurnProfilesByRunIndex: runTurnProfilesByRunIndex,
      coachTips: tips,
      jumps: jumps,
      falls: falls,
      walkSteps: walkSteps,
      turns: s.turns,
      runs: detectedRuns,
      stravaSummary: stravaTxt,
      sourceTrack: sourceTrack,
      sourceSlpBytes: sourceSlpBytes,
      timeOriginS: t0,
      recordingStartLocal: recordingStartLocal,
      summaryCache: SessionSummaryCache(
        kind: 'imu',
        slopeScore: s.slopeScore,
        meanMaxEdgeDeg: s.meanMaxEdgeDeg,
        carvingPct: s.meanCarvingIndex * 100.0,
        symmetryPct: s.symmetryScore * 100.0,
        turnsCount: s.turns.length,
        maxSpeedKmh: maxSpdKmh,
        jumpsCount: jumps.length,
        fallsCount: falls.length,
        durationS: tRel.isNotEmpty ? tRel.last : 0.0,
      ),
    );
  }

  static (EnuMapData, GeoMapData?) _buildMapsFromTrack(
    GpsTrack trk,
    List<SkiRunSegment> runs, {
    List<TurnMetrics> turns = const [],
    List<JumpEvent> jumps = const [],
    List<FallEvent> falls = const [],
    List<double>? imuTimeS,
    List<double>? imuEdgeDeg,
    List<double>? imuVibRmsMps2,
    double timeOriginS = 0.0,
  }) {
    final n = trk.length;
    final alt = trk.altM ?? [for (final p in trk.posEnuM) p.z];
    final altMin = alt.isEmpty ? 0 : alt.reduce(math.min).round();
    final altMax = alt.isEmpty ? 0 : alt.reduce(math.max).round();
    final titlePill = runs.isNotEmpty
        ? '${runs.length} descente${runs.length > 1 ? 's' : ''}'
        : 'Trace GPS ($n pts)';
    final altPill = '$altMin m → $altMax m';

    final hasImuSeries = imuTimeS != null &&
        imuEdgeDeg != null &&
        imuVibRmsMps2 != null &&
        imuTimeS.length >= 2 &&
        imuEdgeDeg.length == imuTimeS.length &&
        imuVibRmsMps2.length == imuTimeS.length;
    final imuTMin = hasImuSeries ? imuTimeS.first : double.infinity;
    final imuTMax = hasImuSeries ? imuTimeS.last : double.negativeInfinity;

    // Precompute per-GPS-sample horizontal speed in km/h.
    final spdKmh = Float64List(n);
    for (var i = 0; i < n; i++) {
      if (trk.speedWatchMps != null && trk.speedWatchMps![i].isFinite) {
        spdKmh[i] = math.max(0.0, trk.speedWatchMps![i] * 3.6);
      } else if (i > 0) {
        final dt = trk.tS[i] - trk.tS[i - 1];
        if (dt > 0.0 && dt <= 5.0) {
          final dp = trk.posEnuM[i] - trk.posEnuM[i - 1];
          spdKmh[i] = math.sqrt(dp.x * dp.x + dp.y * dp.y) / dt * 3.6;
        }
      }
    }

    // Fast helper to query carving index & absolute edge angle at a GPS timestamp.
    ({double? carve, double? edgeDeg}) sampleTechniqueAt(double tGps) {
      if (turns.isNotEmpty) {
        // Binary search for turn whose [tStartS, tEndS] covers tGps (±0.35 s margin).
        var lo = 0;
        var hi = turns.length - 1;
        while (lo <= hi) {
          final mid = (lo + hi) >> 1;
          final turn = turns[mid];
          if (tGps < turn.tStartS - 0.35) {
            hi = mid - 1;
          } else if (tGps > turn.tEndS + 0.35) {
            lo = mid + 1;
          } else {
            return (
              carve: turn.carvingIndex,
              edgeDeg: turn.maxEdgeAngleDeg.abs(),
            );
          }
        }
      }
      if (hasImuSeries && tGps >= imuTMin - 0.5 && tGps <= imuTMax + 0.5) {
        var lo = 0;
        var hi = imuTimeS.length - 1;
        while (hi - lo > 1) {
          final mid = (lo + hi) >> 1;
          if (imuTimeS[mid] <= tGps) {
            lo = mid;
          } else {
            hi = mid;
          }
        }
        final idx = (tGps - imuTimeS[lo]).abs() <= (imuTimeS[hi] - tGps).abs()
            ? lo
            : hi;
        final vibMg = (imuVibRmsMps2[idx].isFinite ? imuVibRmsMps2[idx] : 0.0) /
            SlopeProtocol.gravityMps2 *
            1000.0;
        final carve = vibMg <= 100.0
            ? (0.88 - 0.23 * (vibMg / 100.0)).clamp(0.65, 0.95)
            : vibMg <= 250.0
                ? (0.65 - 0.25 * ((vibMg - 100.0) / 150.0)).clamp(0.40, 0.65)
                : (0.40 - 0.35 * ((vibMg - 250.0) / 350.0)).clamp(0.05, 0.40);
        final edge = imuEdgeDeg[idx].isFinite ? imuEdgeDeg[idx].abs() : 0.0;
        return (carve: carve, edgeDeg: edge);
      }
      return (carve: null, edgeDeg: null);
    }

    // Match turns to runs to compute per-run Slope Score & Vert/Ambre/Rouge breakdown.
    final turnsByRun = <int, List<TurnMetrics>>{};
    for (final turn in turns) {
      int? matchRun;
      for (final r in runs) {
        if (turn.tApexS >= r.tStartS - 3.0 &&
            turn.tApexS <= r.tStartS + r.durationS + 3.0) {
          matchRun = r.runIndex;
          break;
        }
      }
      if (matchRun != null) {
        turnsByRun.putIfAbsent(matchRun, () => <TurnMetrics>[]).add(turn);
      }
    }

    ({
      int count,
      double? score,
      double? meanCarvePct,
      double? meanEdgeDeg,
      double carvedFrac,
      double mixedFrac,
      double skiddedFrac,
    }) summarizeRunTurns(List<TurnMetrics> list) {
      if (list.isEmpty) {
        return (
          count: 0,
          score: null,
          meanCarvePct: null,
          meanEdgeDeg: null,
          carvedFrac: 0.0,
          mixedFrac: 0.0,
          skiddedFrac: 0.0,
        );
      }
      var carved = 0;
      var mixed = 0;
      var skidded = 0;
      var carveSum = 0.0;
      var edgeSum = 0.0;
      var leftSum = 0.0;
      var leftN = 0;
      var rightSum = 0.0;
      var rightN = 0;
      for (final t in list) {
        carveSum += t.carvingIndex;
        edgeSum += t.maxEdgeAngleDeg;
        if (t.carvingIndex >= 0.65) {
          carved++;
        } else if (t.carvingIndex < 0.40) {
          skidded++;
        } else {
          mixed++;
        }
        if (t.direction == 'right') {
          rightSum += t.maxEdgeAngleDeg;
          rightN++;
        } else {
          leftSum += t.maxEdgeAngleDeg;
          leftN++;
        }
      }
      final cnt = list.length;
      final meanCarve = carveSum / cnt;
      final meanEdge = edgeSum / cnt;
      final sym = (leftN > 0 && rightN > 0)
          ? (1.0 -
                  ((leftSum / leftN) - (rightSum / rightN)).abs() /
                      math.max(15.0, meanEdge))
              .clamp(0.0, 1.0)
          : 0.85;
      final edgeScore = (meanEdge / 60.0).clamp(0.0, 1.0);
      final runScore =
          (100.0 * (0.42 * meanCarve + 0.38 * edgeScore + 0.20 * sym))
              .clamp(0.0, 100.0);
      return (
        count: cnt,
        score: runScore,
        meanCarvePct: meanCarve * 100.0,
        meanEdgeDeg: meanEdge,
        carvedFrac: carved / cnt,
        mixedFrac: mixed / cnt,
        skiddedFrac: skidded / cnt,
      );
    }

    final stepBg = math.max(1, n ~/ 550);
    final enuBg = <(double, double)>[
      for (var i = 0; i < n; i += stepBg) (trk.posEnuM[i].x, trk.posEnuM[i].y),
    ];
    final enuRuns = <MapRunTrack>[];
    for (final r in runs) {
      final len = r.iEnd - r.iStart + 1;
      final st = math.max(1, len ~/ 110);
      final pts = <(double, double)>[];
      final carves = <double?>[];
      final times = <double>[];
      for (var i = r.iStart; i <= r.iEnd; i += st) {
        pts.add((trk.posEnuM[i].x, trk.posEnuM[i].y));
        carves.add(sampleTechniqueAt(trk.tS[i]).carve);
        times.add(trk.tS[i] - timeOriginS);
      }
      if (r.iEnd > r.iStart && (r.iEnd - r.iStart) % st != 0) {
        pts.add((trk.posEnuM[r.iEnd].x, trk.posEnuM[r.iEnd].y));
        carves.add(sampleTechniqueAt(trk.tS[r.iEnd]).carve);
        times.add(trk.tS[r.iEnd] - timeOriginS);
      }
      enuRuns.add(
        MapRunTrack(
          index: r.runIndex,
          start: (trk.posEnuM[r.iStart].x, trk.posEnuM[r.iStart].y),
          points: pts,
          carvingIndices: carves,
          timesS: times,
        ),
      );
    }
    if (enuRuns.isEmpty && enuBg.length >= 2) {
      final carves = <double?>[
        for (var i = 0; i < n; i += stepBg) sampleTechniqueAt(trk.tS[i]).carve,
      ];
      final times = <double>[
        for (var i = 0; i < n; i += stepBg) trk.tS[i] - timeOriginS,
      ];
      enuRuns.add(
        MapRunTrack(
          index: 1,
          start: enuBg.first,
          points: enuBg,
          carvingIndices: carves,
          timesS: times,
        ),
      );
    }

    final enuMap = EnuMapData(
      titlePill: titlePill,
      altPill: altPill,
      background: enuBg,
      runs: enuRuns,
    );

    final lats = trk.latDeg;
    final lons = trk.lonDeg;
    if (lats == null ||
        lons == null ||
        lats.length < 2 ||
        lons.length < 2 ||
        lats.length != lons.length) {
      return (enuMap, null);
    }

    (double lat, double lon)? interpGeoAt(double tTarget) {
      if (trk.tS.length < 2) {
        return null;
      }
      if (tTarget < trk.tS.first - 2.0 || tTarget > trk.tS.last + 2.0) {
        return null;
      }
      if (tTarget <= trk.tS.first) {
        return (lats.first, lons.first);
      }
      if (tTarget >= trk.tS.last) {
        return (lats.last, lons.last);
      }
      var lo = 0;
      var hi = trk.tS.length - 1;
      while (hi - lo > 1) {
        final mid = (lo + hi) >> 1;
        if (trk.tS[mid] <= tTarget) {
          lo = mid;
        } else {
          hi = mid;
        }
      }
      final span = trk.tS[hi] - trk.tS[lo];
      final f =
          span > 1e-6 ? ((tTarget - trk.tS[lo]) / span).clamp(0.0, 1.0) : 0.0;
      final lat = lats[lo] + f * (lats[hi] - lats[lo]);
      final lon = lons[lo] + f * (lons[hi] - lons[lo]);
      if (!lat.isFinite || !lon.isFinite) {
        return null;
      }
      return (lat, lon);
    }

    int? runIndexAt(double tGps) {
      for (final r in runs) {
        if (tGps >= r.tStartS - 3.0 && tGps <= r.tStartS + r.durationS + 3.0) {
          return r.runIndex;
        }
      }
      return runs.isEmpty ? 1 : null;
    }

    var minLat = double.infinity;
    var maxLat = double.negativeInfinity;
    var minLon = double.infinity;
    var maxLon = double.negativeInfinity;
    final geoBg = <(double, double)>[];
    for (var i = 0; i < lats.length; i += stepBg) {
      final lat = lats[i];
      final lon = lons[i];
      if (!lat.isFinite || !lon.isFinite) {
        continue;
      }
      if (lat < minLat) {
        minLat = lat;
      }
      if (lat > maxLat) {
        maxLat = lat;
      }
      if (lon < minLon) {
        minLon = lon;
      }
      if (lon > maxLon) {
        maxLon = lon;
      }
      geoBg.add((lat, lon));
    }
    if (geoBg.length < 2 || !minLat.isFinite || !minLon.isFinite) {
      return (enuMap, null);
    }

    final geoRuns = <GeoRunTrack>[];
    int? primaryRunIdx;
    var bestTurnCount = 0;
    for (final r in runs) {
      final iStart = r.iStart.clamp(0, lats.length - 1);
      final iEnd = r.iEnd.clamp(iStart, lats.length - 1);
      final len = iEnd - iStart + 1;
      final st = math.max(1, len ~/ 140);
      final pts = <(double, double)>[];
      final carves = <double?>[];
      final edges = <double?>[];
      final speeds = <double>[];
      final times = <double>[];
      void pushIdx(int i) {
        final lat = lats[i];
        final lon = lons[i];
        if (!lat.isFinite || !lon.isFinite) {
          return;
        }
        pts.add((lat, lon));
        final tech = sampleTechniqueAt(trk.tS[i]);
        carves.add(tech.carve);
        edges.add(tech.edgeDeg);
        speeds.add(spdKmh[i]);
        times.add(trk.tS[i] - timeOriginS);
      }

      for (var i = iStart; i <= iEnd; i += st) {
        pushIdx(i);
      }
      if (iEnd > iStart && (iEnd - iStart) % st != 0) {
        pushIdx(iEnd);
      }

      if (pts.length >= 2) {
        final runTurns = turnsByRun[r.runIndex] ?? const <TurnMetrics>[];
        final sum = summarizeRunTurns(runTurns);
        if (sum.count > bestTurnCount) {
          bestTurnCount = sum.count;
          primaryRunIdx = r.runIndex;
        }
        geoRuns.add(
          GeoRunTrack(
            index: r.runIndex,
            startLat: pts.first.$1,
            startLon: pts.first.$2,
            points: pts,
            maxSpeedKmh: r.maxSpeedKmh,
            verticalDropM: r.verticalDropM,
            distanceM: r.distanceM,
            meanSlopeDeg: r.meanSlopeDeg,
            carvingIndices: carves,
            edgeAnglesDeg: edges,
            speedsKmh: speeds,
            timesS: times,
            turnsCount: sum.count,
            slopeScore: sum.score,
            meanCarvingPct: sum.meanCarvePct,
            meanEdgeDeg: sum.meanEdgeDeg,
            carvedFrac: sum.carvedFrac,
            mixedFrac: sum.mixedFrac,
            skiddedFrac: sum.skiddedFrac,
          ),
        );
      }
    }
    if (geoRuns.isEmpty && geoBg.length >= 2) {
      final carves = <double?>[];
      final edges = <double?>[];
      final speeds = <double>[];
      final times = <double>[];
      for (var i = 0; i < lats.length; i += stepBg) {
        if (!lats[i].isFinite || !lons[i].isFinite) {
          continue;
        }
        final tech = sampleTechniqueAt(trk.tS[i]);
        carves.add(tech.carve);
        edges.add(tech.edgeDeg);
        speeds.add(spdKmh[i]);
        times.add(trk.tS[i] - timeOriginS);
      }
      final sum = summarizeRunTurns(turns);
      if (sum.count > 0) {
        primaryRunIdx = 1;
      }
      geoRuns.add(
        GeoRunTrack(
          index: 1,
          startLat: geoBg.first.$1,
          startLon: geoBg.first.$2,
          points: geoBg,
          carvingIndices: carves,
          edgeAnglesDeg: edges,
          speedsKmh: speeds,
          timesS: times,
          turnsCount: sum.count,
          slopeScore: sum.score,
          meanCarvingPct: sum.meanCarvePct,
          meanEdgeDeg: sum.meanEdgeDeg,
          carvedFrac: sum.carvedFrac,
          mixedFrac: sum.mixedFrac,
          skiddedFrac: sum.skiddedFrac,
        ),
      );
    }

    // Project turn apexes & jump/fall events onto WGS84 coordinates.
    final turnPins = <GeoTurnPin>[];
    for (final turn in turns) {
      final pos = interpGeoAt(turn.tApexS);
      if (pos == null) {
        continue;
      }
      turnPins.add(
        GeoTurnPin(
          turnIndex: turn.turnIndex,
          lat: pos.$1,
          lon: pos.$2,
          direction: turn.direction,
          carvingIndex: turn.carvingIndex,
          maxEdgeAngleDeg: turn.maxEdgeAngleDeg,
          tStartS: turn.tStartS,
          tEndS: turn.tEndS,
          runIndex: runIndexAt(turn.tApexS),
        ),
      );
    }

    final eventPins = <GeoEventPin>[];
    for (final jump in jumps) {
      final tGps = timeOriginS + jump.tTakeoffS;
      final pos = interpGeoAt(tGps);
      if (pos == null) {
        continue;
      }
      eventPins.add(
        GeoEventPin(
          kind: GeoEventKind.jump,
          lat: pos.$1,
          lon: pos.$2,
          label:
              'Saut #${jump.jumpIndex} · ${jump.airtimeS.toStringAsFixed(2)} s',
          detail:
              '${jump.trickLabel} · ~${jump.estHeightM.toStringAsFixed(1)} m · ${jump.formattedImpactG}',
          runIndex: runIndexAt(tGps),
        ),
      );
    }
    for (final fall in falls) {
      final tGps = timeOriginS + fall.tImpactS;
      final pos = interpGeoAt(tGps);
      if (pos == null) {
        continue;
      }
      eventPins.add(
        GeoEventPin(
          kind: GeoEventKind.fall,
          lat: pos.$1,
          lon: pos.$2,
          label:
              'Chute #${fall.fallIndex} · ${fall.impactG.toStringAsFixed(1)} g',
          detail: fall.causeHint,
          runIndex: runIndexAt(tGps),
        ),
      );
    }

    final geoMap = GeoMapData(
      titlePill: titlePill,
      altPill: altPill,
      background: geoBg,
      runs: geoRuns,
      minLat: minLat,
      maxLat: maxLat,
      minLon: minLon,
      maxLon: maxLon,
      turnPins: turnPins,
      eventPins: eventPins,
      primaryRunIndex: primaryRunIdx,
    );
    return (enuMap, geoMap);
  }
}
