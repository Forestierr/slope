import 'dart:async';
import 'dart:math' as math;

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
              bottom: false,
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
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(24),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (controller.errorBanner != null) ...[
                                      const Icon(
                                        Icons.error_outline_rounded,
                                        size: 32,
                                        color: CorosColors.pillRedText,
                                      ),
                                      const SizedBox(height: 10),
                                      Text(
                                        controller.errorBanner!,
                                        style: const TextStyle(
                                          fontSize: 13,
                                          color: CorosColors.pillRedText,
                                          height: 1.4,
                                        ),
                                        textAlign: TextAlign.center,
                                      ),
                                      if (session != null) ...[
                                        const SizedBox(height: 14),
                                        OutlinedButton.icon(
                                          onPressed: () => unawaited(
                                            controller.openSession(session),
                                          ),
                                          icon: const Icon(
                                            Icons.refresh_rounded,
                                            size: 16,
                                          ),
                                          label: const Text('Réessayer'),
                                        ),
                                      ],
                                    ] else
                                      const Text(
                                        'Aucun rapport chargé pour cette sortie.',
                                        style: CorosText.subLabel,
                                        textAlign: TextAlign.center,
                                      ),
                                  ],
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
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final turnSegments = _groupTurnsIntoSegments(
      turns: report.turns,
      runs: report.runs,
      timeOriginS: report.timeOriginS,
      recordingStartLocal: report.recordingStartLocal,
    );

    void openTurnZoom(TurnMetrics turn) {
      final startRel = (turn.tStartS - report.timeOriginS) - 1.0;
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
    }

    return Stack(
      children: [
        ListView(
          padding: EdgeInsets.fromLTRB(16, 6, 16, 32 + bottomInset),
          children: [
            // 0. Sources & 1-Click Fusion Bar (for persisted SkiSessions)
            if (session != null) ...[
              _SourcesFusionBar(
                session: session,
                report: report,
                onTapSlot: (slot) =>
                    _showAttachSourceSheet(context, session, slot),
              ),
              const SizedBox(height: 12),
            ],

            // 1. OpenSnowMap Ski Trail Map (with offline ENU fallback)
            if (report.geoMapData != null &&
                controller.settings.useOpenSkiMap) ...[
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
                                  Text(hero.heroValue,
                                      style: CorosText.heroNum),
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
                      _HeroContextSummary(report: report),
                    ],
                  ),
                  const SizedBox(height: 14),
                  const Divider(height: 1, color: CorosColors.grid),
                  const SizedBox(height: 14),
                  _KpiGrid3(items: hero.gridItems),
                  if (report.stravaSummary != null ||
                      report.sourceTrack != null ||
                      report.sourceSlpBytes != null) ...[
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        if (report.stravaSummary != null)
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () =>
                                  _copyStrava(context, report.stravaSummary!),
                              icon: const Icon(Icons.copy_rounded, size: 15),
                              label: const Text(
                                'Copier Strava',
                                overflow: TextOverflow.ellipsis,
                              ),
                              style: OutlinedButton.styleFrom(
                                backgroundColor: const Color(0xFF143044),
                                foregroundColor: CorosColors.sky,
                                side: BorderSide(
                                  color: CorosColors.sky.withValues(alpha: 0.4),
                                ),
                                padding:
                                    const EdgeInsets.symmetric(vertical: 11),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                            ),
                          ),
                        if (report.stravaSummary != null &&
                            (report.sourceTrack != null ||
                                report.sourceSlpBytes != null))
                          const SizedBox(width: 10),
                        if (report.sourceTrack != null ||
                            report.sourceSlpBytes != null)
                          Expanded(
                            child: Builder(
                              builder: (btnCtx) => OutlinedButton.icon(
                                onPressed: () => _showExportSheet(
                                  context,
                                  report,
                                  sharePositionOrigin: _rectFromContext(btnCtx),
                                ),
                                icon: const Icon(
                                  Icons.ios_share_rounded,
                                  size: 15,
                                ),
                                label: const Text(
                                  'Exporter',
                                  overflow: TextOverflow.ellipsis,
                                ),
                                style: OutlinedButton.styleFrom(
                                  backgroundColor: CorosColors.buttonBg,
                                  foregroundColor: CorosColors.text,
                                  side:
                                      const BorderSide(color: CorosColors.grid),
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 11),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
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
                segments: turnSegments,
                focusRuleId: report.pisteDiagnostic?.focus?.ruleId,
                onTapTurn: openTurnZoom,
              ),
              const SizedBox(height: 12),
            ],

            // 3. Coach Slope Tips (complementary punctual alerts not already covered by Diagnostic Piste)
            if (isAlpine) ...[
              () {
                final tips = _filterComplementaryCoachTips(
                  report.coachTips,
                  report.pisteDiagnostic,
                );
                if (tips.isEmpty) {
                  return const SizedBox.shrink();
                }
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: CorosCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const _CardHeader(
                          icon: Icons.track_changes,
                          iconColor: CorosColors.pillGreenText,
                          title: 'Coach Slope · Alertes & Conseils',
                        ),
                        const SizedBox(height: 12),
                        for (var i = 0; i < tips.length; i++) ...[
                          if (i > 0)
                            const Divider(height: 20, color: CorosColors.grid),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    child: Text(
                                      tips[i].title,
                                      style: const TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w600,
                                        color: CorosColors.text,
                                        height: 1.3,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  CorosPill(
                                    label: tips[i].metricBadge,
                                    tone: switch (tips[i].severity) {
                                      'high' => PillTone.red,
                                      'positive' => PillTone.green,
                                      _ => PillTone.amber,
                                    },
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                tips[i].detail,
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  color: CorosColors.muted,
                                  height: 1.42,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                );
              }(),
            ],

            // 4. Jumps & Falls Card (Alpine / Freeride / Freestyle)
            if (!isNordic &&
                !isTouring &&
                (report.jumps.isNotEmpty || report.falls.isNotEmpty)) ...[
              CorosCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _CardHeader(
                      icon: Icons.bolt_rounded,
                      iconColor: CorosColors.sky,
                      title: isFreeride
                          ? 'Drops, Sauts-virages & Chutes'
                          : 'Sauts, Figures & Chutes',
                    ),
                    const SizedBox(height: 12),
                    for (var i = 0; i < report.jumps.length; i++) ...[
                      if (i > 0)
                        const Divider(height: 20, color: CorosColors.grid),
                      _JumpEventTile(
                        jump: report.jumps[i],
                        recordingStartLocal: report.recordingStartLocal,
                      ),
                    ],
                    for (var i = 0; i < report.falls.length; i++) ...[
                      if (i > 0 || report.jumps.isNotEmpty)
                        const Divider(height: 20, color: CorosColors.grid),
                      _FallEventTile(
                        fall: report.falls[i],
                        recordingStartLocal: report.recordingStartLocal,
                      ),
                    ],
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
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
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
              _TurnsDetailCard(
                turns: report.turns,
                segments: turnSegments,
                isAlpine: isAlpine,
                onTapTurn: openTurnZoom,
              ),
            ] else if (report.runs.isNotEmpty) ...[
              const SizedBox(height: 12),
              CorosCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _CardHeader(
                      icon: Icons.terrain_rounded,
                      iconColor: CorosColors.pillGreenText,
                      title: 'Détail des ${report.runs.length} '
                          '${report.runs.length > 1 ? 'descentes' : 'descente'}',
                    ),
                    const SizedBox(height: 10),
                    for (var i = 0; i < report.runs.length; i++) ...[
                      if (i > 0)
                        const Divider(height: 14, color: CorosColors.grid),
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
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Text(
                                          'Descente #${report.runs[i].runIndex}',
                                          style: const TextStyle(
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w600,
                                            color: CorosColors.text,
                                            fontFeatures: [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        CorosPill(
                                          label:
                                              'Pente ${report.runs[i].meanSlopeDeg.toStringAsFixed(1)}°',
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    _MetaChipRow(
                                      items: [
                                        _MetaStat(
                                          value:
                                              '${(report.runs[i].distanceM / 1000.0).toStringAsFixed(2)} km',
                                        ),
                                        _MetaStat(
                                          label: 'D-',
                                          value:
                                              '${report.runs[i].verticalDropM.round()} m',
                                        ),
                                        _MetaStat(
                                          value: formatElapsedHuman(
                                            report.runs[i].durationS,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text(
                                    '${report.runs[i].maxSpeedKmh.toStringAsFixed(1)} km/h',
                                    style: const TextStyle(
                                      fontSize: 17,
                                      fontWeight: FontWeight.w700,
                                      color: CorosColors.pillGreenText,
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
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ],
        ),
        if (bottomInset > 0)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: bottomInset + 20,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      CorosColors.bg.withValues(alpha: 0.0),
                      CorosColors.bg.withValues(alpha: 0.90),
                    ],
                  ),
                ),
              ),
            ),
          ),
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

  Future<void> _showExportSheet(
    BuildContext context,
    AnalysisReport report, {
    Rect? sharePositionOrigin,
  }) async {
    await showCorosBottomSheet<void>(
      context: context,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Exporter la sortie', style: CorosText.cardTitle),
          const SizedBox(height: 4),
          const Text(
            'Choisis le format de fichier à partager ou archiver.',
            style: CorosText.subLabel,
          ),
          const SizedBox(height: 12),
          if (report.sourceTrack != null)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(
                Icons.ios_share_rounded,
                color: CorosColors.sky,
              ),
              title: const Text(
                'Trace GPS (.fit)',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
              ),
              subtitle: const Text(
                'Compatible Strava, COROS, Garmin & Apple Health',
                style: CorosText.subLabel,
              ),
              trailing: const Icon(
                Icons.chevron_right,
                size: 18,
                color: CorosColors.muted,
              ),
              onTap: () {
                Navigator.of(ctx).pop();
                unawaited(
                  controller.exportAndShareCurrentReportFit(
                    sharePositionOrigin: sharePositionOrigin,
                  ),
                );
              },
            ),
          if (report.sourceTrack != null) ...[
            const Divider(height: 1, color: CorosColors.grid),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(
                Icons.route_rounded,
                color: CorosColors.pillGreenText,
              ),
              title: const Text(
                'Trace universelle (.gpx)',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
              ),
              subtitle: const Text(
                'Format cartographique XML standard',
                style: CorosText.subLabel,
              ),
              trailing: const Icon(
                Icons.chevron_right,
                size: 18,
                color: CorosColors.muted,
              ),
              onTap: () {
                Navigator.of(ctx).pop();
                unawaited(
                  controller.exportAndShareCurrentReportGpx(
                    sharePositionOrigin: sharePositionOrigin,
                  ),
                );
              },
            ),
          ],
          if (report.sourceSlpBytes != null) ...[
            if (report.sourceTrack != null)
              const Divider(height: 1, color: CorosColors.grid),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(
                Icons.memory_rounded,
                color: CorosColors.cyan,
              ),
              title: const Text(
                'Flux capteur IMU brut (.slp)',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
              ),
              subtitle: const Text(
                'Données 104 Hz brutes pour analyse Python hors-ligne',
                style: CorosText.subLabel,
              ),
              trailing: const Icon(
                Icons.chevron_right,
                size: 18,
                color: CorosColors.muted,
              ),
              onTap: () {
                Navigator.of(ctx).pop();
                unawaited(
                  controller.exportAndShareCurrentReportSlp(
                    sharePositionOrigin: sharePositionOrigin,
                  ),
                );
              },
            ),
          ],
        ],
      ),
    );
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

class _SourcesFusionBar extends StatefulWidget {
  const _SourcesFusionBar({
    required this.session,
    required this.report,
    required this.onTapSlot,
  });

  final SkiSession session;
  final AnalysisReport report;
  final void Function(_SourceSlot slot) onTapSlot;

  @override
  State<_SourcesFusionBar> createState() => _SourcesFusionBarState();
}

class _SourcesFusionBarState extends State<_SourcesFusionBar> {
  bool _showTechInfo = false;

  @override
  Widget build(BuildContext context) {
    final s = widget.session.sources;
    final walk = widget.report.walkSteps;
    final hasWalk = walk != null && walk.estimatedStepsCount > 0;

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
                  'Sources fusionnées (toucher pour compléter)',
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
                onTap: () => widget.onTapSlot(_SourceSlot.rightSlp),
              ),
              _SourceActionChip(
                label: s.hasLeftSlp ? '✓ SLOPE-L' : '+ SLOPE-L',
                active: s.hasLeftSlp,
                activeColor: CorosColors.cyan,
                onTap: () => widget.onTapSlot(_SourceSlot.leftSlp),
              ),
              _SourceActionChip(
                label: s.hasGps ? '✓ GPS / .fit' : '+ Associer .fit',
                active: s.hasGps,
                activeColor: CorosColors.gpsFluo,
                onTap: () => widget.onTapSlot(_SourceSlot.gps),
              ),
            ],
          ),
          const SizedBox(height: 8),
          InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: () => setState(() => _showTechInfo = !_showTechInfo),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  const Icon(
                    Icons.info_outline_rounded,
                    size: 13,
                    color: CorosColors.muted,
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      hasWalk
                          ? 'Infos techniques · ${walk.estimatedStepsCount} pas (marche)'
                          : 'Infos techniques & synchro',
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: CorosColors.muted,
                        fontWeight: FontWeight.w500,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Icon(
                    _showTechInfo
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    size: 16,
                    color: CorosColors.muted,
                  ),
                ],
              ),
            ),
          ),
          if (_showTechInfo) ...[
            const SizedBox(height: 6),
            const Divider(height: 1, color: CorosColors.grid),
            const SizedBox(height: 6),
            Text(
              widget.report.subtitle,
              style: const TextStyle(
                fontSize: 11.5,
                color: CorosColors.titleText,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
            if (s.hasRightSlp) ...[
              const SizedBox(height: 3),
              Text(
                'SLOPE-R : ${s.slpRightFile}',
                style: CorosText.subLabel,
                overflow: TextOverflow.ellipsis,
              ),
            ],
            if (s.hasLeftSlp) ...[
              const SizedBox(height: 3),
              Text(
                'SLOPE-L : ${s.slpLeftFile}',
                style: CorosText.subLabel,
                overflow: TextOverflow.ellipsis,
              ),
            ],
            if (s.hasGps) ...[
              const SizedBox(height: 3),
              Text(
                'GPS : ${s.gpsFile}',
                style: CorosText.subLabel,
                overflow: TextOverflow.ellipsis,
              ),
            ],
            if (hasWalk) ...[
              const SizedBox(height: 3),
              Text(
                'Marche hors-ski : ${walk.estimatedStepsCount} pas '
                '(${walk.meanCadenceSpm.round()} ppm)',
                style: CorosText.subLabel,
              ),
            ],
          ],
        ],
      ),
    );
  }
}

