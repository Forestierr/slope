import 'dart:math' as math;

/// Immutable 3D vector in double precision for Slope kinematics.
class Vec3 {
  const Vec3(this.x, this.y, this.z);

  static const Vec3 zero = Vec3(0, 0, 0);
  static const Vec3 unitX = Vec3(1, 0, 0);
  static const Vec3 unitY = Vec3(0, 1, 0);
  static const Vec3 unitZ = Vec3(0, 0, 1);

  final double x;
  final double y;
  final double z;

  Vec3 operator +(Vec3 other) => Vec3(x + other.x, y + other.y, z + other.z);

  Vec3 operator -(Vec3 other) => Vec3(x - other.x, y - other.y, z - other.z);

  Vec3 operator -() => Vec3(-x, -y, -z);

  Vec3 operator *(double scalar) => Vec3(x * scalar, y * scalar, z * scalar);

  Vec3 operator /(double scalar) => Vec3(x / scalar, y / scalar, z / scalar);

  double dot(Vec3 other) => x * other.x + y * other.y + z * other.z;

  Vec3 cross(Vec3 other) => Vec3(
        y * other.z - z * other.y,
        z * other.x - x * other.z,
        x * other.y - y * other.x,
      );

  double get normSquared => x * x + y * y + z * z;

  double get norm => math.sqrt(normSquared);

  Vec3 normalized() {
    final n = norm;
    if (n < 1e-12) {
      return Vec3.zero;
    }
    return this / n;
  }

  double operator [](int index) {
    switch (index) {
      case 0:
        return x;
      case 1:
        return y;
      case 2:
        return z;
      default:
        throw RangeError.index(index, this, 'index', null, 3);
    }
  }

  @override
  String toString() => 'Vec3($x, $y, $z)';
}

/// Immutable 3x3 matrix stored in row-major order.
class Mat3 {
  const Mat3(
    this.m00,
    this.m01,
    this.m02,
    this.m10,
    this.m11,
    this.m12,
    this.m20,
    this.m21,
    this.m22,
  );

  factory Mat3.fromRows(Vec3 r0, Vec3 r1, Vec3 r2) =>
      Mat3(r0.x, r0.y, r0.z, r1.x, r1.y, r1.z, r2.x, r2.y, r2.z);

  factory Mat3.fromColumns(Vec3 c0, Vec3 c1, Vec3 c2) =>
      Mat3(c0.x, c1.x, c2.x, c0.y, c1.y, c2.y, c0.z, c1.z, c2.z);

  static const Mat3 identity = Mat3(1, 0, 0, 0, 1, 0, 0, 0, 1);

  final double m00, m01, m02;
  final double m10, m11, m12;
  final double m20, m21, m22;

  Vec3 get col0 => Vec3(m00, m10, m20);
  Vec3 get col1 => Vec3(m01, m11, m21);
  Vec3 get col2 => Vec3(m02, m12, m22);

  Vec3 get row0 => Vec3(m00, m01, m02);
  Vec3 get row1 => Vec3(m10, m11, m12);
  Vec3 get row2 => Vec3(m20, m21, m22);

  double get trace => m00 + m11 + m22;

  Mat3 get transposed => Mat3(m00, m10, m20, m01, m11, m21, m02, m12, m22);

  Vec3 mulVec(Vec3 v) => Vec3(
        m00 * v.x + m01 * v.y + m02 * v.z,
        m10 * v.x + m11 * v.y + m12 * v.z,
        m20 * v.x + m21 * v.y + m22 * v.z,
      );

  Mat3 mulMat(Mat3 o) => Mat3(
        m00 * o.m00 + m01 * o.m10 + m02 * o.m20,
        m00 * o.m01 + m01 * o.m11 + m02 * o.m21,
        m00 * o.m02 + m01 * o.m12 + m02 * o.m22,
        m10 * o.m00 + m11 * o.m10 + m12 * o.m20,
        m10 * o.m01 + m11 * o.m11 + m12 * o.m21,
        m10 * o.m02 + m11 * o.m12 + m12 * o.m22,
        m20 * o.m00 + m21 * o.m10 + m22 * o.m20,
        m20 * o.m01 + m21 * o.m11 + m22 * o.m21,
        m20 * o.m02 + m21 * o.m12 + m22 * o.m22,
      );

  Mat3 operator +(Mat3 o) => Mat3(
        m00 + o.m00,
        m01 + o.m01,
        m02 + o.m02,
        m10 + o.m10,
        m11 + o.m11,
        m12 + o.m12,
        m20 + o.m20,
        m21 + o.m21,
        m22 + o.m22,
      );

  Mat3 operator *(double s) => Mat3(
        m00 * s,
        m01 * s,
        m02 * s,
        m10 * s,
        m11 * s,
        m12 * s,
        m20 * s,
        m21 * s,
        m22 * s,
      );

