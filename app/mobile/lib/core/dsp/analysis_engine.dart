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

/// Series data for a COROS line chart (supports fullscreen inspection & overlay).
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
}

/// ENU map run polyline.
class MapRunTrack {
  const MapRunTrack({
    required this.index,
    required this.start,
    required this.points,
  });

  final int index;
  final (double, double) start;
  final List<(double, double)> points;
}

/// Topographic ENU map payload (background lifts + neon yellow-green ski runs).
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
}

/// WGS84 ski run polyline & summary for OpenSnowMap / OpenSkiMap rendering.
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
  });

  final int index;
  final double startLat;
  final double startLon;
  final List<(double lat, double lon)> points;
  final double maxSpeedKmh;
  final double verticalDropM;
  final double distanceM;
  final double meanSlopeDeg;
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
  });

  final String titlePill;
  final String altPill;
  final List<(double lat, double lon)> background;
  final List<GeoRunTrack> runs;
  final double minLat;
  final double maxLat;
  final double minLon;
  final double maxLon;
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

  /// All aligned time series available for overlay comparison in fullscreen chart.
  List<ChartSeriesData> get allSeries => [chart1, chart2, ...extraSeries];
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
      chart1: ChartSeriesData(
        title: 'Vibration Neige 50–190 Hz (mg)',
        statsLabel: 'Min $vibMin · Max $vibMax',
        xs: _downsample(tRel),
        ys: _downsample(vibMg),
        xUnit: 's',
        yUnit: 'mg',
        colorHex: 0xFFFF9500,
        yMin: 0,
      ),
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
    var maxLoadG = 0.0;
    for (var i = 0; i < accelB.length; i++) {
      final lg = accelB[i].norm / SlopeProtocol.gravityMps2;
      if (lg > maxLoadG) {
        maxLoadG = lg;
      }
    }
    var maxSpdKmh = 0.0;
    if (speed104 != null) {
      for (var i = 0; i < speed104.length; i++) {
        final vKmh = speed104[i] * 3.6;
        if (vKmh.isFinite && vKmh > maxSpdKmh) {
          maxSpdKmh = vKmh;
        }
      }
    }
    final tRelDs = _downsample(tRel);
    final chartStep = math.max(1, n ~/ 320);
    final vibMgDs = <double>[
      for (var i = 0; i < imu.vibRmsMps2.length; i += chartStep)
        imu.vibRmsMps2[i].isFinite
            ? imu.vibRmsMps2[i] / SlopeProtocol.gravityMps2 * 1000.0
            : 0.0,
    ];
    final loadGDs = <double>[
      for (var i = 0; i < accelB.length; i += chartStep)
        accelB[i].norm / SlopeProtocol.gravityMps2,
    ];
    final speedKmhDs = speed104 != null
        ? <double>[
            for (var i = 0; i < speed104.length; i += chartStep)
              speed104[i].isFinite ? speed104[i] * 3.6 : 0.0,
          ]
        : null;

    EnuMapData? enuMap;
    GeoMapData? geoMap;
    var detectedRuns = const <SkiRunSegment>[];
    if (sourceTrack != null && sourceTrack.length >= 2) {
      final (runsSeg, _) = segmentWatchDay(sourceTrack);
      detectedRuns = runsSeg;
      final (eMap, gMap) = _buildMapsFromTrack(sourceTrack, detectedRuns);
      enuMap = eMap;
      geoMap = gMap;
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
      chart1: ChartSeriesData(
        title: 'Angle de Carre 3D (°)',
        statsLabel: 'Moy max ${s.meanMaxEdgeDeg.toStringAsFixed(1)}°',
        xs: tRelDs,
        ys: _downsample(edgeDeg),
        xUnit: 's',
        yUnit: '°',
        colorHex: 0xFF38BDF8,
        yMin: -80,
        yMax: 80,
        xOriginLocal: recordingStartLocal,
      ),
      chart2: ChartSeriesData(
        title: 'Vibration Neige 50–190 Hz (mg)',
        statsLabel: 'Carving $carvePct%',
        xs: tRelDs,
        ys: vibMgDs,
        xUnit: 's',
        yUnit: 'mg',
        colorHex: 0xFFFF9500,
        yMin: 0,
        xOriginLocal: recordingStartLocal,
      ),
      extraSeries: [
        ChartSeriesData(
          title: 'Charge centrifuge (g)',
          statsLabel: 'Max ${maxLoadG.toStringAsFixed(2)} g',
          xs: tRelDs,
          ys: loadGDs,
          xUnit: 's',
          yUnit: 'g',
          colorHex: 0xFFE93B77,
          yMin: 0,
          xOriginLocal: recordingStartLocal,
        ),
        if (speedKmhDs != null)
          ChartSeriesData(
            title: 'Vitesse (km/h)',
            statsLabel: 'Max ${maxSpdKmh.toStringAsFixed(1)} km/h',
            xs: tRelDs,
            ys: speedKmhDs,
            xUnit: 's',
            yUnit: 'km/h',
            colorHex: 0xFF4CE14C,
            yMin: 0,
            xOriginLocal: recordingStartLocal,
          ),
        if (baro != null)
          ChartSeriesData(
            title: 'Altitude barométrique capteur (m)',
            statsLabel: '${baro.minAltM.round()} m → ${baro.maxAltM.round()} m '
                '· ${baro.meanHpa.toStringAsFixed(1)} hPa',
            xs: tRelDs,
            ys: _downsample(baro.altM),
            xUnit: 's',
            yUnit: 'm',
            colorHex: 0xFFD4FF00,
            xOriginLocal: recordingStartLocal,
          ),
      ],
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
    List<SkiRunSegment> runs,
  ) {
    final n = trk.length;
    final alt = trk.altM ?? [for (final p in trk.posEnuM) p.z];
    final altMin = alt.isEmpty ? 0 : alt.reduce(math.min).round();
    final altMax = alt.isEmpty ? 0 : alt.reduce(math.max).round();
    final titlePill = runs.isNotEmpty
        ? '${runs.length} descente${runs.length > 1 ? 's' : ''}'
        : 'Trace GPS ($n pts)';
    final altPill = '$altMin m → $altMax m';

    final stepBg = math.max(1, n ~/ 550);
    final enuBg = <(double, double)>[
      for (var i = 0; i < n; i += stepBg) (trk.posEnuM[i].x, trk.posEnuM[i].y),
    ];
    final enuRuns = <MapRunTrack>[];
    for (final r in runs) {
      final len = r.iEnd - r.iStart + 1;
      final st = math.max(1, len ~/ 90);
      final pts = <(double, double)>[
        for (var i = r.iStart; i <= r.iEnd; i += st)
          (trk.posEnuM[i].x, trk.posEnuM[i].y),
      ];
      enuRuns.add(
        MapRunTrack(
          index: r.runIndex,
          start: (trk.posEnuM[r.iStart].x, trk.posEnuM[r.iStart].y),
          points: pts,
        ),
      );
    }
    if (enuRuns.isEmpty && enuBg.length >= 2) {
      enuRuns.add(MapRunTrack(index: 1, start: enuBg.first, points: enuBg));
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
    for (final r in runs) {
      final iStart = r.iStart.clamp(0, lats.length - 1);
      final iEnd = r.iEnd.clamp(iStart, lats.length - 1);
      final len = iEnd - iStart + 1;
      final st = math.max(1, len ~/ 120);
      final pts = <(double, double)>[];
      for (var i = iStart; i <= iEnd; i += st) {
        final lat = lats[i];
        final lon = lons[i];
        if (lat.isFinite && lon.isFinite) {
          pts.add((lat, lon));
        }
      }
      if (pts.length >= 2) {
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
          ),
        );
      }
    }
    if (geoRuns.isEmpty && geoBg.length >= 2) {
      geoRuns.add(
        GeoRunTrack(
          index: 1,
          startLat: geoBg.first.$1,
          startLon: geoBg.first.$2,
          points: geoBg,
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
    );
    return (enuMap, geoMap);
  }
}
