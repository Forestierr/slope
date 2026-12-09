import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slope_mobile/core/models/ski_session.dart';
import 'package:slope_mobile/services/slope_controller.dart';
import 'package:slope_mobile/theme/coros_theme.dart';
import 'package:slope_mobile/ui/widgets/coros_charts.dart';
import 'package:slope_mobile/ui/widgets/ski_discipline_icon.dart';

/// Tab 0: COROS-style Progression dashboard with semicircular Score Slope arc,
/// carving trend mini-bars, symmetry indicator, season PRs, and last outing card.
class ProgressTab extends StatelessWidget {
  const ProgressTab({
    required this.controller,
    required this.onOpenSession,
    required this.onRunSimulation,
    super.key,
  });

  final SlopeController controller;
  final void Function(SkiSession session) onOpenSession;
  final void Function(String mode) onRunSimulation;

  @override
  Widget build(BuildContext context) {
    final pr = controller.personalRecords;
    final sessions = controller.sessions;
    final lastSession = sessions.isNotEmpty ? sessions.first : null;

    final dropStr = pr.totalDropM >= 1000
        ? '${(pr.totalDropM / 1000.0).toStringAsFixed(1)}k'
        : '${pr.totalDropM.round()}';
    final edgeStr = pr.meanMaxEdgeDeg > 0
        ? '${pr.meanMaxEdgeDeg.toStringAsFixed(1)}°'
        : '--';

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
      children: [
        // 1. COROS Hero Arc Gauge Card
        CorosCard(
          elevated: true,
          padding: const EdgeInsets.fromLTRB(14, 18, 14, 16),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Bonjour, ${controller.userProfile.displayName}',
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: CorosColors.titleText,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  CorosPill(
                    label: controller.userProfile.skiLevel,
                    tone: PillTone.green,
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  Expanded(
                    child: _FlankKpi(
                      value: dropStr,
                      unit: 'm',
                      label: 'D- Saison',
                      accent: CorosColors.gpsFluo,
                    ),
                  ),
                  CorosArcGauge(
                    value: pr.meanSlopeScore,
                    maxValue: 100,
                    label: 'Score Slope',
                    valueText: pr.meanSlopeScore > 0
                        ? pr.meanSlopeScore.round().toString()
                        : '--',
                    accentColor: pr.meanSlopeScore >= 75
                        ? CorosColors.neonGreen
                        : pr.meanSlopeScore >= 50
                            ? CorosColors.sky
                            : CorosColors.amber,
                  ),
                  Expanded(
                    child: _FlankKpi(
                      value: edgeStr,
                      unit: '',
                      label: 'Carre moy',
                      accent: CorosColors.sky,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              const Divider(height: 1, color: CorosColors.grid),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: () => controller.selectTab(2),
                      icon: const Icon(Icons.downhill_skiing, size: 16),
                      label: const Text('Skier'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: CorosColors.corosRed,
                        foregroundColor: CorosColors.text,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: controller.importExternalFile,
                      icon: const Icon(Icons.upload_file, size: 16),
                      label: const Text('Importer .fit'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF143044),
                        foregroundColor: CorosColors.sky,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 2. Empty-state onboarding card (when no session yet)
        if (sessions.isEmpty) ...[
          CorosCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Row(
                  children: [
                    Icon(
                      Icons.auto_awesome,
                      size: 17,
                      color: CorosColors.gpsFluo,
                    ),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Découvrir l\'analyse 3D Slope',
                        style: CorosText.cardTitle,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                const Text(
                  'Connecte tes capteurs dans l\'onglet Skier, partage un .fit '
                  'depuis COROS, ou essaie immédiatement une simulation 3D.',
                  style: CorosText.subLabel,
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton(
                        onPressed: () => onRunSimulation('carving'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF1A3F2B),
                          foregroundColor: CorosColors.neonGreen,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        child: const Text('Démo Carving 3D'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: ElevatedButton(
                        onPressed: () => onRunSimulation('mixed'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: CorosColors.buttonBg,
                          foregroundColor: CorosColors.text,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        child: const Text('Démo Mixte'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],

        // 3. 2-Column COROS Split Cards: Carving Trend + Symmetry G/D
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: CorosCard(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Carving récent', style: CorosText.subLabel),
                    const SizedBox(height: 6),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Text(
                          pr.meanCarvingPct > 0
                              ? '${pr.meanCarvingPct.round()}'
                              : '--',
                          style: CorosText.smNum,
                        ),
                        const SizedBox(width: 3),
                        const Text('%', style: CorosText.unit),
                      ],
                    ),
                    const SizedBox(height: 10),
                    CorosMiniBarTrend(values: pr.recentCarvingPcts, height: 48),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: CorosCard(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Symétrie G / D', style: CorosText.subLabel),
                    const SizedBox(height: 6),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Text(
                          pr.meanSymmetryPct > 0
                              ? '${pr.meanSymmetryPct.round()}'
                              : '--',
                          style: CorosText.smNum,
                        ),
                        const SizedBox(width: 3),
                        const Text('%', style: CorosText.unit),
                      ],
                    ),
                    const SizedBox(height: 12),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        minHeight: 8,
                        value: (pr.meanSymmetryPct / 100.0).clamp(0.0, 1.0),
                        backgroundColor: CorosColors.grid,
                        valueColor: AlwaysStoppedAnimation<Color>(
                          pr.meanSymmetryPct >= 85
                              ? CorosColors.neonGreen
                              : pr.meanSymmetryPct >= 70
                                  ? CorosColors.amber
                                  : CorosColors.sky,
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      pr.meanSymmetryPct <= 0
                          ? 'En attente de données'
                          : pr.meanSymmetryPct >= 85
                              ? 'Appuis très équilibrés'
                              : 'Écart gauche / droite',
                      style: CorosText.subLabel,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),

        // 4. Season Volume & Personal Records Card
        CorosCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Row(
                children: [
                  Icon(
                    Icons.emoji_events_outlined,
                    size: 17,
                    color: CorosColors.amber,
                  ),
                  SizedBox(width: 8),
                  Text('Saison & Records', style: CorosText.cardTitle),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _MiniStat(
                      value: '${pr.totalSessions}',
                      label: 'Sorties',
                    ),
                  ),
                  Expanded(
                    child: _MiniStat(
                      value: '${pr.totalTurns}',
                      label: 'Virages',
                    ),
                  ),
                  Expanded(
                    child: _MiniStat(
                      value: pr.maxSpeedKmh > 0
                          ? '${pr.maxSpeedKmh.toStringAsFixed(1)} km/h'
                          : '--',
                      label: 'Vitesse max',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _MiniStat(
                      value: pr.bestSlopeScore > 0
                          ? '${pr.bestSlopeScore.round()}/100'
                          : '--',
                      label: 'Record Score',
                    ),
                  ),
                  Expanded(
                    child: _MiniStat(
                      value: pr.bestMaxEdgeDeg > 0
                          ? '${pr.bestMaxEdgeDeg.toStringAsFixed(1)}°'
                          : '--',
                      label: 'Record Carre',
                    ),
                  ),
                  Expanded(
                    child: _MiniStat(
                      value: pr.totalDistKm > 0
                          ? '${pr.totalDistKm.toStringAsFixed(1)} km'
                          : '${pr.totalJumps}',
                      label: pr.totalDistKm > 0 ? 'Distance' : 'Sauts',
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),

        // 5. Last Session Shortcut Card
        if (lastSession != null) ...[
          const SizedBox(height: 12),
          InkWell(
            onTap: () => onOpenSession(lastSession),
            borderRadius: BorderRadius.circular(14),
            child: CorosCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Dernière sortie', style: CorosText.subLabel),
                      Text(
                        DateFormat('dd/MM HH:mm').format(
                          lastSession.createdAtUtc.toLocal(),
                        ),
                        style: CorosText.subLabel,
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      SkiDisciplineIcon(
                        discipline: lastSession.discipline,
                        size: 20,
                        color: CorosColors.sky,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          lastSession.title,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const Icon(
                        Icons.chevron_right,
                        size: 20,
                        color: CorosColors.muted,
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      CorosPill(
                        label: lastSession.discipline.label,
                      ),
                      if (lastSession.sources.hasRightSlp)
                        const CorosPill(label: 'SLOPE-R', tone: PillTone.green),
                      if (lastSession.sources.hasLeftSlp)
                        const CorosPill(label: 'SLOPE-L', tone: PillTone.green),
                      if (lastSession.sources.hasGps)
                        const CorosPill(label: 'GPS', tone: PillTone.amber),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _FlankKpi extends StatelessWidget {
  const _FlankKpi({
    required this.value,
    required this.unit,
    required this.label,
    required this.accent,
  });

  final String value;
  final String unit;
  final String label;
  final Color accent;

  @override
  Widget build(BuildContext context) => Column(
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  value,
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    color: accent,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (unit.isNotEmpty) ...[
                  const SizedBox(width: 2),
                  Text(unit, style: CorosText.unit),
                ],
              ],
            ),
          ),
          const SizedBox(height: 4),
          Text(label, style: CorosText.subLabel, textAlign: TextAlign.center),
        ],
      );
}

class _MiniStat extends StatelessWidget {
  const _MiniStat({required this.value, required this.label});

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            style: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: CorosColors.text,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 2),
          Text(label, style: CorosText.subLabel),
        ],
      );
}
