import 'dart:math' as math;
import 'dart:typed_data';

import 'package:slope_mobile/core/math/vec3.dart';
import 'package:slope_mobile/core/protocol/slope_protocol.dart';

/// Result of automatic sensor-to-boot calibration R_{B <- S} and initial gyro bias.
class BootCalibration {
  const BootCalibration({
    required this.rBootFromSensor,
    required this.gyroBiasRads,
    required this.staticSamples,
    required this.pcaExplainedRatio,
  });

  final Mat3 rBootFromSensor;
  final Vec3 gyroBiasRads;
  final int staticSamples;
  final double pcaExplainedRatio;
}

/// Identifies quasi-static instants (skier stopped at top of run), robust to
/// realistic MEMS zero-rate gyro offsets (e.g. LSM6DS3 ±5–10 °/s).
List<bool> findStaticMask(
  List<Vec3> accelMps2,
  List<Vec3> gyroRads, {
  double maxGyroNormRads = 0.08,
  double maxAccelDevMps2 = 0.45,
  double maxStaticBiasRads = 0.35,
}) {
  final n = accelMps2.length;
  if (n == 0) {
    return const [];
  }
  final accelOk = List<bool>.generate(
    n,
    (i) =>
        (accelMps2[i].norm - SlopeProtocol.gravityMps2).abs() < maxAccelDevMps2,
  );
  if (n >= 10) {
    final sx = <double>[];
    final sy = <double>[];
    final sz = <double>[];
    final step = math.max(1, n ~/ 20000);
    for (var i = 0; i < n; i += step) {
      if (!accelOk[i] || gyroRads[i].norm >= maxStaticBiasRads) {
        continue;
      }
      final prev = i > 0 ? gyroRads[i - 1] : gyroRads[0];
      if ((gyroRads[i] - prev).norm < 0.05) {
        sx.add(gyroRads[i].x);
        sy.add(gyroRads[i].y);
        sz.add(gyroRads[i].z);
      }
    }
    if (sx.length >= 10) {
      final biasEst = Vec3(
        percentile(sx, 50.0),
        percentile(sy, 50.0),
        percentile(sz, 50.0),
      );
      return List<bool>.generate(
        n,
        (i) => accelOk[i] && (gyroRads[i] - biasEst).norm < maxGyroNormRads,
      );
    }
  }
  return List<bool>.generate(
    n,
    (i) => accelOk[i] && gyroRads[i].norm < maxGyroNormRads,
  );
}

/// 32-bit microsecond rollover period (`2^32 µs = 4294.967296 s ≈ 71 min 35 s`)
/// of `SlopeLivePacket.t0_us`.
const double uint32UsWrapS = 4294.967296;

/// Summary of repairs applied by [sanitizeImuStream].
class SanitizeReport {
  const SanitizeReport({
    required this.originalSamples,
    required this.cleanedSamples,
    required this.duplicatePacketsRemoved,
    required this.wrap32Repaired,
    required this.timestampJumpsRepaired,
  });

  final int originalSamples;
  final int cleanedSamples;
  final int duplicatePacketsRemoved;
  final int wrap32Repaired;
  final int timestampJumpsRepaired;
}

