import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slope_mobile/core/dsp/analysis_engine.dart';
import 'package:slope_mobile/core/dsp/metrics.dart';
import 'package:slope_mobile/core/models/ski_session.dart';
import 'package:slope_mobile/core/protocol/slope_protocol.dart';
import 'package:slope_mobile/services/slope_controller.dart';
import 'package:slope_mobile/theme/coros_theme.dart';
import 'package:slope_mobile/ui/screens/fullscreen_chart_screen.dart';
import 'package:slope_mobile/ui/screens/fullscreen_map_screen.dart';
import 'package:slope_mobile/ui/widgets/coros_charts.dart';
import 'package:slope_mobile/ui/widgets/discipline_detail_cards.dart';
import 'package:slope_mobile/ui/widgets/ski_discipline_icon.dart';
import 'package:slope_mobile/ui/widgets/ski_trail_map.dart';

/// Full-page COROS session inspection screen:
/// - Sources & 1-click fusion bar (`SLOPE-R` / `SLOPE-L` / `GPS .fit`)
/// - Metadata edit (title, discipline, ski gear)
/// - Topographic ENU map, Hero KPI + 3-col grid, Coach Slope, Jumps/Falls
/// - Interactive tap-to-expand charts with overlay comparison
/// - Interactive turns list tapping straight into zoomed chart inspection
class SessionDetailScreen extends StatelessWidget {
  const SessionDetailScreen({required this.controller, super.key});

  final SlopeController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final session = controller.activeSession;
          final report = controller.currentReport;
          final appBarTitle = session?.title ?? report?.title ?? 'Inspection';

