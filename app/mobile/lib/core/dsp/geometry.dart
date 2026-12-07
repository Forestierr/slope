import 'dart:math' as math;

import 'package:slope_mobile/core/math/vec3.dart';

/// Computes the outward unit slope normal in ENU from slope angle and fall-line aspect.
///
/// - [slopeRad]: slope inclination (>= 0, radians)
/// - [aspectRad]: azimuth toward which the slope descends (0 = North, pi/2 = East)
Vec3 slopeNormalFromAngles(double slopeRad, double aspectRad) {
  final sinA = math.sin(slopeRad);
  return Vec3(
    sinA * math.sin(aspectRad),
    sinA * math.cos(aspectRad),
    math.cos(slopeRad),
  );
}

/// Estimates local outward slope normals along an ENU 3D trajectory via sliding
/// regularized plane regression (with longitudinal fallback on straight sections).
List<Vec3> estimateSlopeNormalsFromGps(
  List<double> tGpsS,
  List<Vec3> posEnuM, {
  double windowS = 12.0,
}) {
  final m = tGpsS.length;
  final normals = List<Vec3>.filled(m, Vec3.unitZ);
  if (m < 4) {
    return normals;
  }

  final halfW = 0.5 * windowS;
  for (var i = 0; i < m; i++) {
    final ti = tGpsS[i];
    final pts = <Vec3>[];
    for (var j = 0; j < m; j++) {
      if ((tGpsS[j] - ti).abs() <= halfW) {
        pts.add(posEnuM[j]);
      }
    }
    if (pts.length < 4) {
      continue;
    }

    var mean = Vec3.zero;
    for (final p in pts) {
      mean += p;
    }
    mean = mean / pts.length.toDouble();

    // Build 2x2 Gram matrix G = XY^T XY and right-hand side XY^T U.
    var g00 = 0.0;
    var g01 = 0.0;
    var g11 = 0.0;
    var rhs0 = 0.0;
    var rhs1 = 0.0;
    for (final p in pts) {
      final ex = p.x - mean.x;
      final ny = p.y - mean.y;
      final uz = p.z - mean.z;
      g00 += ex * ex;
      g01 += ex * ny;
      g11 += ny * ny;
      rhs0 += ex * uz;
      rhs1 += ny * uz;
    }

    // Singular values of XY are sqrt(eigenvalues of 2x2 symmetric Gram matrix).
    final tr = g00 + g11;
    final diff = g00 - g11;
    final disc = math.sqrt(math.max(0.0, diff * diff + 4.0 * g01 * g01));
    final lam1 = 0.5 * (tr + disc);
    final lam2 = math.max(0.0, 0.5 * (tr - disc));
    final s1 = math.sqrt(math.max(0.0, lam1));
    final s2 = math.sqrt(lam2);

    if (s1 < 2.0) {
      continue;
    }

    double pE;
    double pN;
    final aspectRatio = s2 / math.max(s1, 1e-6);

    if (s2 >= 8.0 && aspectRatio >= 0.12) {
      // Regularized 2D plane fit: (G + reg*I) * [pE, pN]^T = rhs.
      final reg = 4.0 * pts.length;
      final a00 = g00 + reg;
      final a11 = g11 + reg;
      final det = a00 * a11 - g01 * g01;
      if (det.abs() < 1e-12) {
        continue;
      }
      pE = (a11 * rhs0 - g01 * rhs1) / det;
      pN = (-g01 * rhs0 + a00 * rhs1) / det;
    } else {
      // Longitudinal fallback along principal travel direction.
      final first = pts.first - mean;
      final last = pts.last - mean;
      final dx = last.x - first.x;
      final dy = last.y - first.y;
      final normXy = math.sqrt(dx * dx + dy * dy);
      if (normXy < 2.0) {
        continue;
      }
      final ux = dx / normXy;
      final uy = dy / normXy;
      var numS = 0.0;
      var denS = 0.0;
      for (final p in pts) {
        final ex = p.x - mean.x;
        final ny = p.y - mean.y;
        final uz = p.z - mean.z;
        final sCoord = ex * ux + ny * uy;
        numS += sCoord * uz;
        denS += sCoord * sCoord;
      }
      if (denS < 4.0) {
        continue;
      }
      final slopeAlong = numS / denS;
      pE = slopeAlong * ux;
      pN = slopeAlong * uy;
    }

    // Physical guard: clamp local slope to 45° max (tan(45°) = 1.0).
    final gradNorm = math.sqrt(pE * pE + pN * pN);
    if (gradNorm > 1.0) {
      pE /= gradNorm;
      pN /= gradNorm;
    }

    normals[i] = Vec3(-pE, -pN, 1.0).normalized();
  }

  return normals;
}

/// Computes the exact 3D signed edge angle (radians) around the ski forward axis.
///
/// Projects both `bootUpEnu` and `slopeNormalEnu` into the plane orthogonal to
/// `bootForwardEnu` (right-hand rule around +X_B forward):
/// - `0.0 rad`: ski flat on local snow plane
/// - `> 0 rad`: right edge engagement (right turn)
/// - `< 0 rad`: left edge engagement (left turn)
double computeEdgeAngle(
  Vec3 bootForwardEnu,
  Vec3 bootUpEnu,
  Vec3 slopeNormalEnu,
) {
  final uB = bootForwardEnu.normalized();
  final zB = bootUpEnu.normalized();
  final nP = slopeNormalEnu.normalized();

  final nPerp = (nP - uB * nP.dot(uB)).normalized();
  final zPerp = (zB - uB * zB.dot(uB)).normalized();

  final crossTerm = nPerp.cross(zPerp).dot(uB);
  final dotTerm = nPerp.dot(zPerp);
  return math.atan2(crossTerm, dotTerm);
}