/// Automatically calibrates `R_{B <- S}` without alignment constraints on the boot clip:
/// 1. Vertical axis `Z_B` and gyro bias from ground-static samples (excluding lifts if masked).
/// 2. Longitudinal axis `+/- X_B` via PCA on angular velocity orthogonal to `Z_B`
///    (restricted to [skiMask] when provided to exclude walking & chairlift swings).
/// 3. 180° sign disambiguation via the banked-turn kinematic invariant (`omega_Y < 0`).
BootCalibration calibrateSensorToBoot(
  List<Vec3> accelSMps2,
  List<Vec3> gyroSRads, {
  double minTurnRateRads = 0.35,
  List<bool>? skiMask,
  List<bool>? groundStaticMask,
}) {
  final n = accelSMps2.length;
  if (n == 0) {
    return const BootCalibration(
      rBootFromSensor: Mat3.identity,
      gyroBiasRads: Vec3.zero,
      staticSamples: 0,
      pcaExplainedRatio: 1.0,
    );
  }

  final staticMask = findStaticMask(accelSMps2, gyroSRads);
  var staticIndices = <int>[
    for (var i = 0; i < n; i++)
      if (staticMask[i]) i,
  ];
  if (groundStaticMask != null && groundStaticMask.length == n) {
    final refined = <int>[
      for (final i in staticIndices)
        if (groundStaticMask[i]) i,
    ];
    if (refined.length >= 10) {
      staticIndices = refined;
    }
  }

  final List<int> calIndices;
  if (staticIndices.length >= 10) {
    calIndices = staticIndices;
  } else {
    final ordered = List<int>.generate(n, (i) => i)
      ..sort((a, b) => gyroSRads[a].norm.compareTo(gyroSRads[b].norm));
    final take = math.min(n, math.max(10, n ~/ 20));
    calIndices = ordered.sublist(0, take);
  }

  var gyroBias = Vec3.zero;
  var meanAcc = Vec3.zero;
  for (final idx in calIndices) {
    gyroBias += gyroSRads[idx];
    meanAcc += accelSMps2[idx];
  }
  gyroBias = gyroBias / calIndices.length.toDouble();
  meanAcc = meanAcc / calIndices.length.toDouble();

  // 1. Vertical unit vector Z_B expressed in sensor frame R_S.
  final zBInS = meanAcc.norm > 1e-6 ? meanAcc.normalized() : Vec3.unitZ;

  // 2. Streaming PCA on angular velocity orthogonal to Z_B (O(1) extra memory).
  final hasSkiMask = skiMask != null && skiMask.length == n;
  var skiCount = 0;
  if (hasSkiMask) {
    for (var i = 0; i < n; i++) {
      if (skiMask[i]) skiCount++;
    }
  }
  final useSki = skiCount >= 20;

  var c00 = 0.0;
  var c01 = 0.0;
  var c02 = 0.0;
  var c11 = 0.0;
  var c12 = 0.0;
  var c22 = 0.0;
  var activeCount = 0;
  final minRateSq = minTurnRateRads * minTurnRateRads;

  void accumCov(double thresholdSq) {
    c00 = 0.0;
    c01 = 0.0;
    c02 = 0.0;
    c11 = 0.0;
    c12 = 0.0;
    c22 = 0.0;
    activeCount = 0;
    for (var i = 0; i < n; i++) {
      if (useSki && !skiMask![i]) {
        continue;
      }
      final wx = gyroSRads[i].x - gyroBias.x;
      final wy = gyroSRads[i].y - gyroBias.y;
      final wz = gyroSRads[i].z - gyroBias.z;
      final dotZ = wx * zBInS.x + wy * zBInS.y + wz * zBInS.z;
      final px = wx - zBInS.x * dotZ;
      final py = wy - zBInS.y * dotZ;
      final pz = wz - zBInS.z * dotZ;
      final pSq = px * px + py * py + pz * pz;
      if (pSq >= thresholdSq) {
        c00 += px * px;
        c01 += px * py;
        c02 += px * pz;
        c11 += py * py;
        c12 += py * pz;
        c22 += pz * pz;
        activeCount++;
      }
    }
  }

  accumCov(minRateSq);
  if (activeCount < 20) {
    final pool = <double>[];
    final step = math.max(1, n ~/ 20000);
    for (var i = 0; i < n; i += step) {
      if (useSki && !skiMask![i]) {
        continue;
      }
      final wx = gyroSRads[i].x - gyroBias.x;
      final wy = gyroSRads[i].y - gyroBias.y;
      final wz = gyroSRads[i].z - gyroBias.z;
      final dotZ = wx * zBInS.x + wy * zBInS.y + wz * zBInS.z;
      final px = wx - zBInS.x * dotZ;
      final py = wy - zBInS.y * dotZ;
      final pz = wz - zBInS.z * dotZ;
      pool.add(math.sqrt(px * px + py * py + pz * pz));
    }
    final thresh = pool.isNotEmpty ? percentile(pool, 60.0) : 0.0;
    accumCov(thresh * thresh);
  }
  if (activeCount == 0) {
    accumCov(0.0);
  }
  final invCount = 1.0 / math.max(1, activeCount);
  final cov = Mat3(
    c00 * invCount,
    c01 * invCount,
    c02 * invCount,
    c01 * invCount,
    c11 * invCount,
    c12 * invCount,
    c02 * invCount,
    c12 * invCount,
    c22 * invCount,
  );

  final eig = symmetricEigen3x3(cov);
  var xCand = eig.vectors[0] - zBInS * eig.vectors[0].dot(zBInS);
  if (xCand.norm < 1e-6) {
    // Fallback orthogonal vector if signal is completely static.
    final ref = zBInS.x.abs() < 0.9 ? Vec3.unitX : Vec3.unitY;
    xCand = ref - zBInS * ref.dot(zBInS);
  }
  xCand = xCand.normalized();
  var yCand = zBInS.cross(xCand).normalized();

  final denom = eig.values[0] + eig.values[1];
  final pcaRatio = denom > 1e-12 ? eig.values[0] / denom : 1.0;

  // 3. 180° disambiguation via banked-turn invariant:
  // When +X points forward, mean(omega_Y) < 0 during banked turns.
  final absOmegaZSample = <double>[];
  final sampleStep = math.max(1, n ~/ 20000);
  for (var i = 0; i < n; i += sampleStep) {
    if (useSki && !skiMask![i]) {
      continue;
    }
    final wx = gyroSRads[i].x - gyroBias.x;
    final wy = gyroSRads[i].y - gyroBias.y;
    final wz = gyroSRads[i].z - gyroBias.z;
    absOmegaZSample.add((wx * zBInS.x + wy * zBInS.y + wz * zBInS.z).abs());
  }
  final turnThresh =
      absOmegaZSample.isNotEmpty ? percentile(absOmegaZSample, 65.0) : 0.0;
  var sumOmegaY = 0.0;
  var turnCount = 0;
  for (var i = 0; i < n; i++) {
    if (useSki && !skiMask![i]) {
      continue;
    }
    final wx = gyroSRads[i].x - gyroBias.x;
    final wy = gyroSRads[i].y - gyroBias.y;
    final wz = gyroSRads[i].z - gyroBias.z;
    final oz = (wx * zBInS.x + wy * zBInS.y + wz * zBInS.z).abs();
    if (oz >= turnThresh) {
      sumOmegaY += wx * yCand.x + wy * yCand.y + wz * yCand.z;
      turnCount++;
    }
  }
  if (turnCount > 0 && (sumOmegaY / turnCount) > 0.0) {
    xCand = -xCand;
    yCand = -yCand;
  }

  return BootCalibration(
    rBootFromSensor: Mat3.fromRows(xCand, yCand, zBInS),
    gyroBiasRads: gyroBias,
    staticSamples: calIndices.length,
    pcaExplainedRatio: pcaRatio,
  );
}

