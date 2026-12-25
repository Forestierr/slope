import 'dart:math' as math;

import 'package:slope_mobile/core/dsp/calibration.dart';
import 'package:slope_mobile/core/dsp/geometry.dart';
import 'package:slope_mobile/core/dsp/mahony_filter.dart';
import 'package:slope_mobile/core/dsp/metrics.dart';
import 'package:slope_mobile/core/formats/gps_formats.dart';
import 'package:slope_mobile/core/math/vec3.dart';
import 'package:slope_mobile/core/protocol/slope_protocol.dart';

/// Synthetic ski run dataset with exact 3D physical ground truth.
class SimulatedRun {
  const SimulatedRun({
    required this.imu104,
    required this.gps1Hz,
    required this.trueEdgeAngle104Rad,
    required this.trueRBootFromSensor,
    required this.trueGyroBiasRads,
    required this.trueSlopeNormalEnu,
  });

  final ImuStream imu104;
  final GpsTrack gps1Hz;
  final List<double> trueEdgeAngle104Rad;
  final Mat3 trueRBootFromSensor;
  final Vec3 trueGyroBiasRads;
  final Vec3 trueSlopeNormalEnu;
}

/// Complete output of the offline Slope analysis pipeline.
class PipelineOutput {
  const PipelineOutput({
    required this.calibration,
    required this.quatsWb,
    required this.slopeNormals104Enu,
    required this.edgeAngleRad,
    required this.summary,
    this.states = const [],
  });

  final BootCalibration calibration;
  final List<Quat> quatsWb;
  final List<Vec3> slopeNormals104Enu;
  final List<double> edgeAngleRad;
  final SessionSummary summary;
  final List<ActivityState> states;
}

class _GaussianRng {
  _GaussianRng(int seed) : _rng = math.Random(seed);

  final math.Random _rng;
  double? _spare;

  double nextNormal(double stdDev) {
    if (_spare != null) {
      final val = _spare!;
      _spare = null;
      return val * stdDev;
    }
    var u1 = 0.0;
    while (u1 <= 1e-12) {
      u1 = _rng.nextDouble();
    }
    final u2 = _rng.nextDouble();
    final mag = math.sqrt(-2.0 * math.log(u1));
    _spare = mag * math.sin(2.0 * math.pi * u2);
    return mag * math.cos(2.0 * math.pi * u2) * stdDev;
  }
}

double _tanh(double x) {
  if (x > 20) {
    return 1.0;
  }
  if (x < -20) {
    return -1.0;
  }
  final ep = math.exp(x);
  final em = math.exp(-x);
  return (ep - em) / (ep + em);
}