/// Concise, human-readable right-hand context on the Hero KPI card
/// (replaces noisy technical filenames and `Δt / corr` developer strings).
class _HeroContextSummary extends StatelessWidget {
  const _HeroContextSummary({required this.report});

  final AnalysisReport report;

  @override
  Widget build(BuildContext context) {
    final durS = report.summaryCache?.durationS ?? 0.0;
    final runsCount = report.runs.length;
    final lines = <String>[];
    if (durS >= 10.0) {
      lines.add(formatElapsedHuman(durS));
    }
    if (runsCount > 0) {
      lines.add('$runsCount ${runsCount > 1 ? 'descentes' : 'descente'}');
    } else if (report.kind == AnalysisKind.watch) {
      lines.add(report.subtitle);
    }
    if (lines.isEmpty) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(
          lines.first,
          textAlign: TextAlign.right,
          style: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: CorosColors.titleText,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
        for (var i = 1; i < lines.length; i++) ...[
          const SizedBox(height: 3),
          Text(
            lines[i],
            textAlign: TextAlign.right,
            style: CorosText.subLabel,
          ),
        ],
      ],
    );
  }
}

/// Filters out Coach Slope tips that duplicate topics already presented in
/// [PisteDiagnostic] (focus or strength) so punctual alerts (jumps, falls,
/// complementary tips) stand out without editorial repetition.
List<CoachTip> _filterComplementaryCoachTips(
  List<CoachTip> tips,
  PisteDiagnostic? diagnostic,
) {
  if (diagnostic == null || tips.isEmpty) {
    return tips;
  }
  final covered = <String>{};
  final focusRule = diagnostic.focus?.ruleId;
  if (focusRule == 'derapage') {
    covered.add('carving');
  } else if (focusRule == 'asymetrie') {
    covered.add('symmetry');
  } else if (focusRule == 'transition_lente') {
    covered.add('transition');
  }
  final strengthCat = diagnostic.strength?.category;
  if (strengthCat != null) {
    covered.add(strengthCat);
  }

  return [
    for (final tip in tips)
      if (!_isTipCovered(tip, covered)) tip,
  ];
}

