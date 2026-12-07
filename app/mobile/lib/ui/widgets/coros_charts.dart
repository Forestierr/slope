import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:slope_mobile/core/dsp/analysis_engine.dart';
import 'package:slope_mobile/theme/coros_theme.dart';

/// Semantic pill tone matching `.pill-*` classes in the PWA.
enum PillTone { green, red, amber, muted }

/// Translucent status pill badge.
class CorosPill extends StatelessWidget {
  const CorosPill({
    required this.label,
    this.tone = PillTone.muted,
    super.key,
  });

  final String label;
  final PillTone tone;

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = switch (tone) {
      PillTone.green => (CorosColors.pillGreenBg, CorosColors.mint),
      PillTone.red => (CorosColors.pillRedBg, CorosColors.pillRedText),
      PillTone.amber => (CorosColors.pillAmberBg, CorosColors.pillAmberText),
      PillTone.muted => (CorosColors.pillMutedBg, CorosColors.muted),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: fg,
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

/// COROS telemetry line chart: crisp curve, discrete left Y labels, dashed red mean.
class CorosLineChart extends StatelessWidget {
  const CorosLineChart({
    required this.series,
    this.height = 175,
    super.key,
  });

  final ChartSeriesData series;
  final double height;

  @override
  Widget build(BuildContext context) => ClipRect(
        child: SizedBox(
          height: height,
          width: double.infinity,
          child: CustomPaint(painter: _CorosLineChartPainter(series)),
        ),
      );
}

class _CorosLineChartPainter extends CustomPainter {
  const _CorosLineChartPainter(this.series);

  final ChartSeriesData series;

  @override
  void paint(Canvas canvas, Size size) {
    final xs = series.xs;
    final ys = series.ys;
    final len = math.min(xs.length, ys.length);
    if (len < 2 || size.width <= 60 || size.height <= 40) {
      return;
    }

    const padL = 42.0;
    const padR = 12.0;
    const padT = 10.0;
    const padB = 22.0;
    final pw = size.width - padL - padR;
    final ph = size.height - padT - padB;
    if (pw <= 1 || ph <= 1) {
      return;
    }

    var xMin = xs[0];
    var xMax = xs[0];
    var rawYMin = ys[0];
    var rawYMax = ys[0];
    for (var i = 1; i < len; i++) {
      final xi = xs[i];
      final yi = ys[i];
      if (xi < xMin) {
        xMin = xi;
      }
      if (xi > xMax) {
        xMax = xi;
      }
      if (yi < rawYMin) {
        rawYMin = yi;
      }
      if (yi > rawYMax) {
        rawYMax = yi;
      }
    }

    final yMin = series.yMin ?? rawYMin;
    final yMax = series.yMax ?? math.max(rawYMax, yMin + 1.0);
    final dx = math.max(xMax - xMin, 1e-6);
    final dy = math.max(yMax - yMin, 1e-6);

    final gridPaint = Paint()
      ..color = CorosColors.grid.withValues(alpha: 0.45)
      ..strokeWidth = 1.0;

    // 4 horizontal gridlines + left Y-axis ticks.
    const ticks = 3;
    for (var i = 0; i <= ticks; i++) {
      final f = i / ticks;
      final y = padT + f * ph;
      final val = yMax - f * (yMax - yMin);
      canvas.drawLine(Offset(padL, y), Offset(size.width - padR, y), gridPaint);
      _drawText(
        canvas,
        val.round().toString(),
        Offset(padL - 6, y - 6),
        alignRight: true,
      );
    }

    // 3 X-axis ticks (aligned safely inside chart width).
    _drawText(
      canvas,
      '${xMin.round()}${series.xUnit}',
      Offset(padL, size.height - 14),
    );
    _drawText(
      canvas,
      '${(xMin + 0.5 * dx).round()}${series.xUnit}',
      Offset(padL + 0.5 * pw, size.height - 14),
      center: true,
    );
    _drawText(
      canvas,
      '${xMax.round()}${series.xUnit}',
      Offset(size.width - padR, size.height - 14),
      alignRight: true,
    );

    // Clip plot content strictly inside the chart frame.
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(padL, padT, pw, ph));

    // Horizontal dashed red mean line (COROS signature).
    var sumY = 0.0;
    for (var i = 0; i < len; i++) {
      sumY += ys[i];
    }
    final avg = sumY / len;
    final yAvg = padT + (1.0 - ((avg - yMin) / dy).clamp(0.0, 1.0)) * ph;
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

    // Main curve (breaks cleanly if X ever jumps backwards).
    final path = Path();
    var penDown = false;
    for (var i = 0; i < len; i++) {
      final fracX = ((xs[i] - xMin) / dx).clamp(0.0, 1.0);
      final fracY = ((ys[i] - yMin) / dy).clamp(0.0, 1.0);
      final x = padL + fracX * pw;
      final y = padT + (1.0 - fracY) * ph;
      if (!penDown || (i > 0 && xs[i] < xs[i - 1])) {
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
        ..strokeWidth = 1.8
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.restore();
  }

  void _drawText(
    Canvas canvas,
    String text,
    Offset pos, {
    bool alignRight = false,
    bool center = false,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: const TextStyle(fontSize: 10.5, color: CorosColors.muted),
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
      old.series != series;
}

/// Topographic dark ENU map with muted lifts, neon `#D4FF00` runs, and numbered pills.
class CorosEnuMap extends StatelessWidget {
  const CorosEnuMap({required this.mapData, super.key});

  final EnuMapData mapData;

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: Container(
          height: 250,
          width: double.infinity,
          color: CorosColors.card,
          child: Stack(
            children: [
              Positioned.fill(
                child: CustomPaint(painter: _EnuMapPainter(mapData)),
              ),
              Positioned(
                top: 12,
                left: 12,
                right: 12,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _MapOverlayPill(mapData.titlePill),
                    _MapOverlayPill(mapData.altPill),
                  ],
                ),
              ),
            ],
          ),
        ),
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
          style: const TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: CorosColors.text,
          ),
        ),
      );
}

