import 'dart:math' as math;
import 'dart:typed_data';

import 'package:slope_mobile/core/dsp/calibration.dart';
import 'package:slope_mobile/core/dsp/geometry.dart';
import 'package:slope_mobile/core/dsp/mahony_filter.dart';
import 'package:slope_mobile/core/formats/gps_formats.dart';
import 'package:slope_mobile/core/math/vec3.dart';
import 'package:slope_mobile/core/protocol/slope_protocol.dart';

/// Macroscopic activity state during a ski session.
enum ActivityState { idle, walk, lift, skiing }

/// Safety & pedagogical target edge-angle cap by skier level (`docs/model.md` § 7.2).
const Map<int, double> levelTargetEdgeDeg = <int, double>{
  1: 25.0,
  2: 38.0,
  3: 52.0,
  4: 65.0,
};

/// Biomechanical metrics for a single segmented ski turn.
class TurnMetrics {
  const TurnMetrics({
    required this.turnIndex,
    required this.direction,
    required this.tStartS,
    required this.tApexS,
    required this.tEndS,
    required this.durationS,
    required this.maxEdgeAngleDeg,
    required this.peakEdgeRateDegs,
    required this.meanLoadG,
    required this.meanVibRmsG,
    required this.carvingIndex,
    this.tFlatS = 0.0,
    this.tEngageRel,
    this.skidRatio,
    this.foreAftPitchDeg,
    this.loadRiseTimeS = 0.0,
    this.loadJerkRmsGs = 0.0,
  });

  final int turnIndex;
  final String direction; // 'right' or 'left'
  final double tStartS;
  final double tApexS;
  final double tEndS;
  final double durationS;
  final double maxEdgeAngleDeg;
  final double peakEdgeRateDegs;
  final double meanLoadG;
  final double meanVibRmsG;
  final double carvingIndex;
  final double tFlatS;
  final double? tEngageRel;
  final double? skidRatio;
  final double? foreAftPitchDeg;
  final double loadRiseTimeS;
  final double loadJerkRmsGs;

  String get sideFr => direction == 'right' ? 'Droite' : 'Gauche';
}

/// Aggregated technical summary of a ski run (with 4 explicit visible sub-scores).
class SessionSummary {
  const SessionSummary({
    required this.turns,
    required this.meanMaxEdgeDeg,
    required this.meanCarvingIndex,
    required this.symmetryScore,
    required this.rhythmScore,
    required this.slopeScore,
    this.subscoreAngle = 0.0,
    this.subscoreCarve = 0.0,
    this.subscoreTransition = 0.0,
    this.subscoreSymmetry = 0.0,
    this.appliedLevelCap,
  });

  static const SessionSummary empty = SessionSummary(
    turns: [],
    meanMaxEdgeDeg: 0,
    meanCarvingIndex: 0,
    symmetryScore: 0,
    rhythmScore: 0,
    slopeScore: 0,
  );

  final List<TurnMetrics> turns;
  final double meanMaxEdgeDeg;
  final double meanCarvingIndex;
  final double symmetryScore;
  final double rhythmScore;
  final double slopeScore;
  final double subscoreAngle;
  final double subscoreCarve;
  final double subscoreTransition;
  final double subscoreSymmetry;
  final int? appliedLevelCap;
}

/// Detected jump and 3D freestyle trick classification (`docs/model.md` § 9.2).
class JumpEvent {
  const JumpEvent({
    required this.jumpIndex,
    required this.tTakeoffS,
    required this.tLandingS,
    required this.airtimeS,
    required this.estHeightM,
    required this.estLengthM,
    required this.landingImpactG,
    required this.yawSpinDeg,
    required this.pitchFlipDeg,
    required this.rollCorkDeg,
    required this.trickLabel,
    this.impactSaturated16g = false,
    this.detectionMode = 'freefall',
  });

  final int jumpIndex;
  final double tTakeoffS;
  final double tLandingS;
  final double airtimeS;
  final double estHeightM;
  final double estLengthM;
  final double landingImpactG;
  final double yawSpinDeg;
  final double pitchFlipDeg;
  final double rollCorkDeg;
  final String trickLabel;
  final bool impactSaturated16g;
  final String detectionMode; // 'freefall' | 'vib_collapse'

  /// Explicit saturation label (`>= 16 g`) whenever the ±16 g accelerometer clips.
  String get formattedImpactG =>
      impactSaturated16g ? '≥ 16 g' : '${landingImpactG.toStringAsFixed(1)} g';
}

/// Detected telemetry fall event (non-safety, informational only).
class FallEvent {
  const FallEvent({
    required this.fallIndex,
    required this.tImpactS,
    required this.impactG,
    required this.postStillS,
    required this.preVibMg,
    required this.causeHint,
  });

  final int fallIndex;
  final double tImpactS;
  final double impactG;
  final double postStillS;
  final double preVibMg;
  final String causeHint;
}

/// Individual ski-boot walking stride (1 full gait cycle of the instrumented foot = 2 steps).
class WalkStepEvent {
  const WalkStepEvent({
    required this.strideIndex,
    required this.tSwingS,
    required this.tHeelStrikeS,
    required this.swingPitchDps,
    required this.heelStrikeG,
    required this.strideDurationS,
  });

  final int strideIndex;
  final double tSwingS;
  final double tHeelStrikeS;
  final double swingPitchDps;
  final double heelStrikeG;
  final double strideDurationS;
}

/// Aggregated walking-step summary (`docs/model.md` § 6.1).
class WalkStepSummary {
  const WalkStepSummary({
    required this.stridesCount,
    required this.estimatedStepsCount,
    required this.walkDurationS,
    required this.meanCadenceSpm,
    required this.meanHeelStrikeG,
    required this.events,
    required this.walkMask,
  });

  static const WalkStepSummary empty = WalkStepSummary(
    stridesCount: 0,
    estimatedStepsCount: 0,
    walkDurationS: 0.0,
    meanCadenceSpm: 0.0,
    meanHeelStrikeG: 0.0,
    events: [],
    walkMask: [],
  );

  final int stridesCount;
  final int estimatedStepsCount;
  final double walkDurationS;
  final double meanCadenceSpm;
  final double meanHeelStrikeG;
  final List<WalkStepEvent> events;
  final List<bool> walkMask;
}

/// Actionable technical tip produced by Coach Slope.
class CoachTip {
  const CoachTip({
    required this.category,
    required this.severity,
    required this.title,
    required this.detail,
    required this.metricBadge,
  });

  final String category;
  final String severity; // 'high' | 'medium' | 'positive'
  final String title;
  final String detail;
  final String metricBadge;
}

/// Dual-boot metrics per turn (Carv 2 parity).
class DualTurnMetrics {
  const DualTurnMetrics({
    required this.turnIndex,
    required this.direction,
    required this.outsideEdgeMaxDeg,
    required this.insideEdgeMaxDeg,
    required this.edgeSimilarityPct,
    required this.aFrameDeg,
    required this.parallelScorePct,
    required this.outsideSkiBalancePct,
    required this.earlyEdgingPct,
  });

  final int turnIndex;
  final String direction;
  final double outsideEdgeMaxDeg;
  final double insideEdgeMaxDeg;
  final double edgeSimilarityPct;
  final double aFrameDeg;
  final double parallelScorePct;
  final double outsideSkiBalancePct;
  final double earlyEdgingPct;
}

/// Aggregated dual-boot summary (`SLOPE-L` + `SLOPE-R`).
class DualSessionSummary {
  const DualSessionSummary({
    required this.offsetLToRS,
    required this.syncMethod,
    required this.syncConfidence,
    required this.summaryR,
    required this.summaryL,
    required this.dualTurns,
    required this.meanEdgeSimilarityPct,
    required this.meanParallelScorePct,
    required this.meanOutsideBalancePct,
    required this.meanEarlyEdgingPct,
    required this.meanAFrameDeg,
  });

  final double offsetLToRS;
  final String syncMethod;
  final double syncConfidence;
  final SessionSummary summaryR;
  final SessionSummary summaryL;
  final List<DualTurnMetrics> dualTurns;
  final double meanEdgeSimilarityPct;
  final double meanParallelScorePct;
  final double meanOutsideBalancePct;
  final double meanEarlyEdgingPct;
  final double meanAFrameDeg;
}

/// Segmented ski run from a watch `.fit` / `.gpx` trace.
class SkiRunSegment {
  const SkiRunSegment({
    required this.runIndex,
    required this.iStart,
    required this.iEnd,
    required this.tStartS,
    required this.durationS,
    required this.altStartM,
    required this.altEndM,
    required this.verticalDropM,
    required this.distanceM,
    required this.avgSpeedKmh,
    required this.maxSpeedKmh,
    required this.meanSlopeDeg,
    required this.p90SlopeDeg,
    required this.avgHrBpm,
    required this.maxHrBpm,
  });

  final int runIndex;
  final int iStart;
  final int iEnd;
  final double tStartS;
  final double durationS;
  final double altStartM;
  final double altEndM;
  final double verticalDropM;
  final double distanceM;
  final double avgSpeedKmh;
  final double maxSpeedKmh;
  final double meanSlopeDeg;
  final double p90SlopeDeg;
  final double avgHrBpm;
  final double maxHrBpm;
}

/// Global watch-day statistics.
class WatchDayStats {
  const WatchDayStats({
    required this.totalRecordedS,
    required this.totalElapsedS,
    required this.skiTimeS,
    required this.liftTimeS,
    required this.idleTimeS,
    required this.totalDropM,
    required this.totalSkiDistKm,
  });

  final double totalRecordedS;
  final double totalElapsedS;
  final double skiTimeS;
  final double liftTimeS;
  final double idleTimeS;
  final double totalDropM;
  final double totalSkiDistKm;
}

List<double> _smoothMovingAverage(List<double> x, int halfWin) {
  final n = x.length;
  final win = 2 * halfWin + 1;
  if (n < win) {
    return List<double>.from(x);
  }
  final out = List<double>.filled(n, 0.0);
  for (var i = 0; i < n; i++) {
    var sum = 0.0;
    for (var k = -halfWin; k <= halfWin; k++) {
      final idx = i + k;
      if (idx >= 0 && idx < n) {
        sum += x[idx];
      }
    }
    out[i] = sum / win;
  }
  return out;
}

List<double> _smoothBox(List<double> x, int win) {
  if (x.length < win || win <= 1) {
    return List<double>.from(x);
  }
  final half = win ~/ 2;
  final out = List<double>.filled(x.length, 0.0);
  for (var i = 0; i < x.length; i++) {
    var sum = 0.0;
    for (var k = -half; k <= half; k++) {
      final idx = i + k;
      if (idx >= 0 && idx < x.length) {
        sum += x[idx];
      }
    }
    out[i] = sum / win;
  }
  return out;
}

