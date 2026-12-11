/// Post-session multi-discipline biomechanical insights (`docs/model.md` § 9).
///
/// Mirrors `python/src/slope/disciplines/{freeride,freestyle,rando,nordic}.py`
/// so [SessionDetailScreen] can adapt its cards instantaneously when a session
/// is viewed or recategorized into any of the 6 [SkiDiscipline]s.
library;

import 'dart:math' as math;

import 'package:slope_mobile/core/dsp/metrics.dart';
import 'package:slope_mobile/core/formats/gps_formats.dart';
import 'package:slope_mobile/core/math/vec3.dart';
import 'package:slope_mobile/core/protocol/slope_protocol.dart';

/// Descriptive control-oriented summary for Freeride / Off-Piste (`model.md` § 9.1).
class FreerideInsights {
  const FreerideInsights({
    required this.snowProxyLabel,
    required this.turnRhythmCv,
    required this.straightLinePct,
    required this.pitchOscillationDeg,
    required this.jumpTurnsCount,
    required this.dropsCount,
    required this.fallsCount,
  });

  final String
      snowProxyLabel; // 'Poudreuse' | 'Variable' | 'Neige dure' | 'Indéterminée'
  final double turnRhythmCv;
  final double straightLinePct;
  final double pitchOscillationDeg;
  final int jumpTurnsCount;
  final int dropsCount;
  final int fallsCount;

  String get rhythmLabel => turnRhythmCv <= 0.001
      ? '--'
      : turnRhythmCv < 0.18
          ? 'Fluide'
          : turnRhythmCv < 0.32
              ? 'Régulier'
              : 'Haché';
}

/// Descriptive park/freestyle summary (`model.md` § 9.2).
class FreestyleInsights {
  const FreestyleInsights({
    required this.jumpsCount,
    required this.maxAirtimeS,
    required this.estMaxHeightM,
    required this.completedRotationsPct,
    required this.highImpactCount,
    required this.saturated16gCount,
    required this.repeatedHighImpactWarning,
    this.mogulContactPct,
  });

  final int jumpsCount;
  final double maxAirtimeS;
  final double estMaxHeightM;
  final double completedRotationsPct;
  final int highImpactCount;
  final int saturated16gCount;
  final bool repeatedHighImpactWarning;
  final double? mogulContactPct;
}

/// Ski touring ascent & descent summary (`model.md` § 9.3).
class RandoInsights {
  const RandoInsights({
    required this.elevationGainM,
    required this.verticalDropM,
    required this.distanceKm,
    required this.meanVamMph,
    required this.kickTurnsCount,
    required this.stopDurationS,
    this.durationS = 0.0,
    this.hasGps = false,
    this.hasBaro = false,
    this.cadenceSpm,
  });

  final double elevationGainM;
  final double verticalDropM;
  final double distanceKm;
  final double meanVamMph;
  final int kickTurnsCount;
  final double stopDurationS;
  final double durationS;
  final bool hasGps;
  final bool hasBaro;
  final double? cadenceSpm;
}

/// Cross-country Classic & Skating summary (`model.md` § 9.4–9.5).
class NordicInsights {
  const NordicInsights({
    required this.distanceKm,
    required this.elevationGainM,
    required this.slipCount,
    this.durationS = 0.0,
    this.hasGps = false,
    this.avgPaceMinPerKm,
    this.cadenceCpm,
    this.cycleLengthM,
    this.glideRatioPct,
    this.kickZuptPct,
    this.flatGlidePct,
    this.meanPushEdgeDeg,
  });

  final double distanceKm;
  final double elevationGainM;
  final int slipCount;
  final double durationS;
  final bool hasGps;
  final double? avgPaceMinPerKm;
  final double? cadenceCpm;
  final double? cycleLengthM;
  final double? glideRatioPct;
  final double? kickZuptPct;
  final double? flatGlidePct;
  final double? meanPushEdgeDeg;