          return Scaffold(
            appBar: AppBar(
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    appBarTitle,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (session != null)
                    Text(
                      _sessionMetaSubtitle(session, controller.userProfile),
                      style: CorosText.subLabel,
                      overflow: TextOverflow.ellipsis,
                    ),
                ],
              ),
              actions: [
                if (session != null)
                  IconButton(
                    icon: const Icon(Icons.edit_outlined, size: 20),
                    tooltip: 'Modifier titre, discipline & matériel',
                    onPressed: () => _showEditMetadataSheet(context, session),
                  ),
              ],
            ),
            body: SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: controller.isAnalyzing
                      ? const Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              CircularProgressIndicator(
                                color: CorosColors.corosRed,
                              ),
                              SizedBox(height: 14),
                              Text(
                                'Analyse biomécanique 3D en cours...',
                                style: CorosText.subLabel,
                              ),
                            ],
                          ),
                        )
                      : report == null
                          ? const Center(
                              child: Padding(
                                padding: EdgeInsets.all(24),
                                child: Text(
                                  'Aucun rapport chargé pour cette sortie.',
                                  style: CorosText.subLabel,
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            )
                          : _buildReportBody(context, session, report),
                ),
              ),
            ),
          );
        },
      );

  Widget _buildReportBody(
    BuildContext context,
    SkiSession? session,
    AnalysisReport report,
  ) {
    final allSeries = report.allSeries;
    final discipline = session?.discipline ?? SkiDiscipline.alpine;
    final hero = resolveDisciplinePresentation(discipline, report);
    final ins = report.disciplineInsights;
    final isAlpine = discipline == SkiDiscipline.alpine;
    final isFreeride = discipline == SkiDiscipline.freeride;
    final isFreestyle = discipline == SkiDiscipline.freestyle;
    final isTouring = discipline == SkiDiscipline.touring;
    final isNordic = discipline == SkiDiscipline.crossCountryClassic ||
        discipline == SkiDiscipline.crossCountrySkate;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
      children: [
        // 0. Sources & 1-Click Fusion Bar (for persisted SkiSessions)
        if (session != null) ...[
          _SourcesFusionBar(
            session: session,
            onTapSlot: (slot) => _showAttachSourceSheet(context, session, slot),
          ),
          const SizedBox(height: 12),
        ],

        // 1. OpenSnowMap Ski Trail Map (with offline ENU fallback)
        if (report.geoMapData != null && controller.settings.useOpenSkiMap) ...[
          CorosSkiTrailMap(
            geoData: report.geoMapData!,
            fallbackEnuData: report.mapData,
            onExpandFullscreen: (style) => _openFullscreenMap(
              context,
              geoData: report.geoMapData!,
              title: session?.title ?? report.title,
              initialStyle: style,
            ),
          ),
          const SizedBox(height: 12),
        ] else if (report.mapData != null) ...[
          CorosEnuMap(mapData: report.mapData!),
          const SizedBox(height: 12),
        ],

        // 2. Adaptive Hero KPI + 3-col COROS Grid + Export/Share Actions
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
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            const SlopeHexLogo(size: 16),
                            const Text(
                              'SLOPE',
                              style: TextStyle(
                                fontSize: 12,
                                letterSpacing: 1.8,
                                color: Color(0xFFCBD5E1),
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            CorosPill(label: discipline.shortLabel),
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
                              Text(hero.heroValue, style: CorosText.heroNum),
                              if (hero.heroUnit.isNotEmpty) ...[
                                const SizedBox(width: 5),
                                Text(hero.heroUnit, style: CorosText.unit),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(hero.heroLabel, style: CorosText.subLabel),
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
              _KpiGrid3(items: hero.gridItems),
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

        // 2b. Discipline-specific summary cards (`docs/model.md` § 9)
        if (isFreeride && ins?.freeride != null) ...[
          FreerideSummaryCard(insights: ins!.freeride!),
          const SizedBox(height: 12),
        ],
        if (isFreestyle && ins?.freestyle != null) ...[
          FreestyleSummaryCard(insights: ins!.freestyle!),
          const SizedBox(height: 12),
        ],
        if (isTouring && ins?.rando != null) ...[
          RandoSummaryCard(insights: ins!.rando!),
          const SizedBox(height: 12),
        ],
        if (isNordic && ins?.nordic != null) ...[
          NordicSummaryCard(
            insights: ins!.nordic!,
            isSkating: discipline == SkiDiscipline.crossCountrySkate,
          ),
          const SizedBox(height: 12),
        ],

        // 2c. Alpine Piste only: 4 Sub-scores, Diagnostic Piste & Turn Chronology
        if (isAlpine &&
            report.sessionSummary != null &&
            report.sessionSummary!.turns.isNotEmpty) ...[
          _SubscoresCard(summary: report.sessionSummary!),
          const SizedBox(height: 12),
        ],
        if (isAlpine && report.pisteDiagnostic != null) ...[
          _PisteDiagnosticCard(diagnostic: report.pisteDiagnostic!),
          const SizedBox(height: 12),
        ],
        if (isAlpine && report.turns.isNotEmpty) ...[
          _TurnChronologyStrip(
            turns: report.turns,
            focusRuleId: report.pisteDiagnostic?.focus?.ruleId,
          ),
          const SizedBox(height: 12),
        ],

        // 3. Coach Slope Tips (Alpine Piste only — avoids carving penalties in Freeride/Nordic)
        if (isAlpine && report.coachTips.isNotEmpty) ...[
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

        // 4. Jumps & Falls Card (Alpine / Freeride / Freestyle)
        if (!isNordic &&
            !isTouring &&
            (report.jumps.isNotEmpty || report.falls.isNotEmpty)) ...[
          CorosCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  isFreeride
                      ? 'Drops, Sauts-virages & Chutes'
                      : 'Sauts, Figures & Chutes',
                  style: CorosText.cardTitle,
                ),
                const SizedBox(height: 10),
                for (final j in report.jumps)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              'Saut #${j.jumpIndex} · ${j.trickLabel}',
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            CorosPill(
                              label: '${j.airtimeS.toStringAsFixed(2)}s',
                              tone: PillTone.green,
                            ),
                            if (j.detectionMode == 'vib_collapse')
                              const CorosPill(
                                label: 'Rotation 3D',
                                tone: PillTone.amber,
                              ),
                            if (j.impactSaturated16g)
                              const CorosPill(
                                label: '≥ 16 g',
                                tone: PillTone.red,
                              ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          't=${j.tTakeoffS.toStringAsFixed(1)}s · '
                          'Hauteur ~${j.estHeightM.toStringAsFixed(2)} m · '
                          'Longueur ~${j.estLengthM.toStringAsFixed(1)} m · '
                          'Réception ${j.formattedImpactG}',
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

        // 5. Interactive Primary Charts (tap to expand / overlay compare)
        _InteractiveChartCard(
          series: report.chart1,
          onExpand: () => _openFullscreenChart(
            context,
            allSeries: allSeries,
            primaryIndex: 0,
            subtitle: session?.title ?? report.title,
          ),
        ),
        const SizedBox(height: 12),
        _InteractiveChartCard(
          series: report.chart2,
          onExpand: () => _openFullscreenChart(
            context,
            allSeries: allSeries,
            primaryIndex: 1,
            subtitle: session?.title ?? report.title,
          ),
        ),
        if (allSeries.length > 2) ...[
          const SizedBox(height: 10),
          CorosCard(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                const Icon(Icons.layers, size: 16, color: CorosColors.sky),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Comparer ${allSeries.length} courbes (Carre, Vibration, Charge G, Vitesse...)',
                    style: CorosText.subLabel,
                  ),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: () => _openFullscreenChart(
                    context,
                    allSeries: allSeries,
                    primaryIndex: 0,
                    overlayIndex: 1,
                    subtitle: session?.title ?? report.title,
                  ),
                  child: const Text(
                    'Superposer',
                    style: TextStyle(
                      color: CorosColors.sky,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],

        // 6. Interactive Turns or Runs Detail List
        if ((isAlpine || isFreeride) && report.turns.isNotEmpty) ...[
          const SizedBox(height: 12),
          CorosCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Détail des ${report.turns.length} virages',
                        style: CorosText.cardTitle,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    const Text('Taper = zoom ⤢', style: CorosText.subLabel),
                  ],
                ),
                const SizedBox(height: 8),
                for (var i = 0; i < report.turns.length; i++) ...[
                  if (i > 0) const Divider(height: 12, color: CorosColors.grid),
                  InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () {
                      final turn = report.turns[i];
                      final startRel =
                          (turn.tStartS - report.timeOriginS) - 1.0;
                      final endRel = (turn.tEndS - report.timeOriginS) + 1.0;
                      _openFullscreenChart(
                        context,
                        allSeries: allSeries,
                        primaryIndex: 0,
                        overlayIndex: allSeries.length > 1 ? 1 : null,
                        focusStartX: startRel,
                        focusEndX: endRel,
                        subtitle: 'Virage #${turn.turnIndex} ${turn.sideFr} · '
                            '${turn.maxEdgeAngleDeg.toStringAsFixed(1)}°',
                      );
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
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
                                    if (isAlpine) ...[
                                      const SizedBox(width: 8),
                                      CorosPill(
                                        label:
                                            '${(report.turns[i].carvingIndex * 100).round()}%',
                                        tone:
                                            report.turns[i].carvingIndex >= 0.65
                                                ? PillTone.green
                                                : report.turns[i].carvingIndex <
                                                        0.40
                                                    ? PillTone.red
                                                    : PillTone.amber,
                                      ),
                                    ],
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
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                '${report.turns[i].maxEdgeAngleDeg.toStringAsFixed(1)}°',
                                style: const TextStyle(
                                  fontSize: 21,
                                  fontWeight: FontWeight.w700,
                                  color: CorosColors.sky,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                              const SizedBox(width: 4),
                              const Icon(
                                Icons.chevron_right,
                                size: 16,
                                color: CorosColors.muted,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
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
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Détail des ${report.runs.length} descentes',
                        style: CorosText.cardTitle,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (report.geoMapData != null) ...[
                      const SizedBox(width: 8),
                      const Text('Taper = carte ⤢', style: CorosText.subLabel),
                    ],
                  ],
                ),
                const SizedBox(height: 8),
                for (var i = 0; i < report.runs.length; i++) ...[
                  if (i > 0) const Divider(height: 12, color: CorosColors.grid),
                  InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: report.geoMapData == null
                        ? null
                        : () => _openFullscreenMap(
                              context,
                              geoData: report.geoMapData!,
                              title: session?.title ?? report.title,
                              initialRunIndex: report.runs[i].runIndex,
                            ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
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
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text(
                                    '${report.runs[i].maxSpeedKmh.toStringAsFixed(1)} km/h',
                                    style: const TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.w700,
                                      color: CorosColors.neonGreen,
                                      fontFeatures: [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                  Text(
                                    'moy ${report.runs[i].avgSpeedKmh.toStringAsFixed(1)}',
                                    style: CorosText.subLabel,
                                  ),
                                ],
                              ),
                              if (report.geoMapData != null) ...[
                                const SizedBox(width: 4),
                                const Icon(
                                  Icons.chevron_right,
                                  size: 16,
                                  color: CorosColors.muted,
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  void _openFullscreenMap(
    BuildContext context, {
    required GeoMapData geoData,
    required String title,
    SkiMapStyle initialStyle = SkiMapStyle.darkPistes,
    int? initialRunIndex,
  }) {
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => FullscreenMapScreen(
            geoData: geoData,
            title: title,
            initialStyle: initialStyle,
            initialRunIndex: initialRunIndex,
          ),
        ),
      ),
    );
  }

  void _openFullscreenChart(
    BuildContext context, {
    required List<ChartSeriesData> allSeries,
    required int primaryIndex,
    int? overlayIndex,
    double? focusStartX,
    double? focusEndX,
    String? subtitle,
  }) {
    if (allSeries.isEmpty) {
      return;
    }
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => FullscreenChartScreen(
            allSeries: allSeries,
            initialPrimaryIndex: primaryIndex,
            initialOverlayIndex: overlayIndex,
            initialFocusStartX: focusStartX,
            initialFocusEndX: focusEndX,
            subtitle: subtitle,
          ),
        ),
      ),
    );
  }

  Future<void> _copyStrava(BuildContext context, String summary) async {
    await Clipboard.setData(ClipboardData(text: summary));
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('✓ Résumé Strava copié dans le presse-papiers'),
        ),
      );
    }
  }

  String _sessionMetaSubtitle(SkiSession session, UserProfile profile) {
    final gearMatch =
        profile.gear.where((g) => g.id == session.gearId).toList();
    final gearLabel = gearMatch.isNotEmpty ? ' · ${gearMatch.first.name}' : '';
    return '${session.discipline.label}$gearLabel';
  }

  Future<void> _showAttachSourceSheet(
    BuildContext context,
    SkiSession session,
    _SourceSlot slot,
  ) async {
    final isGps = slot == _SourceSlot.gps;
    final candidates = isGps ? controller.watchFiles : controller.slpFiles;
    final label = switch (slot) {
      _SourceSlot.rightSlp => 'SLOPE-R (.slp)',
      _SourceSlot.leftSlp => 'SLOPE-L (.slp)',
      _SourceSlot.gps => 'GPS / Montre (.fit / .gpx)',
    };
    final preferredSide = switch (slot) {
      _SourceSlot.rightSlp => BootSide.right,
      _SourceSlot.leftSlp => BootSide.left,
      _SourceSlot.gps => null,
    };

    await showCorosBottomSheet<void>(
      context: context,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Associer $label', style: CorosText.cardTitle),
          const SizedBox(height: 6),
          const Text(
            'Choisis un fichier déjà présent sur le téléphone ou importe un '
            'fichier externe (COROS .fit, .gpx ou .slp).',
            style: CorosText.subLabel,
          ),
          const SizedBox(height: 12),
          ElevatedButton.icon(
            onPressed: () {
              Navigator.of(ctx).pop();
              unawaited(
                controller.importAndAttachToSession(
                  session,
                  preferredSlpSide: preferredSide,
                ),
              );
            },
            icon: const Icon(Icons.upload_file, size: 17),
            label: const Text('Importer depuis Fichiers / COROS'),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF143044),
              foregroundColor: CorosColors.sky,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
          ),
          if (candidates.isNotEmpty) ...[
            const SizedBox(height: 12),
            const Text('Fichiers locaux compatibles',
                style: CorosText.subLabel),
            const SizedBox(height: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 220),
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: candidates.length,
                separatorBuilder: (_, index) =>
                    const Divider(height: 1, color: CorosColors.grid),
                itemBuilder: (_, idx) {
                  final f = candidates[idx];
                  return ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      isGps ? Icons.route : Icons.memory,
                      size: 18,
                      color: isGps ? CorosColors.gpsFluo : CorosColors.cyan,
                    ),
                    title: Text(
                      f.name,
                      style: const TextStyle(fontSize: 13),
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: const Icon(
                      Icons.add_circle_outline,
                      size: 18,
                      color: CorosColors.sky,
                    ),
                    onTap: () {
                      Navigator.of(ctx).pop();
                      unawaited(
                        controller.attachFileToSession(
                          session,
                          f.name,
                          slpSide: preferredSide,
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _showEditMetadataSheet(
    BuildContext context,
    SkiSession session,
  ) async {
    final titleCtrl = TextEditingController(text: session.title);
    var discipline = session.discipline;
    var gearId = session.gearId ?? controller.userProfile.defaultGearId;

    await showCorosBottomSheet<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Modifier la sortie', style: CorosText.cardTitle),
            const SizedBox(height: 12),
            TextField(
              controller: titleCtrl,
              decoration: InputDecoration(
                labelText: 'Titre de la sortie',
                filled: true,
                fillColor: CorosColors.bg,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
            const SizedBox(height: 12),
            const Text('Discipline', style: CorosText.subLabel),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final d in SkiDiscipline.values)
                  ChoiceChip(
                    avatar: SkiDisciplineIcon(
                      discipline: d,
                      size: 16,
                      color:
                          discipline == d ? CorosColors.sky : CorosColors.muted,
                    ),
                    label: Text(d.label),
                    selected: discipline == d,
                    selectedColor: const Color(0xFF143044),
                    onSelected: (_) => setModalState(() => discipline = d),
                  ),
              ],
            ),
            if (controller.userProfile.gear.isNotEmpty) ...[
              const SizedBox(height: 12),
              const Text('Matériel utilisé', style: CorosText.subLabel),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final g in controller.userProfile.gear)
                    ChoiceChip(
                      label: Text(g.name),
                      selected: gearId == g.id,
                      selectedColor: const Color(0xFF1A3F2B),
                      onSelected: (_) => setModalState(() => gearId = g.id),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: () {
                final nextTitle = titleCtrl.text.trim();
                Navigator.of(ctx).pop();
                unawaited(
                  controller.updateSessionMetadata(
                    session,
                    title: nextTitle.isEmpty ? session.title : nextTitle,
                    discipline: discipline,
                    gearId: gearId,
                  ),
                );
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: CorosColors.corosRed,
                foregroundColor: CorosColors.text,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              child: const Text('Enregistrer'),
            ),
          ],
        ),
      ),
    );
    titleCtrl.dispose();
  }
}

enum _SourceSlot { rightSlp, leftSlp, gps }

class _SourcesFusionBar extends StatelessWidget {
  const _SourcesFusionBar({required this.session, required this.onTapSlot});

  final SkiSession session;
  final void Function(_SourceSlot slot) onTapSlot;

  @override
  Widget build(BuildContext context) {
    final s = session.sources;
    return CorosCard(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.hub_outlined, size: 15, color: CorosColors.sky),
              const SizedBox(width: 6),
              const Expanded(
                child: Text(
                  'Sources fusionnées (taper pour compléter)',
                  style: CorosText.subLabel,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (s.isFused)
                const CorosPill(label: '3D Fusionné', tone: PillTone.green),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              _SourceActionChip(
                label: s.hasRightSlp ? '✓ SLOPE-R' : '+ SLOPE-R',
                active: s.hasRightSlp,
                activeColor: CorosColors.cyan,
                onTap: () => onTapSlot(_SourceSlot.rightSlp),
              ),
              _SourceActionChip(
                label: s.hasLeftSlp ? '✓ SLOPE-L' : '+ SLOPE-L',
                active: s.hasLeftSlp,
                activeColor: CorosColors.cyan,
                onTap: () => onTapSlot(_SourceSlot.leftSlp),
              ),
              _SourceActionChip(
                label: s.hasGps ? '✓ GPS / .fit' : '+ Associer .fit',
                active: s.hasGps,
                activeColor: CorosColors.gpsFluo,
                onTap: () => onTapSlot(_SourceSlot.gps),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SourceActionChip extends StatelessWidget {
  const _SourceActionChip({
    required this.label,
    required this.active,
    required this.activeColor,
    required this.onTap,
  });

  final String label;
  final bool active;
  final Color activeColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: active
                ? activeColor.withValues(alpha: 0.14)
                : CorosColors.buttonBg,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: active
                  ? activeColor.withValues(alpha: 0.7)
                  : CorosColors.grid,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: active ? activeColor : CorosColors.muted,
            ),
          ),
        ),
      );
}

class _InteractiveChartCard extends StatelessWidget {
  const _InteractiveChartCard({required this.series, required this.onExpand});

  final ChartSeriesData series;
  final VoidCallback onExpand;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onExpand,
        borderRadius: BorderRadius.circular(14),
        child: CorosCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          series.title,
                          style: CorosText.cardTitle,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(series.statsLabel, style: CorosText.subLabel),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: CorosColors.buttonBg,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.open_in_full,
                            size: 13, color: CorosColors.sky),
                        SizedBox(width: 4),
                        Text(
                          'Comparer',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: CorosColors.sky,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              CorosLineChart(series: series),
            ],
          ),
        ),
      );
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

Rect? _rectFromContext(BuildContext context) {
  final box = context.findRenderObject() as RenderBox?;
  if (box == null || !box.hasSize || box.size.isEmpty) {
    return null;
  }
  return box.localToGlobal(Offset.zero) & box.size;
}

class _SubscoresCard extends StatelessWidget {
  const _SubscoresCard({required this.summary});

  final SessionSummary summary;

  @override
  Widget build(BuildContext context) {
    final capLabel = summary.appliedLevelCap != null
        ? 'Angle (plafond niv. ${summary.appliedLevelCap})'
        : 'Angle de carre';
    return CorosCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Sous-scores Slope', style: CorosText.cardTitle),
          const SizedBox(height: 10),
          _SubscoreBar(
            label: capLabel,
            value: summary.subscoreAngle,
            color: CorosColors.sky,
          ),
          const SizedBox(height: 8),
          _SubscoreBar(
            label: 'Pureté Carving',
            value: summary.subscoreCarve,
            color: CorosColors.neonGreen,
          ),
          const SizedBox(height: 8),
          _SubscoreBar(
            label: 'Transition / Rythme',
            value: summary.subscoreTransition,
            color: CorosColors.magenta,
          ),
          const SizedBox(height: 8),
          _SubscoreBar(
            label: 'Symétrie Gauche / Droite',
            value: summary.subscoreSymmetry,
            color: CorosColors.amber,
          ),
        ],
      ),
    );
  }
}

class _SubscoreBar extends StatelessWidget {
  const _SubscoreBar({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final double value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final pct = (value.clamp(0.0, 1.0) * 100.0).round();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: CorosText.subLabel,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '$pct%',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: CorosColors.text,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: LinearProgressIndicator(
            value: value.clamp(0.0, 1.0),
            minHeight: 6,
            backgroundColor: CorosColors.grid,
            valueColor: AlwaysStoppedAnimation<Color>(color),
          ),
        ),
      ],
    );
  }
}