/// Simulates a 3D skier descending a tilted slope (`slopeDeg`) at 416 Hz IMU + 1 Hz GPS,
/// with misaligned boot clip, gyro bias, centripetal loads (1.5-2.2 g), and 50-190 Hz chatter.
///
/// Modes: `'carving'`, `'skidding'`, or `'mixed'`.
SimulatedRun simulateSkiRun({
  double durationSkiS = 24.0,
  double staticStartS = 4.0,
  double slopeDeg = 22.0,
  double aspectDeg = 0.0,
  double speedMps = 14.0,
  double turnFreqHz = 0.35,
  double maxHeadingSwingDeg = 38.0,
  double extraAngulationDeg = 8.0,
  String mode = 'carving',
  (double, double, double) mountAnglesDeg = (18.0, -14.0, 11.0),
  int seed = 42,
}) {
  final rng = _GaussianRng(seed);
  const fs = SlopeProtocol.imuInternalOdrHz * 1.0;
  const dt = 1.0 / fs;
  final totalS = staticStartS + durationSkiS;
  final n = (totalS * fs).round();
  final t = List<double>.generate(n, (i) => i * dt);

  final alpha = degToRad(slopeDeg);
  final aspect = degToRad(aspectDeg);
  final nPiste = slopeNormalFromAngles(alpha, aspect);

  final dFall = Vec3(
    math.cos(alpha) * math.sin(aspect),
    math.cos(alpha) * math.cos(aspect),
    -math.sin(alpha),
  );
  final dCross = nPiste.cross(dFall).normalized();

  final psiMax = degToRad(maxHeadingSwingDeg);
  final omegaTurn = 2.0 * math.pi * turnFreqHz;

  final vMag = List<double>.filled(n, 0.0);
  final uForward = List<Vec3>.filled(n, Vec3.unitY);
  final velW = List<Vec3>.filled(n, Vec3.zero);
  final posW = List<Vec3>.filled(n, Vec3.zero);

  var cumPos = Vec3.zero;
  for (var i = 0; i < n; i++) {
    final tau = math.max(0.0, t[i] - staticStartS);
    final ramp = (tau / 1.5).clamp(0.0, 1.0);
    final rampSmooth = ramp * ramp * (3.0 - 2.0 * ramp);
    vMag[i] = speedMps * rampSmooth;

    final psi = psiMax * math.sin(omegaTurn * tau) * rampSmooth;
    final uf = dFall * math.cos(psi) + dCross * math.sin(psi);
    uForward[i] = uf;
    velW[i] = uf * vMag[i];
    cumPos = cumPos + velW[i] * dt;
    posW[i] = cumPos;
  }

  // Exact kinematic acceleration a_kin = dv/dt + g0 * U.
  final axW = numericalGradient([for (final v in velW) v.x], t);
  final ayW = numericalGradient([for (final v in velW) v.y], t);
  final azW = numericalGradient([for (final v in velW) v.z], t);
  final specificForceW = List<Vec3>.generate(
    n,
    (i) => Vec3(axW[i], ayW[i], azW[i] + SlopeProtocol.gravityMps2),
  );

  final rWb = List<Mat3>.filled(n, Mat3.identity);
  final trueEdge = List<double>.filled(n, 0.0);
  final angExtraRad = degToRad(extraAngulationDeg);

  for (var i = 0; i < n; i++) {
    if (vMag[i] < 0.05) {
      final xb0 = Vec3(math.sin(aspect), math.cos(aspect), 0.0);
      const zb0 = Vec3.unitZ;
      final yb0 = zb0.cross(xb0);
      rWb[i] = Mat3.fromColumns(xb0, yb0, zb0);
      trueEdge[i] = 0.0;
    } else {
      final xb = uForward[i];
      final yFlat = nPiste.cross(xb).normalized();
      final fLatLeft = specificForceW[i].dot(yFlat);
      final fNormPiste = specificForceW[i].dot(nPiste);

      final thetaBal = math.atan2(-fLatLeft, math.max(1.0, fNormPiste));
      final theta = thetaBal + angExtraRad * _tanh(thetaBal / 0.25);
      trueEdge[i] = theta;

      final ct = math.cos(theta);
      final st = math.sin(theta);
      final yb = yFlat * ct + nPiste * st;
      final zb = nPiste * ct - yFlat * st;
      rWb[i] = Mat3.fromColumns(xb, yb, zb);
    }
  }

  // Exact body-frame angular velocity Omega_x = R^T * dR/dt.
  final gyroBTrue = List<Vec3>.filled(n, Vec3.zero);
  final accelBClean = List<Vec3>.filled(n, Vec3.zero);
  for (var i = 0; i < n; i++) {
    final iPrev = math.max(0, i - 1);
    final iNext = math.min(n - 1, i + 1);
    final span = math.max(dt, t[iNext] - t[iPrev]);
    final rPrev = rWb[iPrev];
    final rNext = rWb[iNext];
    final dR = Mat3(
      (rNext.m00 - rPrev.m00) / span,
      (rNext.m01 - rPrev.m01) / span,
      (rNext.m02 - rPrev.m02) / span,
      (rNext.m10 - rPrev.m10) / span,
      (rNext.m11 - rPrev.m11) / span,
      (rNext.m12 - rPrev.m12) / span,
      (rNext.m20 - rPrev.m20) / span,
      (rNext.m21 - rPrev.m21) / span,
      (rNext.m22 - rPrev.m22) / span,
    );
    final rt = rWb[i].transposed;
    final skew = rt.mulMat(dR);
    gyroBTrue[i] = Vec3(
      0.5 * (skew.m21 - skew.m12),
      0.5 * (skew.m02 - skew.m20),
      0.5 * (skew.m10 - skew.m01),
    );
    accelBClean[i] = rt.mulVec(specificForceW[i]);
  }

  final rBootFromSensor = Mat3.fromEulerZyx(
    degToRad(mountAnglesDeg.$1),
    degToRad(mountAnglesDeg.$2),
    degToRad(mountAnglesDeg.$3),
  );
  final rSensorFromBoot = rBootFromSensor.transposed;
  const trueGyroBias = Vec3(0.018, -0.012, 0.009);

  final accelS = List<Vec3>.filled(n, Vec3.zero);
  final gyroS = List<Vec3>.filled(n, Vec3.zero);

  for (var i = 0; i < n; i++) {
    var chatter = Vec3.zero;
    if (vMag[i] > 1.0) {
      final tau = math.max(0.0, t[i] - staticStartS);
      final isSkid = switch (mode) {
        'carving' => false,
        'skidding' => true,
        _ => tau > (0.5 * durationSkiS),
      };
      final edgeFactor =
          0.4 + 0.6 * math.min(1.0, trueEdge[i].abs() / degToRad(35.0));
      // Real-snow calibrated 50-190 Hz amplitudes (~0.15 g RMS carving vs ~2.1 g RMS skidding).
      final amp = (isSkid ? 34.0 : 2.2) * edgeFactor;
      final lat = amp *
          (0.7 * math.sin(2.0 * math.pi * 95.0 * t[i]) +
              0.5 * math.sin(2.0 * math.pi * 142.0 * t[i] + 0.7));
      chatter = Vec3(0.0, lat, 0.35 * lat);
    }

    final aRaw = rSensorFromBoot.mulVec(accelBClean[i] + chatter);
    final gRaw = rSensorFromBoot.mulVec(gyroBTrue[i]) + trueGyroBias;
    accelS[i] = Vec3(
      aRaw.x + rng.nextNormal(0.04),
      aRaw.y + rng.nextNormal(0.04),
      aRaw.z + rng.nextNormal(0.04),
    );
    gyroS[i] = Vec3(
      gRaw.x + rng.nextNormal(0.003),
      gRaw.y + rng.nextNormal(0.003),
      gRaw.z + rng.nextNormal(0.003),
    );
  }

  final (t104, acc104, gyr104, vib104) = decimate416To104(t, accelS, gyroS);
  final imu104 = ImuStream(
    tS: t104,
    accelMps2: acc104,
    gyroRads: gyr104,
    vibRmsMps2: vib104,
    isSimulated: true,
  );

  final trueEdge104 = <double>[
    for (var i = 3; i < n; i += SlopeProtocol.decimationFactor) trueEdge[i],
  ];

  // Subsample GPS at 1 Hz (synthesizing realistic WGS84 around Zermatt 46.02°N, 7.75°E, 2800m).
  const refLat = 46.0207;
  const refLon = 7.7491;
  const refAlt = 2800.0;
  final cosLat = math.cos(degToRad(refLat));
  final gpsStep = fs.round();
  final tGps = <double>[];
  final posGps = <Vec3>[];
  final velGps = <Vec3>[];
  final latGps = <double>[];
  final lonGps = <double>[];
  final altGps = <double>[];

  for (var i = 0; i < n; i += gpsStep) {
    tGps.add(t[i]);
    final p = Vec3(
      posW[i].x + rng.nextNormal(0.15),
      posW[i].y + rng.nextNormal(0.15),
      posW[i].z + rng.nextNormal(0.15),
    );
    posGps.add(p);
    velGps.add(
      Vec3(
        velW[i].x + rng.nextNormal(0.08),
        velW[i].y + rng.nextNormal(0.08),
        velW[i].z + rng.nextNormal(0.08),
      ),
    );
    latGps.add(refLat + radToDeg(p.y / 6378137.0));
    lonGps.add(refLon + radToDeg(p.x / (6378137.0 * cosLat)));
    altGps.add(refAlt + p.z);
  }

  final gpsTrack = GpsTrack(
    tS: tGps,
    posEnuM: posGps,
    velEnuMps: velGps,
    latDeg: latGps,
    lonDeg: lonGps,
    altM: altGps,
    startUnixS: DateTime.now().toUtc().millisecondsSinceEpoch / 1000.0,
  );

  return SimulatedRun(
    imu104: imu104,
    gps1Hz: gpsTrack,
    trueEdgeAngle104Rad: trueEdge104,
    trueRBootFromSensor: rBootFromSensor,
    trueGyroBiasRads: trueGyroBias,
    trueSlopeNormalEnu: nPiste,
  );
}

