import 'dart:math' as math;

import 'package:slope_mobile/core/dsp/calibration.dart';
import 'package:slope_mobile/core/dsp/geometry.dart';
import 'package:slope_mobile/core/dsp/mahony_filter.dart';
import 'package:slope_mobile/core/formats/gps_formats.dart';
import 'package:slope_mobile/core/math/vec3.dart';
import 'package:slope_mobile/core/protocol/slope_protocol.dart';

/// Macroscopic activity state during a ski session.
enum ActivityState { idle, walk, lift, skiing }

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

  String get sideFr => direction == 'right' ? 'Droite' : 'Gauche';
}

/// Aggregated technical summary of a ski run.
class SessionSummary {
  const SessionSummary({
    required this.turns,
    required this.meanMaxEdgeDeg,
    required this.meanCarvingIndex,
    required this.symmetryScore,
    required this.rhythmScore,
    required this.slopeScore,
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
}

/// Detected jump and 3D freestyle trick classification.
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

  final dts = <double>[for (var i = 1; i < n; i++) tS[i] - tS[i - 1]];
  final medDt = dts.isNotEmpty ? percentile(dts, 50.0) : 0.01;
  final win = math.max(1, (windowS / math.max(medDt, 1e-4)).round());

  final csum = List<double>.filled(n + 1, 0.0);
  for (var i = 0; i < n; i++) {
    csum[i + 1] = csum[i] + gyroBRads[i].normSquared;
  }

  final omegaRms = List<double>.generate(n, (i) {
    final idx1 = i + 1;
    final i0 = math.max(0, idx1 - win);
    return math.sqrt((csum[idx1] - csum[i0]) / (idx1 - i0));
  });

  List<double> vHoriz;
  List<double> vu;
  if (tGpsS != null && velGpsEnuMps != null && tGpsS.length >= 2) {
    final ve = linearInterp(tS, tGpsS, [for (final v in velGpsEnuMps) v.x]);
    final vn = linearInterp(tS, tGpsS, [for (final v in velGpsEnuMps) v.y]);
    vu = linearInterp(tS, tGpsS, [for (final v in velGpsEnuMps) v.z]);
    vHoriz = List<double>.generate(
      n,
      (i) => math.sqrt(ve[i] * ve[i] + vn[i] * vn[i]),
    );
  } else {
    vHoriz = [for (final w in omegaRms) w > 0.15 ? 8.0 : 0.0];
    vu = [for (final w in omegaRms) w > 0.15 ? -2.0 : 0.0];
  }

  return List<ActivityState>.generate(n, (i) {
    if (omegaRms[i] < 0.08 && vHoriz[i] < 0.8) {
      return ActivityState.idle;
    }
    if (vu[i] > 0.4 &&
        vHoriz[i] >= 1.5 &&
        vHoriz[i] <= 7.5 &&
        omegaRms[i] < 0.25) {
      return ActivityState.lift;
    }
    if (vHoriz[i] < 2.2 && vu[i].abs() < 0.4) {
      return ActivityState.walk;
    }
    return ActivityState.skiing;
  });
}

/// Segments ski turns with hysteresis (+/-5°, >=0.35s, >=12°) and computes Slope Score.
SessionSummary segmentTurnsAndScore(
  List<double> tS,
  List<double> edgeAngleRad,
  List<Vec3> accelBMps2,
  List<double> vibRmsMps2, {
  List<bool>? activeMask,
  double hysteresisDeg = 5.0,
  double minTurnDurationS = 0.35,
  double minPeakEdgeDeg = 12.0,
  double carvingGamma = 0.22,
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
  for (final (i0, i1, sign) in rawSegments) {
    final dur = tS[i1] - tS[i0];
    if (dur < minTurnDurationS || i1 <= i0 + 3) {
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
    var apexCount = 0;
    for (var k = i0; k <= i1; k++) {
      if (sign * thetaDeg[k] >= 0.5 * maxEdge) {
        sumLoad += accelG[k];
        sumVib += vibG[k];
        apexCount++;
      }
    }
    if (apexCount == 0) {
      sumLoad = accelG[iApex];
      sumVib = vibG[iApex];
      apexCount = 1;
    }
    final meanLoad = sumLoad / apexCount;
    final meanVib = sumVib / apexCount;

    final ratio = meanVib / math.max(1e-3, carvingGamma * meanLoad);
    final carveIdx = (1.0 - ratio).clamp(0.0, 1.0);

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
  if (turns.length >= 2) {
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

  final sAngle = (meanEdge / 60.0).clamp(0.0, 1.0);
  final slopeScore = 100.0 *
      (0.30 * sAngle + 0.30 * meanCarve + 0.20 * rhythm + 0.20 * symmetry);

  return SessionSummary(
    turns: turns,
    meanMaxEdgeDeg: meanEdge,
    meanCarvingIndex: meanCarve,
    symmetryScore: symmetry,
    rhythmScore: rhythm,
    slopeScore: slopeScore,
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

/// Detects jumps via micro-gravity (`||a|| < 0.35 g`) and integrates airborne rotations.
List<JumpEvent> detectJumpsAndTricks(
  List<double> tS,
  List<Vec3> accelBMps2,
  List<Vec3> gyroBRads, {
  List<double>? speedMps,
  double freefallThresholdG = 0.35,
  double minAirtimeS = 0.25,
  double minLandingG = 1.6,
}) {
  final n = tS.length;
  if (n < 20) {
    return const [];
  }

  final accG = [for (final a in accelBMps2) a.norm / SlopeProtocol.gravityMps2];
  final jumps = <JumpEvent>[];
  var i = 0;

  while (i < n) {
    if (accG[i] >= freefallThresholdG) {
      i++;
      continue;
    }
    var j = i;
    while (j < n && accG[j] < freefallThresholdG) {
      j++;
    }

    final t0 = tS[i];
    final t1 = tS[math.min(j, n - 1)];
    final airtime = t1 - t0;

    if (airtime >= minAirtimeS) {
      var landingG = 0.0;
      for (var k = j; k < n && tS[k] <= t1 + 0.35; k++) {
        landingG = math.max(landingG, accG[k]);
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
          ),
        );
      }
    }
    i = j;
  }

  return jumps;
}

/// Detects telemetry fall events (impact >= 6g followed by >= 3s stillness).
List<FallEvent> detectFalls(
  List<double> tS,
  List<Vec3> accelBMps2,
  List<Vec3> gyroBRads, {
  List<double>? vibRmsMps2,
  List<double>? speedMps,
  double impactThresholdG = 6.0,
  double stillWindowS = 3.0,
  double cooldownS = 8.0,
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

    var postSumSq = 0.0;
    var postSpeedSum = 0.0;
    var postCount = 0;
    for (var k = peakI; k < n && tS[k] <= tPeak + 1.5 + stillWindowS; k++) {
      if (tS[k] >= tPeak + 1.5) {
        postSumSq += gyroNorm[k] * gyroNorm[k];
        if (speedMps != null && k < speedMps.length) {
          postSpeedSum += speedMps[k];
        }
        postCount++;
      }
    }
    if (postCount < 10) {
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

/// Generates 2 to 4 prioritized actionable coaching tips (Coach Slope).
List<CoachTip> generateCoachTips(
  SessionSummary summary, {
  List<JumpEvent> jumps = const [],
  List<FallEvent> falls = const [],
  double? meanSlopeDeg,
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
      tips.add(
        CoachTip(
          category: 'jumps',
          severity: 'positive',
          title: '${jumps.length} saut(s) posé(s) proprement',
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
    tips.add(
      CoachTip(
        category: 'falls',
        severity: 'high',
        title: '${falls.length} chute(s) détectée(s)',
        detail: 'Impact max ${f0.impactG.toStringAsFixed(1)} g à '
            't=${f0.tImpactS.toStringAsFixed(1)} s (${f0.causeHint}). '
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
    extra.add(
      '${jumps.length} saut(s) (max ${best.airtimeS.toStringAsFixed(2)}s · '
      '${best.trickLabel})',
    );
  }
  if (falls.isNotEmpty) {
    extra.add('${falls.length} chute(s)');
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