  /// Constructs an SO(3) rotation matrix from ZYX Euler angles (radians).
  static Mat3 fromEulerZyx(double yawRad, double pitchRad, double rollRad) {
    final cy = math.cos(yawRad);
    final sy = math.sin(yawRad);
    final cp = math.cos(pitchRad);
    final sp = math.sin(pitchRad);
    final cr = math.cos(rollRad);
    final sr = math.sin(rollRad);

    final rz = Mat3(cy, -sy, 0, sy, cy, 0, 0, 0, 1);
    final ry = Mat3(cp, 0, sp, 0, 1, 0, -sp, 0, cp);
    final rx = Mat3(1, 0, 0, 0, cr, -sr, 0, sr, cr);
    return rz.mulMat(ry).mulMat(rx);
  }
}

/// Scalar-first normalized quaternion [w, x, y, z] representing R_{world <- local}.
class Quat {
  const Quat(this.w, this.x, this.y, this.z);

  static const Quat identity = Quat(1, 0, 0, 0);

  final double w;
  final double x;
  final double y;
  final double z;

  Quat normalized() {
    final n = math.sqrt(w * w + x * x + y * y + z * z);
    if (n < 1e-12) {
      return Quat.identity;
    }
    return Quat(w / n, x / n, y / n, z / n);
  }

  /// Hamilton product q1 * q2.
  Quat mul(Quat o) => Quat(
        w * o.w - x * o.x - y * o.y - z * o.z,
        w * o.x + x * o.w + y * o.z - z * o.y,
        w * o.y - x * o.z + y * o.w + z * o.x,
        w * o.z + x * o.y - y * o.x + z * o.w,
      );

  /// Converts this unit quaternion to rotation matrix R_{W <- B}.
  Mat3 toRotMat() {
    final q = normalized();
    final qw = q.w;
    final qx = q.x;
    final qy = q.y;
    final qz = q.z;

    return Mat3(
      1.0 - 2.0 * (qy * qy + qz * qz),
      2.0 * (qx * qy - qw * qz),
      2.0 * (qx * qz + qw * qy),
      2.0 * (qx * qy + qw * qz),
      1.0 - 2.0 * (qx * qx + qz * qz),
      2.0 * (qy * qz - qw * qx),
      2.0 * (qx * qz - qw * qy),
      2.0 * (qy * qz + qw * qx),
      1.0 - 2.0 * (qx * qx + qy * qy),
    );
  }

  /// Converts a rotation matrix SO(3) to a scalar-first quaternion.
  static Quat fromRotMat(Mat3 r) {
    final tr = r.trace;
    if (tr > 0.0) {
      final sq = math.sqrt(tr + 1.0) * 2.0;
      return Quat(
        0.25 * sq,
        (r.m21 - r.m12) / sq,
        (r.m02 - r.m20) / sq,
        (r.m10 - r.m01) / sq,
      ).normalized();
    }
    if (r.m00 > r.m11 && r.m00 > r.m22) {
      final sq = math.sqrt(1.0 + r.m00 - r.m11 - r.m22) * 2.0;
      return Quat(
        (r.m21 - r.m12) / sq,
        0.25 * sq,
        (r.m01 + r.m10) / sq,
        (r.m02 + r.m20) / sq,
      ).normalized();
    }
    if (r.m11 > r.m22) {
      final sq = math.sqrt(1.0 + r.m11 - r.m00 - r.m22) * 2.0;
      return Quat(
        (r.m02 - r.m20) / sq,
        (r.m01 + r.m10) / sq,
        0.25 * sq,
        (r.m12 + r.m21) / sq,
      ).normalized();
    }
    final sq = math.sqrt(1.0 + r.m22 - r.m00 - r.m11) * 2.0;
    return Quat(
      (r.m10 - r.m01) / sq,
      (r.m02 + r.m20) / sq,
      (r.m12 + r.m21) / sq,
      0.25 * sq,
    ).normalized();
  }
}

/// Eigenvalues (descending) and corresponding eigenvectors of a symmetric 3x3 matrix.
class Eigen3 {
  const Eigen3(this.values, this.vectors);

  final List<double> values;
  final List<Vec3> vectors;
}