  String get formattedPace {
    final p = avgPaceMinPerKm;
    if (p == null || !p.isFinite || p <= 0 || p > 30) {
      return '--:--';
    }
    final mins = p.floor();
    final secs = ((p - mins) * 60.0).round().clamp(0, 59);
    return '$mins:${secs.toString().padLeft(2, '0')}';
  }
}

/// Bundle attached to [AnalysisReport] enabling instant discipline switching in UI.
class DisciplineInsightsBundle {
  const DisciplineInsightsBundle({
    this.freeride,
    this.freestyle,
    this.rando,
    this.nordic,
  });

  final FreerideInsights? freeride;
  final FreestyleInsights? freestyle;
  final RandoInsights? rando;
  final NordicInsights? nordic;
}

/// Computes multi-discipline post-session insights from IMU + optional GPS/Baro.
DisciplineInsightsBundle computeDisciplineInsights({
  required List<double> tRelS,
  required List<Vec3> accelBMps2,
  required List<Vec3> gyroBRads,
  required List<double> vibRmsMps2,
  required List<double> edgeAngleDeg,
  required SessionSummary summary,
  required List<JumpEvent> jumps,
  required List<FallEvent> falls,
  List<double>? speedMps,
  GpsTrack? track,
  List<double>? pressurePa,
}) {
  final n = tRelS.length;
  final dt = n >= 2
      ? math.max(1e-4, (tRelS.last - tRelS.first) / (n - 1))
      : 1.0 / SlopeProtocol.streamOdrHz;

  // 1. Freeride insights
  final normVibG = <double>[];
  for (var i = 0; i < n; i++) {
    final vg = vibRmsMps2[i] / SlopeProtocol.gravityMps2;
    if (speedMps != null && i < speedMps.length) {
      if (speedMps[i] >= 3.0) {
        normVibG.add(vg / math.max(speedMps[i] / 10.0, 0.5));
      }
    } else {
      normVibG.add(vg);
    }
  }
  final snowLabel = normVibG.isEmpty
      ? 'Indéterminée'
      : _median(normVibG) < 0.06
          ? 'Poudreuse'
          : _median(normVibG) < 0.16
              ? 'Variable'
              : 'Neige dure';

  var rhythmCv = 0.0;
  if (summary.turns.length >= 2) {
    final durs = [for (final t in summary.turns) t.durationS];
    final meanDur = durs.reduce((a, b) => a + b) / durs.length;
    if (meanDur > 1e-3) {
      var varSum = 0.0;
      for (final d in durs) {
        varSum += (d - meanDur) * (d - meanDur);
      }
      rhythmCv = math.sqrt(varSum / durs.length) / meanDur;
    }
  }

  final minStraightSamples = math.max(1, (3.0 / dt).round());
  var straightSamples = 0;
  var runLen = 0;
  for (final e in edgeAngleDeg) {
    if (e.abs() < 8.0) {
      runLen++;
    } else {
      if (runLen >= minStraightSamples) {
        straightSamples += runLen;
      }
      runLen = 0;
    }
  }
  if (runLen >= minStraightSamples) {
    straightSamples += runLen;
  }
  final straightPct = n > 0 ? 100.0 * straightSamples / n : 0.0;

  final pitchDegs = [
    for (final a in accelBMps2)
      math.atan2(a.x, math.max(2.0, a.z.abs())) * 180.0 / math.pi,
  ];
  final pitchOsc = pitchDegs.length >= 5 ? _std(pitchDegs) : 0.0;

  var jumpTurns = 0;
  for (final j in jumps) {
    if (j.airtimeS >= 0.15 &&
        j.airtimeS <= 0.50 &&
        j.yawSpinDeg.abs() >= 70.0 &&
        j.yawSpinDeg.abs() <= 210.0) {
      jumpTurns++;
    }
  }
  final dropsCount = math.max(0, jumps.length - jumpTurns);

  final freeride = FreerideInsights(
    snowProxyLabel: snowLabel,
    turnRhythmCv: rhythmCv,
    straightLinePct: straightPct,
    pitchOscillationDeg: pitchOsc,
    jumpTurnsCount: jumpTurns,
    dropsCount: dropsCount,
    fallsCount: falls.length,
  );

  // 2. Freestyle insights
  var maxAir = 0.0;
  var highImpacts = 0;
  var sat16g = 0;
  var spinCount = 0;
  var spinCompleted = 0;
  for (final j in jumps) {
    if (j.airtimeS > maxAir) {
      maxAir = j.airtimeS;
    }
    if (j.landingImpactG >= 6.0) {
      highImpacts++;
    }
    if (j.impactSaturated16g) {
      sat16g++;
    }
    final absY = j.yawSpinDeg.abs();
    final absPr = math.sqrt(
      j.pitchFlipDeg * j.pitchFlipDeg + j.rollCorkDeg * j.rollCorkDeg,
    );
    if (absY >= 90.0 || absPr >= 90.0) {
      spinCount++;
      final nearest180 = (absY / 180.0).round() * 180.0;
      if ((absY - nearest180).abs() <= 30.0) {
        spinCompleted++;
      }
    }
  }
  var mogulContact = 0;
  for (final a in accelBMps2) {
    if (a.norm / SlopeProtocol.gravityMps2 > 0.65) {
      mogulContact++;
    }
  }
  final freestyle = FreestyleInsights(
    jumpsCount: jumps.length,
    maxAirtimeS: maxAir,
    estMaxHeightM: 0.125 * SlopeProtocol.gravityMps2 * maxAir * maxAir,
    completedRotationsPct:
        spinCount > 0 ? 100.0 * spinCompleted / spinCount : 100.0,
    highImpactCount: highImpacts,
    saturated16gCount: sat16g,
    repeatedHighImpactWarning: highImpacts >= 3 || sat16g >= 1,
    mogulContactPct: n >= 20 ? 100.0 * mogulContact / n : null,
  );

  // 3. Shared GPS / Baro elevation & distance kinematics
  final durS = n > 1 ? math.max(0.0, tRelS.last - tRelS.first) : 0.0;
  final hasGps = track != null && track.length >= 2;
  final (gainM, dropM, distKm, avgSpeedMps, climbDurS, hasBaro) =
      _trackAscentDescentStats(
    track,
    speedMps,
    durS,
    tRelS: tRelS,
    pressurePa: pressurePa,
  );

  // 4. Rando & Nordic IMU kinematics (cadence, kick turns, ZUPT, flat glide)
  var stopSamples = 0;
  var kickTurns = 0;
  var kickYawDeg = 0.0;
  var kickWinStartS = 0.0;
  var lastKickS = -999.0;

  var strideAbove = false;
  double? lastCrossS;
  final strideIntervals = <double>[];

  var zuptSamples = 0;
  var glideSamples = 0;
  var flatGlideSamples = 0;
  var pushEdgeSum = 0.0;
  var pushEdgeCount = 0;
  var slipCount = 0;
  var wasSlip = false;

  for (var i = 0; i < n; i++) {
    final tS = tRelS[i];
    final omega = gyroBRads[i].norm;
    final accG = accelBMps2[i].norm / SlopeProtocol.gravityMps2;
    final absEdge = edgeAngleDeg[i].abs();

    if (omega < 0.12) {
      stopSamples++;
    }

    if (omega > 0.75 && !strideAbove) {
      strideAbove = true;
      if (lastCrossS != null) {
        final d = tS - lastCrossS;
        if (d >= 0.45 && d <= 2.8) {
          strideIntervals.add(d);
        }
      }
      lastCrossS = tS;
    } else if (omega < 0.40) {
      strideAbove = false;
    }

    final slow = speedMps == null || i >= speedMps.length || speedMps[i] < 1.25;
    if (slow) {
      if (tS - kickWinStartS > 8.0) {
        kickWinStartS = tS;
        kickYawDeg = 0.0;
      }
      kickYawDeg += radToDeg(gyroBRads[i].z) * dt;
      if (kickYawDeg.abs() >= 135.0 && (tS - lastKickS) > 3.0) {
        kickTurns++;
        lastKickS = tS;
        kickYawDeg = 0.0;
        kickWinStartS = tS;
      }
    } else {
      kickYawDeg = 0.0;
      kickWinStartS = tS;
    }

    final isZupt = omega < 0.35 && (accG - 1.0).abs() < 0.12;
    final isRecovery = !isZupt && omega > 1.2;
    final isGlide = !isZupt && !isRecovery;
    if (isZupt) {
      zuptSamples++;
    }
    if (isGlide) {
      glideSamples++;
      if (absEdge < 5.0) {
        flatGlideSamples++;
      }
    }
    if (absEdge >= 12.0) {
      pushEdgeSum += absEdge;
      pushEdgeCount++;
    }
    final isSlip = !isZupt && omega < 0.8 && (accG - 1.0).abs() > 0.35;
    if (isSlip && !wasSlip) {
      slipCount++;
    }
    wasSlip = isSlip;
  }

  final cadence = strideIntervals.isNotEmpty
      ? 60.0 /
          (strideIntervals.reduce((a, b) => a + b) / strideIntervals.length)
      : null;
  final cycleLen = (cadence != null &&
          cadence > 10.0 &&
          avgSpeedMps != null &&
          avgSpeedMps > 0.5)
      ? avgSpeedMps / (cadence / 60.0)
      : null;
  final meanVam = climbDurS >= 10.0 ? gainM / (climbDurS / 3600.0) : 0.0;

  final rando = RandoInsights(
    elevationGainM: gainM,
    verticalDropM: dropM,
    distanceKm: distKm,
    meanVamMph: meanVam,
    kickTurnsCount: kickTurns,
    stopDurationS: stopSamples * dt,
    durationS: durS,
    hasGps: hasGps,
    hasBaro: hasBaro,
    cadenceSpm: cadence,
  );

  final paceMinPerKm = avgSpeedMps != null && avgSpeedMps >= 0.5
      ? 1000.0 / (avgSpeedMps * 60.0)
      : null;
  final nordic = NordicInsights(
    distanceKm: distKm,
    elevationGainM: gainM,
    slipCount: slipCount,
    durationS: durS,
    hasGps: hasGps,
    avgPaceMinPerKm: paceMinPerKm,
    cadenceCpm: cadence,
    cycleLengthM: cycleLen,
    glideRatioPct: n >= 20 ? 100.0 * glideSamples / n : null,
    kickZuptPct: n >= 20 ? 100.0 * zuptSamples / n : null,
    flatGlidePct:
        glideSamples >= 10 ? 100.0 * flatGlideSamples / glideSamples : null,
    meanPushEdgeDeg: pushEdgeCount >= 10 ? pushEdgeSum / pushEdgeCount : null,
  );

  return DisciplineInsightsBundle(
    freeride: freeride,
    freestyle: freestyle,
    rando: rando,
    nordic: nordic,
  );
}