class _PisteDiagnosticCard extends StatelessWidget {
  const _PisteDiagnosticCard({required this.diagnostic});

  final PisteDiagnostic diagnostic;

  @override
  Widget build(BuildContext context) {
    final qPct = (diagnostic.quality.overall * 100.0).round();
    final qTone = qPct >= 70
        ? PillTone.green
        : qPct >= 40
            ? PillTone.amber
            : PillTone.red;
    return CorosCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text('Diagnostic Piste', style: CorosText.cardTitle),
              CorosPill(
                label: 'Niv. ${diagnostic.estimatedLevel}',
              ),
              CorosPill(label: 'Qualité $qPct%', tone: qTone),
            ],
          ),
          const SizedBox(height: 10),
          if (diagnostic.focus != null) ...[
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: CorosColors.pillAmberBg,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: CorosColors.amber.withValues(alpha: 0.45),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'FOCUS PRIORITAIRE',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.8,
                      color: CorosColors.pillAmberText,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    diagnostic.focus!.title,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: CorosColors.text,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    diagnostic.focus!.message,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: CorosColors.titleText,
                      height: 1.35,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Exercice : ${diagnostic.focus!.drill}',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: CorosColors.pillAmberText,
                      height: 1.35,
                    ),
                  ),
                ],
              ),
            ),
          ] else ...[
            Text(
              diagnostic.suppressedReason ??
                  'Aucun défaut persistant détecté sur ce run.',
              style: CorosText.subLabel,
            ),
          ],
          if (diagnostic.strength != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: CorosColors.pillGreenBg,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: CorosColors.neonGreen.withValues(alpha: 0.35),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'POINT FORT',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.8,
                      color: CorosColors.neonGreen,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    diagnostic.strength!.title,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: CorosColors.text,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    diagnostic.strength!.message,
                    style: const TextStyle(
                      fontSize: 12,
                      color: CorosColors.titleText,
                      height: 1.35,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _TurnChronologyStrip extends StatelessWidget {
  const _TurnChronologyStrip({
    required this.turns,
    this.focusRuleId,
  });

  final List<TurnMetrics> turns;
  final String? focusRuleId;

  bool _isFlagged(TurnMetrics t) =>
      (focusRuleId == 'derapage' && t.carvingIndex < 0.55) ||
      (focusRuleId == 'transition_lente' && t.tFlatS > 0.30) ||
      (focusRuleId == 'engagement_tardif' &&
          t.tEngageRel != null &&
          t.tEngageRel! > 0.05) ||
      (focusRuleId == 'position_reculee' &&
          t.foreAftPitchDeg != null &&
          t.foreAftPitchDeg! < -4.5);

  @override
  Widget build(BuildContext context) => CorosCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Frise des Virages',
              style: CorosText.cardTitle,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final t in turns)
                  Builder(
                    builder: (_) {
                      final flagged = _isFlagged(t);
                      final bg = flagged
                          ? CorosColors.pillRedBg
                          : t.carvingIndex >= 0.70
                              ? CorosColors.pillGreenBg
                              : CorosColors.pillAmberBg;
                      final fg = flagged
                          ? CorosColors.pillRedText
                          : t.carvingIndex >= 0.70
                              ? CorosColors.neonGreen
                              : CorosColors.pillAmberText;
                      final arrow = t.direction == 'right' ? '→' : '←';
                      return Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: bg,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '#${t.turnIndex} $arrow ${t.maxEdgeAngleDeg.round()}°',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: fg,
                          ),
                        ),
                      );
                    },
                  ),
              ],
            ),
          ],
        ),
      );
}