/// Runs the full offline Slope algorithmic pipeline on a 104 Hz IMU stream + GPS track.
PipelineOutput runOfflinePipeline(ImuStream imu, GpsTrack gps) {
  final (cleanImu, _) = sanitizeImuStream(imu);
  final vHGps = [
    for (final v in gps.velEnuMps) math.sqrt(v.x * v.x + v.y * v.y),
  ];
  final vUGps = [for (final v in gps.velEnuMps) v.z];
  final vH104 = linearInterp(cleanImu.tS, gps.tS, vHGps);
  final vU104 = linearInterp(cleanImu.tS, gps.tS, vUGps);

  var skiCount = 0;
  var groundStaticCount = 0;
  final gpsSkiMask = List<bool>.generate(cleanImu.length, (i) {
    final ok = vH104[i] > 2.5 && vU104[i] < -0.25;
    if (ok) skiCount++;
    return ok;
  });
  final gpsGroundStatic = List<bool>.generate(cleanImu.length, (i) {
    final ok = vH104[i] < 0.8 && vU104[i].abs() < 0.25;
    if (ok) groundStaticCount++;
    return ok;
  });

  final cal = calibrateSensorToBoot(
    cleanImu.accelMps2,
    cleanImu.gyroRads,
    skiMask: skiCount >= 50 ? gpsSkiMask : null,
    groundStaticMask: groundStaticCount >= 20 ? gpsGroundStatic : null,
  );
  final (accelB, gyroB) =
      applyBootCalibration(cleanImu.accelMps2, cleanImu.gyroRads, cal);

  final quats = estimateAttitudeMahony(
    cleanImu.tS,
    accelB,
    gyroB,
    tGpsS: gps.tS,
    velGpsEnuMps: gps.velEnuMps,
  );

  final normalsGps = estimateSlopeNormalsFromGps(gps.tS, gps.posEnuM);
  final nx =
      linearInterp(cleanImu.tS, gps.tS, [for (final v in normalsGps) v.x]);
  final ny =
      linearInterp(cleanImu.tS, gps.tS, [for (final v in normalsGps) v.y]);
  final nz =
      linearInterp(cleanImu.tS, gps.tS, [for (final v in normalsGps) v.z]);
  final normals104 = List<Vec3>.generate(
    cleanImu.length,
    (i) => Vec3(nx[i], ny[i], nz[i]).normalized(),
  );

  final edgeRad = List<double>.generate(cleanImu.length, (i) {
    final rot = quats[i].toRotMat();
    return computeEdgeAngle(rot.col0, rot.col2, normals104[i]);
  });

  final states = classifyActivity(
    cleanImu.tS,
    gyroB,
    tGpsS: gps.tS,
    velGpsEnuMps: gps.velEnuMps,
  );
  final activeMask = [for (final s in states) s == ActivityState.skiing];
  final speed3dGps = [for (final v in gps.velEnuMps) v.norm];
  final speed104 = linearInterp(cleanImu.tS, gps.tS, speed3dGps);
  final summary = segmentTurnsAndScore(
    cleanImu.tS,
    edgeRad,
    accelB,
    cleanImu.vibRmsMps2,
    activeMask: activeMask,
    speedMps: speed104,
  );

  return PipelineOutput(
    calibration: cal,
    quatsWb: quats,
    slopeNormals104Enu: normals104,
    edgeAngleRad: edgeRad,
    summary: summary,
    states: states,
  );
}