/// Exact Jacobi eigendecomposition for a symmetric 3x3 covariance matrix.
Eigen3 symmetricEigen3x3(Mat3 sym) {
  final a = <List<double>>[
    [sym.m00, sym.m01, sym.m02],
    [sym.m10, sym.m11, sym.m12],
    [sym.m20, sym.m21, sym.m22],
  ];
  final v = <List<double>>[
    [1, 0, 0],
    [0, 1, 0],
    [0, 0, 1],
  ];

  for (var iter = 0; iter < 50; iter++) {
    // Find largest off-diagonal element.
    var p = 0;
    var q = 1;
    var maxOff = a[0][1].abs();
    if (a[0][2].abs() > maxOff) {
      maxOff = a[0][2].abs();
      p = 0;
      q = 2;
    }
    if (a[1][2].abs() > maxOff) {
      maxOff = a[1][2].abs();
      p = 1;
      q = 2;
    }
    if (maxOff < 1e-12) {
      break;
    }

    final app = a[p][p];
    final aqq = a[q][q];
    final apq = a[p][q];
    final tau = (aqq - app) / (2.0 * apq);
    final t = tau >= 0
        ? 1.0 / (tau + math.sqrt(1.0 + tau * tau))
        : -1.0 / (-tau + math.sqrt(1.0 + tau * tau));
    final c = 1.0 / math.sqrt(1.0 + t * t);
    final s = t * c;

    a[p][p] = app - t * apq;
    a[q][q] = aqq + t * apq;
    a[p][q] = 0.0;
    a[q][p] = 0.0;

    final r = 3 - p - q;
    final arp = a[r][p];
    final arq = a[r][q];
    a[r][p] = c * arp - s * arq;
    a[p][r] = a[r][p];
    a[r][q] = s * arp + c * arq;
    a[q][r] = a[r][q];

    for (var i = 0; i < 3; i++) {
      final vip = v[i][p];
      final viq = v[i][q];
      v[i][p] = c * vip - s * viq;
      v[i][q] = s * vip + c * viq;
    }
  }

  final pairs = <(double, Vec3)>[
    (a[0][0], Vec3(v[0][0], v[1][0], v[2][0]).normalized()),
    (a[1][1], Vec3(v[0][1], v[1][1], v[2][1]).normalized()),
    (a[2][2], Vec3(v[0][2], v[1][2], v[2][2]).normalized()),
  ]..sort((lhs, rhs) => rhs.$1.compareTo(lhs.$1));

  return Eigen3(
    [pairs[0].$1, pairs[1].$1, pairs[2].$1],
    [pairs[0].$2, pairs[1].$2, pairs[2].$2],
  );
}

/// Linear interpolation of a sorted time series [xp] -> [fp] evaluated at [x].
List<double> linearInterp(List<double> x, List<double> xp, List<double> fp) {
  if (xp.isEmpty || fp.isEmpty) {
    return List<double>.filled(x.length, 0.0);
  }
  final out = List<double>.filled(x.length, 0.0);
  var j = 0;
  final m = xp.length;
  for (var i = 0; i < x.length; i++) {
    final xi = x[i];
    if (xi <= xp.first) {
      out[i] = fp.first;
      continue;
    }
    if (xi >= xp.last) {
      out[i] = fp.last;
      continue;
    }
    while (j + 1 < m && xp[j + 1] < xi) {
      j++;
    }
    final x0 = xp[j];
    final x1 = xp[j + 1];
    final denom = x1 - x0;
    final alpha = denom > 1e-12 ? (xi - x0) / denom : 0.0;
    out[i] = fp[j] + alpha * (fp[j + 1] - fp[j]);
  }
  return out;
}

/// Computes the percentile (0..100) of a non-empty list using linear interpolation.
double percentile(List<double> values, double pct) {
  if (values.isEmpty) {
    return 0.0;
  }
  final sorted = List<double>.from(values)..sort();
  if (sorted.length == 1) {
    return sorted.first;
  }
  final pos = (pct.clamp(0.0, 100.0) / 100.0) * (sorted.length - 1);
  final lo = pos.floor();
  final hi = pos.ceil();
  if (lo == hi) {
    return sorted[lo];
  }
  final frac = pos - lo;
  return sorted[lo] * (1.0 - frac) + sorted[hi] * frac;
}

/// Numerical gradient dy/dx matching numpy.gradient edge behavior.
List<double> numericalGradient(List<double> y, List<double> x) {
  final n = y.length;
  if (n == 0) {
    return const [];
  }
  if (n == 1) {
    return [0.0];
  }
  final out = List<double>.filled(n, 0.0);
  for (var i = 0; i < n; i++) {
    if (i == 0) {
      final dx = x[1] - x[0];
      out[i] = dx.abs() > 1e-12 ? (y[1] - y[0]) / dx : 0.0;
    } else if (i == n - 1) {
      final dx = x[n - 1] - x[n - 2];
      out[i] = dx.abs() > 1e-12 ? (y[n - 1] - y[n - 2]) / dx : 0.0;
    } else {
      final dx = x[i + 1] - x[i - 1];
      out[i] = dx.abs() > 1e-12 ? (y[i + 1] - y[i - 1]) / dx : 0.0;
    }
  }
  return out;
}

double degToRad(double deg) => deg * (math.pi / 180.0);

double radToDeg(double rad) => rad * (180.0 / math.pi);
