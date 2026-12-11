import 'package:material_ui/material_ui.dart';
import 'package:slope_mobile/core/models/ski_session.dart';
import 'package:slope_mobile/theme/coros_theme.dart';

/// Bespoke vector pictograms (24×24 viewBox) for each supported snow discipline:
/// - [SkiDiscipline.alpine]: downhill carving skier + piste carving arc
/// - [SkiDiscipline.freeride]: alpine ridge + deep powder spray plume
/// - [SkiDiscipline.freestyle]: airborne skier with crossed X-skis above kicker
/// - [SkiDiscipline.touring]: uphill skinning skier with backpack + skin ticks
/// - [SkiDiscipline.crossCountryClassic]: diagonal stride on parallel tracks
/// - [SkiDiscipline.crossCountrySkate]: V-skating push-off with herringbone tracks
class SkiDisciplineIcon extends StatelessWidget {
  const SkiDisciplineIcon({
    required this.discipline,
    this.size = 20,
    this.color,
    super.key,
  });

  final SkiDiscipline discipline;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final effectiveColor =
        color ?? IconTheme.of(context).color ?? CorosColors.text;
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _SkiDisciplinePainter(
          discipline: discipline,
          color: effectiveColor,
        ),
      ),
    );
  }
}

class _SkiDisciplinePainter extends CustomPainter {
  const _SkiDisciplinePainter({
    required this.discipline,
    required this.color,
  });