bool _isTipCovered(CoachTip tip, Set<String> covered) {
  if (covered.contains(tip.category)) {
    return true;
  }
  if (tip.category == 'positive') {
    final lower = tip.title.toLowerCase();
    if (covered.contains('symmetry') && lower.contains('symétrie')) {
      return true;
    }
    if (covered.contains('carving') &&
        (lower.contains('coupée') || lower.contains('carving'))) {
      return true;
    }
  }
  return false;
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
                  const Icon(
                    Icons.open_in_full_rounded,
                    size: 16,
                    color: CorosColors.muted,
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

class _CardHeader extends StatelessWidget {
  const _CardHeader({
    required this.icon,
    required this.iconColor,
    required this.title,
    this.trailing,
  });

  final IconData icon;
  final Color iconColor;
  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Icon(icon, size: 17, color: iconColor),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
              style: CorosText.cardTitle,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 8),
            trailing!,
          ],
        ],
      );
}

class _MetaStat {
  const _MetaStat({
    required this.value,
    this.label,
    this.icon,
    this.valueColor,
  });

  final String value;
  final String? label;
  final IconData? icon;
  final Color? valueColor;
}

/// Indivisible metadata chips arranged in a clean wrap with zero orphan dots.
class _MetaChipRow extends StatelessWidget {
  const _MetaChipRow({required this.items, this.spacing = 10});

  final List<_MetaStat> items;
  final double spacing;

  @override
  Widget build(BuildContext context) => Wrap(
        spacing: spacing,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final item in items)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (item.icon != null) ...[
                  Icon(item.icon, size: 12, color: CorosColors.muted),
                  const SizedBox(width: 3),
                ],
                if (item.label != null) ...[
                  Text(
                    '${item.label} ',
                    style: const TextStyle(
                      fontSize: 12,
                      color: CorosColors.muted,
                    ),
                  ),
                ],
                Text(
                  item.value,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight:
                        item.label != null ? FontWeight.w600 : FontWeight.w500,
                    color: item.valueColor ?? CorosColors.titleText,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
        ],
      );
}

class _JumpEventTile extends StatelessWidget {
  const _JumpEventTile({
    required this.jump,
    this.recordingStartLocal,
  });

  final JumpEvent jump;
  final DateTime? recordingStartLocal;