/// Applies [cal] to express accelerations and bias-free angular rates in boot frame R_B.
(List<Vec3> accelB, List<Vec3> gyroB) applyBootCalibration(
  List<Vec3> accelSMps2,
  List<Vec3> gyroSRads,
  BootCalibration cal,
) {
  final n = accelSMps2.length;
  final accelB = List<Vec3>.generate(
    n,
    (i) => cal.rBootFromSensor.mulVec(accelSMps2[i]),
  );
  final gyroB = List<Vec3>.generate(
    n,
    (i) => cal.rBootFromSensor.mulVec(gyroSRads[i] - cal.gyroBiasRads),
  );
  return (accelB, gyroB);
}

/// Linear clock drift synchronizer `t_phone = alpha * t_sensor + beta`
/// for BLE NTP-like `Sync` ping-pong exchanges (target < 5 ms alignment).
class ClockSynchronizer {
  ClockSynchronizer({this.maxRttS = 0.060});

  final double maxRttS;
  final List<double> _tSensor = <double>[];
  final List<double> _tPhoneMid = <double>[];
  double? _lastRttMs;

  int get exchangeCount => _tSensor.length;
  bool get hasExchange => _tSensor.isNotEmpty;
  double? get lastRttMs => _lastRttMs;

  /// Estimated quartz drift in parts-per-million (`(alpha - 1) * 1e6`) once >= 2 exchanges exist.
  double? get estimatedDriftPpm {
    final fit = _fitLinear();
    if (fit == null) {
      return null;
    }
    return (fit.$1 - 1.0) * 1e6;
  }

  /// Conservative clock alignment uncertainty in milliseconds (combines RTT/2 and fit residual).
  double? get estimatedUncertaintyMs {
    if (_lastRttMs == null) {
      return null;
    }
    final halfRttMs = _lastRttMs! * 0.5;
    final fit = _fitLinear();
    if (fit == null || _tSensor.length < 3) {
      return halfRttMs;
    }
    final (alpha, beta) = fit;
    final ts0 = _tSensor.first;
    final tp0 = _tPhoneMid.first;
    var sumSq = 0.0;
    for (var i = 0; i < _tSensor.length; i++) {
      final pred = tp0 + alpha * (_tSensor[i] - ts0) + beta;
      final errMs = (pred - _tPhoneMid[i]) * 1000.0;
      sumSq += errMs * errMs;
    }
    final rmsMs = math.sqrt(sumSq / _tSensor.length);
    return math.max(halfRttMs, rmsMs);
  }