  final SkiDiscipline discipline;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24.0, size.height / 24.0);

    final body = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.9
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final ski = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.65
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final pole = Paint()
      ..color = color.withValues(alpha: 0.85)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25
      ..strokeCap = StrokeCap.round;

    final accent = Paint()
      ..color = color.withValues(alpha: 0.5)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final fill = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    switch (discipline) {
      case SkiDiscipline.alpine:
        _paintAlpine(canvas, body, ski, pole, accent, fill);
      case SkiDiscipline.freeride:
        _paintFreeride(canvas, body, ski, pole, accent, fill);
      case SkiDiscipline.freestyle:
        _paintFreestyle(canvas, body, ski, pole, accent, fill);
      case SkiDiscipline.touring:
        _paintTouring(canvas, body, ski, pole, accent, fill);
      case SkiDiscipline.crossCountryClassic:
        _paintCrossCountryClassic(canvas, body, ski, pole, accent, fill);
      case SkiDiscipline.crossCountrySkate:
        _paintCrossCountrySkate(canvas, body, ski, pole, accent, fill);
    }

    canvas.restore();
  }

  /// Ski Piste: tucked downhill carver with parallel skis & curved carving arc.
  void _paintAlpine(
    Canvas canvas,
    Paint body,
    Paint ski,
    Paint pole,
    Paint accent,
    Paint fill,
  ) {
    // Head
    canvas.drawCircle(const Offset(15.6, 4.6), 1.85, fill);

    // Torso & athletic carving knees
    final skierPath = Path()
      ..moveTo(14.0, 7.2)
      ..lineTo(10.6, 10.6)
      ..lineTo(13.4, 13.0)
      ..lineTo(10.6, 15.8);
    canvas.drawPath(skierPath, body);

    // Front arm & aerodynamic racing pole
    canvas.drawLine(const Offset(13.2, 8.2), const Offset(16.8, 9.8), body);
    canvas.drawLine(const Offset(17.1, 9.6), const Offset(11.4, 12.6), pole);

    // Parallel downhill carving ski with upturned tip
    final skiPath = Path()
      ..moveTo(4.2, 13.6)
      ..lineTo(18.6, 19.4)
      ..quadraticBezierTo(19.9, 19.9, 20.6, 18.8);
    canvas.drawPath(skiPath, ski);

    // Sweeping piste carving arc underneath
    final carveArc = Path()
      ..moveTo(2.4, 16.4)
      ..quadraticBezierTo(10.0, 20.6, 19.6, 22.0);
    canvas.drawPath(carveArc, accent);
  }

  /// Freeride: steep alpine peak + charger throwing a billowing powder spray.
  void _paintFreeride(
    Canvas canvas,
    Paint body,
    Paint ski,
    Paint pole,
    Paint accent,
    Paint fill,
  ) {
    // Steep mountain ridge silhouette in background
    final peak = Path()
      ..moveTo(1.8, 12.6)
      ..lineTo(6.2, 4.4)
      ..lineTo(9.4, 9.2)
      ..lineTo(11.6, 6.8)
      ..lineTo(13.8, 10.0);
    canvas.drawPath(peak, accent);

    // Head
    canvas.drawCircle(const Offset(16.8, 5.2), 1.75, fill);

    // Leaning freeride stance
    final stance = Path()
      ..moveTo(15.4, 7.7)
      ..lineTo(12.6, 11.0)
      ..lineTo(15.2, 13.2)
      ..lineTo(12.8, 16.0);
    canvas.drawPath(stance, body);

    // Balance arm + pole planted into powder
    canvas.drawLine(const Offset(15.0, 8.6), const Offset(18.8, 9.6), body);
    canvas.drawLine(const Offset(18.8, 9.6), const Offset(20.6, 15.0), pole);

    // Wide rockered freeride ski
    final skiPath = Path()
      ..moveTo(8.4, 14.4)
      ..lineTo(19.2, 19.4)
      ..quadraticBezierTo(20.6, 19.9, 21.4, 18.6);
    canvas.drawPath(skiPath, ski);

    // Billowing powder spray behind tail
    final spray1 = Path()
      ..moveTo(9.2, 16.4)
      ..quadraticBezierTo(5.2, 16.6, 2.8, 19.8);
    final spray2 = Path()
      ..moveTo(11.4, 19.2)
      ..quadraticBezierTo(7.4, 19.6, 5.0, 21.8);
    canvas.drawPath(spray1, accent..color = color.withValues(alpha: 0.72));
    canvas.drawPath(spray2, accent);
    canvas.drawCircle(
      const Offset(4.4, 15.2),
      0.85,
      Paint()..color = color.withValues(alpha: 0.7),
    );
    canvas.drawCircle(
      const Offset(2.6, 16.8),
      0.7,
      Paint()..color = color.withValues(alpha: 0.55),
    );
  }

  /// Freestyle: airborne grab trick with crossed X-skis above a park kicker.
  void _paintFreestyle(
    Canvas canvas,
    Paint body,
    Paint ski,
    Paint pole,
    Paint accent,
    Paint fill,
  ) {
    // Park kicker ramp (bottom-left) + landing line (bottom-right)
    final kicker = Path()
      ..moveTo(2.0, 21.4)
      ..quadraticBezierTo(7.2, 21.0, 10.2, 16.4)
      ..lineTo(10.2, 21.4);
    canvas.drawPath(kicker, accent..color = color.withValues(alpha: 0.6));
    canvas.drawLine(const Offset(16.6, 21.4), const Offset(22.0, 21.4), accent);

    // Head (high in the air)
    canvas.drawCircle(const Offset(15.6, 4.0), 1.8, fill);

    // Tucked aerial body
    final bodyPath = Path()
      ..moveTo(14.2, 6.4)
      ..lineTo(12.0, 9.2)
      ..lineTo(14.8, 10.4)
      ..lineTo(13.2, 13.0);
    canvas.drawPath(bodyPath, body);

    // Grab arm down to skis + balance arm back
    canvas.drawLine(const Offset(13.4, 7.2), const Offset(15.8, 11.2), body);
    canvas.drawLine(const Offset(13.4, 7.2), const Offset(9.4, 6.2), pole);

    // Signature crossed X-skis in mid-air
    canvas.drawLine(const Offset(8.4, 11.4), const Offset(19.6, 15.8), ski);
    canvas.drawLine(const Offset(9.4, 16.0), const Offset(19.4, 10.4), ski);
  }

  /// Ski Rando (peaux de phoque): skier skinning UPHILL with backpack & grip ticks.
  void _paintTouring(
    Canvas canvas,
    Paint body,
    Paint ski,
    Paint pole,
    Paint accent,
    Paint fill,
  ) {
    // Uphill slope line (left-to-right ascent)
    canvas.drawLine(const Offset(2.0, 21.8), const Offset(21.8, 14.4), accent);

    // Head
    canvas.drawCircle(const Offset(14.4, 4.4), 1.8, fill);

    // Touring backpack behind torso
    final pack = Path()
      ..moveTo(11.6, 6.6)
      ..lineTo(9.4, 6.8)
      ..quadraticBezierTo(8.3, 7.2, 8.1, 8.6)
      ..lineTo(7.8, 10.6)
      ..lineTo(10.0, 11.2)
      ..close();
    canvas.drawPath(pack, Paint()..color = color.withValues(alpha: 0.78));

    // Forward-leaning climbing torso
    canvas.drawLine(const Offset(13.0, 6.8), const Offset(10.8, 11.4), body);

    // Free-heel touring stride (front knee bent uphill, rear heel lifted)
    final frontLeg = Path()
      ..moveTo(10.8, 11.4)
      ..lineTo(13.8, 12.6)
      ..lineTo(14.8, 15.2);
    final backLeg = Path()
      ..moveTo(10.8, 11.4)
      ..lineTo(8.4, 14.2)
      ..lineTo(7.2, 17.6);
    canvas.drawPath(frontLeg, body);
    canvas.drawPath(backLeg, body);

    // Uphill poles planted into snow
    canvas.drawLine(const Offset(12.8, 7.8), const Offset(16.2, 9.2), body);
    canvas.drawLine(const Offset(16.2, 9.2), const Offset(17.8, 14.6), pole);
    canvas.drawLine(const Offset(10.4, 8.6), const Offset(5.6, 16.4), pole);

    // Uphill ski gliding up the slope
    final skiPath = Path()
      ..moveTo(4.0, 19.6)
      ..lineTo(19.4, 13.8)
      ..quadraticBezierTo(20.6, 13.3, 21.0, 12.2);
    canvas.drawPath(skiPath, ski);

    // Climbing skin ("peaux de phoque") grip ticks along ski underside
    final skinTick = Paint()
      ..color = color.withValues(alpha: 0.85)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.15
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(const Offset(8.0, 18.4), const Offset(7.2, 19.6), skinTick);
    canvas.drawLine(
        const Offset(11.6, 17.0), const Offset(10.8, 18.2), skinTick);
    canvas.drawLine(
        const Offset(15.2, 15.6), const Offset(14.4, 16.8), skinTick);
  }

  /// Ski de fond Classique: diagonal stride gliding along parallel groomed rails.
  void _paintCrossCountryClassic(
    Canvas canvas,
    Paint body,
    Paint ski,
    Paint pole,
    Paint accent,
    Paint fill,
  ) {
    // Classic twin parallel groomed rails
    canvas.drawLine(const Offset(2.0, 20.6), const Offset(22.0, 20.6), accent);
    canvas.drawLine(const Offset(2.0, 22.2), const Offset(22.0, 22.2), accent);

    // Head
    canvas.drawCircle(const Offset(15.2, 4.8), 1.8, fill);

    // Forward horizontal glide torso
    canvas.drawLine(const Offset(13.8, 7.2), const Offset(11.2, 11.8), body);

    // Extended diagonal stride legs
    final frontLeg = Path()
      ..moveTo(11.2, 11.8)
      ..lineTo(14.4, 14.4)
      ..lineTo(15.0, 18.2);
    final backLeg = Path()
      ..moveTo(11.2, 11.8)
      ..lineTo(8.0, 14.8)
      ..lineTo(5.6, 17.0);
    canvas.drawPath(frontLeg, body);
    canvas.drawPath(backLeg, body);

    // Opposite diagonal arms + long Nordic poles
    canvas.drawLine(const Offset(13.2, 8.0), const Offset(17.4, 9.2), body);
    canvas.drawLine(const Offset(17.4, 9.2), const Offset(19.2, 18.2), pole);
    canvas.drawLine(const Offset(12.4, 8.4), const Offset(7.6, 10.2), body);
    canvas.drawLine(const Offset(7.6, 10.2), const Offset(3.4, 17.8), pole);

    // Long flat classic Nordic ski
    final skiPath = Path()
      ..moveTo(3.4, 18.6)
      ..lineTo(20.6, 18.6)
      ..quadraticBezierTo(21.6, 18.6, 22.0, 17.6);
    canvas.drawPath(skiPath, ski);
  }

  /// Ski de fond Skating: 3/4 dynamic V-skating push-off + angled V-tracks.
  void _paintCrossCountrySkate(
    Canvas canvas,
    Paint body,
    Paint ski,
    Paint pole,
    Paint accent,
    Paint fill,
  ) {
    // Signature V-skating herringbone tracks at base
    canvas.drawLine(const Offset(3.4, 22.0), const Offset(8.6, 19.8), accent);
    canvas.drawLine(const Offset(20.6, 22.0), const Offset(15.4, 19.8), accent);

    // Head
    canvas.drawCircle(const Offset(12.2, 4.2), 1.85, fill);

    // Athletic forward-leaning torso
    canvas.drawLine(const Offset(12.2, 6.8), const Offset(11.4, 11.6), body);

    // Wide skating push-off legs (one gliding, one kicking out laterally)
    final leftLeg = Path()
      ..moveTo(11.4, 11.6)
      ..lineTo(9.0, 14.4)
      ..lineTo(8.2, 17.4);
    final rightLeg = Path()
      ..moveTo(11.4, 11.6)
      ..lineTo(14.8, 13.8)
      ..lineTo(16.4, 17.0);
    canvas.drawPath(leftLeg, body);
    canvas.drawPath(rightLeg, body);

    // Double-poling arms angled symmetrically outward
    canvas.drawLine(const Offset(11.6, 7.8), const Offset(7.6, 9.6), body);
    canvas.drawLine(const Offset(7.6, 9.6), const Offset(4.4, 16.4), pole);
    canvas.drawLine(const Offset(12.6, 7.8), const Offset(16.8, 9.6), body);
    canvas.drawLine(const Offset(16.8, 9.6), const Offset(19.8, 16.4), pole);

    // Distinct outward-angled V-skis
    canvas.drawLine(const Offset(4.2, 19.0), const Offset(10.8, 16.4), ski);
    canvas.drawLine(const Offset(19.8, 19.0), const Offset(13.4, 16.4), ski);
  }

  @override
  bool shouldRepaint(covariant _SkiDisciplinePainter oldDelegate) =>
      oldDelegate.discipline != discipline || oldDelegate.color != color;
}