  @override
  Widget build(BuildContext context) {
    final when = formatEventTimestamp(
      jump.tTakeoffS,
      recordingStartLocal: recordingStartLocal,
    );
    final heavyLanding = jump.impactSaturated16g || jump.landingImpactG >= 6.0;
    final impactColor = jump.impactSaturated16g
        ? CorosColors.pillRedText
        : heavyLanding
            ? CorosColors.pillAmberText
            : CorosColors.titleText;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(
                'Saut #${jump.jumpIndex} · ${jump.trickLabel}',
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: CorosColors.text,
                  height: 1.3,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                CorosPill(
                  label: '${jump.airtimeS.toStringAsFixed(2)} s',
                ),
                if (jump.impactSaturated16g) ...[
                  const SizedBox(width: 6),
                  const CorosPill(label: '≥ 16 g', tone: PillTone.red),
                ],
              ],
            ),
          ],
        ),
        const SizedBox(height: 6),
        _MetaChipRow(
          items: [
            _MetaStat(
              icon: Icons.schedule_rounded,
              value: when,
            ),
            _MetaStat(
              label: 'Hauteur',
              value: '~${jump.estHeightM.toStringAsFixed(2)} m',
            ),
            _MetaStat(
              label: 'Longueur',
              value: '~${jump.estLengthM.toStringAsFixed(1)} m',
            ),
            _MetaStat(
              label: 'Réception',
              value: jump.formattedImpactG,
              valueColor: impactColor,
            ),
          ],
        ),
        if (jump.detectionMode == 'vib_collapse') ...[
          const SizedBox(height: 6),
          const CorosPill(
            label: 'Rotation 3D',
            tone: PillTone.info,
          ),
        ],
      ],
    );
  }
}

class _FallEventTile extends StatelessWidget {
  const _FallEventTile({
    required this.fall,
    this.recordingStartLocal,
  });

  final FallEvent fall;
  final DateTime? recordingStartLocal;

  @override
  Widget build(BuildContext context) {
    final when = formatEventTimestamp(
      fall.tImpactS,
      recordingStartLocal: recordingStartLocal,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(
                'Chute #${fall.fallIndex}',
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: CorosColors.text,
                  height: 1.3,
                ),
              ),
            ),
            const SizedBox(width: 10),
            CorosPill(
              label: '${fall.impactG.toStringAsFixed(1)} g',
              tone: PillTone.red,
            ),
          ],
        ),
        const SizedBox(height: 6),
        _MetaChipRow(
          items: [
            _MetaStat(icon: Icons.schedule_rounded, value: when),
            _MetaStat(
              label: 'Arrêt',
              value: '${fall.postStillS.toStringAsFixed(1)} s',
            ),
            _MetaStat(value: fall.causeHint, valueColor: CorosColors.muted),
          ],
        ),
      ],
    );
  }
}

class _TurnSegment {
  const _TurnSegment({
    required this.index,
    required this.label,
    required this.turns,
    this.timeLabel,
  });

  final int index;
  final String label;
  final List<TurnMetrics> turns;
  final String? timeLabel;
}

/// Groups a list of turns into logical descents using GPS runs when available,
/// or natural pauses (> 25 s gap between consecutive turns) otherwise.
List<_TurnSegment> _groupTurnsIntoSegments({
  required List<TurnMetrics> turns,
  required List<SkiRunSegment> runs,
  required double timeOriginS,
  DateTime? recordingStartLocal,
}) {
  if (turns.isEmpty) {
    return const [];
  }

  if (runs.length > 1) {
    final buckets = <int, List<TurnMetrics>>{};
    final unassigned = <TurnMetrics>[];
    for (final t in turns) {
      int? matchRunIdx;
      for (final r in runs) {
        if (t.tApexS >= r.tStartS - 3.0 &&
            t.tApexS <= r.tStartS + r.durationS + 3.0) {
          matchRunIdx = r.runIndex;
          break;
        }
      }
      if (matchRunIdx != null) {
        buckets.putIfAbsent(matchRunIdx, () => <TurnMetrics>[]).add(t);
      } else {
        unassigned.add(t);
      }
    }

    final segments = <_TurnSegment>[];
    for (final r in runs) {
      final list = buckets[r.runIndex];
      if (list != null && list.isNotEmpty) {
        final elapsed = math.max(0.0, list.first.tStartS - timeOriginS);
        segments.add(
          _TurnSegment(
            index: r.runIndex,
            label: 'Descente #${r.runIndex}',
            turns: list,
            timeLabel: formatEventTimestamp(
              elapsed,
              recordingStartLocal: recordingStartLocal,
            ),
          ),
        );
      }
    }
    if (segments.length >= 2) {
      if (unassigned.isNotEmpty) {
        segments.add(
          _TurnSegment(
            index: segments.length + 1,
            label: 'Hors piste / liaisons',
            turns: unassigned,
          ),
        );
      }
      return segments;
    }
  }

  // Fallback: split by natural pauses (> 25 s gap between consecutive turns).
  const pauseThresholdS = 25.0;
  final chunks = <List<TurnMetrics>>[
    <TurnMetrics>[turns.first]
  ];
  for (var i = 1; i < turns.length; i++) {
    final gap = turns[i].tStartS - turns[i - 1].tEndS;
    if (gap > pauseThresholdS) {
      chunks.add(<TurnMetrics>[turns[i]]);
    } else {
      chunks.last.add(turns[i]);
    }
  }

  return [
    for (var i = 0; i < chunks.length; i++)
      _TurnSegment(
        index: i + 1,
        label: 'Descente ${i + 1}',
        turns: chunks[i],
        timeLabel: formatEventTimestamp(
          math.max(0.0, chunks[i].first.tStartS - timeOriginS),
          recordingStartLocal: recordingStartLocal,
        ),
      ),
  ];
}

class _SubscoresCard extends StatelessWidget {
  const _SubscoresCard({required this.summary});

  final SessionSummary summary;

  Color _semanticBarColor(double value) => switch (carvingToneForIndex(value)) {
        PillTone.green => CorosColors.pillGreenText,
        PillTone.red => CorosColors.pillRedText,
        _ => CorosColors.pillAmberText,
      };

  @override
  Widget build(BuildContext context) {
    final capLabel = summary.appliedLevelCap != null
        ? 'Angle (plafond niv. ${summary.appliedLevelCap})'
        : 'Angle de carre';
    return CorosCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _CardHeader(
            icon: Icons.bar_chart_rounded,
            iconColor: CorosColors.sky,
            title: 'Sous-scores Slope',
          ),
          const SizedBox(height: 12),
          _SubscoreBar(
            label: capLabel,
            value: summary.subscoreAngle,
            color: _semanticBarColor(summary.subscoreAngle),
          ),
          const SizedBox(height: 9),
          _SubscoreBar(
            label: 'Pureté Carving',
            value: summary.subscoreCarve,
            color: _semanticBarColor(summary.subscoreCarve),
          ),
          const SizedBox(height: 9),
          _SubscoreBar(
            label: 'Transition / Rythme',
            value: summary.subscoreTransition,
            color: _semanticBarColor(summary.subscoreTransition),
          ),
          const SizedBox(height: 9),
          _SubscoreBar(
            label: 'Symétrie Gauche / Droite',
            value: summary.subscoreSymmetry,
            color: _semanticBarColor(summary.subscoreSymmetry),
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
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: color,
                fontFeatures: const [FontFeature.tabularFigures()],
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
          _CardHeader(
            icon: Icons.analytics_outlined,
            iconColor: CorosColors.amber,
            title: 'Diagnostic Piste',
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                CorosPill(label: 'Niv. ${diagnostic.estimatedLevel}'),
                const SizedBox(width: 6),
                CorosPill(label: 'Qualité $qPct%', tone: qTone),
              ],
            ),
          ),
          const SizedBox(height: 12),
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
                      height: 1.38,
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
                  color: CorosColors.pillGreenBorder,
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
                      color: CorosColors.pillGreenText,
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
                      height: 1.38,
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

class _TurnChronologyStrip extends StatefulWidget {
  const _TurnChronologyStrip({
    required this.turns,
    required this.segments,
    required this.onTapTurn,
    this.focusRuleId,
  });