  /// Records a ping-pong exchange if its RTT is within `[0, maxRttS]`.
  ///
  /// Automatically resets the regression window if the sensor clock rebooted
  /// (woke from deep sleep: `t2SensorS` went backward or offset jumped > 2 s).
  bool addExchange(double t1PhoneS, double t2SensorS, double t3PhoneS) {
    final rtt = t3PhoneS - t1PhoneS;
    if (rtt < 0.0 || rtt > maxRttS) {
      return false;
    }
    final tMid = 0.5 * (t1PhoneS + t3PhoneS);
    if (_tSensor.isNotEmpty) {
      final prevOffset = _tPhoneMid.last - _tSensor.last;
      final newOffset = tMid - t2SensorS;
      if (t2SensorS < _tSensor.last - 1.0 ||
          (newOffset - prevOffset).abs() > 2.0) {
        _tSensor.clear();
        _tPhoneMid.clear();
      }
    }
    _lastRttMs = rtt * 1000.0;
    _tSensor.add(t2SensorS);
    _tPhoneMid.add(tMid);
    return true;
  }

  /// Unwraps a 32-bit `LiveData.t0_us` timestamp (in seconds, modulo 4294.967296 s)
  /// against the latest 64-bit `Sync` sensor timestamp.
  double unwrapSensorTimestamp32(double t32SensorS) {
    if (_tSensor.isEmpty) {
      return t32SensorS;
    }
    final ref = _tSensor.last;
    final wraps = ((ref - t32SensorS) / uint32UsWrapS).round();
    return t32SensorS + wraps * uint32UsWrapS;
  }

  (double alpha, double beta)? _fitLinear() {
    if (_tSensor.length < 2) {
      return null;
    }
    final ts0 = _tSensor.first;
    final tp0 = _tPhoneMid.first;
    var num = 0.0;
    var denom = 0.0;
    for (var i = 0; i < _tSensor.length; i++) {
      final ds = _tSensor[i] - ts0;
      final dp = _tPhoneMid[i] - tp0;
      num += ds * dp;
      denom += ds * ds;
    }
    if (denom < 1e-9) {
      return null;
    }
    final alpha = num / denom;
    if (alpha < 0.99 || alpha > 1.01) {
      return null;
    }
    var sumBeta = 0.0;
    for (var i = 0; i < _tSensor.length; i++) {
      sumBeta += (_tPhoneMid[i] - tp0) - alpha * (_tSensor[i] - ts0);
    }
    final beta = sumBeta / _tSensor.length;
    return (alpha, beta);
  }

  /// Maps a single sensor timestamp (seconds) to phone clock time (seconds).
  double mapSingle(double tSensorS) => mapSensorToPhone([tSensorS]).first;

  /// Maps sensor timestamps (seconds) into phone clock time (seconds).
  List<double> mapSensorToPhone(List<double> tSensorS) {
    if (_tSensor.isEmpty) {
      return List<double>.from(tSensorS);
    }
    if (_tSensor.length == 1) {
      final offset = _tPhoneMid.first - _tSensor.first;
      return [for (final t in tSensorS) t + offset];
    }

    final fit = _fitLinear();
    if (fit == null) {
      final latestOff = _tPhoneMid.last - _tSensor.last;
      return [for (final t in tSensorS) t + latestOff];
    }

    final (alpha, beta) = fit;
    final ts0 = _tSensor.first;
    final tp0 = _tPhoneMid.first;
    return [for (final t in tSensorS) tp0 + alpha * (t - ts0) + beta];
  }
}

