import 'dart:math' as math;

import 'package:slope_mobile/core/math/vec3.dart';
import 'package:slope_mobile/core/protocol/slope_protocol.dart';

// Exact 2nd-order Butterworth coefficients at 416 Hz (identical to slope_dsp.h & Python).
const (double, double, double) _lp30B = (0.038529266, 0.077058532, 0.038529266);
const (double, double) _lp30A = (-1.373126852, 0.527243917);

const (double, double, double) _hp50B =
    (0.581994825, -1.163989650, 0.581994825);
const (double, double) _hp50A = (-0.980878941, 0.347100359);

const (double, double, double) _lp190B =
    (0.824986401, 1.649972803, 0.824986401);
const (double, double) _lp190A = (1.619104835, 0.680840770);

List<Vec3> _applyBiquadVec3(
  List<Vec3> x,
  (double, double, double) b,
  (double, double) a,
) {
  final (b0, b1, b2) = b;
  final (a1, a2) = a;
  var z1 = Vec3.zero;
  var z2 = Vec3.zero;
  return List<Vec3>.generate(x.length, (i) {
    final xi = x[i];
    final yi = xi * b0 + z1;
    z1 = xi * b1 - yi * a1 + z2;
    z2 = xi * b2 - yi * a2;
    return yi;
  });
}

/// Decimates 416 Hz raw IMU data to 104 Hz (LP 30 Hz) + computes 50-190 Hz RMS energy
/// on a causal 40-sample (~96 ms) sliding window, matching the firmware DSP pipeline.
(List<double> t104, List<Vec3> acc104, List<Vec3> gyr104, List<double> vib104)
    decimate416To104(
  List<double> t416S,
  List<Vec3> accel416Mps2,
  List<Vec3> gyro416Rads, {
  int rmsWindow = 40,
}) {
  final accLp = _applyBiquadVec3(accel416Mps2, _lp30B, _lp30A);
  final gyrLp = _applyBiquadVec3(gyro416Rads, _lp30B, _lp30A);

  final accHp = _applyBiquadVec3(accel416Mps2, _hp50B, _hp50A);
  final accBp = _applyBiquadVec3(accHp, _lp190B, _lp190A);

  final n = t416S.length;
  final csum = List<double>.filled(n + 1, 0.0);
  for (var i = 0; i < n; i++) {
    csum[i + 1] = csum[i] + accBp[i].normSquared;
  }

  final tOut = <double>[];
  final accOut = <Vec3>[];
  final gyrOut = <Vec3>[];
  final vibOut = <double>[];

  for (var i = SlopeProtocol.decimationFactor - 1;
      i < n;
      i += SlopeProtocol.decimationFactor) {
    final idx1 = i + 1;
    final start = math.max(0, idx1 - rmsWindow);
    final count = idx1 - start;
    final meanSq = math.max(0.0, (csum[idx1] - csum[start]) / count);

    tOut.add(t416S[i]);
    accOut.add(accLp[i]);
    gyrOut.add(gyrLp[i]);
    vibOut.add(math.sqrt(meanSq));
  }

  return (tOut, accOut, gyrOut, vibOut);
}

Quat _initialQuatFromGravityAndHeading(Vec3 accB0, double hxRaw, double hyRaw) {
  final uInB = accB0.norm > 1e-6 ? accB0.normalized() : Vec3.unitZ;
  final hNorm = math.sqrt(hxRaw * hxRaw + hyRaw * hyRaw);
  final hx = hNorm < 1e-6 ? 0.0 : hxRaw / hNorm;
  final hy = hNorm < 1e-6 ? 1.0 : hyRaw / hNorm;

  const uWorld = Vec3.unitZ;
  final v = uInB.cross(uWorld);
  final s = v.norm;
  final c = uInB.dot(uWorld);

  final Mat3 rTilt;
  if (s < 1e-8) {
    rTilt = c > 0 ? Mat3.identity : const Mat3(1, 0, 0, 0, -1, 0, 0, 0, -1);
  } else {
    final vx = Mat3(0, -v.z, v.y, v.z, 0, -v.x, -v.y, v.x, 0);
    rTilt = Mat3.identity + vx + vx.mulMat(vx) * ((1.0 - c) / (s * s));
  }

  final xbHoriz = rTilt.col0;
  final curYaw = math.atan2(xbHoriz.x, xbHoriz.y);
  final tgtYaw = math.atan2(hx, hy);
  final dyaw = curYaw - tgtYaw;
  final cy = math.cos(dyaw);
  final sy = math.sin(dyaw);
  final rYaw = Mat3(cy, -sy, 0, sy, cy, 0, 0, 0, 1);

  return Quat.fromRotMat(rYaw.mulMat(rTilt));
}

