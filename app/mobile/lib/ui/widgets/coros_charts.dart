import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:slope_mobile/core/dsp/analysis_engine.dart';
import 'package:slope_mobile/theme/coros_theme.dart';

/// Semantic pill tone matching `.pill-*` classes in the PWA.
///
/// - [green], [amber], [red] are strictly reserved for performance & alerts.
/// - [muted] and [info] are neutral tones for factual metadata (duration, tags).
enum PillTone { green, red, amber, muted, info }

/// Unified carving quality thresholds shared across all Slope screens:
/// - `>= 0.65` → pure carving ([PillTone.green])
/// - `0.40 .. 0.64` → mixed carving/skid ([PillTone.amber])
/// - `< 0.40` → skidding / edge fault ([PillTone.red])
PillTone carvingToneForIndex(double carvingIndex) {
  if (carvingIndex >= 0.65) {
    return PillTone.green;
  }
  if (carvingIndex < 0.40) {
    return PillTone.red;
  }
  return PillTone.amber;
}

/// High-contrast status / metadata pill badge with tabular figures.
class CorosPill extends StatelessWidget {
  const CorosPill({
    required this.label,
    this.tone = PillTone.muted,
    this.minWidth,
    super.key,
  });

  final String label;
  final PillTone tone;
  final double? minWidth;

  @override
  Widget build(BuildContext context) {
    final (bg, fg, border) = switch (tone) {
      PillTone.green => (
          CorosColors.pillGreenBg,
          CorosColors.pillGreenText,
          CorosColors.pillGreenBorder,
        ),
      PillTone.red => (
          CorosColors.pillRedBg,
          CorosColors.pillRedText,
          CorosColors.pillRedBorder,
        ),
      PillTone.amber => (
          CorosColors.pillAmberBg,
          CorosColors.pillAmberText,
          CorosColors.pillAmberBorder,
        ),
      PillTone.info => (
          CorosColors.pillInfoBg,
          CorosColors.pillInfoText,
          CorosColors.pillInfoBorder,
        ),
      PillTone.muted => (
          CorosColors.pillMutedBg,
          CorosColors.pillMutedText,
          CorosColors.pillMutedBorder,
        ),
    };

    return Container(
      constraints:
          minWidth != null ? BoxConstraints(minWidth: minWidth!) : null,
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: border, width: 0.8),
      ),
      child: Text(
        label,
        textAlign: minWidth != null ? TextAlign.center : null,
        maxLines: 1,
        softWrap: false,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: fg,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

/// Borderless dark surface card matching `.card` and `.card-elev`.
class CorosCard extends StatelessWidget {
  const CorosCard({
    required this.child,
    this.elevated = false,
    this.padding = const EdgeInsets.all(16),
    super.key,
  });

  final Widget child;
  final bool elevated;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: padding,
        decoration: BoxDecoration(
          color: elevated ? CorosColors.cardElev : CorosColors.card,
          borderRadius: BorderRadius.circular(14),
        ),
        child: child,
      );
}

/// Compact hexagon telemetry logo drawn natively on Canvas.
class SlopeHexLogo extends StatelessWidget {
  const SlopeHexLogo({this.size = 22, super.key});

  final double size;

  @override
  Widget build(BuildContext context) => CustomPaint(
        size: Size.square(size),
        painter: _SlopeLogoPainter(),
      );
}

class _SlopeLogoPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 24.0;
    final sy = size.height / 24.0;

    final hex = Path()
      ..moveTo(12 * sx, 2 * sy)
      ..lineTo(21 * sx, 7 * sy)
      ..lineTo(21 * sx, 17 * sy)
      ..lineTo(12 * sx, 22 * sy)
      ..lineTo(3 * sx, 17 * sy)
      ..lineTo(3 * sx, 7 * sy)
      ..close();

    canvas.drawPath(
      hex,
      Paint()
        ..color = CorosColors.corosRed
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2 * sx,
    );

    final wave = Path()
      ..moveTo(7 * sx, 15 * sy)
      ..lineTo(11 * sx, 9 * sy)
      ..lineTo(14 * sx, 13 * sy)
      ..lineTo(17 * sx, 9 * sy);

    canvas.drawPath(
      wave,
      Paint()
        ..color = CorosColors.text
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0 * sx
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// High-density color-coded spectrum bar chart for 50-190 Hz snow vibration.
class VibrationSpectrumChart extends StatelessWidget {
  const VibrationSpectrumChart({
    required this.values,
    this.maxVal = 500.0,
    super.key,
  });

  final List<double> values;
  final double maxVal;

  @override
  Widget build(BuildContext context) => ClipRect(
        child: SizedBox(
          height: 52,
          width: double.infinity,
          child: CustomPaint(
            painter: _SpectrumBarsPainter(values: values, maxVal: maxVal),
          ),
        ),
      );
}

class _SpectrumBarsPainter extends CustomPainter {
  const _SpectrumBarsPainter({required this.values, required this.maxVal});

  final List<double> values;
  final double maxVal;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.isEmpty || size.width <= 0 || size.height <= 0) {
      return;
    }
    const maxSlots = 75;
    final slotW = size.width / maxSlots;
    final gap = slotW > 2.2 ? 0.8 : 0.3;
    final barW = math.max(0.8, slotW - gap);
    final startIdx = math.max(0, values.length - maxSlots);
    final count = values.length - startIdx;
    final xOffset = (maxSlots - count) * slotW;

    for (var i = 0; i < count; i++) {
      final v = values[startIdx + i];
      final frac = (v / maxVal).clamp(0.0, 1.0);
      final bh = math.max(3.0, frac * (size.height - 4));
      final color = v < 90
          ? CorosColors.sky
          : v < 180
              ? const Color(0xFF84CC16)
              : v < 300
                  ? CorosColors.orange
                  : CorosColors.coral;
      canvas.drawRect(
        Rect.fromLTWH(xOffset + i * slotW, size.height - bh, barW, bh),
        Paint()..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SpectrumBarsPainter old) =>
      old.values != values || old.maxVal != maxVal;
}

/// COROS 4-segment horizontal bar with animated white triangular cursor.
class CorosRangeGauge extends StatelessWidget {
  const CorosRangeGauge({
    required this.valueMg,
    this.maxMg = 500.0,
    super.key,
  });

  final double valueMg;
  final double maxMg;

  @override
  Widget build(BuildContext context) {
    final pct = (valueMg / maxMg).clamp(0.02, 0.98);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Align(
          alignment: Alignment.centerRight,
          child: Text(
            'Carving < 100 mg · Dérapage > 250 mg',
            style: TextStyle(fontSize: 11, color: CorosColors.muted),
          ),
        ),
        const SizedBox(height: 6),
        LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final markerX = width * pct;
            return SizedBox(
              height: 18,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  const Row(
                    children: [
                      Expanded(
                        flex: 28,
                        child: _GaugeSegment(color: CorosColors.sky),
                      ),
                      SizedBox(width: 2),
                      Expanded(
                        flex: 32,
                        child: _GaugeSegment(color: CorosColors.neonGreen),
                      ),
                      SizedBox(width: 2),
                      Expanded(
                        flex: 22,
                        child: _GaugeSegment(color: CorosColors.orange),
                      ),
                      SizedBox(width: 2),
                      Expanded(
                        flex: 18,
                        child: _GaugeSegment(color: CorosColors.coral),
                      ),
                    ],
                  ),
                  AnimatedPositioned(
                    duration: const Duration(milliseconds: 180),
                    left: (markerX - 6).clamp(0.0, math.max(0.0, width - 12)),
                    top: 5,
                    child: CustomPaint(
                      size: const Size(12, 9),
                      painter: _TriangleCursorPainter(),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
        const Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('0 mg',
                style: TextStyle(fontSize: 11, color: CorosColors.muted)),
            Text('500 mg',
                style: TextStyle(fontSize: 11, color: CorosColors.muted)),
          ],
        ),
      ],
    );
  }
}

class _GaugeSegment extends StatelessWidget {
  const _GaugeSegment({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        height: 4,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(2),
        ),
      );
}

class _TriangleCursorPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(size.width / 2, 0)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(path, Paint()..color = CorosColors.text);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Live magenta sparkline for centrifugal load (g).
class LoadSparkline extends StatelessWidget {
  const LoadSparkline({
    required this.values,
    this.color = CorosColors.magenta,
    this.minV = 0.5,
    this.maxV = 2.5,
    super.key,
  });