/// Classifies each sample as IDLE, WALK, LIFT, or SKIING.
List<ActivityState> classifyActivity(
  List<double> tS,
  List<Vec3> gyroBRads, {
  List<double>? tGpsS,
  List<Vec3>? velGpsEnuMps,
  double windowS = 2.0,
}) {
  final n = tS.length;
  if (n == 0) {
    return const [];
  }

  final dts = <double>[];
  final dtStep = math.max(1, n ~/ 20000);
  for (var i = 1; i < n; i += dtStep) {
    dts.add(tS[i] - tS[i - 1]);
  }
  final medDt = dts.isNotEmpty ? percentile(dts, 50.0) : 0.01;
  final win = math.max(1, (windowS / math.max(medDt, 1e-4)).round());

  final csum = Float64List(n + 1);
  for (var i = 0; i < n; i++) {
    csum[i + 1] = csum[i] + gyroBRads[i].normSquared;
  }

  final hasGps = tGpsS != null && velGpsEnuMps != null && tGpsS.length >= 2;
  final states = List<ActivityState>.filled(n, ActivityState.skiing);
  var gIdx = 0;

  for (var i = 0; i < n; i++) {
    final idx1 = i + 1;
    final i0 = math.max(0, idx1 - win);
    final wRms = math.sqrt((csum[idx1] - csum[i0]) / (idx1 - i0));
    final double vh;
    final double vuVal;
    if (hasGps) {
      final ti = tS[i];
      while (gIdx + 2 < tGpsS.length && tGpsS[gIdx + 1] <= ti) {
        gIdx++;
      }
      final double vx;
      final double vy;
      if (ti <= tGpsS.first) {
        vx = velGpsEnuMps.first.x;
        vy = velGpsEnuMps.first.y;
        vuVal = velGpsEnuMps.first.z;
      } else if (ti >= tGpsS.last) {
        vx = velGpsEnuMps.last.x;
        vy = velGpsEnuMps.last.y;
        vuVal = velGpsEnuMps.last.z;
      } else {
        final span = tGpsS[gIdx + 1] - tGpsS[gIdx];
        final f =
            span > 1e-9 ? ((ti - tGpsS[gIdx]) / span).clamp(0.0, 1.0) : 0.0;
        final v0 = velGpsEnuMps[gIdx];
        final v1 = velGpsEnuMps[gIdx + 1];
        vx = v0.x + f * (v1.x - v0.x);
        vy = v0.y + f * (v1.y - v0.y);
        vuVal = v0.z + f * (v1.z - v0.z);
      }
      vh = math.sqrt(vx * vx + vy * vy);
    } else {
      vh = wRms > 0.15 ? 8.0 : 0.0;
      vuVal = wRms > 0.15 ? -2.0 : 0.0;
    }

    if (wRms < 0.08 && vh < 0.8) {
      states[i] = ActivityState.idle;
    } else if (vuVal > 0.4 && vh >= 1.5 && vh <= 7.5 && wRms < 0.25) {
      states[i] = ActivityState.lift;
    } else if (vh < 2.2 && vuVal.abs() < 0.4) {
      states[i] = ActivityState.walk;
    }
  }
  return states;
}

/// Segments ski turns with hysteresis (+/-5°, >=0.35s, <=8.0s, >=12°) and computes Slope Score.
SessionSummary segmentTurnsAndScore(
  List<double> tS,
  List<double> edgeAngleRad,
  List<Vec3> accelBMps2,
  List<double> vibRmsMps2, {
  List<bool>? activeMask,
  List<double>? speedMps,
  double hysteresisDeg = 5.0,
  double minTurnDurationS = 0.35,
  double maxTurnDurationS = 8.0,
  double minPeakEdgeDeg = 12.0,
  double carvingGamma = 1.15,
  int? skierLevel,
  double flatThresholdDeg = 5.0,
}) {
  final n = tS.length;
  if (n < 10) {
    return SessionSummary.empty;
  }

  final smoothed = _smoothMovingAverage(edgeAngleRad, 4);
  final thetaDeg = [for (final r in smoothed) radToDeg(r)];
  final thetaRateDegs = numericalGradient(thetaDeg, tS);
  final accelG = [
    for (final a in accelBMps2) a.norm / SlopeProtocol.gravityMps2
  ];
  final loadJerkGs = numericalGradient(accelG, tS);
  final vibG = [for (final v in vibRmsMps2) v / SlopeProtocol.gravityMps2];

  var state = 0;
  var segStart = 0;
  final rawSegments = <(int, int, int)>[];

  for (var i = 0; i < n; i++) {
    if (activeMask != null && !activeMask[i]) {
      if (state != 0 && i > segStart + 3) {
        rawSegments.add((segStart, i - 1, state));
      }
      state = 0;
      continue;
    }

    final val = thetaDeg[i];
    if (state == 0) {
      if (val >= hysteresisDeg) {
        state = 1;
        segStart = i;
      } else if (val <= -hysteresisDeg) {
        state = -1;
        segStart = i;
      }
    } else if (state == 1) {
      if (val <= -hysteresisDeg) {
        var peakIdx = segStart;
        for (var k = segStart + 1; k <= i; k++) {
          if (thetaDeg[k] > thetaDeg[peakIdx]) {
            peakIdx = k;
          }
        }
        var zeroIdx = peakIdx;
        for (var k = peakIdx + 1; k <= i; k++) {
          if (thetaDeg[k].abs() < thetaDeg[zeroIdx].abs()) {
            zeroIdx = k;
          }
        }
        rawSegments.add((segStart, zeroIdx, 1));
        state = -1;
        segStart = zeroIdx;
      }
    } else if (state == -1) {
      if (val >= hysteresisDeg) {
        var peakIdx = segStart;
        for (var k = segStart + 1; k <= i; k++) {
          if (thetaDeg[k] < thetaDeg[peakIdx]) {
            peakIdx = k;
          }
        }
        var zeroIdx = peakIdx;
        for (var k = peakIdx + 1; k <= i; k++) {
          if (thetaDeg[k].abs() < thetaDeg[zeroIdx].abs()) {
            zeroIdx = k;
          }
        }
        rawSegments.add((segStart, zeroIdx, -1));
        state = 1;
        segStart = zeroIdx;
      }
    }
  }

  if (state != 0 && (n - 1 - segStart) >= 5) {
    rawSegments.add((segStart, n - 1, state));
  }

  final turns = <TurnMetrics>[];
  for (var segK = 0; segK < rawSegments.length; segK++) {
    final (i0, i1, sign) = rawSegments[segK];
    final dur = tS[i1] - tS[i0];
    if (dur < minTurnDurationS || dur > maxTurnDurationS || i1 <= i0 + 3) {
      continue;
    }

    var peakRel = 0;
    var maxEdge = -1e9;
    for (var k = i0; k <= i1; k++) {
      final v = sign * thetaDeg[k];
      if (v > maxEdge) {
        maxEdge = v;
        peakRel = k - i0;
      }
    }
    if (maxEdge < minPeakEdgeDeg) {
      continue;
    }

    final iApex = i0 + peakRel;
    final initEnd = math.min(n - 1, math.max(i0 + 1, iApex));
    var peakRate = 0.0;
    for (var k = i0; k <= initEnd; k++) {
      peakRate = math.max(peakRate, thetaRateDegs[k].abs());
    }

    var sumLoad = 0.0;
    var sumVib = 0.0;
    var sumSpd = 0.0;
    var apexCount = 0;
    for (var k = i0; k <= i1; k++) {
      if (sign * thetaDeg[k] >= 0.5 * maxEdge) {
        sumLoad += accelG[k];
        sumVib += vibG[k];
        if (speedMps != null && k < speedMps.length) {
          sumSpd += speedMps[k];
        }
        apexCount++;
      }
    }
    if (apexCount == 0) {
      sumLoad = accelG[iApex];
      sumVib = vibG[iApex];
      if (speedMps != null && iApex < speedMps.length) {
        sumSpd = speedMps[iApex];
      }
      apexCount = 1;
    }
    final meanLoad = sumLoad / apexCount;
    final meanVib = sumVib / apexCount;
    final speedFactor = (speedMps != null && speedMps.length == n)
        ? ((sumSpd / apexCount) / 10.0).clamp(0.6, 1.8)
        : 1.0;

    final ratio =
        meanVib / math.max(1e-3, carvingGamma * meanLoad * speedFactor);
    final carveIdx = (1.0 - ratio).clamp(0.0, 1.0);

    // Temps à plat continu (|theta| < flatThresholdDeg) à cheval sur la transition d'entrée
    var tFlatS = 0.0;
    if (segK > 0) {
      final prevI0 = rawSegments[segK - 1].$1;
      var jRight = i0;
      while (jRight < iApex && thetaDeg[jRight].abs() < flatThresholdDeg) {
        jRight++;
      }
      var jLeft = i0;
      while (jLeft > prevI0 && thetaDeg[jLeft - 1].abs() < flatThresholdDeg) {
        jLeft--;
      }
      tFlatS = math.max(0.0, tS[jRight] - tS[jLeft]);
    }

    // Progressivité de charge (temps de montée et jerk RMS jusqu'au pic ||a||)
    var iLoadPeak = i0;
    for (var k = i0 + 1; k <= i1; k++) {
      if (accelG[k] > accelG[iLoadPeak]) {
        iLoadPeak = k;
      }
    }
    final loadRiseS = math.max(0.0, tS[iLoadPeak] - tS[i0]);
    var jerkSqSum = 0.0;
    final jerkCount = iLoadPeak - i0 + 1;
    if (jerkCount > 1) {
      for (var k = i0; k <= iLoadPeak; k++) {
        jerkSqSum += loadJerkGs[k] * loadJerkGs[k];
      }
    }
    final loadJerk = jerkCount > 1 ? math.sqrt(jerkSqSum / jerkCount) : 0.0;

    turns.add(
      TurnMetrics(
        turnIndex: turns.length + 1,
        direction: sign > 0 ? 'right' : 'left',
        tStartS: tS[i0],
        tApexS: tS[iApex],
        tEndS: tS[i1],
        durationS: dur,
        maxEdgeAngleDeg: maxEdge,
        peakEdgeRateDegs: peakRate,
        meanLoadG: meanLoad,
        meanVibRmsG: meanVib,
        carvingIndex: carveIdx,
        tFlatS: tFlatS,
        loadRiseTimeS: loadRiseS,
        loadJerkRmsGs: loadJerk,
      ),
    );
  }

  if (turns.isEmpty) {
    return SessionSummary.empty;
  }

  final meanEdge =
      turns.fold<double>(0, (s, t) => s + t.maxEdgeAngleDeg) / turns.length;
  final meanCarve =
      turns.fold<double>(0, (s, t) => s + t.carvingIndex) / turns.length;

  final leftAngles = [
    for (final t in turns)
      if (t.direction == 'left') t.maxEdgeAngleDeg,
  ];
  final rightAngles = [
    for (final t in turns)
      if (t.direction == 'right') t.maxEdgeAngleDeg,
  ];
  double symmetry;
  if (leftAngles.isNotEmpty && rightAngles.isNotEmpty) {
    final ml = leftAngles.reduce((a, b) => a + b) / leftAngles.length;
    final mr = rightAngles.reduce((a, b) => a + b) / rightAngles.length;
    symmetry = (1.0 - (ml - mr).abs() / math.max(math.max(ml, mr), 1e-3)).clamp(
      0.0,
      1.0,
    );
  } else {
    symmetry = 0.8;
  }

  double rhythm;
  if (turns.length >= 6) {
    final durs = [for (final t in turns) t.durationS];
    final q25 = percentile(durs, 25.0);
    final q50 = percentile(durs, 50.0);
    final q75 = percentile(durs, 75.0);
    final robustStd = 0.7413 * (q75 - q25);
    rhythm = (1.0 - robustStd / math.max(q50, 1e-3)).clamp(0.0, 1.0);
  } else if (turns.length >= 2) {
    final meanDur =
        turns.fold<double>(0, (s, t) => s + t.durationS) / turns.length;
    var variance = 0.0;
    for (final t in turns) {
      final d = t.durationS - meanDur;
      variance += d * d;
    }
    final stdDur = math.sqrt(variance / turns.length);
    rhythm = (1.0 - stdDur / math.max(meanDur, 1e-3)).clamp(0.0, 1.0);
  } else {
    rhythm = 0.8;
  }

  final int? levelCap = skierLevel?.clamp(1, 4);
  final targetEdge =
      levelCap != null ? (levelTargetEdgeDeg[levelCap] ?? 60.0) : 60.0;
  final sAngle = (meanEdge / targetEdge).clamp(0.0, 1.0);
  final slopeScore = 100.0 *
      (0.30 * sAngle + 0.30 * meanCarve + 0.20 * rhythm + 0.20 * symmetry);

  return SessionSummary(
    turns: turns,
    meanMaxEdgeDeg: meanEdge,
    meanCarvingIndex: meanCarve,
    symmetryScore: symmetry,
    rhythmScore: rhythm,
    slopeScore: slopeScore,
    subscoreAngle: sAngle,
    subscoreCarve: meanCarve,
    subscoreTransition: rhythm,
    subscoreSymmetry: symmetry,
    appliedLevelCap: levelCap,
  );
}