  final List<TurnMetrics> turns;
  final List<_TurnSegment> segments;
  final void Function(TurnMetrics turn) onTapTurn;
  final String? focusRuleId;

  @override
  State<_TurnChronologyStrip> createState() => _TurnChronologyStripState();
}

class _TurnChronologyStripState extends State<_TurnChronologyStrip> {
  static const int _pageSize = 18; // 6 crisp rows of 3 equal columns

  int? _selectedSegmentIdx; // null => all turns
  int _visibleCount = _pageSize;

  @override
  void didUpdateWidget(covariant _TurnChronologyStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_selectedSegmentIdx != null &&
        _selectedSegmentIdx! >= widget.segments.length) {
      _selectedSegmentIdx = null;
      _visibleCount = _pageSize;
    }
  }

  List<TurnMetrics> get _activeTurns {
    if (_selectedSegmentIdx != null &&
        _selectedSegmentIdx! < widget.segments.length) {
      return widget.segments[_selectedSegmentIdx!].turns;
    }
    return widget.turns;
  }

  bool _isFlagged(TurnMetrics t) =>
      (widget.focusRuleId == 'derapage' && t.carvingIndex < 0.40) ||
      (widget.focusRuleId == 'transition_lente' && t.tFlatS > 0.30) ||
      (widget.focusRuleId == 'engagement_tardif' &&
          t.tEngageRel != null &&
          t.tEngageRel! > 0.05) ||
      (widget.focusRuleId == 'position_reculee' &&
          t.foreAftPitchDeg != null &&
          t.foreAftPitchDeg! < -4.5);