  final List<double> values;
  final Color color;
  final double minV;
  final double maxV;

  @override
  Widget build(BuildContext context) => ClipRect(
        child: SizedBox(
          height: 52,
          width: double.infinity,
          child: CustomPaint(
            painter: _SparklinePainter(
              values: values,
              color: color,
              minV: minV,
              maxV: maxV,
            ),
          ),
        ),
      );
}

class _SparklinePainter extends CustomPainter {
  const _SparklinePainter({
    required this.values,
    required this.color,
    required this.minV,
    required this.maxV,
  });

  final List<double> values;
  final Color color;
  final double minV;
  final double maxV;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2 || size.width <= 0 || size.height <= 0) {
      return;
    }
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final path = Path();
    for (var i = 0; i < values.length; i++) {
      final x = (i / (values.length - 1)) * size.width;
      final norm = (values[i].clamp(minV, maxV) - minV) / (maxV - minV);
      final y = size.height - 4.0 - norm * (size.height - 8.0);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _SparklinePainter old) => old.values != values;
}

/// Linearly samples [series] at abscissa [x] (clamped to data bounds).
double sampleSeriesAtX(ChartSeriesData series, double x) {
  final xs = series.xs;
  final ys = series.ys;
  final len = math.min(xs.length, ys.length);
  if (len == 0) {
    return 0.0;
  }
  if (len == 1 || x <= xs.first) {
    return ys.first;
  }
  if (x >= xs[len - 1]) {
    return ys[len - 1];
  }
  var lo = 0;
  var hi = len - 1;
  while (hi - lo > 1) {
    final mid = (lo + hi) >> 1;
    if (xs[mid] <= x) {
      lo = mid;
    } else {
      hi = mid;
    }
  }
  final span = xs[hi] - xs[lo];
  if (span.abs() < 1e-9) {
    return ys[lo];
  }
  final t = ((x - xs[lo]) / span).clamp(0.0, 1.0);
  return ys[lo] + t * (ys[hi] - ys[lo]);
}

/// COROS telemetry line chart: crisp curve, discrete left Y labels, dashed red
/// mean, optional 2nd overlay metric (right Y axis), zoom window, and crosshair.
class CorosLineChart extends StatelessWidget {
  const CorosLineChart({
    required this.series,
    this.overlaySeries,
    this.height = 175,
    this.viewStartFrac = 0.0,
    this.viewEndFrac = 1.0,
    this.crosshairFrac,
    super.key,
  });

  final ChartSeriesData series;
  final ChartSeriesData? overlaySeries;
  final double height;
  final double viewStartFrac;
  final double viewEndFrac;
  final double? crosshairFrac;

  @override
  Widget build(BuildContext context) => ClipRect(
        child: SizedBox(
          height: height,
          width: double.infinity,
          child: CustomPaint(
            painter: _CorosLineChartPainter(
              series: series,
              overlaySeries: overlaySeries,
              viewStartFrac: viewStartFrac,
              viewEndFrac: viewEndFrac,
              crosshairFrac: crosshairFrac,
            ),
          ),
        ),
      );
}

/// Computes clean human-readable Y-axis bounds and tick values (e.g.
/// `80, 40, 0, -40, -80` or `5000, 2500, 0`) instead of awkward `/3` fractions.
(double minVal, double maxVal, List<double> ticks) computeNiceYAxis(
  double rawMin,
  double rawMax, {
  double? fixedMin,
  double? fixedMax,
}) {
  final lo = fixedMin ?? rawMin;
  final hi = fixedMax ?? math.max(rawMax, lo + 1.0);

  // Symmetric zero-centered axis (e.g. -80..80 for edge angle): 4 clean intervals.
  if (lo < 0.0 && hi > 0.0 && (lo.abs() - hi.abs()).abs() < 1e-6) {
    final half = hi / 2.0;
    return (lo, hi, [hi, half, 0.0, -half, lo]);
  }

  final span = math.max(hi - lo, 1e-6);
  final exp = (math.log(span) / math.ln10).floor();
  final basePow = math.pow(10.0, exp - 1).toDouble();
  const candidates = <double>[1.0, 2.0, 2.5, 5.0, 10.0, 20.0, 25.0, 50.0];

  var bestStep = span / 4.0;
  var bestMin = lo;
  var bestMax = hi;
  var bestScore = double.infinity;

  for (final mult in candidates) {
    final step = mult * basePow;
    if (step <= 0.0) {
      continue;
    }
    final nMin = fixedMin ?? (lo / step).floorToDouble() * step;
    final nMax = fixedMax ?? (hi / step).ceilToDouble() * step;
    final count = ((nMax - nMin) / step).round();
    if (count < 2 || count > 4) {
      continue;
    }
    final overshoot = ((nMax - hi) + (lo - nMin)) / span;
    final countPenalty = (count - 3).abs() * 0.15;
    final score = overshoot + countPenalty;
    if (score < bestScore) {
      bestScore = score;
      bestStep = step;
      bestMin = nMin;
      bestMax = nMax;
    }
  }

  final count =
      math.max(2, math.min(4, ((bestMax - bestMin) / bestStep).round()));
  final ticks = <double>[
    for (var i = 0; i <= count; i++)
      bestMax - i * ((bestMax - bestMin) / count),
  ];
  return (bestMin, bestMax, ticks);
}