/// Classifies an aerial freestyle trick from integrated airborne rotations.
String classifyTrick(double yawDeg, double pitchDeg, double rollDeg) {
  final absYaw = yawDeg.abs();
  final absPitch = pitchDeg.abs();
  final absRoll = rollDeg.abs();

  final spin180 = (absYaw / 180.0).round() * 180;
  final hasFlip = absPitch >= 270.0;
  final hasCork = absRoll >= 150.0 && spin180 >= 360;

  if (hasFlip) {
    final flipName = pitchDeg < 0 ? 'Backflip' : 'Frontflip';
    return spin180 >= 180 ? '$flipName $spin180' : flipName;
  }
  if (hasCork) {
    return 'Cork $spin180';
  }
  if (spin180 >= 180) {
    return '$spin180';
  }
  return 'Straight Air';
}

/// Detects jumps via micro-gravity (`||a|| < 0.35 g`) OR snow-vibration collapse
/// during sustained 3D rotation (`vib_collapse`, when `omega^2 * r` masks freefall),
/// and flags ±16 g accelerometer saturation on hard landings (`docs/model.md` § 9.2).
///
/// Field-validated safeguards:
/// - Breaks airborne segments across timestamp gaps (`> maxSampleGapS`) and caps
///   airtime at `maxAirtimeS` (prevents BLE disconnect jumps from becoming giant tricks).
/// - Gates takeoff by [activeMask] (`SKIING`) and [minTakeoffSpeedMps] to reject walking.
/// - Requires >= [minRotAirAngleDeg] integrated rotation for `vib_collapse`-only jumps
///   (eliminates ski-boot walking pitch swings of ~55–75° even without GPS).
List<JumpEvent> detectJumpsAndTricks(
  List<double> tS,
  List<Vec3> accelBMps2,
  List<Vec3> gyroBRads, {
  List<double>? speedMps,
  double freefallThresholdG = 0.35,
  double minAirtimeS = 0.25,
  double minLandingG = 1.6,
  List<double>? vibRmsMps2,
  double vibAirThresholdG = 0.025,
  double rotationAirOmegaRads = 3.0,
  double saturationThresholdG = 15.6,
  List<bool>? activeMask,
  double minTakeoffSpeedMps = 3.0,
  double maxAirtimeS = 4.0,
  double maxSampleGapS = 0.15,
  double minRotAirAngleDeg = 120.0,
}) {
  final n = tS.length;
  if (n < 20) {
    return const [];
  }

  final accG = List<double>.generate(
    n,
    (i) => accelBMps2[i].norm / SlopeProtocol.gravityMps2,
  );
  final accAxisMaxG = List<double>.generate(
    n,
    (i) {
      final a = accelBMps2[i];
      final m = math.max(a.x.abs(), math.max(a.y.abs(), a.z.abs()));
      return m / SlopeProtocol.gravityMps2;
    },
  );
  // Aerial spins/flips produce strong pitch/yaw rate (unlike carving roll ω_x).
  final spinFlipOmega = List<double>.generate(
    n,
    (i) => math.sqrt(
      gyroBRads[i].y * gyroBRads[i].y + gyroBRads[i].z * gyroBRads[i].z,
    ),
  );

  final hasVib = vibRmsMps2 != null && vibRmsMps2.length == n;
  final inRotAir = List<bool>.filled(n, false);
  final inAir = List<bool>.generate(n, (i) {
    final freefall = accG[i] < freefallThresholdG;
    if (hasVib) {
      final vibG = vibRmsMps2[i] / SlopeProtocol.gravityMps2;
      final rotAir =
          vibG < vibAirThresholdG && spinFlipOmega[i] >= rotationAirOmegaRads;
      inRotAir[i] = rotAir;
      return freefall || rotAir;
    }
    return freefall;
  });

  final jumps = <JumpEvent>[];
  var i = 0;

  while (i < n) {
    if (!inAir[i]) {
      i++;
      continue;
    }
    var j = i + 1;
    while (j < n && inAir[j]) {
      final dtStep = tS[j] - tS[j - 1];
      if (dtStep <= 0.0 || dtStep > maxSampleGapS) {
        break;
      }
      j++;
    }

    final t0 = tS[i];
    final t1 = tS[math.min(j, n - 1)];
    final airtime = t1 - t0;

    var skiOk = true;
    if (activeMask != null && activeMask.length == n) {
      skiOk = false;
      final preI = math.max(0, i - 10);
      for (var k = preI; k <= i; k++) {
        if (activeMask[k]) {
          skiOk = true;
          break;
        }
      }
    }
    if (skiOk && speedMps != null && i < speedMps.length) {
      if (speedMps[i] < minTakeoffSpeedMps) {
        skiOk = false;
      }
    }

    if (skiOk && airtime >= minAirtimeS && airtime <= maxAirtimeS) {
      var landingG = 0.0;
      var saturated = false;
      for (var k = j; k < n && tS[k] <= t1 + 0.35; k++) {
        if (accG[k] > landingG) {
          landingG = accG[k];
        }
        if (accAxisMaxG[k] >= saturationThresholdG ||
            accG[k] >= saturationThresholdG) {
          saturated = true;
        }
      }

      if (landingG >= minLandingG) {
        final endIdx = math.min(j, n - 1);
        var rx = 0.0;
        var ry = 0.0;
        var rz = 0.0;
        for (var k = i; k < endIdx; k++) {
          final dt = tS[k + 1] - tS[k];
          rx += 0.5 * (gyroBRads[k].x + gyroBRads[k + 1].x) * dt;
          ry += 0.5 * (gyroBRads[k].y + gyroBRads[k + 1].y) * dt;
          rz += 0.5 * (gyroBRads[k].z + gyroBRads[k + 1].z) * dt;
        }
        final rollDeg = radToDeg(rx);
        final pitchDeg = radToDeg(ry);
        final yawDeg = radToDeg(rz);

        var rotCount = 0;
        for (var k = i; k < j; k++) {
          if (inRotAir[k]) {
            rotCount++;
          }
        }
        final detMode =
            (j > i && rotCount * 2 > (j - i)) ? 'vib_collapse' : 'freefall';
        final maxRotDeg = math.max(
          rollDeg.abs(),
          math.max(pitchDeg.abs(), yawDeg.abs()),
        );
        if (detMode == 'vib_collapse' && maxRotDeg < minRotAirAngleDeg) {
          i = j;
          continue;
        }

        final estHeight = 0.125 * SlopeProtocol.gravityMps2 * airtime * airtime;
        final vTakeoff =
            speedMps != null && i < speedMps.length ? speedMps[i] : 0.0;
        final estLength = math.max(0.0, vTakeoff * airtime);

        jumps.add(
          JumpEvent(
            jumpIndex: jumps.length + 1,
            tTakeoffS: t0,
            tLandingS: t1,
            airtimeS: airtime,
            estHeightM: estHeight,
            estLengthM: estLength,
            landingImpactG: landingG,
            yawSpinDeg: yawDeg,
            pitchFlipDeg: pitchDeg,
            rollCorkDeg: rollDeg,
            trickLabel: classifyTrick(yawDeg, pitchDeg, rollDeg),
            impactSaturated16g: saturated,
            detectionMode: detMode,
          ),
        );
      }
    }
    i = j;
  }

  return jumps;
}