/// Lightweight watch-only insights when no IMU `.slp` stream is attached.
DisciplineInsightsBundle computeWatchOnlyDisciplineInsights(GpsTrack track) {
  final durS = track.length >= 2 ? track.tS.last - track.tS.first : 0.0;
  final (gainM, dropM, distKm, avgSpeedMps, climbDurS, _) =
      _trackAscentDescentStats(track, null, durS);
  final meanVam = climbDurS >= 10.0 ? gainM / (climbDurS / 3600.0) : 0.0;
  final pace = avgSpeedMps != null && avgSpeedMps >= 0.5
      ? 1000.0 / (avgSpeedMps * 60.0)
      : null;

  return DisciplineInsightsBundle(
    rando: RandoInsights(
      elevationGainM: gainM,
      verticalDropM: dropM,
      distanceKm: distKm,
      meanVamMph: meanVam,
      kickTurnsCount: 0,
      stopDurationS: 0.0,
      durationS: durS,
      hasGps: true,
    ),
    nordic: NordicInsights(
      distanceKm: distKm,
      elevationGainM: gainM,
      slipCount: 0,
      durationS: durS,
      hasGps: true,
      avgPaceMinPerKm: pace,
    ),
  );
}

(
  double gainM,
  double dropM,
  double distKm,
  double? avgSpeedMps,
  double climbDurS,
  bool hasBaro,
) _trackAscentDescentStats(
  GpsTrack? track,
  List<double>? speedMps,
  double fallbackDurS, {
  List<double>? tRelS,
  List<double>? pressurePa,
}) {
  var gainM = 0.0;
  var dropM = 0.0;
  var distM = 0.0;
  var climbDurS = 0.0;
  var hasBaro = false;

  if (track != null && track.length >= 2) {
    final alts = track.altM ?? [for (final p in track.posEnuM) p.z];
    var anchor = alts.first;
    for (var i = 1; i < track.length; i++) {
      final dt = track.tS[i] - track.tS[i - 1];
      if (dt <= 0 || dt > 15.0) {
        continue;
      }
      final dp = track.posEnuM[i] - track.posEnuM[i - 1];
      final dHoriz = math.sqrt(dp.x * dp.x + dp.y * dp.y);
      if (dHoriz.isFinite && dHoriz < 300.0) {
        distM += dHoriz;
      }
      final step = alts[i] - anchor;
      if (step.abs() >= 1.0 && step.abs() < 40.0) {
        if (step > 0) {
          gainM += step;
          climbDurS += dt;
        } else {
          dropM += -step;
        }
        anchor = alts[i];
      } else if (alts[i] > alts[i - 1]) {
        climbDurS += dt;
      }
    }
    final totalDur = math.max(1.0, track.tS.last - track.tS.first);
    return (
      gainM,
      dropM,
      distM / 1000.0,
      distM / totalDur,
      climbDurS > 0 ? climbDurS : totalDur,
      false,
    );
  }

  if (pressurePa != null &&
      tRelS != null &&
      pressurePa.length >= 2 &&
      tRelS.length == pressurePa.length) {
    double? anchorAlt;
    double? lastT;
    for (var i = 0; i < pressurePa.length; i++) {
      final p = pressurePa[i];
      if (!p.isFinite || p < 30000.0 || p > 120000.0) {
        continue;
      }
      hasBaro = true;
      final altM = 44330.0 * (1.0 - math.pow(p / 101325.0, 0.1903));
      final t = tRelS[i];
      if (anchorAlt == null) {
        anchorAlt = altM;
        lastT = t;
        continue;
      }
      final dt = t - (lastT ?? t);
      final step = altM - anchorAlt;
      if (step.abs() >= 0.8 && step.abs() < 40.0) {
        if (step > 0) {
          gainM += step;
          if (dt > 0 && dt < 30.0) {
            climbDurS += dt;
          }
        } else {
          dropM += -step;
        }
        anchorAlt = altM;
        lastT = t;
      }
    }
  }

  double? meanSpd;
  if (speedMps != null && speedMps.isNotEmpty) {
    final moving = speedMps.where((v) => v.isFinite && v >= 0.5).toList();
    if (moving.isNotEmpty) {
      meanSpd = moving.reduce((a, b) => a + b) / moving.length;
      distM = meanSpd * fallbackDurS;
    }
  }
  return (
    gainM,
    dropM,
    distM / 1000.0,
    meanSpd,
    climbDurS > 0 ? climbDurS : fallbackDurS,
    hasBaro,
  );
}

double _median(List<double> values) {
  final sorted = List<double>.from(values)..sort();
  final mid = sorted.length ~/ 2;
  return sorted.length.isOdd
      ? sorted[mid]
      : 0.5 * (sorted[mid - 1] + sorted[mid]);
}

double _std(List<double> values) {
  final mean = values.reduce((a, b) => a + b) / values.length;
  var sumSq = 0.0;
  for (final v in values) {
    sumSq += (v - mean) * (v - mean);
  }
  return math.sqrt(sumSq / values.length);
}