  @override
  Widget build(BuildContext context) {
    final active = _activeTurns;
    final shownCount = math.min(_visibleCount, active.length);
    final shownTurns = active.sublist(0, shownCount);
    final hasMore = active.length > shownCount;
    final canCollapse = shownCount > _pageSize;

    // Build rows of strictly 3 equal-width columns.
    const cols = 3;
    final rowCount = (shownTurns.length / cols).ceil();

    return CorosCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CardHeader(
            icon: Icons.timeline_rounded,
            iconColor: CorosColors.sky,
            title: 'Frise des Virages',
            trailing: CorosPill(
              label: '${active.length} '
                  '${active.length > 1 ? 'virages' : 'virage'}',
            ),
          ),
          const SizedBox(height: 8),
          // Unified semantic color legend (strictly aligned with Détail des virages).
          const Wrap(
            spacing: 12,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _LegendDot(
                color: CorosColors.pillGreenText,
                label: 'Pur ≥ 65%',
              ),
              _LegendDot(
                color: CorosColors.pillAmberText,
                label: 'Mixte 40–64%',
              ),
              _LegendDot(
                color: CorosColors.pillRedText,
                label: 'Dérapé < 40%',
              ),
            ],
          ),
          if (widget.segments.length > 1) ...[
            const SizedBox(height: 10),
            _HorizontalFadeScroll(
              child: Row(
                children: [
                  _FilterChipButton(
                    label: 'Toutes (${widget.turns.length})',
                    selected: _selectedSegmentIdx == null,
                    onTap: () => setState(() {
                      _selectedSegmentIdx = null;
                      _visibleCount = _pageSize;
                    }),
                  ),
                  for (var i = 0; i < widget.segments.length; i++) ...[
                    const SizedBox(width: 6),
                    _FilterChipButton(
                      label: widget.segments[i].timeLabel != null
                          ? '${widget.segments[i].label} · '
                              '${widget.segments[i].timeLabel}'
                          : widget.segments[i].label,
                      selected: _selectedSegmentIdx == i,
                      onTap: () => setState(() {
                        _selectedSegmentIdx = i;
                        _visibleCount = _pageSize;
                      }),
                    ),
                  ],
                  const SizedBox(width: 18),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          // Visual Left/Right intensity & carving-quality timeline chart.
          _TurnTrendChart(turns: active),
          const SizedBox(height: 12),
          // Strict fixed 3-column grid with tabular figures.
          for (var r = 0; r < rowCount; r++) ...[
            if (r > 0) const SizedBox(height: 6),
            Row(
              children: [
                for (var c = 0; c < cols; c++) ...[
                  if (c > 0) const SizedBox(width: 6),
                  Expanded(
                    child: r * cols + c < shownTurns.length
                        ? _TurnGridTile(
                            turn: shownTurns[r * cols + c],
                            flagged: _isFlagged(shownTurns[r * cols + c]),
                            onTap: () =>
                                widget.onTapTurn(shownTurns[r * cols + c]),
                          )
                        : const SizedBox.shrink(),
                  ),
                ],
              ],
            ),
          ],
          if (hasMore || canCollapse) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                if (hasMore)
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => setState(() {
                        _visibleCount =
                            math.min(active.length, _visibleCount + _pageSize);
                      }),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: CorosColors.titleText,
                        side: const BorderSide(color: CorosColors.grid),
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      child: Text(
                        'Afficher plus ($shownCount / ${active.length})',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
                if (hasMore && canCollapse) const SizedBox(width: 8),
                if (canCollapse)
                  TextButton(
                    onPressed: () => setState(() => _visibleCount = _pageSize),
                    child: const Text(
                      'Réduire',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: CorosColors.muted,
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});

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
          const SizedBox(width: 5),
          Text(
            label,
            style: const TextStyle(
              fontSize: 11,
              color: CorosColors.muted,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ],
      );
}

class _TurnGridTile extends StatelessWidget {
  const _TurnGridTile({
    required this.turn,
    required this.flagged,
    required this.onTap,
  });

  final TurnMetrics turn;
  final bool flagged;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tone = carvingToneForIndex(turn.carvingIndex);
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
      _ => (
          CorosColors.pillAmberBg,
          CorosColors.pillAmberText,
          CorosColors.pillAmberBorder,
        ),
    };
    final arrow = turn.direction == 'right' ? '→' : '←';

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 7),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: flagged ? CorosColors.coral : border,
            width: flagged ? 1.1 : 0.8,
          ),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '#${turn.turnIndex}',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: fg.withValues(alpha: 0.85),
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '$arrow ${turn.maxEdgeAngleDeg.round()}°',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: fg,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Visual Left/Right turn intensity & carving-quality bar timeline.
/// Left turns extend upward (`G ↑`), Right turns extend downward (`D ↓`),
/// bar height encodes max edge angle (0°..80°), bar color encodes carving quality.
class _TurnTrendChart extends StatelessWidget {
  const _TurnTrendChart({required this.turns});

  final List<TurnMetrics> turns;

  @override
  Widget build(BuildContext context) {
    if (turns.isEmpty) {
      return const SizedBox.shrink();
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
      decoration: BoxDecoration(
        color: CorosColors.bg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: CorosColors.grid, width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 82,
            child: Row(
              children: [
                const SizedBox(
                  width: 30,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'G ↑',
                        maxLines: 1,
                        softWrap: false,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: CorosColors.muted,
                        ),
                      ),
                      Text(
                        '0°',
                        maxLines: 1,
                        softWrap: false,
                        style: TextStyle(
                          fontSize: 9.5,
                          color: CorosColors.muted,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                      Text(
                        'D ↓',
                        maxLines: 1,
                        softWrap: false,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: CorosColors.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: ClipRect(
                    child: CustomPaint(
                      size: const Size(double.infinity, 82),
                      painter: _TurnTrendPainter(turns: turns),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Text(
                '#${turns.first.turnIndex}',
                style: const TextStyle(
                  fontSize: 10.5,
                  color: CorosColors.muted,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: 6),
              const Expanded(
                child: Text(
                  'Carre G / D · qualité',
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 10.5, color: CorosColors.muted),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '#${turns.last.turnIndex}',
                style: const TextStyle(
                  fontSize: 10.5,
                  color: CorosColors.muted,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TurnTrendPainter extends CustomPainter {
  const _TurnTrendPainter({required this.turns});

  final List<TurnMetrics> turns;

  @override
  void paint(Canvas canvas, Size size) {
    if (turns.isEmpty || size.width <= 0 || size.height <= 0) {
      return;
    }
    final midY = size.height / 2.0;
    final maxHalfH = midY - 3.0;

    // Subtle 45° reference guidelines & centerline.
    final guidePaint = Paint()
      ..color = CorosColors.grid.withValues(alpha: 0.55)
      ..strokeWidth = 0.8;
    final refOffset = maxHalfH * (45.0 / 80.0);
    canvas
      ..drawLine(
        Offset(0, midY - refOffset),
        Offset(size.width, midY - refOffset),
        guidePaint,
      )
      ..drawLine(
        Offset(0, midY + refOffset),
        Offset(size.width, midY + refOffset),
        guidePaint,
      )
      ..drawLine(
        Offset(0, midY),
        Offset(size.width, midY),
        Paint()
          ..color = CorosColors.grid
          ..strokeWidth = 1.0,
      );

    // Downsample gracefully when there are hundreds of turns so bars remain legible.
    final maxBars = math.max(12, (size.width / 3.0).floor());
    final n = turns.length;
    final binCount = math.min(n, maxBars);
    final slotW = size.width / binCount;
    final gap = slotW > 4.0 ? 1.4 : (slotW > 2.2 ? 0.6 : 0.2);
    final barW = math.max(1.2, slotW - gap);

    for (var b = 0; b < binCount; b++) {
      final i0 = (b * n) ~/ binCount;
      final i1 = math.max(i0 + 1, ((b + 1) * n) ~/ binCount);
      var peak = turns[i0];
      var carveSum = 0.0;
      for (var i = i0; i < i1; i++) {
        carveSum += turns[i].carvingIndex;
        if (turns[i].maxEdgeAngleDeg > peak.maxEdgeAngleDeg) {
          peak = turns[i];
        }
      }
      final meanCarve = carveSum / (i1 - i0);
      final tone = carvingToneForIndex(meanCarve);
      final color = switch (tone) {
        PillTone.green => CorosColors.pillGreenText,
        PillTone.red => CorosColors.pillRedText,
        _ => CorosColors.pillAmberText,
      };
      final frac = (peak.maxEdgeAngleDeg / 80.0).clamp(0.08, 1.0);
      final barH = math.max(3.0, frac * maxHalfH);
      final x = b * slotW + (slotW - barW) / 2.0;
      final isLeft = peak.direction != 'right';
      final rect = isLeft
          ? Rect.fromLTWH(x, midY - barH, barW, barH)
          : Rect.fromLTWH(x, midY, barW, barH);
      final radius = Radius.circular(math.min(2.0, barW / 2.0));
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          rect,
          topLeft: isLeft ? radius : Radius.zero,
          topRight: isLeft ? radius : Radius.zero,
          bottomLeft: isLeft ? Radius.zero : radius,
          bottomRight: isLeft ? Radius.zero : radius,
        ),
        Paint()..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _TurnTrendPainter oldDelegate) =>
      oldDelegate.turns != turns;
}

enum _TurnFilter { all, carved, skidded, steep, left, right }

enum _TurnSort { chrono, edgeDesc, carvingDesc, carvingAsc }

class _TurnsDetailCard extends StatefulWidget {
  const _TurnsDetailCard({
    required this.turns,
    required this.segments,
    required this.isAlpine,
    required this.onTapTurn,
  });

  final List<TurnMetrics> turns;
  final List<_TurnSegment> segments;
  final bool isAlpine;
  final void Function(TurnMetrics turn) onTapTurn;

  @override
  State<_TurnsDetailCard> createState() => _TurnsDetailCardState();
}

class _TurnsDetailCardState extends State<_TurnsDetailCard> {
  static const int _pageSize = 25;

  _TurnFilter _filter = _TurnFilter.all;
  _TurnSort _sort = _TurnSort.chrono;
  int? _selectedSegmentIdx;
  int _visibleCount = _pageSize;

  @override
  void didUpdateWidget(covariant _TurnsDetailCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_selectedSegmentIdx != null &&
        _selectedSegmentIdx! >= widget.segments.length) {
      _selectedSegmentIdx = null;
      _visibleCount = _pageSize;
    }
    if (!widget.isAlpine &&
        (_filter == _TurnFilter.carved || _filter == _TurnFilter.skidded)) {
      _filter = _TurnFilter.all;
    }
    if (!widget.isAlpine &&
        (_sort == _TurnSort.carvingDesc || _sort == _TurnSort.carvingAsc)) {
      _sort = _TurnSort.chrono;
    }
  }

  List<TurnMetrics> _computeFilteredTurns() {
    final base = (_selectedSegmentIdx != null &&
            _selectedSegmentIdx! < widget.segments.length)
        ? widget.segments[_selectedSegmentIdx!].turns
        : widget.turns;

    final filtered = <TurnMetrics>[
      for (final t in base)
        if (switch (_filter) {
          _TurnFilter.all => true,
          _TurnFilter.carved => t.carvingIndex >= 0.65,
          _TurnFilter.skidded => t.carvingIndex < 0.40,
          _TurnFilter.steep => t.maxEdgeAngleDeg >= 60.0,
          _TurnFilter.left => t.direction != 'right',
          _TurnFilter.right => t.direction == 'right',
        })
          t,
    ];

    switch (_sort) {
      case _TurnSort.chrono:
        filtered.sort((a, b) => a.turnIndex.compareTo(b.turnIndex));
      case _TurnSort.edgeDesc:
        filtered.sort(
          (a, b) => b.maxEdgeAngleDeg.compareTo(a.maxEdgeAngleDeg),
        );
      case _TurnSort.carvingDesc:
        filtered.sort((a, b) => b.carvingIndex.compareTo(a.carvingIndex));
      case _TurnSort.carvingAsc:
        filtered.sort((a, b) => a.carvingIndex.compareTo(b.carvingIndex));
    }
    return filtered;
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _computeFilteredTurns();
    final shownCount = math.min(_visibleCount, filtered.length);
    final hasMore = filtered.length > shownCount;
    final canCollapse = shownCount > _pageSize;
    final isFiltered =
        _filter != _TurnFilter.all || _selectedSegmentIdx != null;

    return CorosCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CardHeader(
            icon: Icons.swap_calls_rounded,
            iconColor: CorosColors.sky,
            title: 'Détail des ${widget.turns.length} '
                '${widget.turns.length > 1 ? 'virages' : 'virage'}',
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (isFiltered) ...[
                  CorosPill(
                    label: '${filtered.length} / ${widget.turns.length}',
                    tone: PillTone.info,
                  ),
                  if (widget.segments.length > 1) const SizedBox(width: 6),
                ],
                if (widget.segments.length > 1)
                  PopupMenuButton<int>(
                    tooltip: 'Filtrer par descente',
                    color: CorosColors.cardElev,
                    onSelected: (val) => setState(() {
                      _selectedSegmentIdx = val < 0 ? null : val;
                      _visibleCount = _pageSize;
                    }),
                    itemBuilder: (_) => [
                      PopupMenuItem<int>(
                        value: -1,
                        child: Text(
                          'Toutes les descentes (${widget.turns.length})',
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                      for (var i = 0; i < widget.segments.length; i++)
                        PopupMenuItem<int>(
                          value: i,
                          child: Text(
                            widget.segments[i].timeLabel != null
                                ? '${widget.segments[i].label} · '
                                    '${widget.segments[i].timeLabel} '
                                    '(${widget.segments[i].turns.length})'
                                : '${widget.segments[i].label} '
                                    '(${widget.segments[i].turns.length})',
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                    ],
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: _selectedSegmentIdx != null
                            ? CorosColors.pillInfoBg
                            : CorosColors.buttonBg,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: _selectedSegmentIdx != null
                              ? CorosColors.pillInfoBorder
                              : CorosColors.grid,
                          width: 0.8,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _selectedSegmentIdx == null
                                ? 'Descentes'
                                : 'Desc. #${widget.segments[_selectedSegmentIdx!].index}',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: _selectedSegmentIdx != null
                                  ? CorosColors.pillInfoText
                                  : CorosColors.titleText,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                          const SizedBox(width: 2),
                          Icon(
                            Icons.arrow_drop_down_rounded,
                            size: 16,
                            color: _selectedSegmentIdx != null
                                ? CorosColors.pillInfoText
                                : CorosColors.muted,
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          // Filter bar with subtle right-edge fade indicating horizontal scroll.
          _HorizontalFadeScroll(
            child: Row(
              children: [
                _FilterChipButton(
                  label: 'Tous',
                  selected: _filter == _TurnFilter.all,
                  onTap: () => setState(() {
                    _filter = _TurnFilter.all;
                    _visibleCount = _pageSize;
                  }),
                ),
                if (widget.isAlpine) ...[
                  const SizedBox(width: 6),
                  _FilterChipButton(
                    label: 'Carving ≥ 65%',
                    selected: _filter == _TurnFilter.carved,
                    accentColor: CorosColors.pillGreenText,
                    onTap: () => setState(() {
                      _filter = _TurnFilter.carved;
                      _visibleCount = _pageSize;
                    }),
                  ),
                  const SizedBox(width: 6),
                  _FilterChipButton(
                    label: 'Dérapés < 40%',
                    selected: _filter == _TurnFilter.skidded,
                    accentColor: CorosColors.pillRedText,
                    onTap: () => setState(() {
                      _filter = _TurnFilter.skidded;
                      _visibleCount = _pageSize;
                    }),
                  ),
                ],
                const SizedBox(width: 6),
                _FilterChipButton(
                  label: 'Carre ≥ 60°',
                  selected: _filter == _TurnFilter.steep,
                  onTap: () => setState(() {
                    _filter = _TurnFilter.steep;
                    _visibleCount = _pageSize;
                  }),
                ),
                const SizedBox(width: 6),
                _FilterChipButton(
                  label: '← Gauche',
                  selected: _filter == _TurnFilter.left,
                  onTap: () => setState(() {
                    _filter = _TurnFilter.left;
                    _visibleCount = _pageSize;
                  }),
                ),
                const SizedBox(width: 6),
                _FilterChipButton(
                  label: '→ Droite',
                  selected: _filter == _TurnFilter.right,
                  onTap: () => setState(() {
                    _filter = _TurnFilter.right;
                    _visibleCount = _pageSize;
                  }),
                ),
                const SizedBox(width: 18),
              ],
            ),
          ),
          const SizedBox(height: 8),
          // Clean dedicated Sort row (descent selector moved to compact header dropdown).
          _HorizontalFadeScroll(
            child: Row(
              children: [
                const Text(
                  'Tri :',
                  style: TextStyle(fontSize: 11.5, color: CorosColors.muted),
                ),
                const SizedBox(width: 6),
                _SortPill(
                  label: 'Chrono',
                  selected: _sort == _TurnSort.chrono,
                  onTap: () => setState(() => _sort = _TurnSort.chrono),
                ),
                const SizedBox(width: 6),
                _SortPill(
                  label: 'Carre max',
                  selected: _sort == _TurnSort.edgeDesc,
                  onTap: () => setState(() => _sort = _TurnSort.edgeDesc),
                ),
                if (widget.isAlpine) ...[
                  const SizedBox(width: 6),
                  _SortPill(
                    label: 'Meilleurs',
                    selected: _sort == _TurnSort.carvingDesc,
                    onTap: () => setState(() => _sort = _TurnSort.carvingDesc),
                  ),
                  const SizedBox(width: 6),
                  _SortPill(
                    label: 'Fautes',
                    selected: _sort == _TurnSort.carvingAsc,
                    onTap: () => setState(() => _sort = _TurnSort.carvingAsc),
                  ),
                ],
                const SizedBox(width: 14),
              ],
            ),
          ),
          const SizedBox(height: 12),
          // Explicit column legend header (strictly aligned with row columns).
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'VIRAGE',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.7,
                      color: CorosColors.muted,
                    ),
                  ),
                ),
                if (widget.isAlpine) ...[
                  const SizedBox(
                    width: 58,
                    child: Text(
                      'CARVING',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.7,
                        color: CorosColors.muted,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                const SizedBox(
                  width: 64,
                  child: Text(
                    'CARRE',
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.7,
                      color: CorosColors.muted,
                    ),
                  ),
                ),
                const SizedBox(width: 20),
              ],
            ),
          ),
          const Divider(height: 1, color: CorosColors.grid),
          if (filtered.isEmpty) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 18),
              child: Column(
                children: [
                  const Text(
                    'Aucun virage ne correspond à ce filtre.',
                    style: CorosText.subLabel,
                  ),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: () => setState(() {
                      _filter = _TurnFilter.all;
                      _selectedSegmentIdx = null;
                      _visibleCount = _pageSize;
                    }),
                    child: const Text(
                      'Réinitialiser les filtres',
                      style: TextStyle(
                        color: CorosColors.sky,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ] else ...[
            for (var i = 0; i < shownCount; i++) ...[
              if (i > 0) const Divider(height: 1, color: CorosColors.grid),
              _TurnDetailRow(
                turn: filtered[i],
                isAlpine: widget.isAlpine,
                onTap: () => widget.onTapTurn(filtered[i]),
              ),
            ],
            if (hasMore || canCollapse) ...[
              const Divider(height: 1, color: CorosColors.grid),
              const SizedBox(height: 10),
              Row(
                children: [
                  if (hasMore)
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => setState(() {
                          _visibleCount = math.min(
                            filtered.length,
                            _visibleCount + _pageSize,
                          );
                        }),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: CorosColors.titleText,
                          side: const BorderSide(color: CorosColors.grid),
                          padding: const EdgeInsets.symmetric(vertical: 9),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        child: Text(
                          'Afficher ${math.min(_pageSize, filtered.length - shownCount)} suivants '
                          '($shownCount / ${filtered.length})',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                  if (hasMore && canCollapse) const SizedBox(width: 8),
                  if (canCollapse)
                    TextButton(
                      onPressed: () =>
                          setState(() => _visibleCount = _pageSize),
                      child: const Text(
                        'Réduire',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: CorosColors.muted,
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _TurnDetailRow extends StatelessWidget {
  const _TurnDetailRow({
    required this.turn,
    required this.isAlpine,
    required this.onTap,
  });

  final TurnMetrics turn;
  final bool isAlpine;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final carvePct = (turn.carvingIndex * 100).round();
    final tone = carvingToneForIndex(turn.carvingIndex);
    final arrow = turn.direction == 'right' ? '→' : '←';

    // Align visual emphasis with carving quality: bright sky cyan only rewards
    // well-carved turns (or Freeride); skidded turns keep a subdued angle so
    // the red carving pill stays the clear visual signal.
    final angleColor = !isAlpine || tone == PillTone.green
        ? CorosColors.sky
        : tone == PillTone.amber
            ? CorosColors.titleText
            : CorosColors.muted;
    final angleWeight =
        !isAlpine || tone != PillTone.red ? FontWeight.w700 : FontWeight.w600;

    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        '#${turn.turnIndex}',
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: CorosColors.text,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          '$arrow ${turn.sideFr}',
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            color: CorosColors.titleText,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  _MetaChipRow(
                    spacing: 8,
                    items: [
                      _MetaStat(
                        value: '${turn.durationS.toStringAsFixed(2)} s',
                        valueColor: CorosColors.muted,
                      ),
                      _MetaStat(
                        value: '${turn.meanLoadG.toStringAsFixed(2)} g',
                        valueColor: CorosColors.muted,
                      ),
                      _MetaStat(
                        value: '${(turn.meanVibRmsG * 1000).round()} mg',
                        valueColor: CorosColors.muted,
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (isAlpine) ...[
              SizedBox(
                width: 58,
                child: Center(
                  child: CorosPill(
                    label: '$carvePct%',
                    tone: tone,
                    minWidth: 50,
                  ),
                ),
              ),
              const SizedBox(width: 6),
            ],
            SizedBox(
              width: 64,
              child: Text(
                '${turn.maxEdgeAngleDeg.toStringAsFixed(1)}°',
                textAlign: TextAlign.right,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: angleWeight,
                  color: angleColor,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
            const SizedBox(width: 2),
            const SizedBox(
              width: 18,
              child: Icon(
                Icons.chevron_right,
                size: 16,
                color: CorosColors.muted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FilterChipButton extends StatelessWidget {
  const _FilterChipButton({
    required this.label,
    required this.selected,
    required this.onTap,
    this.accentColor = CorosColors.sky,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Color accentColor;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: selected
                ? accentColor.withValues(alpha: 0.16)
                : CorosColors.buttonBg,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: selected
                  ? accentColor.withValues(alpha: 0.75)
                  : CorosColors.grid,
              width: 0.9,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? accentColor : CorosColors.titleText,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      );
}

class _SortPill extends StatelessWidget {
  const _SortPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: selected ? CorosColors.pillInfoBg : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: selected ? CorosColors.pillInfoBorder : CorosColors.grid,
              width: 0.8,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? CorosColors.pillInfoText : CorosColors.muted,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      );
}

/// Horizontal scroll container with a subtle right-edge fade so overflowing
/// filter/segment chips visually hint at horizontal scrolling instead of clipping.
class _HorizontalFadeScroll extends StatelessWidget {
  const _HorizontalFadeScroll({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => ShaderMask(
        shaderCallback: (bounds) => const LinearGradient(
          stops: [0.0, 0.88, 1.0],
          colors: [Colors.white, Colors.white, Colors.transparent],
        ).createShader(bounds),
        blendMode: BlendMode.dstIn,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: child,
        ),
      );
}