/// Detects telemetry fall events (impact >= 6g while skiing, followed by >= 3s stillness).
List<FallEvent> detectFalls(
  List<double> tS,
  List<Vec3> accelBMps2,
  List<Vec3> gyroBRads, {
  List<double>? vibRmsMps2,
  List<double>? speedMps,
  List<bool>? activeMask,
  double impactThresholdG = 6.0,
  double stillWindowS = 3.0,
  double cooldownS = 8.0,
  double minPreSpeedMps = 2.5,
  double minPreGyroRads = 0.35,
}) {
  final n = tS.length;
  if (n < 50) {
    return const [];
  }

  final accG = [for (final a in accelBMps2) a.norm / SlopeProtocol.gravityMps2];
  final gyroNorm = [for (final g in gyroBRads) g.norm];
  final vibMg = vibRmsMps2 != null
      ? [for (final v in vibRmsMps2) v / SlopeProtocol.gravityMps2 * 1000.0]
      : List<double>.filled(n, 0.0);

  final falls = <FallEvent>[];
  var lastFallT = -1e9;

  for (var idx = 0; idx < n; idx++) {
    if (accG[idx] < impactThresholdG) {
      continue;
    }
    final tImp = tS[idx];
    if (tImp - lastFallT < cooldownS) {
      continue;
    }

    var peakI = idx;
    for (var k = idx; k < n && tS[k] <= tImp + 0.6; k++) {
      if (accG[k] > accG[peakI]) {
        peakI = k;
      }
    }
    final tPeak = tS[peakI];
    final peakG = accG[peakI];

    // Pre-impact skiing guard: reject binding click-outs / knocking snow off boots while walking.
    var preActCount = 0;
    var preSkiCount = 0;
    var preSpeedSum = 0.0;
    var preGyroSqSum = 0.0;
    for (var k = peakI; k >= 0 && tS[k] >= tPeak - 1.5; k--) {
      if (tS[k] <= tPeak - 0.1) {
        preActCount++;
        if (activeMask != null && activeMask.length == n && activeMask[k]) {
          preSkiCount++;
        }
        if (speedMps != null && k < speedMps.length) {
          preSpeedSum += speedMps[k];
        }
        preGyroSqSum += gyroNorm[k] * gyroNorm[k];
      }
    }
    if (preActCount < 5) {
      continue;
    }
    if (activeMask != null && activeMask.length == n) {
      if (preSkiCount / preActCount < 0.30) {
        continue;
      }
    } else if (speedMps != null && speedMps.length == n) {
      if (preSpeedSum / preActCount < minPreSpeedMps) {
        continue;
      }
    } else {
      final preGyroRms = math.sqrt(preGyroSqSum / preActCount);
      if (preGyroRms < minPreGyroRads) {
        continue;
      }
    }

    var postSumSq = 0.0;
    var postSpeedSum = 0.0;
    var postCount = 0;
    var postHasGap = false;
    var prevPostT = -1.0;
    for (var k = peakI; k < n && tS[k] <= tPeak + 1.5 + stillWindowS; k++) {
      if (tS[k] >= tPeak + 1.5) {
        if (prevPostT >= 0.0 && (tS[k] - prevPostT) > 0.5) {
          postHasGap = true;
          break;
        }
        prevPostT = tS[k];
        postSumSq += gyroNorm[k] * gyroNorm[k];
        if (speedMps != null && k < speedMps.length) {
          postSpeedSum += speedMps[k];
        }
        postCount++;
      }
    }
    if (postHasGap || postCount < 10) {
      continue;
    }

    final postGyroRms = math.sqrt(postSumSq / postCount);
    var isStill = postGyroRms < 0.25;
    if (isStill && speedMps != null) {
      isStill = (postSpeedSum / postCount) < 1.8;
    }

    if (isStill) {
      var stillDur = tS.last - (tPeak + 1.5);
      for (var k = peakI; k < n; k++) {
        if (tS[k] >= tPeak + 1.5 && gyroNorm[k] > 0.6) {
          stillDur = math.max(stillWindowS, tS[k] - (tPeak + 1.5));
          break;
        }
      }

      var preSum = 0.0;
      var preCount = 0;
      for (var k = peakI; k >= 0 && tS[k] >= tPeak - 1.2; k--) {
        if (tS[k] < tPeak - 0.05) {
          preSum += vibMg[k];
          preCount++;
        }
      }
      final preVib = preCount > 0 ? preSum / preCount : 0.0;
      final cause = preVib >= 220.0
          ? 'Décrochage / broutement de carre avant impact'
          : 'Impact brutal / faute de carre soudaine';

      falls.add(
        FallEvent(
          fallIndex: falls.length + 1,
          tImpactS: tPeak,
          impactG: peakG,
          postStillS: stillDur,
          preVibMg: preVib,
          causeHint: cause,
        ),
      );
      lastFallT = tPeak;
    }
  }

  return falls;
}

/// Detects walking footsteps in ski boots via forward leg-swing pitch (`omega_Y < 0`)
/// paired with heel-strike impact (`||a|| >= 1.35 g`) grouped into rhythmic bouts.
WalkStepSummary detectWalkingSteps(
  List<double> tS,
  List<Vec3> accelBMps2,
  List<Vec3> gyroBRads, {
  List<double>? vibRmsMps2,
  List<double>? speedMps,
  List<bool>? walkMask,
  double maxWalkSpeedMps = 2.5,
  double minSwingPitchRads = 1.4,
  double minHeelStrikeG = 1.35,
  double minStrideS = 0.65,
  double maxStrideS = 2.8,
  int minBoutStrides = 2,
}) {
  final n = tS.length;
  if (n < 30) {
    return WalkStepSummary.empty;
  }

  final accG = [for (final a in accelBMps2) a.norm / SlopeProtocol.gravityMps2];
  final hasVib = vibRmsMps2 != null && vibRmsMps2.length == n;
  final vibG = hasVib
      ? [for (final v in vibRmsMps2) v / SlopeProtocol.gravityMps2]
      : null;

  final allowed = List<bool>.filled(n, true);
  if (walkMask != null && walkMask.length == n) {
    for (var i = 0; i < n; i++) {
      if (!walkMask[i]) allowed[i] = false;
    }
  }
  if (speedMps != null && speedMps.length == n) {
    for (var i = 0; i < n; i++) {
      if (speedMps[i] > maxWalkSpeedMps) allowed[i] = false;
    }
  }
  if (speedMps == null && walkMask == null && vibG != null) {
    final dts = <double>[for (var i = 1; i < n; i++) tS[i] - tS[i - 1]];
    final medDt = dts.isNotEmpty ? percentile(dts, 50.0) : 0.01;
    final win = math.max(5, (1.5 / math.max(medDt, 1e-4)).round());
    final csum = List<double>.filled(n + 1, 0.0);
    for (var i = 0; i < n; i++) {
      csum[i + 1] = csum[i] + vibG[i];
    }
    for (var i = 0; i < n; i++) {
      final idx1 = i + 1;
      final i0 = math.max(0, idx1 - win);
      if ((csum[idx1] - csum[i0]) / (idx1 - i0) >= 0.30) {
        allowed[i] = false;
      }
    }
  }

  final cands = <(
    int i0,
    int pk,
    int hsIdx,
    double tSw,
    double tHs,
    double swDps,
    double hsG
  )>[];
  var i = 0;
  while (i < n) {
    if (!allowed[i] || gyroBRads[i].y > -minSwingPitchRads) {
      i++;
      continue;
    }
    var j = i;
    while (j < n &&
        gyroBRads[j].y <= -0.5 * minSwingPitchRads &&
        (j == i || (tS[j] - tS[j - 1]) <= 0.15)) {
      j++;
    }
    final endIdx = math.min(j, n - 1);
    final swingDur = tS[endIdx] - tS[i];
    if (swingDur >= 0.08 && swingDur <= 0.70) {
      var pk = i;
      for (var k = i + 1; k <= endIdx; k++) {
        if (gyroBRads[k].y < gyroBRads[pk].y) {
          pk = k;
        }
      }
      final tPk = tS[pk];
      var swingOk = true;
      if (vibG != null) {
        final segV = [for (var k = i; k <= endIdx; k++) vibG[k]];
        if (percentile(segV, 50.0) > 0.08) {
          swingOk = false;
        }
      }
      if (swingOk) {
        var hsIdx = pk;
        var hsG = accG[pk];
        for (var k = pk + 1; k < n && tS[k] <= tPk + 0.55; k++) {
          if (accG[k] > hsG) {
            hsG = accG[k];
            hsIdx = k;
          }
        }
        if (hsG >= minHeelStrikeG) {
          if (cands.isEmpty || (tPk - cands.last.$4) >= minStrideS) {
            cands.add((
              i,
              pk,
              hsIdx,
              tPk,
              tS[hsIdx],
              radToDeg(gyroBRads[pk].y),
              hsG,
            ));
          }
        }
      }
    }
    i = math.max(j, i + 1);
  }

  if (cands.isEmpty) {
    return WalkStepSummary(
      stridesCount: 0,
      estimatedStepsCount: 0,
      walkDurationS: 0.0,
      meanCadenceSpm: 0.0,
      meanHeelStrikeG: 0.0,
      events: const [],
      walkMask: List<bool>.filled(n, false),
    );
  }

  final events = <WalkStepEvent>[];
  final detectedMask = List<bool>.filled(n, false);
  var walkDur = 0.0;
  final strideIntervals = <double>[];

  var k = 0;
  while (k < cands.length) {
    var m = k;
    while (
        m + 1 < cands.length && (cands[m + 1].$4 - cands[m].$4) <= maxStrideS) {
      m++;
    }
    final boutLen = m - k + 1;
    if (boutLen >= minBoutStrides) {
      walkDur += math.max(0.0, cands[m].$5 - cands[k].$4);
      final idx0 = cands[k].$1;
      final idx1 = math.min(n - 1, cands[m].$3);
      for (var u = idx0; u <= idx1; u++) {
        detectedMask[u] = true;
      }
      for (var p = k; p <= m; p++) {
        final c = cands[p];
        final sDur = p > k ? (c.$4 - cands[p - 1].$4) : 0.0;
        if (sDur > 0.0) {
          strideIntervals.add(sDur);
        }
        events.add(
          WalkStepEvent(
            strideIndex: events.length + 1,
            tSwingS: c.$4,
            tHeelStrikeS: c.$5,
            swingPitchDps: c.$6,
            heelStrikeG: c.$7,
            strideDurationS: sDur,
          ),
        );
      }
    }
    k = m + 1;
  }

  if (events.isEmpty) {
    return WalkStepSummary(
      stridesCount: 0,
      estimatedStepsCount: 0,
      walkDurationS: 0.0,
      meanCadenceSpm: 0.0,
      meanHeelStrikeG: 0.0,
      events: const [],
      walkMask: detectedMask,
    );
  }

  final medStride =
      strideIntervals.isNotEmpty ? percentile(strideIntervals, 50.0) : 1.4;
  final cadence = medStride > 1e-3 ? (2.0 * 60.0 / medStride) : 0.0;
  final meanHs =
      events.fold<double>(0.0, (s, e) => s + e.heelStrikeG) / events.length;

  return WalkStepSummary(
    stridesCount: events.length,
    estimatedStepsCount: events.length * 2,
    walkDurationS: walkDur,
    meanCadenceSpm: cadence,
    meanHeelStrikeG: meanHs,
    events: events,
    walkMask: detectedMask,
  );
}