/// Formats a chart X-axis coordinate (in seconds or minutes) as either real
/// local wall-clock time (`HH:mm` / `HH:mm:ss`) or concise human duration
/// (`0h`, `1h15`, `2h30`, `5m`, `45s`) instead of raw `4690s` / `9381s`.
String formatChartXLabel(
  double value, {
  required String xUnit,
  required double visibleSpan,
  DateTime? xOriginLocal,
}) {
  final isTimeSec = xUnit == 's';
  final isTimeMin = xUnit == 'm';
  if (!isTimeSec && !isTimeMin) {
    return visibleSpan < 15
        ? '${value.toStringAsFixed(1)}$xUnit'
        : '${value.round()}$xUnit';
  }
  final sec = isTimeMin ? value * 60.0 : value;
  final spanSec = isTimeMin ? visibleSpan * 60.0 : visibleSpan;

  if (xOriginLocal != null) {
    final dt = xOriginLocal.add(
      Duration(milliseconds: (sec * 1000.0).round()),
    );
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    if (spanSec < 120.0) {
      final ss = dt.second.toString().padLeft(2, '0');
      return '$hh:$mm:$ss';
    }
    return '$hh:$mm';
  }

  final totalS = math.max(0, sec.round());
  if (spanSec < 15.0) {
    return '${sec.toStringAsFixed(1)}s';
  }
  if (spanSec < 120.0) {
    return '${totalS}s';
  }
  final h = totalS ~/ 3600;
  final m = (totalS % 3600) ~/ 60;
  final s = totalS % 60;
  if (spanSec >= 3600.0) {
    if (h == 0 && m == 0) {
      return '0h';
    }
    if (h == 0) {
      return '${m}m';
    }
    return m == 0 ? '${h}h' : '${h}h${m.toString().padLeft(2, '0')}';
  }
  if (h > 0) {
    return '${h}h${m.toString().padLeft(2, '0')}';
  }
  if (spanSec < 600.0 && s > 0) {
    return '${m}m${s.toString().padLeft(2, '0')}';
  }
  return '${m}m';
}

class _CorosLineChartPainter extends CustomPainter {
  const _CorosLineChartPainter({
    required this.series,
    this.overlaySeries,
    this.viewStartFrac = 0.0,
    this.viewEndFrac = 1.0,
    this.crosshairFrac,
  });

  final ChartSeriesData series;
  final ChartSeriesData? overlaySeries;
  final double viewStartFrac;
  final double viewEndFrac;
  final double? crosshairFrac;

  @override
  void paint(Canvas canvas, Size size) {
    final xs = series.xs;
    final ys = series.ys;
    final len = math.min(xs.length, ys.length);
    if (len < 2 || size.width <= 60 || size.height <= 40) {
      return;
    }

    const padL = 44.0;
    final padR = overlaySeries != null ? 44.0 : 12.0;
    const padT = 12.0;
    const padB = 22.0;
    final pw = size.width - padL - padR;
    final ph = size.height - padT - padB;
    if (pw <= 1 || ph <= 1) {
      return;
    }

    var fullXMin = xs[0];
    var fullXMax = xs[0];
    var rawYMin = ys[0];
    var rawYMax = ys[0];
    for (var i = 1; i < len; i++) {
      final xi = xs[i];
      final yi = ys[i];
      if (xi < fullXMin) {
        fullXMin = xi;
      }
      if (xi > fullXMax) {
        fullXMax = xi;
      }
      if (yi < rawYMin) {
        rawYMin = yi;
      }
      if (yi > rawYMax) {
        rawYMax = yi;
      }
    }

    final fullSpan = math.max(fullXMax - fullXMin, 1e-6);
    final vStart = viewStartFrac.clamp(0.0, 0.99);
    final vEnd = viewEndFrac.clamp(vStart + 0.01, 1.0);
    final xMin = fullXMin + vStart * fullSpan;
    final xMax = fullXMin + vEnd * fullSpan;
    final dx = math.max(xMax - xMin, 1e-6);

    final (yMin, yMax, yTicks) = computeNiceYAxis(
      rawYMin,
      rawYMax,
      fixedMin: series.yMin,
      fixedMax: series.yMax,
    );
    final dy = math.max(yMax - yMin, 1e-6);

    // Optional overlay Y-axis bounds (aligned to same number of horizontal gridlines).
    double? oyMin;
    double? oyMax;
    double? ody;
    final ov = overlaySeries;
    if (ov != null && ov.ys.length >= 2) {
      var oRawMin = ov.ys.first;
      var oRawMax = ov.ys.first;
      for (final y in ov.ys) {
        if (y < oRawMin) {
          oRawMin = y;
        }
        if (y > oRawMax) {
          oRawMax = y;
        }
      }
      final (niceOMin, niceOMax, _) = computeNiceYAxis(
        oRawMin,
        oRawMax,
        fixedMin: ov.yMin,
        fixedMax: ov.yMax,
      );
      oyMin = niceOMin;
      oyMax = niceOMax;
      ody = math.max(oyMax - oyMin, 1e-6);
    }

    final gridPaint = Paint()
      ..color = CorosColors.grid.withValues(alpha: 0.45)
      ..strokeWidth = 1.0;

    // Clean horizontal gridlines + nice left (primary) & optional right (overlay) Y ticks.
    final tickIntervals = math.max(1, yTicks.length - 1);
    for (var i = 0; i < yTicks.length; i++) {
      final f = i / tickIntervals;
      final y = padT + f * ph;
      final val = yTicks[i];
      final isZero = val.abs() < 1e-6 && yMin < 0 && yMax > 0;
      canvas.drawLine(
        Offset(padL, y),
        Offset(size.width - padR, y),
        isZero
            ? (Paint()
              ..color = CorosColors.grid.withValues(alpha: 0.85)
              ..strokeWidth = 1.1)
            : gridPaint,
      );
      final label = (val - val.roundToDouble()).abs() < 0.05
          ? val.round().toString()
          : val.toStringAsFixed(1);
      _drawText(
        canvas,
        label,
        Offset(padL - 6, y - 6),
        alignRight: true,
        color: ov != null ? Color(series.colorHex) : CorosColors.muted,
      );
      if (ov != null && oyMin != null && oyMax != null) {
        final oVal = oyMax - f * (oyMax - oyMin);
        _drawText(
          canvas,
          oVal.abs() < 10 ? oVal.toStringAsFixed(1) : oVal.round().toString(),
          Offset(size.width - padR + 6, y - 6),
          color: Color(ov.colorHex),
        );
      }
    }

    // 3 humanized X-axis ticks (wall-clock HH:mm or clean duration).
    String fmtX(double v) => formatChartXLabel(
          v,
          xUnit: series.xUnit,
          visibleSpan: dx,
          xOriginLocal: series.xOriginLocal,
        );
    _drawText(canvas, fmtX(xMin), Offset(padL, size.height - 14));
    _drawText(
      canvas,
      fmtX(xMin + 0.5 * dx),
      Offset(padL + 0.5 * pw, size.height - 14),
      center: true,
    );
    _drawText(
      canvas,
      fmtX(xMax),
      Offset(size.width - padR, size.height - 14),
      alignRight: true,
    );

    // Clip plot content strictly inside the chart frame.
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(padL, padT, pw, ph));