/// Cleans a decoded [ImuStream] against legacy BLE recording defects:
/// 1. Deduplicates identical consecutive 10-sample BLE live packets.
/// 2. Repairs 32-bit `t0_us` wraps (`-4294.97 s`) and non-monotonic timestamp jumps.
/// Leaves clean monotonic streams untouched.
(ImuStream stream, SanitizeReport report) sanitizeImuStream(
  ImuStream stream, {
  int livePacketSamples = SlopeProtocol.liveBatchSamples,
  double maxValidDtS = 2.0,
}) {
  final nOrig = stream.length;
  if (nOrig < 2) {
    return (
      stream,
      SanitizeReport(
        originalSamples: nOrig,
        cleanedSamples: nOrig,
        duplicatePacketsRemoved: 0,
        wrap32Repaired: 0,
        timestampJumpsRepaired: 0,
      ),
    );
  }

  // 1. Detect consecutive identical 10-sample BLE packets.
  Uint8List? keepMask;
  var dupPkts = 0;
  final nPkts = nOrig ~/ livePacketSamples;
  for (var p = 1; p < nPkts; p++) {
    final baseCur = p * livePacketSamples;
    final basePrev = (p - 1) * livePacketSamples;
    var identical = true;
    for (var k = 0; k < livePacketSamples; k++) {
      final a0 = stream.accelMps2[basePrev + k];
      final a1 = stream.accelMps2[baseCur + k];
      final g0 = stream.gyroRads[basePrev + k];
      final g1 = stream.gyroRads[baseCur + k];
      if (a0.x != a1.x ||
          a0.y != a1.y ||
          a0.z != a1.z ||
          g0.x != g1.x ||
          g0.y != g1.y ||
          g0.z != g1.z ||
          stream.vibRmsMps2[basePrev + k] != stream.vibRmsMps2[baseCur + k]) {
        identical = false;
        break;
      }
    }
    if (identical) {
      keepMask ??= Uint8List(nOrig)..fillRange(0, nOrig, 1);
      dupPkts++;
      for (var k = 0; k < livePacketSamples; k++) {
        keepMask[baseCur + k] = 0;
      }
    }
  }

  List<double> tS;
  List<Vec3> acc;
  List<Vec3> gyr;
  List<double> vib;
  List<double>? press;

  if (keepMask == null) {
    // Zero-copy fast path when no duplicate BLE packets exist.
    tS = stream.tS;
    acc = stream.accelMps2;
    gyr = stream.gyroRads;
    vib = stream.vibRmsMps2;
    press = stream.pressurePa;
  } else {
    final keptLen = nOrig - dupPkts * livePacketSamples;
    final newT = Float64List(keptLen);
    final newAcc = List<Vec3>.filled(keptLen, Vec3.zero);
    final newGyr = List<Vec3>.filled(keptLen, Vec3.zero);
    final newVib = Float64List(keptLen);
    final newPress = stream.pressurePa != null ? Float64List(keptLen) : null;
    var out = 0;
    for (var i = 0; i < nOrig; i++) {
      if (keepMask[i] == 0) continue;
      newT[out] = stream.tS[i];
      newAcc[out] = stream.accelMps2[i];
      newGyr[out] = stream.gyroRads[i];
      newVib[out] = stream.vibRmsMps2[i];
      if (newPress != null) {
        newPress[out] = stream.pressurePa![i];
      }
      out++;
    }
    tS = newT;
    acc = newAcc;
    gyr = newGyr;
    vib = newVib;
    press = newPress;
  }

  // 2. Repair 32-bit wraps and non-monotonic jumps.
  var hasDefect = false;
  final validDts = <double>[];
  final dtSampleStep = math.max(1, tS.length ~/ 20000);
  for (var i = 1; i < tS.length; i++) {
    final d = tS[i] - tS[i - 1];
    if (i % dtSampleStep == 0 && d > 1e-4 && d < 0.05) {
      validDts.add(d);
    }
    if (d <= 0.0 || d > maxValidDtS) {
      hasDefect = true;
    }
  }

  var wrapRepaired = 0;
  var jumpsRepaired = 0;
  if (hasDefect && tS.length >= 2) {
    final nomDt = validDts.isNotEmpty
        ? percentile(validDts, 50.0)
        : 1.0 / SlopeProtocol.streamOdrHz;
    final cleanT = Float64List(tS.length);
    cleanT[0] = tS.first;
    for (var i = 1; i < tS.length; i++) {
      final d = tS[i] - tS[i - 1];
      if (d > 0.0 && d <= maxValidDtS) {
        cleanT[i] = cleanT[i - 1] + d;
      } else if ((d + uint32UsWrapS).abs() <= 2.0) {
        wrapRepaired++;
        final dUnwrapped = d + uint32UsWrapS;
        cleanT[i] = cleanT[i - 1] +
            (dUnwrapped > 0.0 && dUnwrapped <= maxValidDtS
                ? dUnwrapped
                : nomDt);
      } else {
        jumpsRepaired++;
        cleanT[i] = cleanT[i - 1] + nomDt;
      }
    }
    tS = cleanT;
  } else if (keepMask == null) {
    return (
      stream,
      SanitizeReport(
        originalSamples: nOrig,
        cleanedSamples: nOrig,
        duplicatePacketsRemoved: 0,
        wrap32Repaired: 0,
        timestampJumpsRepaired: 0,
      ),
    );
  }

  final cleaned = ImuStream(
    tS: tS,
    accelMps2: acc,
    gyroRads: gyr,
    vibRmsMps2: vib,
    pressurePa: press,
    bootSide: stream.bootSide,
    isSimulated: stream.isSimulated,
  );
  return (
    cleaned,
    SanitizeReport(
      originalSamples: nOrig,
      cleanedSamples: tS.length,
      duplicatePacketsRemoved: dupPkts,
      wrap32Repaired: wrapRepaired,
      timestampJumpsRepaired: jumpsRepaired,
    ),
  );
}