/// Formats an elapsed timestamp in seconds into human-readable French duration
/// (e.g. `42s`, `5m 55s`, `1h 35m`) instead of raw `t=5748.3 s`.
String formatElapsedHuman(double seconds) {
  final totalS = math.max(0, seconds.round());
  final h = totalS ~/ 3600;
  final m = (totalS % 3600) ~/ 60;
  final s = totalS % 60;
  if (h > 0) {
    return m > 0 ? '${h}h ${m.toString().padLeft(2, '0')}m' : '${h}h';
  }
  if (m > 0) {
    return s > 0 ? '${m}m ${s.toString().padLeft(2, '0')}s' : '${m}m';
  }
  return '${s}s';
}

/// Formats an event time as real local clock time (`HH:mm`, e.g. `13:12`) when
/// [recordingStartLocal] is known, or as humanized elapsed time (`1h 35m`).
String formatEventTimestamp(
  double elapsedS, {
  DateTime? recordingStartLocal,
}) {
  if (recordingStartLocal != null) {
    final dt = recordingStartLocal.add(
      Duration(milliseconds: (math.max(0.0, elapsedS) * 1000.0).round()),
    );
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }
  return formatElapsedHuman(elapsedS);
}

/// Generates 2 to 4 prioritized actionable coaching tips (Coach Slope).
List<CoachTip> generateCoachTips(
  SessionSummary summary, {
  List<JumpEvent> jumps = const [],
  List<FallEvent> falls = const [],
  double? meanSlopeDeg,
  DateTime? recordingStartLocal,
}) {
  final tips = <CoachTip>[];
  final turns = summary.turns;

  final leftEdges = [
    for (final t in turns)
      if (t.direction == 'left') t.maxEdgeAngleDeg,
  ];
  final rightEdges = [
    for (final t in turns)
      if (t.direction == 'right') t.maxEdgeAngleDeg,
  ];
  if (leftEdges.isNotEmpty && rightEdges.isNotEmpty) {
    final ml = leftEdges.reduce((a, b) => a + b) / leftEdges.length;
    final mr = rightEdges.reduce((a, b) => a + b) / rightEdges.length;
    final diff = (ml - mr).abs();
    if (diff >= 5.0) {
      final weakSide = ml < mr ? 'gauche' : 'droite';
      tips.add(
        CoachTip(
          category: 'symmetry',
          severity: diff >= 9.0 ? 'high' : 'medium',
          title: 'Engagement plus faible à $weakSide',
          detail:
              'Ton angle de carre moyen est ${diff.toStringAsFixed(1)}° plus bas '
              'en virage à $weakSide (${math.min(ml, mr).toStringAsFixed(1)}° vs '
              '${math.max(ml, mr).toStringAsFixed(1)}°). Sur ta prochaine descente, '
              'cherche à rentrer plus tôt le genou intérieur côté $weakSide.',
          metricBadge: 'Δ ${diff.toStringAsFixed(1)}° G/D',
        ),
      );
    } else if (summary.symmetryScore >= 0.92) {
      tips.add(
        CoachTip(
          category: 'positive',
          severity: 'positive',
          title: 'Excellente symétrie Gauche / Droite',
          detail:
              'Tes appuis sont très équilibrés (${ml.toStringAsFixed(1)}° à gauche vs '
              '${mr.toStringAsFixed(1)}° à droite, symétrie '
              '${(summary.symmetryScore * 100).round()}%).',
          metricBadge: 'Sym. ${(summary.symmetryScore * 100).round()}%',
        ),
      );
    }
  }

  final carvePct = summary.meanCarvingIndex * 100.0;
  final slopeCtx = meanSlopeDeg != null
      ? ' sur cette pente moyenne de ${meanSlopeDeg.round()}°'
      : '';
  if (turns.isNotEmpty && carvePct < 55.0) {
    tips.add(
      CoachTip(
        category: 'carving',
        severity: 'high',
        title: 'Trop de dérapage en conduite de virage',
        detail:
            'Indice de carving moyen à ${carvePct.round()}%$slopeCtx : les vibrations '
            'latérales (50–190 Hz) montrent que les talons chassent en milieu de courbe. '
            'Essaie de garder le buste face à la pente et de laisser le ski boucler sur le rail.',
        metricBadge: 'Carving ${carvePct.round()}%',
      ),
    );
  } else if (turns.isNotEmpty && carvePct >= 80.0) {
    tips.add(
      CoachTip(
        category: 'positive',
        severity: 'positive',
        title: 'Conduite coupée très propre',
        detail: 'Indice de carving à ${carvePct.round()}% avec '
            '${summary.meanMaxEdgeDeg.toStringAsFixed(1)}° de prise de carre moyenne : '
            'tes skis tiennent parfaitement le rail sans brouter.',
        metricBadge: 'Carving ${carvePct.round()}%',
      ),
    );
  }

  if (turns.isNotEmpty) {
    final meanRate =
        turns.fold<double>(0, (s, t) => s + t.peakEdgeRateDegs) / turns.length;
    if (meanRate < 160.0) {
      tips.add(
        CoachTip(
          category: 'transition',
          severity: 'medium',
          title: 'Transition de carre un peu lente',
          detail:
              'Vitesse moyenne de basculement mesurée à ${meanRate.round()}°/s. '
              'Anticipe le changement de carre par les chevilles avant de passer la ligne de pente.',
          metricBadge: '${meanRate.round()}°/s',
        ),
      );
    }
  }

  if (jumps.isNotEmpty) {
    final bestJump = jumps.reduce((a, b) => a.airtimeS >= b.airtimeS ? a : b);
    final hardLandings = [
      for (final j in jumps)
        if (j.landingImpactG >= 5.0) j,
    ];
    if (hardLandings.isNotEmpty) {
      final worst = hardLandings.reduce(
        (a, b) => a.landingImpactG >= b.landingImpactG ? a : b,
      );
      tips.add(
        CoachTip(
          category: 'jumps',
          severity: 'medium',
          title: 'Réception lourde sur ${worst.trickLabel}',
          detail:
              'Pic de réception mesuré à ${worst.landingImpactG.toStringAsFixed(1)} g '
              '(airtime ${worst.airtimeS.toStringAsFixed(2)} s). Pense à amortir '
              'davantage en flexion chevilles/genoux dès le contact neige.',
          metricBadge: '${worst.landingImpactG.toStringAsFixed(1)} g',
        ),
      );
    } else {
      final nJumps = jumps.length;
      tips.add(
        CoachTip(
          category: 'jumps',
          severity: 'positive',
          title: nJumps == 1
              ? '1 saut posé proprement'
              : '$nJumps sauts posés proprement',
          detail: 'Meilleur saut : ${bestJump.trickLabel} — airtime '
              '${bestJump.airtimeS.toStringAsFixed(2)} s (hauteur '
              '~${bestJump.estHeightM.toStringAsFixed(2)} m, longueur '
              '~${bestJump.estLengthM.toStringAsFixed(1)} m).',
          metricBadge: bestJump.trickLabel,
        ),
      );
    }
  }

  if (falls.isNotEmpty) {
    final f0 = falls.first;
    final nFalls = falls.length;
    final when = formatEventTimestamp(
      f0.tImpactS,
      recordingStartLocal: recordingStartLocal,
    );
    tips.add(
      CoachTip(
        category: 'falls',
        severity: 'high',
        title: nFalls == 1 ? '1 chute détectée' : '$nFalls chutes détectées',
        detail: 'Impact max ${f0.impactG.toStringAsFixed(1)} g à '
            '$when (${f0.causeHint}). '
            'Vérifie l\'accroche des carres sur ce passage.',
        metricBadge: '${f0.impactG.toStringAsFixed(1)} g',
      ),
    );
  }

  return tips.take(4).toList();
}

/// Formats a ready-to-paste Strava activity description.
String formatStravaSummary(
  String title,
  SessionSummary summary, {
  List<JumpEvent> jumps = const [],
  List<FallEvent> falls = const [],
  WalkStepSummary? walkSteps,
  double? dropM,
  double? distKm,
}) {
  final extra = <String>['${summary.turns.length} virages'];
  if (distKm != null) {
    extra.add('${distKm.toStringAsFixed(1)} km');
  }
  if (dropM != null) {
    extra.add('D- ${dropM.round()} m');
  }
  if (jumps.isNotEmpty) {
    final best = jumps.reduce((a, b) => a.airtimeS >= b.airtimeS ? a : b);
    final nJumps = jumps.length;
    extra.add(
      '$nJumps ${nJumps > 1 ? 'sauts' : 'saut'} '
      '(max ${best.airtimeS.toStringAsFixed(2)}s · ${best.trickLabel})',
    );
  }
  if (falls.isNotEmpty) {
    final nFalls = falls.length;
    extra.add('$nFalls ${nFalls > 1 ? 'chutes' : 'chute'}');
  }
  if (walkSteps != null && walkSteps.estimatedStepsCount > 0) {
    extra.add('${walkSteps.estimatedStepsCount} pas');
  }

  return '⛷️ Analyse Slope — $title\n'
      '• Score Slope : ${summary.slopeScore.toStringAsFixed(1)} / 100 · '
      'Carre max moy. : ${summary.meanMaxEdgeDeg.toStringAsFixed(1)}° · '
      'Carving : ${(summary.meanCarvingIndex * 100).round()}% · '
      'Symétrie G/D : ${(summary.symmetryScore * 100).round()}%\n'
      '• ${extra.join(' · ')}';
}