class _EnuMapPainter extends CustomPainter {
  const _EnuMapPainter(this.mapData);

  final EnuMapData mapData;

  @override
  void paint(Canvas canvas, Size size) {
    final bg = mapData.background;
    if (bg.length < 2) {
      return;
    }

    var eMin = bg.first.$1;
    var eMax = bg.first.$1;
    var nMin = bg.first.$2;
    var nMax = bg.first.$2;
    for (final p in bg) {
      eMin = math.min(eMin, p.$1);
      eMax = math.max(eMax, p.$1);
      nMin = math.min(nMin, p.$2);
      nMax = math.max(nMax, p.$2);
    }

    const pad = 26.0;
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
        ..color = const Color(0xFF94A3B8).withValues(alpha: 0.38)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );

    // Ski runs in neon yellow-green #D4FF00.
    final runPaint = Paint()
      ..color = CorosColors.gpsFluo
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round;

    for (final r in mapData.runs) {
      if (r.points.length < 2) {
        continue;
      }
      final p = Path();
      for (var i = 0; i < r.points.length; i++) {
        final pt = toXy(r.points[i].$1, r.points[i].$2);
        if (i == 0) {
          p.moveTo(pt.dx, pt.dy);
        } else {
          p.lineTo(pt.dx, pt.dy);
        }
      }
      canvas.drawPath(p, runPaint);
    }

    // Numbered run markers.
    final runs = mapData.runs;
    final stepLbl = math.max(1, (runs.length / 8).ceil());
    for (var idx = 0; idx < runs.length; idx++) {
      if (idx % stepLbl != 0 && idx != runs.length - 1) {
        continue;
      }
      final r = runs[idx];
      final c = toXy(r.start.$1, r.start.$2);
      final rect = RRect.fromRectAndRadius(
        Rect.fromCenter(center: c, width: 20, height: 16),
        const Radius.circular(8),
      );
      canvas.drawRRect(rect, Paint()..color = CorosColors.bg);
      canvas.drawRRect(
        rect,
        Paint()
          ..color = CorosColors.text
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2,
      );
      final tp = TextPainter(
        text: TextSpan(
          text: '${r.index}',
          style: const TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w700,
            color: CorosColors.text,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(c.dx - tp.width / 2, c.dy - tp.height / 2));
    }
  }

  @override
  bool shouldRepaint(covariant _EnuMapPainter old) => old.mapData != mapData;
}
