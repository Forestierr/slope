import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:slope_mobile/core/dsp/calibration.dart';
import 'package:slope_mobile/core/dsp/geometry.dart';
import 'package:slope_mobile/core/dsp/live_telemetry.dart';
import 'package:slope_mobile/core/dsp/metrics.dart';
import 'package:slope_mobile/core/dsp/simulator.dart';
import 'package:slope_mobile/core/math/vec3.dart';
import 'package:slope_mobile/core/models/ski_session.dart';
import 'package:slope_mobile/core/protocol/slope_protocol.dart';

void main() {
  group('3D slope geometry invariants', () {
    test('Exact 3D edge angle avoids the naive roll-minus-slope trap', () {
      final alpha = degToRad(25.0);
      final nPiste = slopeNormalFromAngles(alpha, 0.0);

      // Straight down flat on 25° slope -> edge = 0° (slope is pure pitch).
      final uDown = Vec3(0.0, math.cos(alpha), -math.sin(alpha));
      expect(computeEdgeAngle(uDown, nPiste, nPiste), closeTo(0.0, 1e-9));

      // Horizontal traverse flat on 25° slope -> edge = 0°.
      const uTrav = Vec3(1.0, 0.0, 0.0);
      expect(computeEdgeAngle(uTrav, nPiste, nPiste), closeTo(0.0, 1e-9));

      // Horizontal traverse with vertical boot -> bites slope at exact +25°.
      final edgeDeg = radToDeg(computeEdgeAngle(uTrav, Vec3.unitZ, nPiste));
      expect(edgeDeg, closeTo(25.0, 1e-6));
    });
  });

  group('Calibration, Mahony, Carving & Dual-Boot pipeline', () {
    test(
        'PCA auto-calibration and 180° disambiguation succeed for rotated clip',
        () {
      for (final yawDeg in const [22.0, -155.0]) {
        final sim = simulateSkiRun(
          durationSkiS: 16.0,
          mountAnglesDeg: (yawDeg, -15.0, 12.0),
          seed: 123,
        );
        final out = runOfflinePipeline(sim.imu104, sim.gps1Hz);
        final rErr = out.calibration.rBootFromSensor.mulMat(
          sim.trueRBootFromSensor.transposed,
        );
        final angErrDeg = radToDeg(
          math.acos(((rErr.trace - 1.0) / 2.0).clamp(-1.0, 1.0)),
        );
        expect(
          angErrDeg,
          lessThan(2.5),
          reason: 'Calibration failed for mount yaw=$yawDeg°',
        );
      }
    });

    test('Carving vs Skidding separation and edge angle RMSE < 5° under >1.8g',
        () {
      final simCarve = simulateSkiRun(durationSkiS: 20.0, seed: 7);
      final simSkid = simulateSkiRun(
        durationSkiS: 20.0,
        mode: 'skidding',
        seed: 7,
      );

      final outCarve = runOfflinePipeline(simCarve.imu104, simCarve.gps1Hz);
      final outSkid = runOfflinePipeline(simSkid.imu104, simSkid.gps1Hz);

      var sumSq = 0.0;
      var count = 0;
      for (var i = 0; i < simCarve.imu104.length; i++) {
        if (simCarve.imu104.tS[i] > 8.0) {
          final errDeg = radToDeg(
            outCarve.edgeAngleRad[i] - simCarve.trueEdgeAngle104Rad[i],
          );
          sumSq += errDeg * errDeg;
          count++;
        }
      }
      final rmseDeg = math.sqrt(sumSq / count);
      expect(rmseDeg, lessThan(5.0));
      expect(outCarve.summary.turns.length, greaterThanOrEqualTo(10));
      expect(outCarve.summary.meanCarvingIndex, greaterThan(0.80));
      expect(outSkid.summary.meanCarvingIndex, lessThan(0.30));
      expect(
        outCarve.summary.slopeScore,
        greaterThan(outSkid.summary.slopeScore + 15.0),
      );
    });

    test('ClockSynchronizer compensates +40 ppm thermal drift under 1 ms', () {
      final sync = ClockSynchronizer(maxRttS: 0.050);
      const trueAlpha = 1.000040;
      const trueBeta = 100.250;
      for (var k = 0; k < 12; k++) {
        final tSens = k * 10.0;
        final tPhone = trueAlpha * tSens + trueBeta;
        expect(sync.addExchange(tPhone - 0.008, tSens, tPhone + 0.008), isTrue);
      }
      expect(sync.addExchange(200.0, 99.75, 200.090), isFalse);

      final mapped = sync.mapSensorToPhone(const [0.0, 600.0, 1800.0]);
      for (var i = 0; i < mapped.length; i++) {
        final expected = trueAlpha * [0.0, 600.0, 1800.0][i] + trueBeta;
        expect((mapped[i] - expected).abs() * 1000.0, lessThan(1.0));
      }
    });

    test('Sync impacts and IMU-to-GPS activity alignment recover exact offsets',
        () {
      const fs = 104.0;
      final n = (5.0 * fs).round();
      final t = List<double>.generate(n, (i) => i / fs);
      final acc =
          List<Vec3>.filled(n, const Vec3(0, 0, SlopeProtocol.gravityMps2));
      for (final tap in const [1.0, 1.6, 2.2]) {
        acc[(tap * fs).round()] =
            const Vec3(0, 0, 9.5 * SlopeProtocol.gravityMps2);
      }
      final detected = detectSyncImpacts(t, acc);
      expect(detected.length, 3);
      expect(detected[0], closeTo(1.0, 0.02));
      expect(detected[1], closeTo(1.6, 0.02));
      expect(detected[2], closeTo(2.2, 0.02));

      final tGps = List<double>.generate(600, (i) => i.toDouble());
      final velGps = List<Vec3>.generate(
        600,
        (i) => (i >= 425 && i < 455) ? const Vec3(0, 12.0, 0) : Vec3.zero,
      );
      final tImu = List<double>.generate(400, (i) => i * 0.1);
      final gyroImu = List<Vec3>.generate(
        400,
        (i) => (i >= 50 && i < 350) ? const Vec3(1.2, 0, 0) : Vec3.zero,
      );
      final (offsetS, corr) = alignImuToGpsByActivity(
        tImu,
        gyroImu,
        tGps,
        velGps,
      );
      expect(corr, greaterThan(0.85));
      expect(offsetS, closeTo(420.0, 2.0));
    });

    test('Jumps, freestyle tricks, falls, and Coach Slope tips work accurately',
        () {
      const fs = 104.0;
      final n = (12.0 * fs).round();
      final t = List<double>.generate(n, (i) => i / fs);
      final acc =
          List<Vec3>.filled(n, const Vec3(0, 0, SlopeProtocol.gravityMps2));
      final gyro = List<Vec3>.filled(n, Vec3.zero);
      final speed = List<double>.filled(n, 12.0);

      for (var i = 0; i < n; i++) {
        if (t[i] >= 2.0 && t[i] < 2.70) {
          acc[i] = const Vec3(0, 0, 0.05 * SlopeProtocol.gravityMps2);
          gyro[i] = Vec3(0, 0, degToRad(360.0 / 0.70));
        } else if (t[i] >= 2.70 && t[i] < 2.78) {
          acc[i] = const Vec3(0, 0, 3.2 * SlopeProtocol.gravityMps2);
        } else if (t[i] >= 6.0 && t[i] < 6.85) {
          acc[i] = const Vec3(0, 0, 0.05 * SlopeProtocol.gravityMps2);
          gyro[i] = Vec3(0, degToRad(-360.0 / 0.85), 0);
        } else if (t[i] >= 6.85 && t[i] < 6.95) {
          acc[i] = const Vec3(0, 0, 3.8 * SlopeProtocol.gravityMps2);
        }
      }

      final jumps = detectJumpsAndTricks(t, acc, gyro, speedMps: speed);
      expect(jumps.length, 2);
      expect(jumps[0].trickLabel, '360');
      expect(jumps[0].airtimeS, closeTo(0.70, 0.03));
      expect(jumps[1].trickLabel, 'Backflip');
      expect(jumps[1].airtimeS, closeTo(0.85, 0.03));

      // Falls test: 7g landing (still skiing) ignored; 8.5g fall + stillness detected.
      final nF = (15.0 * fs).round();
      final tF = List<double>.generate(nF, (i) => i / fs);
      final accF =
          List<Vec3>.filled(nF, const Vec3(0, 0, SlopeProtocol.gravityMps2));
      final gyrF = List<Vec3>.filled(nF, const Vec3(0.8, 0, 0));
      final vibF = List<double>.filled(nF, 0.05 * SlopeProtocol.gravityMps2);

      accF[(3.0 * fs).round()] =
          const Vec3(0, 0, 7.0 * SlopeProtocol.gravityMps2);
      for (var i = 0; i < nF; i++) {
        if (tF[i] >= 7.0 && tF[i] < 8.0) {
          vibF[i] = 0.35 * SlopeProtocol.gravityMps2;
        }
        if (tF[i] >= 8.5) {
          gyrF[i] = const Vec3(0.02, 0, 0);
        }
      }
      accF[(8.0 * fs).round()] =
          const Vec3(0, 8.5 * SlopeProtocol.gravityMps2, 0);

      final falls = detectFalls(tF, accF, gyrF, vibRmsMps2: vibF);
      expect(falls.length, 1);
      expect(falls.first.tImpactS, closeTo(8.0, 0.2));
      expect(falls.first.causeHint.toLowerCase(), contains('broutement'));

      final simSkid =
          simulateSkiRun(durationSkiS: 16.0, mode: 'skidding', seed: 9);
      final outSkid = runOfflinePipeline(simSkid.imu104, simSkid.gps1Hz);
      final tips = generateCoachTips(
        outSkid.summary,
        falls: falls,
        meanSlopeDeg: 22.0,
      );
      expect(tips.any((tip) => tip.category == 'carving'), isTrue);
      expect(tips.any((tip) => tip.category == 'falls'), isTrue);

      final strava = formatStravaSummary(
        'Glacier 3000',
        outSkid.summary,
        falls: falls,
      );
      expect(strava, contains('Score Slope'));
      expect(strava, contains('1 chute'));
    });

    test('Dual-boot alignment & Carv 2 metrics match ground truth', () {
      final sim = simulateSkiRun(durationSkiS: 20.0, seed: 21);
      final right = sim.imu104;
      const trueOffset = 1.35;
      final left = ImuStream(
        tS: [for (final t in right.tS) t - trueOffset],
        accelMps2: right.accelMps2,
        gyroRads: right.gyroRads,
        vibRmsMps2: right.vibRmsMps2,
        bootSide: BootSide.left,
      );

      final dual = analyzeDualBoot(left, right, gps: sim.gps1Hz);
      expect(dual.offsetLToRS, closeTo(trueOffset, 0.05));
      expect(dual.dualTurns.length, greaterThanOrEqualTo(4));
      expect(dual.meanEdgeSimilarityPct, greaterThan(90.0));
      expect(dual.meanParallelScorePct, greaterThan(90.0));
      expect(dual.meanOutsideBalancePct, closeTo(50.0, 3.0));
    });

    test(
        'Piste diagnostic engine, level cap, quality gate & 30s/4-turn audio gate',
        () {
      final turns = List<TurnMetrics>.generate(
        8,
        (i) => TurnMetrics(
          turnIndex: i + 1,
          direction: i.isEven ? 'right' : 'left',
          tStartS: i * 2.0,
          tApexS: i * 2.0 + 1.0,
          tEndS: (i + 1) * 2.0,
          durationS: 2.0,
          maxEdgeAngleDeg: 42.0,
          peakEdgeRateDegs: 200.0,
          meanLoadG: 1.6,
          meanVibRmsG: 0.05,
          carvingIndex: 0.85,
          tEngageRel: 0.16,
        ),
      );
      final summary = SessionSummary(
        turns: turns,
        meanMaxEdgeDeg: 42.0,
        meanCarvingIndex: 0.85,
        symmetryScore: 0.94,
        rhythmScore: 0.92,
        slopeScore: 86.0,
        subscoreAngle: 0.80,
        subscoreCarve: 0.85,
        subscoreTransition: 0.92,
        subscoreSymmetry: 0.94,
        appliedLevelCap: 3,
      );

      final diag = diagnosePisteRun(
        summary,
        declaredLevel: 3,
        quality: computePisteQuality(turns.length, slopeSource: 'dem'),
      );
      expect(diag.focus, isNotNull);
      expect(diag.focus!.ruleId, 'engagement_tardif');
      expect(diag.strength, isNotNull);

      // Low quality => silent
      final diagLowQ = diagnosePisteRun(
        summary,
        declaredLevel: 3,
        quality: const DataQuality(gpsQuality: 0.2, slopeQuality: 0.4),
      );
      expect(diagLowQ.focus, isNull);
      expect(diagLowQ.suppressedReason, isNotNull);

      // Audio live gate: requires >= 30 s, >= 4 consecutive turns, quality >= 0.65
      expect(shouldEmitLiveAudioCue([0.8, 0.8, 0.8], 35.0, 0.9), isFalse);
      expect(shouldEmitLiveAudioCue([0.8, 0.8, 0.8, 0.8], 20.0, 0.9), isFalse);
      expect(shouldEmitLiveAudioCue([0.8, 0.8, 0.8, 0.8], 35.0, 0.4), isFalse);
      expect(
        shouldEmitLiveAudioCue([0.2, 0.7, 0.8, 0.9, 0.8], 35.0, 0.9),
        isTrue,
      );
    });

    test(
      'Rotational jump detected via vib_collapse even when omega^2*r > 1g and flags >= 16g',
      () {
        const fs = 104.0;
        final n = (6.0 * fs).round();
        final t = List<double>.generate(n, (i) => i / fs);
        final acc =
            List<Vec3>.filled(n, const Vec3(0, 0, SlopeProtocol.gravityMps2));
        final gyro = List<Vec3>.filled(n, Vec3.zero);
        final vib = List<double>.filled(n, 0.14 * SlopeProtocol.gravityMps2);

        for (var i = 0; i < n; i++) {
          if (t[i] >= 2.0 && t[i] < 2.80) {
            // Centrifugal load at boot (~2.2 g) masks freefall, while snow vibration collapses.
            acc[i] = const Vec3(0, 0, 2.2 * SlopeProtocol.gravityMps2);
            gyro[i] = Vec3(0, degToRad(-360.0 / 0.80), 0);
            vib[i] = 0.008 * SlopeProtocol.gravityMps2;
          } else if (t[i] >= 2.80 && t[i] < 2.88) {
            // Hard landing saturating ±16 g accelerometer axis.
            acc[i] = const Vec3(0, 0, 16.0 * SlopeProtocol.gravityMps2);
            vib[i] = 0.25 * SlopeProtocol.gravityMps2;
          }
        }

        // Without vibRmsMps2, freefall-only misses the high-g rotating backflip.
        expect(detectJumpsAndTricks(t, acc, gyro), isEmpty);

        final jumps = detectJumpsAndTricks(t, acc, gyro, vibRmsMps2: vib);
        expect(jumps.length, 1);
        expect(jumps.first.detectionMode, 'vib_collapse');
        expect(jumps.first.trickLabel, 'Backflip');
        expect(jumps.first.impactSaturated16g, isTrue);
        expect(jumps.first.formattedImpactG, '≥ 16 g');
      },
    );

    test('Shock sync check validates < 5 ms alignment and rejects 12 ms drift',
        () {
      const fs = 104.0;
      final n = (5.0 * fs).round();
      final tR = List<double>.generate(n, (i) => i / fs);
      final accR =
          List<Vec3>.filled(n, const Vec3(0, 0, SlopeProtocol.gravityMps2));
      for (final tap in const [1.0, 1.8, 2.6]) {
        accR[(tap * fs).round()] =
            const Vec3(0, 0, 8.0 * SlopeProtocol.gravityMps2);
      }

      // Left shifted by +2 ms => passes < 5 ms target.
      final tLGood = [for (final t in tR) t + 0.002];
      final resGood = checkShockSyncAlignment(tR, accR, tLGood, accR);
      expect(resGood.matchedShocks, 3);
      expect(resGood.passedTarget5ms, isTrue);
      expect(resGood.maxDeltaMs, closeTo(2.0, 0.5));

      // Left shifted by +12 ms => fails < 5 ms target.
      final tLBad = [for (final t in tR) t + 0.012];
      final resBad = checkShockSyncAlignment(tR, accR, tLBad, accR);
      expect(resBad.matchedShocks, 3);
      expect(resBad.passedTarget5ms, isFalse);
      expect(resBad.maxDeltaMs, closeTo(12.0, 0.5));
    });

    test('LiveTelemetryEngine computes alpine, freestyle, and rando KPIs', () {
      final engine = LiveTelemetryEngine();

      // Feed 60 s climbing for VAM & D+, plus descent for D-.
      for (var s = 0; s <= 60; s++) {
        engine.updateKinematics(
          timeS: s.toDouble(),
          altitudeM: 1800.0 + s * 0.25, // +15 m in 60 s => 900 m/h VAM
          speedMps: 1.5,
          deltaDistM: s == 0 ? null : 1.5,
          deltaAltM: s == 0 ? null : 0.25,
        );
      }
      var snap = engine.snapshot();
      expect(snap.elevationGainM, closeTo(15.0, 0.5));
      expect(snap.vamMph, closeTo(900.0, 30.0));

      // Feed a rotational vib_collapse jump with >= 16 g impact.
      const dt = 1.0 / 104.0;
      for (var k = 0; k < 220; k++) {
        final tS = 70.0 + k * dt;
        if (k >= 20 && k < 100) {
          engine.addImuSample(
            timeS: tS,
            accelG: const Vec3(0, 0, 2.0),
            gyroDps: const Vec3(0, 0, 480.0),
            vibRmsMg: 10,
          );
        } else if (k >= 100 && k < 108) {
          engine.addImuSample(
            timeS: tS,
            accelG: const Vec3(0, 0, 16.0),
            gyroDps: Vec3.zero,
            vibRmsMg: 220,
          );
        } else {
          engine.addImuSample(
            timeS: tS,
            accelG: const Vec3(0, 0, 1.0),
            gyroDps: Vec3.zero,
            vibRmsMg: 80,
          );
        }
      }
      snap = engine.snapshot();
      expect(snap.jumpsCount, 1);
      expect(snap.lastJumpTrick, '360');
      expect(snap.lastJumpSaturated16g, isTrue);
      expect(snap.readMetric(LiveMetricId.lastJumpImpact).value, '≥ 16');
      expect(snap.readMetric(LiveMetricId.vam).value, '900');
    });

    test('findStaticMask and calibration handle LSM6DS3 static gyro bias', () {
      final sim = simulateSkiRun(durationSkiS: 12.0, staticStartS: 2.0);
      final extraBias = Vec3(
        degToRad(2.6),
        degToRad(-5.9),
        degToRad(-2.6),
      );
      final biasedGyro = [for (final g in sim.imu104.gyroRads) g + extraBias];
      final mask = findStaticMask(sim.imu104.accelMps2, biasedGyro);
      final staticCount = mask.where((m) => m).length;
      expect(staticCount, greaterThanOrEqualTo(150));

      final cal = calibrateSensorToBoot(sim.imu104.accelMps2, biasedGyro);
      expect((cal.gyroBiasRads - extraBias).norm, lessThan(0.03));
    });

    test(
      'calibrateSensorToBoot with large skiMask stays O(N) without OOM',
      () {
        // Regression test for dangling-else O(N^2) bug when skiMask is active
        // on long multi-hour fused sessions with many low-turn-rate samples.
        const n = 25000;
        final acc = List<Vec3>.filled(
          n,
          const Vec3(0, 0, SlopeProtocol.gravityMps2),
        );
        final gyr = List<Vec3>.generate(
          n,
          (i) => i.isEven
              ? const Vec3(0.05, 0.0, 0.0) // straight-line (< minTurnRateRads)
              : const Vec3(0.9, -0.2, 0.4), // active banked turn
        );
        final skiMask = List<bool>.generate(n, (i) => i >= 500);
        final groundStatic = List<bool>.generate(n, (i) => i < 500);

        final cal = calibrateSensorToBoot(
          acc,
          gyr,
          skiMask: skiMask,
          groundStaticMask: groundStatic,
        );
        expect(cal.staticSamples, greaterThanOrEqualTo(100));
        expect(cal.pcaExplainedRatio, greaterThan(0.5));
      },
    );

    test(
      'ClockSync 32-bit wrap & reboot reset, SLP sanitizer, and walking step detection',
      () {
        // 1. ClockSynchronizer 32-bit unwrap (> 71 min 35 s) & sensor reboot reset
        final sync = ClockSynchronizer(maxRttS: 0.050);
        sync.addExchange(4400.0, 4390.0, 4400.010);
        sync.addExchange(4410.0, 4400.0, 4410.010);
        const t32Wrapped = 4405.0 - uint32UsWrapS;
        expect(sync.unwrapSensorTimestamp32(t32Wrapped), closeTo(4405.0, 1e-4));

        sync.addExchange(5000.0, 5.0, 5000.010);
        expect(sync.mapSingle(10.0), closeTo(5005.005, 0.02));

        // 2. sanitizeImuStream deduplicates 10-sample BLE packets & repairs 32-bit wrap
        const fs = 104.0;
        final tRaw = <double>[];
        final accRaw = <Vec3>[];
        final gyrRaw = <Vec3>[];
        final vibRaw = <double>[];
        for (var p = 0; p < 6; p++) {
          final copies = p >= 3 ? 2 : 1;
          for (var c = 0; c < copies; c++) {
            for (var k = 0; k < 10; k++) {
              final idx = p * 10 + k;
              var tVal = 4294.7 + idx / fs;
              if (p >= 4) {
                tVal -= uint32UsWrapS;
              }
              tRaw.add(tVal);
              accRaw
                  .add(Vec3(0.01 * idx, 0.02 * idx, SlopeProtocol.gravityMps2));
              gyrRaw.add(Vec3(0.001 * idx, 0.0, 0.0));
              vibRaw.add(0.1);
            }
          }
        }
        final dirty = ImuStream(
          tS: tRaw,
          accelMps2: accRaw,
          gyroRads: gyrRaw,
          vibRmsMps2: vibRaw,
        );
        final (clean, rep) = sanitizeImuStream(dirty);
        expect(rep.duplicatePacketsRemoved, 3);
        expect(clean.length, 60);
        expect(rep.wrap32Repaired, greaterThanOrEqualTo(1));
        for (var i = 1; i < clean.length; i++) {
          expect(clean.tS[i], greaterThan(clean.tS[i - 1]));
        }

        // 3. Ski-boot walking: detects footsteps, triggers 0 false jumps and 0 false falls
        final nW = (20.0 * fs).round();
        final tW = List<double>.generate(nW, (i) => i / fs);
        final accW =
            List<Vec3>.filled(nW, const Vec3(0, 0, SlopeProtocol.gravityMps2));
        final gyrW = List<Vec3>.filled(nW, Vec3.zero);
        final vibW = List<double>.filled(nW, 0.010 * SlopeProtocol.gravityMps2);
        final spdW = List<double>.filled(nW, 1.1);
        for (var s = 0; s < 6; s++) {
          final t0 = 2.0 + s * 1.4;
          for (var i = 0; i < nW; i++) {
            if (tW[i] >= t0 && tW[i] < t0 + 0.30) {
              gyrW[i] = const Vec3(0.0, -3.8, 0.0);
            } else if (tW[i] >= t0 + 0.32 && tW[i] < t0 + 0.38) {
              accW[i] = const Vec3(0.0, 0.0, 3.5 * SlopeProtocol.gravityMps2);
            }
          }
        }
        // Binding click-out shock (8.5 g) while walking at 1.1 m/s
        accW[(12.0 * fs).round()] =
            const Vec3(0.0, 0.0, 8.5 * SlopeProtocol.gravityMps2);

        final walk = detectWalkingSteps(
          tW,
          accW,
          gyrW,
          vibRmsMps2: vibW,
          speedMps: spdW,
        );
        expect(walk.stridesCount, 6);
        expect(walk.estimatedStepsCount, 12);
        expect(walk.meanCadenceSpm, closeTo(85.7, 3.0));

        // 0 false jumps (even without GPS speed!) and 0 false falls
        expect(detectJumpsAndTricks(tW, accW, gyrW, vibRmsMps2: vibW), isEmpty);
        expect(
          detectFalls(tW, accW, gyrW, vibRmsMps2: vibW, speedMps: spdW),
          isEmpty,
        );
      },
    );
  });
}