/// Segments a watch GPS trace (`.fit` / `.gpx`) into individual ski runs & lifts.
(List<SkiRunSegment> runs, WatchDayStats stats) segmentWatchDay(
    GpsTrack track) {
  final t = track.tS;
  final n = t.length;
  if (n < 2) {
    return (
      const [],
      const WatchDayStats(
        totalRecordedS: 0,
        totalElapsedS: 0,
        skiTimeS: 0,
        liftTimeS: 0,
        idleTimeS: 0,
        totalDropM: 0,
        totalSkiDistKm: 0,
      ),
    );
  }

  final dt = List<double>.generate(n, (i) {
    final d = i == 0 ? 1.0 : t[i] - t[i - 1];
    return d <= 0.0 ? 1.0 : d;
  });
  final gapMask = [for (final d in dt) d > 5.0];

  final stepDist3d = List<double>.filled(n, 0.0);
  final vHorizRaw = List<double>.filled(n, 0.0);
  final vVertRaw = List<double>.filled(n, 0.0);
  for (var i = 1; i < n; i++) {
    if (gapMask[i]) {
      continue;
    }
    final dp = track.posEnuM[i] - track.posEnuM[i - 1];
    stepDist3d[i] = dp.norm;
    vHorizRaw[i] = math.sqrt(dp.x * dp.x + dp.y * dp.y) / dt[i];
    vVertRaw[i] = dp.z / dt[i];
  }

  final vHoriz = _smoothBox(vHorizRaw, 7);
  final vVert = _smoothBox(vVertRaw, 9);

  final isSki = List<bool>.generate(
    n,
    (i) => vVert[i] < -0.35 && vHoriz[i] > 2.2 && !gapMask[i],
  );
  final isLift = List<bool>.generate(
    n,
    (i) => vVert[i] > 0.30 && vHoriz[i] > 1.0 && !gapMask[i],
  );

  // Fill short flat transitions (< 8 s) inside a ski run.
  final skiFilled = List<bool>.from(isSki);
  var i = 0;
  while (i < n) {
    if (skiFilled[i]) {
      var j = i;
      while (j < n && skiFilled[j]) {
        j++;
      }
      var k = j;
      while (k < n &&
          !skiFilled[k] &&
          (t[k] - t[j - 1]) <= 8.0 &&
          !isLift[k] &&
          !gapMask[k]) {
        k++;
      }
      if (k < n && skiFilled[k] && (t[k] - t[j - 1]) <= 8.0) {
        for (var m = j; m < k; m++) {
          skiFilled[m] = true;
        }
      }
      i = j;
    } else {
      i++;
    }
  }

  final alt = track.altM ?? [for (final p in track.posEnuM) p.z];
  final hr = track.hrBpm;
  final spdNative = track.speedWatchMps;
  final runs = <SkiRunSegment>[];

  i = 0;
  while (i < n) {
    if (!skiFilled[i]) {
      i++;
      continue;
    }
    var j = i;
    while (j < n && skiFilled[j] && (j == i || !gapMask[j])) {
      j++;
    }
    final dur = t[j - 1] - t[i];
    final drop = alt[i] - alt[j - 1];
    if (dur >= 20.0 && drop >= 30.0) {
      final segT = t.sublist(i, j);
      final segPos = track.posEnuM.sublist(i, j);
      final normals = estimateSlopeNormalsFromGps(segT, segPos);
      final slopesDeg = [
        for (final nv in normals) radToDeg(math.acos(nv.z.clamp(-1.0, 1.0))),
      ];

      final segSpdKmh = <double>[];
      var segDist = 0.0;
      final segHr = <double>[];
      for (var k = i; k < j; k++) {
        if (k > i) {
          segDist += stepDist3d[k];
        }
        final sp = (spdNative != null && spdNative[k].isFinite)
            ? spdNative[k]
            : vHorizRaw[k];
        segSpdKmh.add(sp * 3.6);
        if (hr != null && hr[k].isFinite && hr[k] > 30) {
          segHr.add(hr[k]);
        }
      }

      runs.add(
        SkiRunSegment(
          runIndex: runs.length + 1,
          iStart: i,
          iEnd: j - 1,
          tStartS: t[i],
          durationS: dur,
          altStartM: alt[i],
          altEndM: alt[j - 1],
          verticalDropM: drop,
          distanceM: segDist,
          avgSpeedKmh: (segDist / math.max(dur, 1.0)) * 3.6,
          maxSpeedKmh: percentile(segSpdKmh, 99.0),
          meanSlopeDeg: slopesDeg.reduce((a, b) => a + b) / slopesDeg.length,
          p90SlopeDeg: percentile(slopesDeg, 90.0),
          avgHrBpm: segHr.isNotEmpty
              ? segHr.reduce((a, b) => a + b) / segHr.length
              : 0.0,
          maxHrBpm: segHr.isNotEmpty ? segHr.reduce(math.max) : 0.0,
        ),
      );
    }
    i = j;
  }

  var totalRec = 0.0;
  var skiTime = 0.0;
  var liftTime = 0.0;
  var idleTime = 0.0;
  for (var k = 0; k < n; k++) {
    final adt = gapMask[k] ? 0.0 : dt[k];
    totalRec += adt;
    if (skiFilled[k]) {
      skiTime += adt;
    } else if (isLift[k]) {
      liftTime += adt;
    } else {
      idleTime += adt;
    }
  }

  final totalDrop = runs.fold<double>(0, (s, r) => s + r.verticalDropM);
  final totalDistKm = runs.fold<double>(0, (s, r) => s + r.distanceM) / 1000.0;

  return (
    runs,
    WatchDayStats(
      totalRecordedS: totalRec,
      totalElapsedS: t.last - t.first,
      skiTimeS: skiTime,
      liftTimeS: liftTime,
      idleTimeS: idleTime,
      totalDropM: totalDrop,
      totalSkiDistKm: totalDistKm,
    ),
  );
}

/// Aligns `SLOPE-L` onto `SLOPE-R` clock via sync impacts or gyro cross-correlation.
(double offsetS, String method, double confidence) alignDualStreams(
  ImuStream left,
  ImuStream right, {
  double gridDtS = 0.01,
  double maxLagS = 10.0,
}) {
  final impL = detectSyncImpacts(left.tS, left.accelMps2, thresholdG: 4.5);
  final impR = detectSyncImpacts(right.tS, right.accelMps2, thresholdG: 4.5);
  if (impL.length >= 2 && impR.length >= 2) {
    final k = math.min(3, math.min(impL.length, impR.length));
    var maxDiff = 0.0;
    for (var i = 0; i < k - 1; i++) {
      final d = ((impL[i + 1] - impL[i]) - (impR[i + 1] - impR[i])).abs();
      maxDiff = math.max(maxDiff, d);
    }
    if (maxDiff < 0.08) {
      final diffs = [for (var i = 0; i < k; i++) impR[i] - impL[i]];
      return (percentile(diffs, 50.0), 'impacts', 0.99);
    }
  }

  final tL0 = left.tS.first;
  final tR0 = right.tS.first;
  final nL = math.max(10, ((left.tS.last - tL0) / gridDtS).floor() + 1);
  final nR = math.max(10, ((right.tS.last - tR0) / gridDtS).floor() + 1);
  final gridL = List<double>.generate(nL, (i) => i * gridDtS);
  final gridR = List<double>.generate(nR, (i) => i * gridDtS);

  final gL = linearInterp(
    gridL,
    [for (final t in left.tS) t - tL0],
    [for (final g in left.gyroRads) g.norm],
  );
  final gR = linearInterp(
    gridR,
    [for (final t in right.tS) t - tR0],
    [for (final g in right.gyroRads) g.norm],
  );

  final meanL = gL.reduce((a, b) => a + b) / gL.length;
  final meanR = gR.reduce((a, b) => a + b) / gR.length;
  for (var i = 0; i < gL.length; i++) {
    gL[i] -= meanL;
  }
  for (var i = 0; i < gR.length; i++) {
    gR[i] -= meanR;
  }

  final maxShift = math.min((maxLagS / gridDtS).round(), math.min(nL, nR) ~/ 2);
  final minOverlap = math.max(20, math.min(nL, nR) ~/ 3);
  var bestScore = -1.0;
  var bestLag = 0;

  for (var lag = -maxShift; lag <= maxShift; lag++) {
    final startR = math.max(0, lag);
    final endR = math.min(nR, lag + nL);
    final ov = endR - startR;
    if (ov < minOverlap) {
      continue;
    }
    final startL = startR - lag;
    var dot = 0.0;
    var nA = 0.0;
    var nB = 0.0;
    for (var k = 0; k < ov; k++) {
      final a = gL[startL + k];
      final b = gR[startR + k];
      dot += a * b;
      nA += a * a;
      nB += b * b;
    }
    final denom = math.sqrt(nA * nB);
    if (denom < 1e-6) {
      continue;
    }
    final score = dot / denom;
    if (score > bestScore) {
      bestScore = score;
      bestLag = lag;
    }
  }

  return ((tR0 - tL0) + bestLag * gridDtS, 'xcorr', bestScore.clamp(0.0, 1.0));
}

(List<double> edgeRad, List<Vec3> accB, List<Vec3> gyrB) _bootKinematics(
  ImuStream imu,
  GpsTrack? gps,
  double fallbackSlopeDeg,
) {
  final cal = calibrateSensorToBoot(imu.accelMps2, imu.gyroRads);
  final (accB, gyrB) = applyBootCalibration(imu.accelMps2, imu.gyroRads, cal);

  List<Vec3> normals;
  List<Quat> quats;
  if (gps != null && gps.length >= 2) {
    final nGps = estimateSlopeNormalsFromGps(gps.tS, gps.posEnuM);
    final nx = linearInterp(imu.tS, gps.tS, [for (final v in nGps) v.x]);
    final ny = linearInterp(imu.tS, gps.tS, [for (final v in nGps) v.y]);
    final nz = linearInterp(imu.tS, gps.tS, [for (final v in nGps) v.z]);
    normals = List<Vec3>.generate(
      imu.length,
      (i) => Vec3(nx[i], ny[i], nz[i]).normalized(),
    );
    quats = estimateAttitudeMahony(
      imu.tS,
      accB,
      gyrB,
      tGpsS: gps.tS,
      velGpsEnuMps: gps.velEnuMps,
    );
  } else {
    final nConst =
        slopeNormalFromAngles(degToRad(fallbackSlopeDeg), math.pi / 2);
    normals = List<Vec3>.filled(imu.length, nConst);
    quats = estimateAttitudeMahony(imu.tS, accB, gyrB);
  }

  final edgeRad = List<double>.generate(imu.length, (i) {
    final rot = quats[i].toRotMat();
    return computeEdgeAngle(rot.col0, rot.col2, normals[i]);
  });
  return (edgeRad, accB, gyrB);
}