/// Compact 3×2 COROS grid selector for all 6 snow sports disciplines.
/// Fits cleanly without overflow even on narrow iPhone SE (375 px) screens.
class SkiDisciplineSelectorGrid extends StatelessWidget {
  const SkiDisciplineSelectorGrid({
    required this.selected,
    required this.enabled,
    required this.onSelected,
    super.key,
  });

  final SkiDiscipline selected;
  final bool enabled;
  final ValueChanged<SkiDiscipline> onSelected;

  static const _rows = [
    [SkiDiscipline.alpine, SkiDiscipline.freeride, SkiDiscipline.freestyle],
    [
      SkiDiscipline.touring,
      SkiDiscipline.crossCountryClassic,
      SkiDiscipline.crossCountrySkate,
    ],
  ];

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var r = 0; r < _rows.length; r++) ...[
          if (r > 0) const SizedBox(height: 6),
          Row(
            children: [
              for (var c = 0; c < _rows[r].length; c++) ...[
                if (c > 0) const SizedBox(width: 6),
                Expanded(
                  child: _DisciplineTile(
                    discipline: _rows[r][c],
                    selected: selected == _rows[r][c],
                    enabled: enabled,
                    onTap: () => onSelected(_rows[r][c]),
                  ),
                ),
              ],
            ],
          ),
        ],
      ],
    );
  }
}

class _DisciplineTile extends StatelessWidget {
  const _DisciplineTile({
    required this.discipline,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final SkiDiscipline discipline;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bg = selected ? const Color(0xFF172C40) : CorosColors.bg;
    final border =
        selected ? CorosColors.sky.withValues(alpha: 0.75) : CorosColors.grid;
    final fg = selected
        ? CorosColors.text
        : enabled
            ? CorosColors.muted
            : CorosColors.muted.withValues(alpha: 0.45);

    return InkWell(
      onTap: enabled ? onTap : null,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: border),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SkiDisciplineIcon(
              discipline: discipline,
              size: 22,
              color: selected ? CorosColors.sky : fg,
            ),
            const SizedBox(height: 4),
            Text(
              discipline.shortLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: fg,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