/// 6-DoF Mahony attitude filter with dynamic centripetal acceleration rejection
/// (no magnetometer, see `docs/model.md` § 4).
List<Quat> estimateAttitudeMahony(
  List<double> tS,
  List<Vec3> accelBMps2,
  List<Vec3> gyroBRads, {
  List<double>? tGpsS,
  List<Vec3>? velGpsEnuMps,
  double kpGravity = 0.8,
  double sigmaAccelRel = 0.08,
  double kpYawGps = 0.6,
}) {
  final n = tS.length;
  if (n == 0) {
    return const [];
  }

  var initHx = 0.0;
  var initHy = 1.0;
  final hasGps = tGpsS != null && velGpsEnuMps != null && tGpsS.length >= 2;

  if (hasGps) {
    for (final v in velGpsEnuMps) {
      if (math.sqrt(v.x * v.x + v.y * v.y) > 2.0) {
        initHx = v.x;
        initHy = v.y;
        break;
      }
    }
  }

  final initCount = math.min(50, n);
  var accInit = Vec3.zero;
  for (var i = 0; i < initCount; i++) {
    accInit += accelBMps2[i];
  }
  accInit = accInit / initCount.toDouble();

  var q = _initialQuatFromGravityAndHeading(accInit, initHx, initHy);
  final quats = List<Quat>.filled(n, Quat.identity);
  quats[0] = q;

  var biasDyn = Vec3.zero;
  const kiZupt = 0.02;
  var gpsIdx = 0;

  for (var i = 1; i < n; i++) {
    var dt = tS[i] - tS[i - 1];
    if (dt <= 0.0 || dt > 0.5) {
      dt = 1.0 / SlopeProtocol.streamOdrHz;
    }

    final acc = accelBMps2[i];
    final gyr = gyroBRads[i] - biasDyn;
    final accNorm = acc.norm;
    final gyrNorm = gyr.norm;

    // ZUPT residual bias tracking when strictly immobile.
    if (gyrNorm < 0.05 && (accNorm - SlopeProtocol.gravityMps2).abs() < 0.25) {
      biasDyn = biasDyn + gyroBRads[i] * (kiZupt * dt);
    }

    // World Up U = [0, 0, 1] expressed in boot frame R_B (3rd row of R_{W <- B}).
    final uEstB = Vec3(
      2.0 * (q.x * q.z - q.w * q.y),
      2.0 * (q.y * q.z + q.w * q.x),
      1.0 - 2.0 * (q.x * q.x + q.y * q.y),
    );

    var omegaCorr = Vec3.zero;

    // 1. Dynamically weighted gravity feedback rejecting centripetal force.
    if (accNorm > 1e-3) {
      final epsA = (accNorm - SlopeProtocol.gravityMps2).abs() /
          SlopeProtocol.gravityMps2;
      final gainGrav =
          kpGravity * math.exp(-0.5 * math.pow(epsA / sigmaAccelRel, 2));
      if (gainGrav > 1e-4) {
        final accUnit = acc / accNorm;
        omegaCorr = omegaCorr + accUnit.cross(uEstB) * gainGrav;
      }
    }

    // 2. Gentle horizontal yaw alignment on GPS velocity vector (streaming O(1) RAM).
    if (hasGps) {
      final ti = tS[i];
      while (gpsIdx + 2 < tGpsS.length && tGpsS[gpsIdx + 1] <= ti) {
        gpsIdx++;
      }
      final double vx;
      final double vy;
      if (ti <= tGpsS.first) {
        vx = velGpsEnuMps.first.x;
        vy = velGpsEnuMps.first.y;
      } else if (ti >= tGpsS.last) {
        vx = velGpsEnuMps.last.x;
        vy = velGpsEnuMps.last.y;
      } else {
        final t0 = tGpsS[gpsIdx];
        final t1 = tGpsS[gpsIdx + 1];
        final span = t1 - t0;
        final f = span > 1e-9 ? ((ti - t0) / span).clamp(0.0, 1.0) : 0.0;
        final v0 = velGpsEnuMps[gpsIdx];
        final v1 = velGpsEnuMps[gpsIdx + 1];
        vx = v0.x + f * (v1.x - v0.x);
        vy = v0.y + f * (v1.y - v0.y);
      }
      final vXyNorm = math.sqrt(vx * vx + vy * vy);
      if (vXyNorm > 2.0) {
        final xbEnu = Vec3(
          1.0 - 2.0 * (q.y * q.y + q.z * q.z),
          2.0 * (q.x * q.y + q.w * q.z),
          2.0 * (q.x * q.z - q.w * q.y),
        );
        final xbXyNorm = math.sqrt(xbEnu.x * xbEnu.x + xbEnu.y * xbEnu.y);
        if (xbXyNorm > 0.2) {
          final sinYawErr =
              (xbEnu.x * vy - xbEnu.y * vx) / (xbXyNorm * vXyNorm);
          omegaCorr = omegaCorr + uEstB * (kpYawGps * sinYawErr);
        }
      }
    }

    final omegaTotal = gyr + omegaCorr;
    final halfDt = 0.5 * dt;
    final dq = Quat(
      1.0,
      omegaTotal.x * halfDt,
      omegaTotal.y * halfDt,
      omegaTotal.z * halfDt,
    );
    q = q.mul(dq).normalized();
    quats[i] = q;
  }

  return quats;
}