/// Analyzes synchronized dual-boot streams (`SLOPE-L` + `SLOPE-R`) for Carv 2 metrics.
DualSessionSummary analyzeDualBoot(
  ImuStream left,
  ImuStream right, {
  GpsTrack? gps,
  double fallbackSlopeDeg = 15.0,
}) {
  final (offsetS, syncMethod, syncConf) = alignDualStreams(left, right);
  final leftAligned = left.withTimeOffset(offsetS);

  final (edgeR, accR, gyrR) = _bootKinematics(right, gps, fallbackSlopeDeg);
  final (edgeL, accL, gyrL) =
      _bootKinematics(leftAligned, gps, fallbackSlopeDeg);

  final summaryR = segmentTurnsAndScore(
    right.tS,
    edgeR,
    accR,
    right.vibRmsMps2,
  );
  final summaryL = segmentTurnsAndScore(
    leftAligned.tS,
    edgeL,
    accL,
    leftAligned.vibRmsMps2,
  );

  final tRef = right.tS;
  final edgeRDeg = [for (final r in edgeR) radToDeg(r)];
  final edgeLDeg = [
    for (final r in linearInterp(tRef, leftAligned.tS, edgeL)) radToDeg(r),
  ];
  final loadRG = [for (final a in accR) a.norm / SlopeProtocol.gravityMps2];
  final loadLG = linearInterp(
    tRef,
    leftAligned.tS,
    [for (final a in accL) a.norm / SlopeProtocol.gravityMps2],
  );
  final gzR = [for (final g in gyrR) g.z];
  final gzL = linearInterp(tRef, leftAligned.tS, [for (final g in gyrL) g.z]);

  final refTurns = summaryR.turns.length >= summaryL.turns.length
      ? summaryR.turns
      : summaryL.turns;
  final dualTurns = <DualTurnMetrics>[];

  for (final turn in refTurns) {
    final idx = <int>[
      for (var i = 0; i < tRef.length; i++)
        if (tRef[i] >= turn.tStartS && tRef[i] <= turn.tEndS) i,
    ];
    if (idx.length < 5) {
      continue;
    }

    final sign = turn.direction == 'right' ? 1.0 : -1.0;
    final thExt = <double>[];
    final thInt = <double>[];
    final lExt = <double>[];
    final lInt = <double>[];

    for (final i in idx) {
      final tr = sign * edgeRDeg[i];
      final tl = sign * edgeLDeg[i];
      if (turn.direction == 'right') {
        thExt.add(tl);
        thInt.add(tr);
        lExt.add(loadLG[i]);
        lInt.add(loadRG[i]);
      } else {
        thExt.add(tr);
        thInt.add(tl);
        lExt.add(loadRG[i]);
        lInt.add(loadLG[i]);
      }
    }

    final extMax = thExt.reduce(math.max);
    final intMax = thInt.reduce(math.max);
    if (extMax < 8.0) {
      continue;
    }

    var sumSq = 0.0;
    for (var k = 0; k < thExt.length; k++) {
      final d = thExt[k] - thInt[k];
      sumSq += d * d;
    }
    final rmsDiff = math.sqrt(sumSq / thExt.length);
    final edgeSimPct =
        (100.0 * (1.0 - rmsDiff / math.max(extMax, 15.0))).clamp(0.0, 100.0);
    final aFrameDeg = intMax - extMax;

    var cumYaw = 0.0;
    var maxDivRad = 0.0;
    for (var k = 0; k < idx.length - 1; k++) {
      final dtSeg = tRef[idx[k + 1]] - tRef[idx[k]];
      final d0 = gzL[idx[k]] - gzR[idx[k]];
      final d1 = gzL[idx[k + 1]] - gzR[idx[k + 1]];
      cumYaw += 0.5 * (d0 + d1) * dtSeg;
      maxDivRad = math.max(maxDivRad, cumYaw.abs());
    }
    final parallelPct =
        (100.0 * (1.0 - radToDeg(maxDivRad) / 20.0)).clamp(0.0, 100.0);

    var sumExt = 0.0;
    var sumInt = 0.0;
    var apexN = 0;
    for (var k = 0; k < thExt.length; k++) {
      if (thExt[k] >= 0.5 * extMax) {
        sumExt += lExt[k];
        sumInt += lInt[k];
        apexN++;
      }
    }
    if (apexN == 0) {
      sumExt = lExt.reduce((a, b) => a + b);
      sumInt = lInt.reduce((a, b) => a + b);
      apexN = lExt.length;
    }
    final meanExt = sumExt / apexN;
    final meanInt = sumInt / apexN;
    final outBalPct =
        (100.0 * meanExt / math.max(meanExt + meanInt, 1e-3)).clamp(0.0, 100.0);

    var firstHalfIdx = -1;
    for (var k = 0; k < thExt.length; k++) {
      if (thExt[k] >= 0.5 * extMax) {
        firstHalfIdx = k;
        break;
      }
    }
    final fracHalf = firstHalfIdx >= 0
        ? firstHalfIdx / math.max(1.0, (idx.length - 1).toDouble())
        : 0.5;
    final earlyPct = (100.0 * (0.65 - fracHalf) / 0.45).clamp(0.0, 100.0);

    dualTurns.add(
      DualTurnMetrics(
        turnIndex: turn.turnIndex,
        direction: turn.direction,
        outsideEdgeMaxDeg: extMax,
        insideEdgeMaxDeg: intMax,
        edgeSimilarityPct: edgeSimPct,
        aFrameDeg: aFrameDeg,
        parallelScorePct: parallelPct,
        outsideSkiBalancePct: outBalPct,
        earlyEdgingPct: earlyPct,
      ),
    );
  }

  double avgOf(double Function(DualTurnMetrics t) fn) => dualTurns.isEmpty
      ? 0.0
      : dualTurns.fold<double>(0, (s, t) => s + fn(t)) / dualTurns.length;

  return DualSessionSummary(
    offsetLToRS: offsetS,
    syncMethod: syncMethod,
    syncConfidence: syncConf,
    summaryR: summaryR,
    summaryL: summaryL,
    dualTurns: dualTurns,
    meanEdgeSimilarityPct: avgOf((t) => t.edgeSimilarityPct),
    meanParallelScorePct: avgOf((t) => t.parallelScorePct),
    meanOutsideBalancePct: avgOf((t) => t.outsideSkiBalancePct),
    meanEarlyEdgingPct: avgOf((t) => t.earlyEdgingPct),
    meanAFrameDeg: avgOf((t) => t.aFrameDeg),
  );
}

// =============================================================================
// Moteur de diagnostic Ski de Piste — Parité Python (`docs/model.md` § 8)
// =============================================================================

double _sigmoid(double x) {
  final clamped = x.clamp(-30.0, 30.0);
  return 1.0 / (1.0 + math.exp(-clamped));
}

/// Data quality factors in [0, 1] gating Piste diagnostics (`docs/model.md` § 8.1).
class DataQuality {
  const DataQuality({
    this.gpsQuality = 1.0,
    this.slopeQuality = 1.0,
    this.syncQuality = 1.0,
    this.turnCountQuality = 1.0,
  });

  final double gpsQuality;
  final double slopeQuality;
  final double syncQuality;
  final double turnCountQuality;

  double get overall =>
      (gpsQuality * slopeQuality * turnCountQuality).clamp(0.0, 1.0);

  double get dualOverall => (overall * syncQuality).clamp(0.0, 1.0);
}

/// Personal skier baseline for multi-day relative progression tracking.
class SkierBaseline {
  const SkierBaseline({
    this.skidRatioClean = 1.0,
    this.foreAftPitchMeanDeg = 0.0,
    this.foreAftPitchStdDeg = 3.0,
    this.loadJerkBaselineGs = 2.5,
  });

  final double skidRatioClean;
  final double foreAftPitchMeanDeg;
  final double foreAftPitchStdDeg;
  final double loadJerkBaselineGs;
}

/// Single prioritized technical focus with external cue, run numbers, and drill.
class PisteFocusFeedback {
  const PisteFocusFeedback({
    required this.ruleId,
    required this.priority,
    required this.title,
    required this.message,
    required this.drill,
    required this.affectedTurns,
    required this.totalTurns,
  });

  final String ruleId;
  final double priority;
  final String title;
  final String message;
  final String drill;
  final int affectedTurns;
  final int totalTurns;
}

/// Single highlighted strength of the run.
class PisteStrengthFeedback {
  const PisteStrengthFeedback({
    required this.category,
    required this.title,
    required this.message,
  });

  final String category;
  final String title;
  final String message;
}

/// Complete Piste diagnostic output (at most 1 focus + 1 strength).
class PisteDiagnostic {
  const PisteDiagnostic({
    required this.declaredLevel,
    required this.estimatedLevel,
    required this.quality,
    this.focus,
    this.strength,
    this.suppressedReason,
  });

  final int declaredLevel;
  final int estimatedLevel;
  final DataQuality quality;
  final PisteFocusFeedback? focus;
  final PisteStrengthFeedback? strength;
  final String? suppressedReason;
}

/// Computes `DataQuality` for a Piste run (`< 6` turns degrades rapidly toward 0).
DataQuality computePisteQuality(
  int nTurns, {
  double gpsQuality = 1.0,
  String slopeSource = 'gps_regression',
  double? syncConfidence,
}) {
  final slopeQ = switch (slopeSource) {
    'dem' => 1.0,
    'gps_regression' => 0.75,
    'fallback' => 0.35,
    _ => 0.5,
  };
  final turnQ = nTurns < 4 ? 0.0 : (nTurns < 6 ? 0.45 : 1.0);
  final syncQ = syncConfidence == null ? 1.0 : syncConfidence.clamp(0.0, 1.0);
  return DataQuality(
    gpsQuality: gpsQuality.clamp(0.0, 1.0),
    slopeQuality: slopeQ,
    syncQuality: syncQ,
    turnCountQuality: turnQ,
  );
}

/// Auto-adjusts declared level (1..4) by at most ±1 step from run telemetry.
int estimateSkierLevel(List<TurnMetrics> turns, {int declaredLevel = 2}) {
  final clamped = declaredLevel.clamp(1, 4);
  if (turns.length < 4) {
    return clamped;
  }
  final medEdge = percentile(
    [for (final t in turns) t.maxEdgeAngleDeg],
    50.0,
  );
  final medCarve = percentile(
    [for (final t in turns) t.carvingIndex],
    50.0,
  );

  int obs;
  if (medEdge < 22.0 || medCarve < 0.35) {
    obs = 1;
  } else if (medEdge < 36.0 || medCarve < 0.58) {
    obs = 2;
  } else if (medEdge < 50.0 || medCarve < 0.78) {
    obs = 3;
  } else {
    obs = 4;
  }
  if (obs > clamped) return math.min(4, clamped + 1);
  if (obs < clamped) return math.max(1, clamped - 1);
  return clamped;
}

const Map<String, Map<int, double>> _pisteLevelWeights = {
  'derapage': {1: 0.0, 2: 0.6, 3: 1.0, 4: 1.0},
  'engagement_tardif': {1: 0.0, 2: 0.6, 3: 1.0, 4: 1.0},
  'ski_int_plat': {1: 0.0, 2: 0.4, 3: 0.8, 4: 1.0},
  'transition_lente': {1: 0.7, 2: 0.6, 3: 0.8, 4: 1.0},
  'position_reculee': {1: 1.0, 2: 0.9, 3: 0.8, 4: 0.7},
  'charge_saccadee': {1: 0.5, 2: 0.7, 3: 0.8, 4: 0.9},
  'asymetrie': {1: 0.6, 2: 0.7, 3: 0.8, 4: 0.9},
};

const Map<String, double> _pisteCorrectability = {
  'derapage': 0.85,
  'engagement_tardif': 0.90,
  'ski_int_plat': 0.80,
  'transition_lente': 0.95,
  'position_reculee': 1.00,
  'charge_saccadee': 0.75,
  'asymetrie': 0.85,
};