/// Result of the on-snow simultaneous boot-tap check (`docs/validation-protocol.md`).
class ShockSyncCheckResult {
  const ShockSyncCheckResult({
    required this.matchedShocks,
    required this.rightShocks,
    required this.leftShocks,
    this.meanDeltaMs,
    this.maxDeltaMs,
  });

  final int matchedShocks;
  final int rightShocks;
  final int leftShocks;
  final double? meanDeltaMs;
  final double? maxDeltaMs;

  bool get passedTarget5ms =>
      matchedShocks >= 2 && maxDeltaMs != null && maxDeltaMs! < 5.0;
}

/// Validates dual-sensor (`SLOPE-R` vs `SLOPE-L`) clock synchronization against
/// simultaneous boot taps (target `< 5 ms`, `docs/validation-protocol.md`).
ShockSyncCheckResult checkShockSyncAlignment(
  List<double> tRightS,
  List<Vec3> accRightMps2,
  List<double> tLeftS,
  List<Vec3> accLeftMps2, {
  double thresholdG = 4.0,
  double maxPairDeltaS = 0.25,
}) {
  final impR = detectSyncImpacts(tRightS, accRightMps2, thresholdG: thresholdG);
  final impL = detectSyncImpacts(tLeftS, accLeftMps2, thresholdG: thresholdG);
  if (impR.isEmpty || impL.isEmpty) {
    return ShockSyncCheckResult(
      matchedShocks: 0,
      rightShocks: impR.length,
      leftShocks: impL.length,
    );
  }

  final deltasMs = <double>[];
  final usedLeft = <int>{};
  for (final tr in impR) {
    var bestIdx = -1;
    var bestAbs = maxPairDeltaS;
    for (var j = 0; j < impL.length; j++) {
      if (usedLeft.contains(j)) {
        continue;
      }
      final d = (tr - impL[j]).abs();
      if (d <= bestAbs) {
        bestAbs = d;
        bestIdx = j;
      }
    }
    if (bestIdx >= 0) {
      usedLeft.add(bestIdx);
      deltasMs.add(bestAbs * 1000.0);
    }
  }

  if (deltasMs.isEmpty) {
    return ShockSyncCheckResult(
      matchedShocks: 0,
      rightShocks: impR.length,
      leftShocks: impL.length,
    );
  }

  final meanMs = deltasMs.reduce((a, b) => a + b) / deltasMs.length;
  final maxMs = deltasMs.reduce(math.max);
  return ShockSyncCheckResult(
    matchedShocks: deltasMs.length,
    rightShocks: impR.length,
    leftShocks: impL.length,
    meanDeltaMs: meanMs,
    maxDeltaMs: maxMs,
  );
}

/// Detects impulsive sync impacts (boot/pole taps >= [thresholdG]) for < 5 ms alignment.
List<double> detectSyncImpacts(
  List<double> tS,
  List<Vec3> accelMps2, {
  double thresholdG = 5.0,
  double minGapS = 0.18,
}) {
  final n = tS.length;
  final accG = List<double>.generate(
    n,
    (i) => accelMps2[i].norm / SlopeProtocol.gravityMps2,
  );
  final above = <int>[
    for (var i = 0; i < n; i++)
      if (accG[i] >= thresholdG) i,
  ];
  if (above.isEmpty) {
    return const [];
  }

  final impacts = <double>[];
  var i = 0;
  while (i < above.length) {
    var j = i;
    while (
        j + 1 < above.length && (tS[above[j + 1]] - tS[above[j]]) <= minGapS) {
      j++;
    }
    var peakIdx = above[i];
    for (var k = i + 1; k <= j; k++) {
      if (accG[above[k]] > accG[peakIdx]) {
        peakIdx = above[k];
      }
    }
    impacts.add(tS[peakIdx]);
    i = j + 1;
  }
  return impacts;
}

