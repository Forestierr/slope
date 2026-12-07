import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slope_mobile/core/dsp/analysis_engine.dart';
import 'package:slope_mobile/services/slope_controller.dart';
import 'package:slope_mobile/theme/coros_theme.dart';
import 'package:slope_mobile/ui/widgets/coros_charts.dart';

/// Tab 2: COROS Dark Telemetry Analysis view (ENU map, Hero KPI, 3-col grid,
/// Coach Slope, Jumps/Tricks/Falls, charts, turns/runs list, Strava & file export).
class AnalysisTab extends StatelessWidget {
  const AnalysisTab({required this.controller, super.key});

  final SlopeController controller;

  @override
  Widget build(BuildContext context) {
    if (controller.isAnalyzing) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: CorosColors.corosRed),
            SizedBox(height: 14),
            Text(
              'Analyse biomécanique 3D en cours...',
              style: CorosText.subLabel,
            ),
          ],
        ),
      );
    }

    final report = controller.currentReport;
    if (report == null) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
        children: [
          CorosCard(
            elevated: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    SlopeHexLogo(size: 16),
                    SizedBox(width: 6),
                    Text(
                      'SLOPE',
                      style: TextStyle(
                        fontSize: 12,
                        letterSpacing: 1.8,
                        color: Color(0xFFCBD5E1),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                const Text('--', style: CorosText.heroNum),
                const SizedBox(height: 6),
                const Text(
                  'Charge une sortie (.fit / .gpx / .slp) depuis Sessions ou lance '
                  'une simulation 3D.',
                  style: CorosText.subLabel,
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton(
                        onPressed: () => controller.runSimulation('carving'),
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
                        onPressed: () => controller.selectTab(2),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: CorosColors.buttonBg,
                          foregroundColor: CorosColors.text,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        child: const Text('Ouvrir Sessions'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
      children: [
        // 1. Optional Topographic ENU Map
        if (report.mapData != null) ...[
          CorosEnuMap(mapData: report.mapData!),
          const SizedBox(height: 12),
        ],

        // 2. Hero KPI + 3-column COROS Grid + Export/Share Actions
        CorosCard(
          elevated: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Row(
                          children: [
                            SlopeHexLogo(size: 16),
                            SizedBox(width: 6),
                            Text(
                              'SLOPE',
                              style: TextStyle(
                                fontSize: 12,
                                letterSpacing: 1.8,
                                color: Color(0xFFCBD5E1),
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.baseline,
                            textBaseline: TextBaseline.alphabetic,
                            children: [
                              Text(report.heroValue, style: CorosText.heroNum),
                              if (report.heroUnit.isNotEmpty) ...[
                                const SizedBox(width: 5),
                                Text(report.heroUnit, style: CorosText.unit),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(report.heroLabel, style: CorosText.subLabel),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          report.title,
                          textAlign: TextAlign.right,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          report.subtitle,
                          textAlign: TextAlign.right,
                          style: CorosText.subLabel,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              const Divider(height: 1, color: CorosColors.grid),
              const SizedBox(height: 14),
              _KpiGrid3(items: report.gridItems),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (report.stravaSummary != null)
                    ElevatedButton.icon(
                      onPressed: () =>
                          _copyStrava(context, report.stravaSummary!),
                      icon: const Icon(Icons.copy, size: 15),
                      label: const Text('Copier Strava'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: CorosColors.corosRed,
                        foregroundColor: CorosColors.text,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                  if (report.sourceTrack != null)
                    Builder(
                      builder: (btnCtx) => ElevatedButton.icon(
                        onPressed: () =>
                            controller.exportAndShareCurrentReportFit(
                          sharePositionOrigin: _rectFromContext(btnCtx),
                        ),
                        icon: const Icon(Icons.ios_share, size: 15),
                        label: const Text('Partager .fit'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF143044),
                          foregroundColor: CorosColors.sky,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                      ),
                    ),
                  if (report.sourceTrack != null)
                    Builder(
                      builder: (btnCtx) => ElevatedButton.icon(
                        onPressed: () =>
                            controller.exportAndShareCurrentReportGpx(
                          sharePositionOrigin: _rectFromContext(btnCtx),
                        ),
                        icon: const Icon(Icons.route, size: 15),
                        label: const Text('.gpx'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: CorosColors.buttonBg,
                          foregroundColor: CorosColors.text,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                      ),
                    ),
                  if (report.sourceSlpBytes != null)
                    Builder(
                      builder: (btnCtx) => ElevatedButton.icon(
                        onPressed: () =>
                            controller.exportAndShareCurrentReportSlp(
                          sharePositionOrigin: _rectFromContext(btnCtx),
                        ),
                        icon: const Icon(Icons.memory, size: 15),
                        label: const Text('.slp'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: CorosColors.buttonBg,
                          foregroundColor: CorosColors.text,
                          elevation: 0,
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

        // 3. Coach Slope Tips
        if (report.coachTips.isNotEmpty) ...[
          CorosCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Row(
                  children: [
                    Icon(
                      Icons.track_changes,
                      size: 17,
                      color: CorosColors.neonGreen,
                    ),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Coach Slope · Conseils Techniques',
                        style: CorosText.cardTitle,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                for (var i = 0; i < report.coachTips.length; i++) ...[
                  if (i > 0) const Divider(height: 16, color: CorosColors.grid),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            report.coachTips[i].title,
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          CorosPill(
                            label: report.coachTips[i].metricBadge,
                            tone: switch (report.coachTips[i].severity) {
                              'high' => PillTone.red,
                              'positive' => PillTone.green,
                              _ => PillTone.amber,
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        report.coachTips[i].detail,
                        style: const TextStyle(
                          fontSize: 12,
                          color: CorosColors.muted,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],

        // 4. Jumps & Falls Card
        if (report.jumps.isNotEmpty || report.falls.isNotEmpty) ...[
          CorosCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Sauts, Figures & Chutes',
                  style: CorosText.cardTitle,
                ),
                const SizedBox(height: 10),
                for (final j in report.jumps)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              'Saut #${j.jumpIndex} · ${j.trickLabel}',
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(width: 8),
                            CorosPill(
                              label: '${j.airtimeS.toStringAsFixed(2)}s',
                              tone: PillTone.green,
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          't=${j.tTakeoffS.toStringAsFixed(1)}s · '
                          'Hauteur ~${j.estHeightM.toStringAsFixed(2)} m · '
                          'Longueur ~${j.estLengthM.toStringAsFixed(1)} m · '
                          'Réception ${j.landingImpactG.toStringAsFixed(1)} g',
                          style: CorosText.subLabel,
                        ),
                      ],
                    ),
                  ),
                for (final f in report.falls)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              'Chute #${f.fallIndex}',
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(width: 8),
                            CorosPill(
                              label: '${f.impactG.toStringAsFixed(1)} g',
                              tone: PillTone.red,
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          't=${f.tImpactS.toStringAsFixed(1)}s · '
                          'Arrêt ${f.postStillS.toStringAsFixed(1)}s · '
                          '${f.causeHint}',
                          style: CorosText.subLabel,
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],

        // 5. Primary Charts
        _ChartCard(series: report.chart1),
        const SizedBox(height: 12),
        _ChartCard(series: report.chart2),

        // 6. Turns or Runs Detail List
        if (report.turns.isNotEmpty) ...[
          const SizedBox(height: 12),
          CorosCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Détail des ${report.turns.length} virages',
                  style: CorosText.cardTitle,
                ),
                const SizedBox(height: 8),
                for (var i = 0; i < report.turns.length; i++) ...[
                  if (i > 0) const Divider(height: 12, color: CorosColors.grid),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  '#${report.turns[i].turnIndex} '
                                  '${report.turns[i].sideFr}',
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                CorosPill(
                                  label:
                                      '${(report.turns[i].carvingIndex * 100).round()}%',
                                  tone: report.turns[i].carvingIndex >= 0.65
                                      ? PillTone.green
                                      : report.turns[i].carvingIndex < 0.40
                                          ? PillTone.red
                                          : PillTone.amber,
                                ),
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'durée ${report.turns[i].durationS.toStringAsFixed(2)}s · '
                              '${report.turns[i].meanLoadG.toStringAsFixed(2)}g · '
                              'vib ${(report.turns[i].meanVibRmsG * 1000).round()} mg',
                              style: CorosText.subLabel,
                            ),
                          ],
                        ),
                      ),
                      Text(
                        '${report.turns[i].maxEdgeAngleDeg.toStringAsFixed(1)}°',
                        style: const TextStyle(
                          fontSize: 21,
                          fontWeight: FontWeight.w700,
                          color: CorosColors.sky,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ] else if (report.runs.isNotEmpty) ...[
          const SizedBox(height: 12),
          CorosCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Détail des ${report.runs.length} descentes',
                  style: CorosText.cardTitle,
                ),
                const SizedBox(height: 8),
                for (var i = 0; i < report.runs.length; i++) ...[
                  if (i > 0) const Divider(height: 12, color: CorosColors.grid),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  'Run #${report.runs[i].runIndex}',
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                CorosPill(
                                  label:
                                      '${report.runs[i].meanSlopeDeg.toStringAsFixed(1)}°',
                                  tone: PillTone.green,
                                ),
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${(report.runs[i].distanceM / 1000.0).toStringAsFixed(2)} km · '
                              'D- ${report.runs[i].verticalDropM.round()} m · '
                              '${report.runs[i].durationS.round()} s',
                              style: CorosText.subLabel,
                            ),
                          ],
                        ),
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            '${report.runs[i].maxSpeedKmh.toStringAsFixed(1)} km/h',
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              color: CorosColors.neonGreen,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                          Text(
                            'moy ${report.runs[i].avgSpeedKmh.toStringAsFixed(1)}',
                            style: CorosText.subLabel,
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  Future<void> _copyStrava(BuildContext context, String summary) async {
    await Clipboard.setData(ClipboardData(text: summary));
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('✓ Résumé Strava copié dans le presse-papiers')),
      );
    }
  }
}

class _KpiGrid3 extends StatelessWidget {
  const _KpiGrid3({required this.items});

  final List<KpiGridItem> items;

  @override
  Widget build(BuildContext context) {
    final rows = <List<KpiGridItem>>[];
    for (var i = 0; i < items.length; i += 3) {
      rows.add(items.sublist(i, (i + 3).clamp(0, items.length)));
    }
    return Column(
      children: [
        for (var r = 0; r < rows.length; r++) ...[
          if (r > 0) const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var c = 0; c < 3; c++)
                Expanded(
                  child: c < rows[r].length
                      ? _KpiGridCell(item: rows[r][c])
                      : const SizedBox.shrink(),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

class _KpiGridCell extends StatelessWidget {
  const _KpiGridCell({required this.item});

  final KpiGridItem item;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 4,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(item.value, style: CorosText.smNum),
              if (item.unit.isNotEmpty) Text(item.unit, style: CorosText.unit),
              if (item.badgeText != null)
                CorosPill(
                  label: item.badgeText!,
                  tone: switch (item.badgeTone) {
                    'green' => PillTone.green,
                    'red' => PillTone.red,
                    _ => PillTone.amber,
                  },
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(item.label, style: CorosText.subLabel),
        ],
      );
}

class _ChartCard extends StatelessWidget {
  const _ChartCard({required this.series});

  final ChartSeriesData series;

  @override
  Widget build(BuildContext context) => CorosCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Text(
                    series.title,
                    style: CorosText.cardTitle,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                Text(series.statsLabel, style: CorosText.subLabel),
              ],
            ),
            const SizedBox(height: 10),
            CorosLineChart(series: series),
          ],
        ),
      );
}

Rect? _rectFromContext(BuildContext context) {
  final box = context.findRenderObject() as RenderBox?;
  if (box == null || !box.hasSize || box.size.isEmpty) {
    return null;
  }
  return box.localToGlobal(Offset.zero) & box.size;
}