/// Runs the Piste rule-based diagnostic engine (`docs/model.md` § 8).
/// Emits at most 1 prioritized focus + 1 strength, or stays silent if `quality.overall` is low.
PisteDiagnostic diagnosePisteRun(
  SessionSummary summary, {
  List<DualTurnMetrics> dualTurns = const [],
  int declaredLevel = 2,
  DataQuality? quality,
  SkierBaseline baseline = const SkierBaseline(),
  double minActivationPriority = 0.12,
  double minQualityToSpeak = 0.35,
}) {
  final turns = summary.turns;
  final nTurns = turns.length;
  final estLevel = estimateSkierLevel(turns, declaredLevel: declaredLevel);
  final q = quality ?? computePisteQuality(nTurns);

  if (q.overall < minQualityToSpeak || nTurns < 4) {
    return PisteDiagnostic(
      declaredLevel: declaredLevel,
      estimatedLevel: estLevel,
      quality: q,
      suppressedReason:
          'Qualité de données insuffisante (Q=${q.overall.toStringAsFixed(2)}, $nTurns virages).',
    );
  }

  final dualByIdx = <int, DualTurnMetrics>{
    for (final dt in dualTurns) dt.turnIndex: dt,
  };

  String? bestId;
  var bestPrio = -1.0;
  var bestAffected = 0;
  var bestTotal = nTurns;

  void evalRule(String ruleId, List<double> sevs, double ruleQ) {
    if (sevs.isEmpty || ruleQ <= 0.0) return;
    final wLvl = _pisteLevelWeights[ruleId]?[estLevel] ?? 0.0;
    if (wLvl <= 0.0) return;
    final medS = percentile(sevs, 50.0);
    final affected = sevs.where((s) => s > 0.5).length;
    final pers = affected / sevs.length;
    final corr = _pisteCorrectability[ruleId] ?? 0.8;
    final prio = medS * pers * wLvl * corr * ruleQ;
    if (prio > bestPrio) {
      bestPrio = prio;
      bestId = ruleId;
      bestAffected = affected;
      bestTotal = sevs.length;
    }
  }

  // 1. Dérapage
  evalRule(
    'derapage',
    [
      for (final t in turns)
        t.skidRatio != null
            ? _sigmoid(4.0 * (t.skidRatio! - 1.3 * baseline.skidRatioClean))
            : _sigmoid(8.0 * ((1.0 - t.carvingIndex) - 0.45)),
    ],
    q.overall,
  );

  // 2. Engagement tardif
  evalRule(
    'engagement_tardif',
    [
      for (final t in turns)
        if (t.tEngageRel != null) _sigmoid(10.0 * (t.tEngageRel! - 0.05)),
    ],
    q.overall * q.gpsQuality,
  );

  // 3. Ski intérieur à plat (bi-capteurs)
  evalRule(
    'ski_int_plat',
    [
      for (final t in turns)
        if (dualByIdx.containsKey(t.turnIndex))
          _sigmoid(
            0.3 *
                ((dualByIdx[t.turnIndex]!.outsideEdgeMaxDeg -
                            dualByIdx[t.turnIndex]!.insideEdgeMaxDeg)
                        .abs() -
                    15.0),
          ),
    ],
    q.dualOverall,
  );

  // 4. Transition lente
  if (turns.length > 1) {
    evalRule(
      'transition_lente',
      [
        for (var i = 1; i < turns.length; i++)
          _sigmoid(10.0 * (turns[i].tFlatS - 0.30))
      ],
      q.overall,
    );
  }

  // 5. Position reculée
  final stdP = math.max(baseline.foreAftPitchStdDeg, 1.0);
  evalRule(
    'position_reculee',
    [
      for (final t in turns)
        if (t.foreAftPitchDeg != null)
          _sigmoid(
            2.5 *
                (((baseline.foreAftPitchMeanDeg - t.foreAftPitchDeg!) / stdP) -
                    1.5),
          ),
    ],
    q.overall,
  );

  // 6. Charge saccadée
  evalRule(
    'charge_saccadee',
    [
      for (final t in turns)
        if (t.loadJerkRmsGs > 0)
          _sigmoid(
            2.5 *
                ((t.loadJerkRmsGs /
                        math.max(baseline.loadJerkBaselineGs, 0.5)) -
                    1.5),
          ),
    ],
    q.overall,
  );

  // 7. Asymétrie G/D
  if (summary.symmetryScore < 0.99) {
    final asymSev = _sigmoid(18.0 * (0.85 - summary.symmetryScore));
    final wLvl = _pisteLevelWeights['asymetrie']?[estLevel] ?? 0.0;
    final pers = asymSev > 0.5 ? 1.0 : 0.0;
    final prio = asymSev *
        pers *
        wLvl *
        (_pisteCorrectability['asymetrie'] ?? 0.85) *
        q.overall;
    if (prio > bestPrio) {
      bestPrio = prio;
      bestId = 'asymetrie';
      bestAffected = pers > 0 ? nTurns : 0;
      bestTotal = nTurns;
    }
  }

  PisteFocusFeedback? focus;
  if (bestId != null && bestPrio >= minActivationPriority) {
    focus = _buildPisteFocus(
      bestId!,
      bestPrio,
      bestAffected,
      bestTotal,
      summary,
    );
  }

  PisteStrengthFeedback? strength;
  if (estLevel >= 2 && summary.meanCarvingIndex >= 0.78) {
    strength = PisteStrengthFeedback(
      category: 'carving',
      title: 'Conduite coupée propre',
      message:
          'Tes skis tiennent bien le rail (carving ${(summary.meanCarvingIndex * 100).round()}%, angle moyen ${summary.meanMaxEdgeDeg.toStringAsFixed(1)}°).',
    );
  } else if (summary.symmetryScore >= 0.88) {
    strength = PisteStrengthFeedback(
      category: 'symmetry',
      title: 'Bonne symétrie Gauche / Droite',
      message:
          'Tes courbes sont équilibrées entre gauche et droite (symétrie ${(summary.symmetryScore * 100).round()}%).',
    );
  } else if (summary.rhythmScore >= 0.82) {
    strength = PisteStrengthFeedback(
      category: 'rhythm',
      title: 'Rythme régulier',
      message:
          'Enchaînement fluide sur tes $nTurns virages (rythme ${(summary.rhythmScore * 100).round()}%).',
    );
  }

  return PisteDiagnostic(
    declaredLevel: declaredLevel,
    estimatedLevel: estLevel,
    quality: q,
    focus: focus,
    strength: strength,
  );
}

PisteFocusFeedback _buildPisteFocus(
  String ruleId,
  double priority,
  int k,
  int n,
  SessionSummary summary,
) {
  final total = summary.turns.length;
  final scopeLabel = (total > 0 && n < total)
      ? '$n virages mesurés (sur $total)'
      : '$n virages';
  return switch (ruleId) {
    'engagement_tardif' => PisteFocusFeedback(
        ruleId: ruleId,
        priority: priority,
        title: 'Engagement de carre tardif',
        message:
            'Sur $scopeLabel, $k engagent la carre après la ligne de pente. Essaie de basculer plus tôt, dès que les spatules pointent vers le bas.',
        drill:
            'Virages en C sur piste bleue en cherchant la prise de carre avant la ligne de pente.',
        affectedTurns: k,
        totalTurns: n,
      ),
    'derapage' => PisteFocusFeedback(
        ruleId: ruleId,
        priority: priority,
        title: 'Conduite dérapée',
        message:
            'Sur $scopeLabel, $k montrent un dérapage marqué (carving ${(summary.meanCarvingIndex * 100).round()}%). Cherche à dessiner deux rails fins dans la neige.',
        drill:
            'Virages longs sur pente douce en écoutant la glisse : zéro bruit de raclement.',
        affectedTurns: k,
        totalTurns: n,
      ),
    'ski_int_plat' => PisteFocusFeedback(
        ruleId: ruleId,
        priority: priority,
        title: 'Ski intérieur laissé à plat',
        message:
            'Sur $scopeLabel, $k montrent un ski intérieur trop plat. Laisse le genou et le pied intérieurs rentrer vers l\'intérieur du virage.',
        drill:
            'Virages moyens en cherchant à sentir le petit orteil du pied intérieur mordre la neige.',
        affectedTurns: k,
        totalTurns: n,
      ),
    'transition_lente' => PisteFocusFeedback(
        ruleId: ruleId,
        priority: priority,
        title: 'Transition lente entre virages',
        message:
            'Sur $n transitions, $k marquent un plateau skis à plat. Enchaîne d\'une courbe à l\'autre sans temps mort.',
        drill:
            'Virages rythmés sur piste bleue en comptant « 1-2, 1-2 » sans pause à plat.',
        affectedTurns: k,
        totalTurns: n,
      ),
    'position_reculee' => PisteFocusFeedback(
        ruleId: ruleId,
        priority: priority,
        title: 'Position légèrement reculée',
        message:
            'Sur $scopeLabel, $k montrent un appui en arrière à l\'apex. Garde le contact des tibias contre la languette.',
        drill:
            'Virages sur pente douce mains devant soi, contact tibia-languette constant.',
        affectedTurns: k,
        totalTurns: n,
      ),
    'charge_saccadee' => PisteFocusFeedback(
        ruleId: ruleId,
        priority: priority,
        title: 'Mise en pression saccadée',
        message:
            'Sur $scopeLabel, $k présentent une montée de charge brusque. Construis la pression progressivement jusqu\'au bas du C.',
        drill:
            'Grands virages arrondis avec pression fluide et progressive jusqu\'à l\'apex.',
        affectedTurns: k,
        totalTurns: n,
      ),
    _ => PisteFocusFeedback(
        ruleId: 'asymetrie',
        priority: priority,
        title: 'Asymétrie Gauche / Droite',
        message:
            'Symétrie G/D à ${(summary.symmetryScore * 100).round()}%. Cherche à dessiner exactement la même forme de C des deux côtés.',
        drill:
            'Concentre-toi sur la finition de ton côté le plus faible sur la prochaine descente.',
        affectedTurns: k,
        totalTurns: n,
      ),
  };
}

/// Real-time audio coaching gate (`docs/model.md` § 8.5):
/// at most 1 cue per 30 s, only when a defect persists on >= 4 consecutive turns with good quality.
bool shouldEmitLiveAudioCue(
  List<double> recentSeverities,
  double secondsSinceLastCue,
  double qualityOverall, {
  double minIntervalS = 30.0,
  int minConsecutiveTurns = 4,
  double minQuality = 0.65,
}) {
  if (secondsSinceLastCue < minIntervalS || qualityOverall < minQuality) {
    return false;
  }
  if (recentSeverities.length < minConsecutiveTurns) {
    return false;
  }
  final start = recentSeverities.length - minConsecutiveTurns;
  for (var i = start; i < recentSeverities.length; i++) {
    if (recentSeverities[i] <= 0.5) {
      return false;
    }
  }
  return true;
}