/// Estimates `offsetS` such that `t_gps ≈ t_imu + offsetS` via local Pearson cross-correlation.
(double offsetS, double correlationScore) alignImuToGpsByActivity(
  List<double> tImuS,
  List<Vec3> gyroImuRads,
  List<double> tGpsS,
  List<Vec3> velGpsEnuMps, {
  double gridDtS = 1.0,
}) {
  if (tImuS.length < 10 || tGpsS.length < 10) {
    return (0.0, 0.0);
  }

  var nonMono = false;
  final posDts = <double>[];
  for (var i = 1; i < tImuS.length; i++) {
    final d = tImuS[i] - tImuS[i - 1];
    if (d <= 0.0) {
      nonMono = true;
    } else if (d < 1.0) {
      posDts.add(d);
    }
  }
  final List<double> tImuRel;
  if (nonMono) {
    final nomDt = posDts.isNotEmpty
        ? percentile(posDts, 50.0)
        : 1.0 / SlopeProtocol.streamOdrHz;
    tImuRel = List<double>.filled(tImuS.length, 0.0);
    for (var i = 1; i < tImuS.length; i++) {
      final d = tImuS[i] - tImuS[i - 1];
      tImuRel[i] = tImuRel[i - 1] + (d > 0.0 && d < 2.0 ? d : nomDt);
    }
  } else {
    tImuRel = [for (final t in tImuS) t - tImuS.first];
  }
  final nImu = math.max(2, (tImuRel.last / gridDtS).floor() + 1);
  final tImuGrid = List<double>.generate(nImu, (i) => i * gridDtS);
  final gyroActRaw = [
    for (final g in gyroImuRads) (g.norm / 0.8).clamp(0.0, 1.5),
  ];
  final aRaw = linearInterp(tImuGrid, tImuRel, gyroActRaw);

  final tGpsRel = [for (final t in tGpsS) t - tGpsS.first];
  final nGps = math.max(2, (tGpsRel.last / gridDtS).floor() + 1);
  final tGpsGrid = List<double>.generate(nGps, (i) => i * gridDtS);
  final gpsActRaw = [
    for (final v in velGpsEnuMps)
      (math.sqrt(v.x * v.x + v.y * v.y) / 8.0).clamp(0.0, 1.5),
  ];
  final bRaw = linearInterp(tGpsGrid, tGpsRel, gpsActRaw);

  var bestScore = -2.0;
  var bestLag = 0;
  final minOverlap = math.max(5, (0.5 * aRaw.length).floor());

  for (var lag = -(aRaw.length - minOverlap);
      lag <= bRaw.length - minOverlap;
      lag++) {
    final startB = math.max(0, lag);
    final endB = math.min(bRaw.length, lag + aRaw.length);
    final overlap = endB - startB;
    if (overlap < minOverlap) {
      continue;
    }
    final startA = startB - lag;

    var meanA = 0.0;
    var meanB = 0.0;
    for (var k = 0; k < overlap; k++) {
      meanA += aRaw[startA + k];
      meanB += bRaw[startB + k];
    }
    meanA /= overlap;
    meanB /= overlap;

    var dot = 0.0;
    var normA2 = 0.0;
    var normB2 = 0.0;
    for (var k = 0; k < overlap; k++) {
      final da = aRaw[startA + k] - meanA;
      final db = bRaw[startB + k] - meanB;
      dot += da * db;
      normA2 += da * da;
      normB2 += db * db;
    }
    final denom = math.sqrt(normA2 * normB2);
    if (denom < 1e-6) {
      continue;
    }
    final score = dot / denom;
    if (score > bestScore) {
      bestScore = score;
      bestLag = lag;
    }
  }

  final offsetS = (tGpsS.first - tImuS.first) + bestLag * gridDtS;
  return (offsetS, bestScore.clamp(-1.0, 1.0));
}