    // 1. Optional shaded threshold bands (e.g. Carving < 100 mg, Mixte, Dérapage).
    for (final band in series.thresholdBands) {
      final bLo = math.max(yMin, band.minY);
      final bHi = math.min(yMax, band.maxY);
      if (bHi <= bLo) {
        continue;
      }
      final topY = padT + (1.0 - ((bHi - yMin) / dy).clamp(0.0, 1.0)) * ph;
      final botY = padT + (1.0 - ((bLo - yMin) / dy).clamp(0.0, 1.0)) * ph;
      final bandH = botY - topY;
      if (bandH <= 1.0) {
        continue;
      }
      final bandColor = Color(band.colorHex);
      canvas.drawRect(
        Rect.fromLTWH(padL, topY, pw, bandH),
        Paint()..color = bandColor.withValues(alpha: 0.08),
      );
      if (band.minY > yMin && band.minY < yMax) {
        canvas.drawLine(
          Offset(padL, botY),
          Offset(size.width - padR, botY),
          Paint()
            ..color = bandColor.withValues(alpha: 0.28)
            ..strokeWidth = 0.9,
        );
      }
      if (bandH >= 18.0 && band.label.isNotEmpty) {
        final bTp = TextPainter(
          text: TextSpan(
            text: band.label,
            style: TextStyle(
              fontFamily: 'Roboto',
              fontSize: 9.0,
              fontWeight: FontWeight.w600,
              color: bandColor.withValues(alpha: 0.72),
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        bTp.paint(
          canvas,
          Offset(padL + 6.0, topY + (bandH - bTp.height) * 0.5),
        );
      }
    }

    // 2. Reference lines: bipolar L/R averages for signed charts (e.g. Edge Angle),
    //    otherwise standard COROS dashed red visible-window mean line.
    final hasBipolarRef =
        series.refPositiveMean != null || series.refNegativeMean != null;

    void drawDashedRefLine({
      required double value,
      required String label,
      required Color lineColor,
      required Color textColor,
      required bool preferAbove,
    }) {
      if (value < yMin || value > yMax) {
        return;
      }
      final yRef = padT + (1.0 - ((value - yMin) / dy).clamp(0.0, 1.0)) * ph;
      final p = Paint()
        ..color = lineColor.withValues(alpha: 0.72)
        ..strokeWidth = 1.1;
      for (var x = padL; x < size.width - padR; x += 6) {
        canvas.drawLine(
          Offset(x, yRef),
          Offset(math.min(x + 3, size.width - padR), yRef),
          p,
        );
      }
      final tp = TextPainter(
        text: TextSpan(
          text: label,
          style: TextStyle(
            fontFamily: 'Roboto',
            fontSize: 9.5,
            fontWeight: FontWeight.w700,
            color: textColor,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final pillW = tp.width + 10.0;
      final pillH = tp.height + 4.0;
      final pillX = size.width - padR - pillW - 2.0;
      final pillY = preferAbove
          ? ((yRef - pillH - 2.0 >= padT + 1.0)
              ? yRef - pillH - 2.0
              : math.min(padT + ph - pillH - 2.0, yRef + 2.0))
          : ((yRef + 2.0 + pillH <= padT + ph - 1.0)
              ? yRef + 2.0
              : math.max(padT + 1.0, yRef - pillH - 2.0));
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(pillX, pillY, pillW, pillH),
        const Radius.circular(4),
      );
      canvas.drawRRect(
        rect,
        Paint()..color = CorosColors.bg.withValues(alpha: 0.88),
      );
      canvas.drawRRect(
        rect,
        Paint()
          ..color = lineColor.withValues(alpha: 0.55)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8,
      );
      tp.paint(canvas, Offset(pillX + 5.0, pillY + 2.0));
    }

    double? visibleAvg;
    if (!hasBipolarRef) {
      var sumY = 0.0;
      var visCount = 0;
      for (var i = 0; i < len; i++) {
        if (xs[i] >= xMin && xs[i] <= xMax) {
          sumY += ys[i];
          visCount++;
        }
      }
      if (visCount == 0) {
        for (var i = 0; i < len; i++) {
          sumY += ys[i];
        }
        visCount = len;
      }
      visibleAvg = sumY / visCount;
      final yAvg =
          padT + (1.0 - ((visibleAvg - yMin) / dy).clamp(0.0, 1.0)) * ph;
      final meanPaint = Paint()
        ..color = CorosColors.corosRed.withValues(alpha: 0.72)
        ..strokeWidth = 1.2;
      for (var x = padL; x < size.width - padR; x += 6) {
        canvas.drawLine(
          Offset(x, yAvg),
          Offset(math.min(x + 3, size.width - padR), yAvg),
          meanPaint,
        );
      }
    }

    // 3. Optional overlay curve drawn underneath primary curve.
    if (ov != null && oyMin != null && ody != null) {
      final oLen = math.min(ov.xs.length, ov.ys.length);
      if (oLen >= 2) {
        final oPath = Path();
        var oPen = false;
        for (var i = 0; i < oLen; i++) {
          final ox = ov.xs[i];
          if (i > 0 && ox < xMin && ov.xs[i - 1] < xMin) {
            continue;
          }
          if (i > 0 && ox > xMax && ov.xs[i - 1] > xMax) {
            continue;
          }
          final fracX = (ox - xMin) / dx;
          final fracY = ((ov.ys[i] - oyMin) / ody).clamp(0.0, 1.0);
          final x = padL + fracX * pw;
          final y = padT + (1.0 - fracY) * ph;
          if (!oPen || (i > 0 && ox < ov.xs[i - 1])) {
            oPath.moveTo(x, y);
            oPen = true;
          } else {
            oPath.lineTo(x, y);
          }
        }
        canvas.drawPath(
          oPath,
          Paint()
            ..color = Color(ov.colorHex).withValues(alpha: 0.85)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6
            ..strokeJoin = StrokeJoin.round,
        );
      }
    }

    // 4. Main curve: carving-colored segments when pointCarvingIndices provided,
    //    otherwise crisp single-color curve.
    final carves = series.pointCarvingIndices;
    final useCarvingColor = carves != null && carves.length >= len;

    Color colorForPoint(int idx) {
      final c = carves?[idx];
      if (c == null) {
        return Color(series.colorHex);
      }
      if (c >= 0.65) {
        return CorosColors.pillGreenText;
      }
      if (c < 0.40) {
        return const Color(0xFFF87171);
      }
      return CorosColors.pillAmberText;
    }

    if (useCarvingColor) {
      Path? segPath;
      Color? segColor;
      Offset? prevPt;
      double? prevXi;

      void flushSeg() {
        final p = segPath;
        final col = segColor;
        if (p != null && col != null) {
          canvas.drawPath(
            p,
            Paint()
              ..color = col
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2.0
              ..strokeCap = StrokeCap.round
              ..strokeJoin = StrokeJoin.round,
          );
        }
        segPath = null;
      }

      for (var i = 0; i < len; i++) {
        final xi = xs[i];
        if (i > 0 && xi < xMin && xs[i - 1] < xMin) {
          continue;
        }
        if (i > 0 && xi > xMax && xs[i - 1] > xMax) {
          continue;
        }
        final fracX = (xi - xMin) / dx;
        final fracY = ((ys[i] - yMin) / dy).clamp(0.0, 1.0);
        final pt = Offset(padL + fracX * pw, padT + (1.0 - fracY) * ph);
        final c = colorForPoint(i);

        if (prevPt == null || (prevXi != null && xi < prevXi)) {
          flushSeg();
          segColor = c;
          segPath = Path()..moveTo(pt.dx, pt.dy);
        } else if (c != segColor) {
          segPath?.lineTo(pt.dx, pt.dy);
          flushSeg();
          segColor = c;
          segPath = Path()
            ..moveTo(prevPt.dx, prevPt.dy)
            ..lineTo(pt.dx, pt.dy);
        } else {
          segPath?.lineTo(pt.dx, pt.dy);
        }
        prevPt = pt;
        prevXi = xi;
      }
      flushSeg();
    } else {
      final path = Path();
      var penDown = false;
      for (var i = 0; i < len; i++) {
        final xi = xs[i];
        if (i > 0 && xi < xMin && xs[i - 1] < xMin) {
          continue;
        }
        if (i > 0 && xi > xMax && xs[i - 1] > xMax) {
          continue;
        }
        final fracX = (xi - xMin) / dx;
        final fracY = ((ys[i] - yMin) / dy).clamp(0.0, 1.0);
        final x = padL + fracX * pw;
        final y = padT + (1.0 - fracY) * ph;
        if (!penDown || (i > 0 && xi < xs[i - 1])) {
          path.moveTo(x, y);
          penDown = true;
        } else {
          path.lineTo(x, y);
        }
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = Color(series.colorHex)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.9
          ..strokeJoin = StrokeJoin.round,
      );
    }

    // 5. Reference line pill annotations (drawn above curves for clarity).
    if (hasBipolarRef) {
      if (series.refPositiveMean != null) {
        drawDashedRefLine(
          value: series.refPositiveMean!,
          label: series.refPositiveLabel ??
              'D +${series.refPositiveMean!.round()}°',
          lineColor: CorosColors.sky,
          textColor: CorosColors.sky,
          preferAbove: true,
        );
      }
      if (series.refNegativeMean != null) {
        drawDashedRefLine(
          value: series.refNegativeMean!,
          label: series.refNegativeLabel ??
              'G ${series.refNegativeMean!.round()}°',
          lineColor: CorosColors.sky,
          textColor: CorosColors.sky,
          preferAbove: false,
        );
      }
    } else if (visibleAvg != null) {
      final avgNum = visibleAvg.abs() < 10
          ? visibleAvg.toStringAsFixed(1)
          : visibleAvg.round().toString();
      final avgLabel =
          'Moy. $avgNum${series.yUnit.isNotEmpty ? ' ${series.yUnit}' : ''}';
      final yAvg =
          padT + (1.0 - ((visibleAvg - yMin) / dy).clamp(0.0, 1.0)) * ph;
      final avgTp = TextPainter(
        text: TextSpan(
          text: avgLabel,
          style: const TextStyle(
            fontFamily: 'Roboto',
            fontSize: 9.5,
            fontWeight: FontWeight.w700,
            color: CorosColors.pillRedText,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final pillW = avgTp.width + 10.0;
      final pillH = avgTp.height + 4.0;
      final pillX = size.width - padR - pillW - 2.0;
      final pillY = (yAvg - pillH - 3.0 >= padT + 1.0)
          ? yAvg - pillH - 3.0
          : math.min(padT + ph - pillH - 2.0, yAvg + 3.0);
      final pillRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(pillX, pillY, pillW, pillH),
        const Radius.circular(4),
      );
      canvas.drawRRect(
        pillRect,
        Paint()..color = CorosColors.bg.withValues(alpha: 0.88),
      );
      canvas.drawRRect(
        pillRect,
        Paint()
          ..color = CorosColors.corosRed.withValues(alpha: 0.55)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8,
      );
      avgTp.paint(canvas, Offset(pillX + 5.0, pillY + 2.0));
    }

    // 6. Optional P95 peak overflow badge in top-right corner of plot frame.
    if (series.peakOverflowLabel != null) {
      final pTp = TextPainter(
        text: TextSpan(
          text: series.peakOverflowLabel!,
          style: const TextStyle(
            fontFamily: 'Roboto',
            fontSize: 9.5,
            fontWeight: FontWeight.w700,
            color: CorosColors.pillAmberText,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final pwBadge = pTp.width + 10.0;
      final phBadge = pTp.height + 4.0;
      final bx = size.width - padR - pwBadge - 2.0;
      const by = padT + 2.0;
      final bRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(bx, by, pwBadge, phBadge),
        const Radius.circular(4),
      );
      canvas.drawRRect(
        bRect,
        Paint()..color = CorosColors.pillAmberBg.withValues(alpha: 0.92),
      );
      canvas.drawRRect(
        bRect,
        Paint()
          ..color = CorosColors.pillAmberBorder
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8,
      );
      pTp.paint(canvas, Offset(bx + 5.0, by + 2.0));
    }

    // Optional interactive vertical crosshair + glowing point markers.
    if (crosshairFrac != null) {
      final cf = crosshairFrac!.clamp(0.0, 1.0);
      final cx = padL + cf * pw;
      final xSample = xMin + cf * dx;

      canvas.drawLine(
        Offset(cx, padT),
        Offset(cx, padT + ph),
        Paint()
          ..color = CorosColors.text.withValues(alpha: 0.55)
          ..strokeWidth = 1.1,
      );

      final pVal = sampleSeriesAtX(series, xSample);
      final py = padT + (1.0 - ((pVal - yMin) / dy).clamp(0.0, 1.0)) * ph;
      canvas.drawCircle(
        Offset(cx, py),
        5.5,
        Paint()..color = Color(series.colorHex).withValues(alpha: 0.28),
      );
      canvas.drawCircle(
        Offset(cx, py),
        3.2,
        Paint()..color = Color(series.colorHex),
      );

      if (ov != null && oyMin != null && ody != null) {
        final oVal = sampleSeriesAtX(ov, xSample);
        final oy = padT + (1.0 - ((oVal - oyMin) / ody).clamp(0.0, 1.0)) * ph;
        canvas.drawCircle(
          Offset(cx, oy),
          5.5,
          Paint()..color = Color(ov.colorHex).withValues(alpha: 0.28),
        );
        canvas.drawCircle(
          Offset(cx, oy),
          3.2,
          Paint()..color = Color(ov.colorHex),
        );
      }
    }

    canvas.restore();
  }

  void _drawText(
    Canvas canvas,
    String text,
    Offset pos, {
    bool alignRight = false,
    bool center = false,
    Color color = CorosColors.muted,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(fontFamily: 'Roboto', fontSize: 10.5, color: color),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    var dx = pos.dx;
    if (alignRight) {
      dx -= tp.width;
    } else if (center) {
      dx -= tp.width / 2;
    }
    tp.paint(canvas, Offset(dx, pos.dy));
  }

  @override
  bool shouldRepaint(covariant _CorosLineChartPainter old) =>
      old.series != series ||
      old.overlaySeries != overlaySeries ||
      old.viewStartFrac != viewStartFrac ||
      old.viewEndFrac != viewEndFrac ||
      old.crosshairFrac != crosshairFrac;
}

/// COROS signature circular arc gauge (Progression hero metric, e.g. Score Slope).
class CorosArcGauge extends StatelessWidget {
  const CorosArcGauge({
    required this.value,
    required this.maxValue,
    required this.label,
    this.valueText,
    this.accentColor = CorosColors.sky,
    this.size = 132,
    super.key,
  });

  final double value;
  final double maxValue;
  final String label;
  final String? valueText;
  final Color accentColor;
  final double size;

  @override
  Widget build(BuildContext context) {
    final frac = maxValue > 0 ? (value / maxValue).clamp(0.0, 1.0) : 0.0;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          CustomPaint(
            size: Size(size, size),
            painter: _CorosArcGaugePainter(
              fraction: frac,
              accentColor: accentColor,
            ),
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                valueText ?? (value > 0 ? value.round().toString() : '--'),
                style: TextStyle(
                  fontSize: size * 0.25,
                  fontWeight: FontWeight.w700,
                  color: CorosColors.text,
                  height: 1.0,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(height: 5),
              Text(
                label,
                style: const TextStyle(fontSize: 11, color: CorosColors.muted),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CorosArcGaugePainter extends CustomPainter {
  const _CorosArcGaugePainter({
    required this.fraction,
    required this.accentColor,
  });

  final double fraction;
  final Color accentColor;

  @override
  void paint(Canvas canvas, Size size) {
    const startAngle = math.pi * 0.78;
    const sweepTotal = math.pi * 1.44;
    const stroke = 9.0;
    final rect = Rect.fromLTWH(
      stroke / 2,
      stroke / 2,
      size.width - stroke,
      size.height - stroke,
    );

    canvas.drawArc(
      rect,
      startAngle,
      sweepTotal,
      false,
      Paint()
        ..color = CorosColors.grid.withValues(alpha: 0.7)
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round,
    );

    if (fraction > 0.005) {
      canvas.drawArc(
        rect,
        startAngle,
        sweepTotal * fraction,
        false,
        Paint()
          ..color = accentColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _CorosArcGaugePainter old) =>
      old.fraction != fraction || old.accentColor != accentColor;
}

/// Compact 7-bar COROS carving purity mini trend chart for the Progression tab.
class CorosMiniBarTrend extends StatelessWidget {
  const CorosMiniBarTrend({
    required this.values,
    this.maxValue = 100.0,
    this.height = 54,
    super.key,
  });

  final List<double> values;
  final double maxValue;
  final double height;

  @override
  Widget build(BuildContext context) {
    if (values.isEmpty) {
      return SizedBox(
        height: height,
        child: const Center(
          child: Text('Pas encore de virages', style: CorosText.subLabel),
        ),
      );
    }
    return SizedBox(
      height: height,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (var i = 0; i < values.length; i++) ...[
            if (i > 0) const SizedBox(width: 6),
            Expanded(
              child: LayoutBuilder(
                builder: (_, c) {
                  final frac = (values[i] / maxValue).clamp(0.12, 1.0);
                  final color = values[i] >= 65
                      ? CorosColors.neonGreen
                      : values[i] >= 40
                          ? CorosColors.amber
                          : CorosColors.corosRed;
                  return Align(
                    alignment: Alignment.bottomCenter,
                    child: Container(
                      height: c.maxHeight * frac,
                      decoration: BoxDecoration(
                        color: color,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Topographic dark ENU map with muted lifts, carving/skidding color-coded
/// runs (or neon `#D4FF00` when GPS-only), optional single-run zoom, live
/// replay cursor, and clean bottom legend pill.
class CorosEnuMap extends StatelessWidget {
  const CorosEnuMap({
    required this.mapData,
    this.focusRunIndex,
    this.cursorEnu,
    this.height = 250,
    super.key,
  });

  final EnuMapData mapData;
  final int? focusRunIndex;
  final (double, double)? cursorEnu;
  final double height;

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: Container(
          height: height,
          width: double.infinity,
          color: CorosColors.card,
          child: Stack(
            children: [
              Positioned.fill(
                child: CustomPaint(
                  painter: _EnuMapPainter(
                    mapData,
                    focusRunIndex: focusRunIndex,
                    cursorEnu: cursorEnu,
                  ),
                ),
              ),
              Positioned(
                top: 12,
                left: 12,
                right: 12,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(
                      child: _MapOverlayPill(
                        focusRunIndex != null
                            ? 'Descente #$focusRunIndex'
                            : mapData.titlePill,
                      ),
                    ),
                    const SizedBox(width: 8),
                    _MapOverlayPill(mapData.altPill),
                  ],
                ),
              ),
              if (mapData.hasTechniqueOverlay)
                Positioned(
                  bottom: 10,
                  left: 12,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                    decoration: BoxDecoration(
                      color: CorosColors.bg.withValues(alpha: 0.82),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.14),
                      ),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _EnuLegendDot(
                          color: CorosColors.pillGreenText,
                          label: 'Carving',
                        ),
                        SizedBox(width: 8),
                        _EnuLegendDot(
                          color: CorosColors.pillAmberText,
                          label: 'Mixte',
                        ),
                        SizedBox(width: 8),
                        _EnuLegendDot(
                          color: Color(0xFFF87171),
                          label: 'Dérapé',
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
}

class _EnuLegendDot extends StatelessWidget {
  const _EnuLegendDot({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 4),
          Text(
            label,
            style: const TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              color: CorosColors.titleText,
            ),
          ),
        ],
      );
}

class _MapOverlayPill extends StatelessWidget {
  const _MapOverlayPill(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: CorosColors.bg.withValues(alpha: 0.78),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
        ),
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: CorosColors.text,
          ),
        ),
      );
}

class _EnuMapPainter extends CustomPainter {
  const _EnuMapPainter(
    this.mapData, {
    this.focusRunIndex,
    this.cursorEnu,
  });

  final EnuMapData mapData;
  final int? focusRunIndex;
  final (double, double)? cursorEnu;

  @override
  void paint(Canvas canvas, Size size) {
    final bg = mapData.background;
    if (bg.length < 2) {
      return;
    }

    MapRunTrack? focusedRun;
    if (focusRunIndex != null) {
      for (final r in mapData.runs) {
        if (r.index == focusRunIndex && r.points.length >= 2) {
          focusedRun = r;
          break;
        }
      }
    }

    final boundsPts = focusedRun != null ? focusedRun.points : bg;
    var eMin = boundsPts.first.$1;
    var eMax = boundsPts.first.$1;
    var nMin = boundsPts.first.$2;
    var nMax = boundsPts.first.$2;
    for (final p in boundsPts) {
      eMin = math.min(eMin, p.$1);
      eMax = math.max(eMax, p.$1);
      nMin = math.min(nMin, p.$2);
      nMax = math.max(nMax, p.$2);
    }

    const pad = 34.0;
    final scale = math.min(
      (size.width - 2 * pad) / math.max(eMax - eMin, 10.0),
      (size.height - 2 * pad) / math.max(nMax - nMin, 10.0),
    );
    final offX = (size.width - (eMax - eMin) * scale) / 2.0;
    final offY = (size.height - (nMax - nMin) * scale) / 2.0;

    Offset toXy(double e, double n) => Offset(
        offX + (e - eMin) * scale, size.height - offY - (n - nMin) * scale);

    // Topo grid
    final gridPaint = Paint()
      ..color = CorosColors.grid.withValues(alpha: 0.35)
      ..strokeWidth = 1.0;
    for (var gx = 40.0; gx < size.width; gx += 60.0) {
      canvas.drawLine(Offset(gx, 0), Offset(gx, size.height), gridPaint);
    }
    for (var gy = 40.0; gy < size.height; gy += 60.0) {
      canvas.drawLine(Offset(0, gy), Offset(size.width, gy), gridPaint);
    }

    // Lifts / transitions in muted gray.
    final bgPath = Path();
    for (var i = 0; i < bg.length; i++) {
      final pt = toXy(bg[i].$1, bg[i].$2);
      if (i == 0) {
        bgPath.moveTo(pt.dx, pt.dy);
      } else {
        bgPath.lineTo(pt.dx, pt.dy);
      }
    }
    canvas.drawPath(
      bgPath,
      Paint()
        ..color = const Color(0xFF94A3B8)
            .withValues(alpha: focusedRun != null ? 0.16 : 0.38)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );

    // Ski runs: color-coded by Carving/Mixed/Skidding when IMU data is present,
    // dimming non-focused or non-IMU runs so the analyzed descent stands out.
    final hasAnyImu = mapData.hasTechniqueOverlay;
    Color enuCarveColor(double? c) {
      if (c == null) {
        return hasAnyImu
            ? CorosColors.sky.withValues(alpha: 0.35)
            : CorosColors.gpsFluo;
      }
      if (c >= 0.65) {
        return CorosColors.pillGreenText;
      }
      if (c < 0.40) {
        return const Color(0xFFF87171);
      }
      return CorosColors.pillAmberText;
    }

    final orderedRuns = [...mapData.runs]..sort((a, b) {
        final aPri =
            (focusRunIndex == a.index ? 2 : 0) + (a.hasImuData ? 1 : 0);
        final bPri =
            (focusRunIndex == b.index ? 2 : 0) + (b.hasImuData ? 1 : 0);
        return aPri.compareTo(bPri);
      });

    for (final r in orderedRuns) {
      if (r.points.length < 2) {
        continue;
      }
      final isFocused = focusRunIndex == null || r.index == focusRunIndex;
      if (!isFocused || !r.hasImuData) {
        final p = Path();
        for (var i = 0; i < r.points.length; i++) {
          final pt = toXy(r.points[i].$1, r.points[i].$2);
          if (i == 0) {
            p.moveTo(pt.dx, pt.dy);
          } else {
            p.lineTo(pt.dx, pt.dy);
          }
        }
        canvas.drawPath(
          p,
          Paint()
            ..color = !isFocused
                ? CorosColors.sky.withValues(alpha: 0.18)
                : hasAnyImu
                    ? CorosColors.sky.withValues(alpha: 0.32)
                    : CorosColors.gpsFluo
            ..style = PaintingStyle.stroke
            ..strokeWidth = !isFocused ? 1.8 : (hasAnyImu ? 2.2 : 2.8)
            ..strokeCap = StrokeCap.round,
        );
        continue;
      }
      final strokeW = focusedRun != null ? 4.2 : 3.2;
      for (var i = 1; i < r.points.length; i++) {
        final p0 = toXy(r.points[i - 1].$1, r.points[i - 1].$2);
        final p1 = toXy(r.points[i].$1, r.points[i].$2);
        final c = i < r.carvingIndices.length ? r.carvingIndices[i] : null;
        canvas.drawLine(
          p0,
          p1,
          Paint()
            ..color = enuCarveColor(c)
            ..style = PaintingStyle.stroke
            ..strokeWidth = strokeW
            ..strokeCap = StrokeCap.round,
        );
      }
    }

    // Non-overlapping numbered run markers.
    final runsToMark = focusedRun != null ? [focusedRun] : mapData.runs;
    final drawnCenters = <Offset>[];
    for (final r in runsToMark) {
      final c = toXy(r.start.$1, r.start.$2);
      final collides = drawnCenters.any((p) => (p - c).distance < 24.0);
      if (collides) {
        continue;
      }
      drawnCenters.add(c);
      final rect = RRect.fromRectAndRadius(
        Rect.fromCenter(center: c, width: 22, height: 17),
        const Radius.circular(8.5),
      );
      canvas.drawRRect(rect, Paint()..color = CorosColors.bg);
      canvas.drawRRect(
        rect,
        Paint()
          ..color =
              focusedRun != null ? CorosColors.pillGreenText : CorosColors.text
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4,
      );
      final tp = TextPainter(
        text: TextSpan(
          text: '${r.index}',
          style: const TextStyle(
            fontFamily: 'Roboto',
            fontSize: 10,
            fontWeight: FontWeight.w700,
            color: CorosColors.text,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(c.dx - tp.width / 2, c.dy - tp.height / 2));
    }

    // Live synced replay skier cursor marker.
    if (cursorEnu != null) {
      final pos = toXy(cursorEnu!.$1, cursorEnu!.$2);
      canvas.drawCircle(
        pos,
        14.0,
        Paint()..color = CorosColors.cyan.withValues(alpha: 0.28),
      );
      canvas.drawCircle(pos, 6.5, Paint()..color = CorosColors.cyan);
      canvas.drawCircle(
        pos,
        6.5,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _EnuMapPainter old) =>
      old.mapData != mapData ||
      old.focusRunIndex != focusRunIndex ||
      old.cursorEnu != cursorEnu;
}

/// Normalized 0% -> 100% average turn profile card comparing Left vs Right
/// edge angle symmetry + Entrée / Apex / Sortie carving purity breakdown.
class AverageTurnProfileCard extends StatelessWidget {
  const AverageTurnProfileCard({
    required this.profile,
    this.subtitle,
    super.key,
  });

  final AverageTurnProfile profile;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    if (!profile.hasData) {
      return const SizedBox.shrink();
    }
    return CorosCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(
                Icons.compare_arrows_rounded,
                size: 18,
                color: CorosColors.cyan,
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Profil du Virage Moyen',
                  style: CorosText.cardTitle,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              CorosPill(
                label: '${profile.leftCount}G · ${profile.rightCount}D',
                tone: PillTone.info,
              ),
            ],
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 3),
            Text(
              subtitle!,
              style: CorosText.subLabel,
              overflow: TextOverflow.ellipsis,
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 14,
            runSpacing: 4,
            children: [
              if (profile.leftCount > 0)
                _ProfileLegendItem(
                  color: CorosColors.cyan,
                  label: 'Gauche · pic ${profile.leftPeakDeg.round()}°',
                ),
              if (profile.rightCount > 0)
                _ProfileLegendItem(
                  color: CorosColors.orange,
                  label: 'Droite · pic ${profile.rightPeakDeg.round()}°',
                ),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 155,
            width: double.infinity,
            child: CustomPaint(
              painter: _TurnProfilePainter(profile: profile),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _PhaseCarvingTile(
                  phase: 'Entrée',
                  carvingIndex: profile.entryCarving,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _PhaseCarvingTile(
                  phase: 'Apex',
                  carvingIndex: profile.apexCarving,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _PhaseCarvingTile(
                  phase: 'Sortie',
                  carvingIndex: profile.exitCarving,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
            decoration: BoxDecoration(
              color: CorosColors.bg.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: CorosColors.cyan.withValues(alpha: 0.22),
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.only(top: 1),
                  child: Icon(
                    Icons.lightbulb_outline_rounded,
                    size: 15,
                    color: CorosColors.cyan,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    profile.insightSummary,
                    style: const TextStyle(
                      fontSize: 12,
                      color: CorosColors.titleText,
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ProfileLegendItem extends StatelessWidget {
  const _ProfileLegendItem({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 10,
            height: 3.5,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 5),
          Text(
            label,
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: CorosColors.titleText,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ],
      );
}

class _PhaseCarvingTile extends StatelessWidget {
  const _PhaseCarvingTile({
    required this.phase,
    required this.carvingIndex,
  });

  final String phase;
  final double carvingIndex;

  @override
  Widget build(BuildContext context) {
    final pct = (carvingIndex * 100).round();
    final tone = carvingToneForIndex(carvingIndex);
    final (accent, verdict) = switch (tone) {
      PillTone.green => (CorosColors.pillGreenText, 'Pur'),
      PillTone.red => (const Color(0xFFF87171), 'Dérapé'),
      _ => (CorosColors.pillAmberText, 'Mixte'),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      decoration: BoxDecoration(
        color: CorosColors.bg.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: accent.withValues(alpha: 0.28)),
      ),
      child: Column(
        children: [
          Text(
            phase,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 10.5,
              color: CorosColors.muted,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            '$pct%',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: accent,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 1),
          Text(
            verdict,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              color: accent.withValues(alpha: 0.9),
            ),
          ),
        ],
      ),
    );
  }
}

class _TurnProfilePainter extends CustomPainter {
  const _TurnProfilePainter({required this.profile});

  final AverageTurnProfile profile;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 60 || size.height <= 40) {
      return;
    }
    const padL = 36.0;
    const padR = 10.0;
    const padT = 10.0;
    const padB = 22.0;
    final pw = size.width - padL - padR;
    final ph = size.height - padT - padB;
    if (pw <= 1 || ph <= 1) {
      return;
    }

    var peak = 30.0;
    for (final v in profile.leftEdgeDeg) {
      if (v > peak) peak = v;
    }
    for (final v in profile.rightEdgeDeg) {
      if (v > peak) peak = v;
    }
    final yMax = peak <= 38.0
        ? 40.0
        : peak <= 55.0
            ? 60.0
            : peak <= 74.0
                ? 80.0
                : 90.0;

    final gridPaint = Paint()
      ..color = CorosColors.grid.withValues(alpha: 0.45)
      ..strokeWidth = 1.0;

    // Horizontal gridlines (0°, half, max).
    final ticks = [yMax, yMax * 0.5, 0.0];
    for (var i = 0; i < ticks.length; i++) {
      final y = padT + (i / (ticks.length - 1)) * ph;
      canvas.drawLine(
        Offset(padL, y),
        Offset(size.width - padR, y),
        gridPaint,
      );
      _drawLabel(
        canvas,
        '${ticks[i].round()}°',
        Offset(padL - 5, y - 6),
        alignRight: true,
      );
    }

    // Vertical dashed 50% Apex centerline.
    final midX = padL + 0.5 * pw;
    final dashPaint = Paint()
      ..color = CorosColors.muted.withValues(alpha: 0.45)
      ..strokeWidth = 1.0;
    for (var y = padT; y < padT + ph; y += 7.0) {
      canvas.drawLine(
        Offset(midX, y),
        Offset(midX, math.min(y + 4.0, padT + ph)),
        dashPaint,
      );
    }

    // X-axis phase labels.
    _drawLabel(canvas, 'Entrée', Offset(padL, size.height - 15));
    _drawLabel(
      canvas,
      'Apex (50%)',
      Offset(midX, size.height - 15),
      center: true,
    );
    _drawLabel(
      canvas,
      'Sortie',
      Offset(size.width - padR, size.height - 15),
      alignRight: true,
    );

    void drawCurve(List<double> ys, Color color, double apexPct, double pk) {
      if (ys.length < 2) {
        return;
      }
      final line = Path();
      final fill = Path();
      final n = ys.length;
      for (var i = 0; i < n; i++) {
        final x = padL + (i / (n - 1)) * pw;
        final frac = (ys[i] / yMax).clamp(0.0, 1.0);
        final y = padT + (1.0 - frac) * ph;
        if (i == 0) {
          line.moveTo(x, y);
          fill
            ..moveTo(x, padT + ph)
            ..lineTo(x, y);
        } else {
          line.lineTo(x, y);
          fill.lineTo(x, y);
        }
      }
      fill
        ..lineTo(padL + pw, padT + ph)
        ..close();

      canvas.drawPath(
        fill,
        Paint()..color = color.withValues(alpha: 0.13),
      );
      canvas.drawPath(
        line,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );

      // Peak marker dot.
      final px = padL + (apexPct / 100.0).clamp(0.0, 1.0) * pw;
      final py = padT + (1.0 - (pk / yMax).clamp(0.0, 1.0)) * ph;
      canvas.drawCircle(
        Offset(px, py),
        6.0,
        Paint()..color = color.withValues(alpha: 0.25),
      );
      canvas.drawCircle(Offset(px, py), 3.3, Paint()..color = color);
    }

    canvas.save();
    canvas.clipRect(Rect.fromLTWH(padL, padT, pw, ph));
    if (profile.leftCount > 0) {
      drawCurve(
        profile.leftEdgeDeg,
        CorosColors.cyan,
        profile.leftApexPct,
        profile.leftPeakDeg,
      );
    }
    if (profile.rightCount > 0) {
      drawCurve(
        profile.rightEdgeDeg,
        CorosColors.orange,
        profile.rightApexPct,
        profile.rightPeakDeg,
      );
    }
    canvas.restore();
  }

  void _drawLabel(
    Canvas canvas,
    String text,
    Offset pos, {
    bool alignRight = false,
    bool center = false,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: const TextStyle(
          fontFamily: 'Roboto',
          fontSize: 10,
          color: CorosColors.muted,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    var dx = pos.dx;
    if (alignRight) {
      dx -= tp.width;
    } else if (center) {
      dx -= tp.width / 2;
    }
    tp.paint(canvas, Offset(dx, pos.dy));
  }

  @override
  bool shouldRepaint(covariant _TurnProfilePainter old) =>
      old.profile != profile;
}
