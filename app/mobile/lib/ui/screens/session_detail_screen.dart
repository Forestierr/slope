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
import 'package:slope_mobile/ui/screens/run_detail_screen.dart';
import 'package:slope_mobile/ui/widgets/coros_charts.dart';
import 'package:slope_mobile/ui/widgets/discipline_detail_cards.dart';
import 'package:slope_mobile/ui/widgets/ski_discipline_icon.dart';
import 'package:slope_mobile/ui/widgets/ski_trail_map.dart';

enum _DetailTab { summary, runs, technique }

/// Full-page COROS session inspection screen organized in 3 focused tabs:
/// - **Synthèse**: carving-colored trail map, unified Hero + sub-scores, unified Coach
/// - **Descentes**: run-by-run breakdown with Vert/Ambre/Rouge carving bars & map focus
/// - **Technique**: synchronized descent filter, Frise + Turns explorer, and telemetry charts
class SessionDetailScreen extends StatefulWidget {
  const SessionDetailScreen({required this.controller, super.key});

  final SlopeController controller;

  @override
  State<SessionDetailScreen> createState() => _SessionDetailScreenState();
}

class _SessionDetailScreenState extends State<SessionDetailScreen> {
  _DetailTab _activeTab = _DetailTab.summary;
  int? _selectedSegmentIdx; // Shared filter on Technique tab (null => all)
  bool _runsImuOnly = false;
  AnalysisReport? _lastReportRef;

  SlopeController get controller => widget.controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final session = controller.activeSession;
          final report = controller.currentReport;
          if (!identical(report, _lastReportRef)) {
            _lastReportRef = report;
            _activeTab = _DetailTab.summary;
            _selectedSegmentIdx = null;
            _runsImuOnly = false;
          }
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
                          ? _buildEmptyReportState(context, session)
                          : _buildReportBody(context, session, report),
                ),
              ),
            ),
          );
        },
      );

  Widget _buildEmptyReportState(BuildContext context, SkiSession? session) =>
      Center(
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
                    onPressed: () => unawaited(controller.openSession(session)),
                    icon: const Icon(Icons.refresh_rounded, size: 16),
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
      );

  Widget _buildReportBody(
    BuildContext context,
    SkiSession? session,
    AnalysisReport report,
  ) {
    final discipline = session?.discipline ?? SkiDiscipline.alpine;
    final turnSegments = _groupTurnsIntoSegments(
      turns: report.turns,
      runs: report.runs,
      timeOriginS: report.timeOriginS,
      recordingStartLocal: report.recordingStartLocal,
    );
    final hasRunsTab = report.runs.isNotEmpty || turnSegments.length > 1;
    final effectiveTab = (_activeTab == _DetailTab.runs && !hasRunsTab)
        ? _DetailTab.summary
        : _activeTab;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    void openTurnZoom(TurnMetrics turn) {
      final runIdx = report.findRunIndexForTime(turn.tApexS);
      final seriesList = report.seriesForRun(runIdx);
      final startRel = (turn.tStartS - report.timeOriginS) - 1.2;
      final endRel = (turn.tEndS - report.timeOriginS) + 1.2;
      _openFullscreenChart(
        context,
        allSeries: seriesList,
        primaryIndex: 0,
        overlayIndex: seriesList.length > 1 ? 1 : null,
        focusStartX: startRel,
        focusEndX: endRel,
        subtitle: '${runIdx != null ? 'Desc. #$runIdx · ' : ''}'
            'Virage #${turn.turnIndex} ${turn.sideFr} · '
            '${turn.maxEdgeAngleDeg.toStringAsFixed(1)}°',
      );
    }

    void openTurnPinZoom(GeoTurnPin pin) {
      final runIdx = pin.runIndex ?? report.findRunIndexForTime(pin.tStartS);
      final seriesList = report.seriesForRun(runIdx);
      final startRel = (pin.tStartS - report.timeOriginS) - 1.2;
      final endRel = (pin.tEndS - report.timeOriginS) + 1.2;
      _openFullscreenChart(
        context,
        allSeries: seriesList,
        primaryIndex: 0,
        overlayIndex: seriesList.length > 1 ? 1 : null,
        focusStartX: startRel,
        focusEndX: endRel,
        subtitle: '${runIdx != null ? 'Desc. #$runIdx · ' : ''}'
            'Virage #${pin.turnIndex} ${pin.sideFr} · '
            '${pin.maxEdgeAngleDeg.toStringAsFixed(1)}°',
      );
    }

    void jumpToTechniqueForRun(int runIndex) {
      int? matchSeg;
      for (var i = 0; i < turnSegments.length; i++) {
        if (turnSegments[i].index == runIndex) {
          matchSeg = i;
          break;
        }
      }
      setState(() {
        _selectedSegmentIdx = matchSeg;
        _activeTab = _DetailTab.technique;
      });
    }

    final List<Widget> tabChildren = switch (effectiveTab) {
      _DetailTab.summary => _buildSummaryTab(
          context,
          session: session,
          report: report,
          discipline: discipline,
          onInspectTurnPin: openTurnPinZoom,
        ),
      _DetailTab.runs => _buildRunsTab(
          context,
          session: session,
          report: report,
          turnSegments: turnSegments,
          onInspectTurnPin: openTurnPinZoom,
          onJumpToTechniqueRun: jumpToTechniqueForRun,
        ),
      _DetailTab.technique => _buildTechniqueTab(
          context,
          session: session,
          report: report,
          discipline: discipline,
          turnSegments: turnSegments,
          onTapTurn: openTurnZoom,
        ),
    };

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
          child: _DetailSegmentedBar(
            activeTab: effectiveTab,
            hasRunsTab: hasRunsTab,
            onSelect: (t) => setState(() => _activeTab = t),
          ),
        ),
        Expanded(
          child: Stack(
            children: [
              ListView(
                key: ValueKey<_DetailTab>(effectiveTab),
                padding: EdgeInsets.fromLTRB(16, 2, 16, 32 + bottomInset),
                children: tabChildren,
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
          ),
        ),
      ],
    );
  }

  // ===========================================================================
  // TAB 1: SYNTHÈSE
  // ===========================================================================

  List<Widget> _buildSummaryTab(
    BuildContext context, {
    required SkiSession? session,
    required AnalysisReport report,
    required SkiDiscipline discipline,
    required void Function(GeoTurnPin pin) onInspectTurnPin,
  }) {
    final hero = resolveDisciplinePresentation(discipline, report);
    final ins = report.disciplineInsights;
    final isAlpine = discipline == SkiDiscipline.alpine;
    final isFreeride = discipline == SkiDiscipline.freeride;
    final isFreestyle = discipline == SkiDiscipline.freestyle;
    final isTouring = discipline == SkiDiscipline.touring;
    final isNordic = discipline == SkiDiscipline.crossCountryClassic ||
        discipline == SkiDiscipline.crossCountrySkate;
    final verdict = isAlpine ? _beginnerSessionVerdict(report) : null;
    final complementaryTips = isAlpine
        ? _filterComplementaryCoachTips(
            report.coachTips, report.pisteDiagnostic)
        : const <CoachTip>[];

    return [
      // 1. Compact single-row Sources & Sync bar (replaces bulky top card)
      if (session != null) ...[
        _CompactSourcesStrip(
          session: session,
          onTapSlot: (slot) => _showAttachSourceSheet(context, session, slot),
          onTapInfo: () => _showTechInfoSheet(context, session, report),
        ),
        const SizedBox(height: 10),
      ],

      // 2. Color-coded Carving/Skidding Ski Trail Map (or offline ENU map)
      if (report.geoMapData != null && controller.settings.useOpenSkiMap) ...[
        CorosSkiTrailMap(
          geoData: report.geoMapData!,
          fallbackEnuData: report.mapData,
          onExpandFullscreen: (style, colorMode) => _openFullscreenMap(
            context,
            geoData: report.geoMapData!,
            title: session?.title ?? report.title,
            initialStyle: style,
            initialColorMode: colorMode,
            onInspectTurn: onInspectTurnPin,
          ),
        ),
        const SizedBox(height: 12),
      ] else if (report.mapData != null) ...[
        CorosEnuMap(mapData: report.mapData!),
        const SizedBox(height: 12),
      ],

      // 3. Unified Hero KPI + Embedded Sub-scores + Actions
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
                _HeroContextSummary(report: report),
              ],
            ),
            if (verdict != null) ...[
              const SizedBox(height: 10),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                decoration: BoxDecoration(
                  color: CorosColors.bg,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: verdict.accent.withValues(alpha: 0.35),
                    width: 0.9,
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: verdict.accent,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        verdict.message,
                        style: const TextStyle(
                          fontSize: 12,
                          color: CorosColors.titleText,
                          height: 1.32,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 14),
            const Divider(height: 1, color: CorosColors.grid),
            const SizedBox(height: 14),
            _KpiGrid3(items: hero.gridItems),
            if (isAlpine &&
                report.sessionSummary != null &&
                report.sessionSummary!.turns.isNotEmpty) ...[
              const SizedBox(height: 14),
              const Divider(height: 1, color: CorosColors.grid),
              const SizedBox(height: 12),
              _EmbeddedSubscoresSection(summary: report.sessionSummary!),
            ],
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
                          padding: const EdgeInsets.symmetric(vertical: 11),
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
                          icon: const Icon(Icons.ios_share_rounded, size: 15),
                          label: const Text(
                            'Exporter',
                            overflow: TextOverflow.ellipsis,
                          ),
                          style: OutlinedButton.styleFrom(
                            backgroundColor: CorosColors.buttonBg,
                            foregroundColor: CorosColors.text,
                            side: const BorderSide(color: CorosColors.grid),
                            padding: const EdgeInsets.symmetric(vertical: 11),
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

      // 4. Discipline-specific summary cards (non-Alpine)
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

      // 5. Unified Coach Card (Diagnostic Piste + collapsible complementary tips)
      if (isAlpine && report.pisteDiagnostic != null) ...[
        _UnifiedCoachCard(
          diagnostic: report.pisteDiagnostic!,
          extraTips: complementaryTips,
        ),
        const SizedBox(height: 12),
      ] else if (isAlpine && report.coachTips.isNotEmpty) ...[
        _FallbackCoachTipsCard(tips: report.coachTips),
        const SizedBox(height: 12),
      ],

      // 6. Jumps & Falls Card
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
                title: isFreeride ? 'Drops & Chutes' : 'Sauts & Chutes',
                trailing: report.geoMapData != null &&
                        report.geoMapData!.eventPins.isNotEmpty
                    ? InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: () => _openFullscreenMap(
                          context,
                          geoData: report.geoMapData!,
                          title: session?.title ?? report.title,
                          onInspectTurn: onInspectTurnPin,
                        ),
                        child: const CorosPill(
                          label: 'Voir carte',
                          tone: PillTone.info,
                        ),
                      )
                    : null,
              ),
              const SizedBox(height: 12),
              for (var i = 0; i < report.jumps.length; i++) ...[
                if (i > 0) const Divider(height: 20, color: CorosColors.grid),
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
    ];
  }

  // ===========================================================================
  // TAB 2: DESCENTES (RUN BY RUN)
  // ===========================================================================

  List<Widget> _buildRunsTab(
    BuildContext context, {
    required SkiSession? session,
    required AnalysisReport report,
    required List<_TurnSegment> turnSegments,
    required void Function(GeoTurnPin pin) onInspectTurnPin,
    required void Function(int runIndex) onJumpToTechniqueRun,
  }) {
    final runs = report.runs;
    final geoByRun = <int, GeoRunTrack>{
      if (report.geoMapData != null)
        for (final g in report.geoMapData!.runs) g.index: g,
    };

    if (runs.isEmpty) {
      // IMU-only multi-descent fallback based on pause segmentation.
      return [
        CorosCard(
          elevated: true,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              const Icon(
                Icons.terrain_rounded,
                size: 18,
                color: CorosColors.pillGreenText,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${turnSegments.length} descentes détectées (IMU seul)',
                  style: CorosText.cardTitle,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        for (var i = 0; i < turnSegments.length; i++) ...[
          if (i > 0) const SizedBox(height: 10),
          _TurnSegmentRunCard(
            segment: turnSegments[i],
            onInspectTurns: () => setState(() {
              _selectedSegmentIdx = i;
              _activeTab = _DetailTab.technique;
            }),
          ),
        ],
      ];
    }

    final totalDropM = runs.fold<double>(0.0, (s, r) => s + r.verticalDropM);
    final totalDistKm =
        runs.fold<double>(0.0, (s, r) => s + r.distanceM) / 1000.0;
    final bestVmax =
        runs.fold<double>(0.0, (m, r) => math.max(m, r.maxSpeedKmh));
    final imuRunsCount =
        runs.where((r) => geoByRun[r.runIndex]?.hasImuData ?? false).length;
    final showImuFilter = imuRunsCount > 0 && imuRunsCount < runs.length;
    final displayedRuns = (_runsImuOnly && showImuFilter)
        ? runs.where((r) => geoByRun[r.runIndex]?.hasImuData ?? false).toList()
        : runs;

    return [
      CorosCard(
        elevated: true,
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.terrain_rounded,
                  size: 18,
                  color: CorosColors.pillGreenText,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${runs.length} ${runs.length > 1 ? 'descentes' : 'descente'}',
                    style: CorosText.cardTitle,
                  ),
                ),
                if (imuRunsCount > 0)
                  CorosPill(
                    label: '$imuRunsCount avec IMU',
                    tone: PillTone.green,
                  ),
              ],
            ),
            const SizedBox(height: 10),
            _MetaChipRow(
              spacing: 14,
              items: [
                _MetaStat(
                  label: 'Distance',
                  value: '${totalDistKm.toStringAsFixed(1)} km',
                ),
                _MetaStat(label: 'D-', value: '${totalDropM.round()} m'),
                _MetaStat(
                  label: 'Vmax',
                  value: '${bestVmax.toStringAsFixed(1)} km/h',
                  valueColor: CorosColors.pillGreenText,
                ),
              ],
            ),
            if (showImuFilter) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  _FilterChipButton(
                    label: 'Toutes (${runs.length})',
                    selected: !_runsImuOnly,
                    onTap: () => setState(() => _runsImuOnly = false),
                  ),
                  const SizedBox(width: 8),
                  _FilterChipButton(
                    label: 'Analysées IMU ($imuRunsCount)',
                    selected: _runsImuOnly,
                    accentColor: CorosColors.pillGreenText,
                    onTap: () => setState(() => _runsImuOnly = true),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
      const SizedBox(height: 12),
      for (var i = 0; i < displayedRuns.length; i++) ...[
        if (i > 0) const SizedBox(height: 10),
        _RunSummaryCard(
          run: displayedRuns[i],
          geoRun: geoByRun[displayedRuns[i].runIndex],
          timeLabel: formatEventTimestamp(
            math.max(0.0, displayedRuns[i].tStartS - report.timeOriginS),
            recordingStartLocal: report.recordingStartLocal,
          ),
          onOpenDetail: () => unawaited(
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => RunDetailScreen(
                  run: displayedRuns[i],
                  report: report,
                  sessionTitle: session?.title ?? report.title,
                  useOpenSkiMap: controller.settings.useOpenSkiMap,
                  geoRun: geoByRun[displayedRuns[i].runIndex],
                ),
              ),
            ),
          ),
          onOpenMap: report.geoMapData == null
              ? null
              : () => _openFullscreenMap(
                    context,
                    geoData: report.geoMapData!,
                    title: session?.title ?? report.title,
                    initialRunIndex: displayedRuns[i].runIndex,
                    initialColorMode:
                        (geoByRun[displayedRuns[i].runIndex]?.hasImuData ??
                                false)
                            ? TrackColorMode.carving
                            : TrackColorMode.speed,
                    onInspectTurn: onInspectTurnPin,
                  ),
          onInspectTurns:
              (geoByRun[displayedRuns[i].runIndex]?.turnsCount ?? 0) > 0
                  ? () => onJumpToTechniqueRun(displayedRuns[i].runIndex)
                  : null,
        ),
      ],
    ];
  }

  // ===========================================================================
  // TAB 3: TECHNIQUE (VIRAGES & COURBES SYNCHRONISÉS)
  // ===========================================================================

  List<Widget> _buildTechniqueTab(
    BuildContext context, {
    required SkiSession? session,
    required AnalysisReport report,
    required SkiDiscipline discipline,
    required List<_TurnSegment> turnSegments,
    required void Function(TurnMetrics turn) onTapTurn,
  }) {
    final allSeries = report.allSeries;
    final isAlpine = discipline == SkiDiscipline.alpine;
    final isFreeride = discipline == SkiDiscipline.freeride;
    final safeSegIdx = (_selectedSegmentIdx != null &&
            _selectedSegmentIdx! < turnSegments.length)
        ? _selectedSegmentIdx
        : null;
    final activeTurns =
        safeSegIdx != null ? turnSegments[safeSegIdx].turns : report.turns;
    final selectedRunIdx =
        safeSegIdx != null ? turnSegments[safeSegIdx].index : null;
    final hasRunHd = selectedRunIdx != null &&
        report.runSeriesByRunIndex.containsKey(selectedRunIdx);
    final activeSeries =
        hasRunHd ? report.seriesForRun(selectedRunIdx) : allSeries;
    final activeProfile = report.turnProfileForRun(selectedRunIdx);
    final chartSubtitle = hasRunHd
        ? '${turnSegments[safeSegIdx!].label} · ${session?.title ?? report.title}'
        : (session?.title ?? report.title);

    return [
      // 1. Single synchronized descent selector for Profile, Frise & Curves
      if (turnSegments.length > 1) ...[
        CorosCard(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Filtrer par descente',
                style: CorosText.subLabel,
              ),
              const SizedBox(height: 8),
              _HorizontalFadeScroll(
                child: Row(
                  children: [
                    _FilterChipButton(
                      label: 'Toutes (${report.turns.length})',
                      selected: safeSegIdx == null,
                      onTap: () => setState(() => _selectedSegmentIdx = null),
                    ),
                    for (var i = 0; i < turnSegments.length; i++) ...[
                      const SizedBox(width: 6),
                      _FilterChipButton(
                        label: turnSegments[i].timeLabel != null
                            ? '${turnSegments[i].label} · ${turnSegments[i].timeLabel}'
                            : turnSegments[i].label,
                        selected: safeSegIdx == i,
                        onTap: () => setState(() => _selectedSegmentIdx = i),
                      ),
                    ],
                    const SizedBox(width: 18),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
      ],

      // 2. Normalized Left vs Right Average Turn Profile (synced with descent filter!)
      if ((isAlpine || isFreeride) &&
          activeProfile != null &&
          activeProfile.hasData) ...[
        AverageTurnProfileCard(
          profile: activeProfile,
          subtitle: selectedRunIdx != null
              ? '${turnSegments[safeSegIdx!].label} · Symétrie & qualité de courbe'
              : 'Session complète · Symétrie & qualité de courbe',
        ),
        const SizedBox(height: 12),
      ],

      // 3. Unified Frise (G/D visual bar trend) + Filterable Turn Table
      if ((isAlpine || isFreeride) && report.turns.isNotEmpty) ...[
        _UnifiedTurnsExplorerCard(
          turns: activeTurns,
          totalTurnsCount: report.turns.length,
          isAlpine: isAlpine,
          timeOriginS: report.timeOriginS,
          recordingStartLocal: report.recordingStartLocal,
          onTapTurn: onTapTurn,
        ),
        const SizedBox(height: 12),
      ],

      // 3. Interactive Telemetry Charts (synchronized with selected descent in HD!)
      _InteractiveChartCard(
        series: activeSeries[0],
        readingHint: _chartReadingHint(activeSeries[0].title),
        isHdRunScoped: hasRunHd,
        onExpand: () => _openFullscreenChart(
          context,
          allSeries: activeSeries,
          primaryIndex: 0,
          subtitle: chartSubtitle,
        ),
      ),
      const SizedBox(height: 12),
      _InteractiveChartCard(
        series: activeSeries[1],
        readingHint: _chartReadingHint(activeSeries[1].title),
        isHdRunScoped: hasRunHd,
        onExpand: () => _openFullscreenChart(
          context,
          allSeries: activeSeries,
          primaryIndex: 1,
          subtitle: chartSubtitle,
        ),
      ),
      if (activeSeries.length > 2) ...[
        const SizedBox(height: 10),
        CorosCard(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            children: [
              const Icon(Icons.layers, size: 16, color: CorosColors.sky),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Comparer ${activeSeries.length} courbes (Carre, Vibration, Charge G, Vitesse...)',
                  style: CorosText.subLabel,
                ),
              ),
              const SizedBox(width: 8),
              TextButton(
                onPressed: () => _openFullscreenChart(
                  context,
                  allSeries: activeSeries,
                  primaryIndex: 0,
                  overlayIndex: 1,
                  subtitle: chartSubtitle,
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
    ];
  }

  // ===========================================================================
  // NAVIGATION & SHEETS
  // ===========================================================================

  void _openFullscreenMap(
    BuildContext context, {
    required GeoMapData geoData,
    required String title,
    SkiMapStyle initialStyle = SkiMapStyle.darkPistes,
    TrackColorMode? initialColorMode,
    int? initialRunIndex,
    void Function(GeoTurnPin pin)? onInspectTurn,
  }) {
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => FullscreenMapScreen(
            geoData: geoData,
            title: title,
            initialStyle: initialStyle,
            initialColorMode: initialColorMode,
            initialRunIndex: initialRunIndex,
            onInspectTurn: onInspectTurn,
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

  Future<void> _showTechInfoSheet(
    BuildContext context,
    SkiSession session,
    AnalysisReport report,
  ) async {
    final s = session.sources;
    final walk = report.walkSteps;
    final hasWalk = walk != null && walk.estimatedStepsCount > 0;
    await showCorosBottomSheet<void>(
      context: context,
      builder: (_) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Infos techniques & synchro', style: CorosText.cardTitle),
          const SizedBox(height: 10),
          Text(
            report.subtitle,
            style: const TextStyle(
              fontSize: 12.5,
              color: CorosColors.titleText,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 10),
          const Divider(height: 1, color: CorosColors.grid),
          const SizedBox(height: 10),
          if (s.hasRightSlp)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text('SLOPE-R : ${s.slpRightFile}',
                  style: CorosText.subLabel),
            ),
          if (s.hasLeftSlp)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child:
                  Text('SLOPE-L : ${s.slpLeftFile}', style: CorosText.subLabel),
            ),
          if (s.hasGps)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text('GPS : ${s.gpsFile}', style: CorosText.subLabel),
            ),
          if (hasWalk)
            Text(
              'Marche hors-ski : ${walk.estimatedStepsCount} pas '
              '(${walk.meanCadenceSpm.round()} ppm)',
              style: CorosText.subLabel,
            ),
        ],
      ),
    );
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

// =============================================================================
// TOP SEGMENTED BAR & COMPACT SOURCES STRIP
// =============================================================================

class _DetailSegmentedBar extends StatelessWidget {
  const _DetailSegmentedBar({
    required this.activeTab,
    required this.hasRunsTab,
    required this.onSelect,
  });

  final _DetailTab activeTab;
  final bool hasRunsTab;
  final void Function(_DetailTab tab) onSelect;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: CorosColors.card,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: CorosColors.grid, width: 0.8),
        ),
        child: Row(
          children: [
            Expanded(
              child: _SegmentButton(
                label: 'Synthèse',
                selected: activeTab == _DetailTab.summary,
                onTap: () => onSelect(_DetailTab.summary),
              ),
            ),
            if (hasRunsTab)
              Expanded(
                child: _SegmentButton(
                  label: 'Descentes',
                  selected: activeTab == _DetailTab.runs,
                  onTap: () => onSelect(_DetailTab.runs),
                ),
              ),
            Expanded(
              child: _SegmentButton(
                label: 'Technique',
                selected: activeTab == _DetailTab.technique,
                onTap: () => onSelect(_DetailTab.technique),
              ),
            ),
          ],
        ),
      );
}

class _SegmentButton extends StatelessWidget {
  const _SegmentButton({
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
        borderRadius: BorderRadius.circular(9),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? const Color(0xFF143044) : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: selected
                  ? CorosColors.sky.withValues(alpha: 0.55)
                  : Colors.transparent,
              width: 0.9,
            ),
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? CorosColors.sky : CorosColors.muted,
            ),
          ),
        ),
      );
}

enum _SourceSlot { rightSlp, leftSlp, gps }

class _CompactSourcesStrip extends StatelessWidget {
  const _CompactSourcesStrip({
    required this.session,
    required this.onTapSlot,
    required this.onTapInfo,
  });

  final SkiSession session;
  final void Function(_SourceSlot slot) onTapSlot;
  final VoidCallback onTapInfo;

  @override
  Widget build(BuildContext context) {
    final s = session.sources;
    return Row(
      children: [
        Expanded(
          child: _HorizontalFadeScroll(
            child: Row(
              children: [
                _SourceActionChip(
                  label: s.hasRightSlp ? '✓ SLOPE-R' : '+ SLOPE-R',
                  active: s.hasRightSlp,
                  activeColor: CorosColors.cyan,
                  onTap: () => onTapSlot(_SourceSlot.rightSlp),
                ),
                const SizedBox(width: 6),
                _SourceActionChip(
                  label: s.hasLeftSlp ? '✓ SLOPE-L' : '+ SLOPE-L',
                  active: s.hasLeftSlp,
                  activeColor: CorosColors.cyan,
                  onTap: () => onTapSlot(_SourceSlot.leftSlp),
                ),
                const SizedBox(width: 6),
                _SourceActionChip(
                  label: s.hasGps ? '✓ GPS' : '+ .fit',
                  active: s.hasGps,
                  activeColor: CorosColors.gpsFluo,
                  onTap: () => onTapSlot(_SourceSlot.gps),
                ),
                if (s.isFused) ...[
                  const SizedBox(width: 6),
                  const CorosPill(label: '3D Fusionné', tone: PillTone.green),
                ],
                const SizedBox(width: 12),
              ],
            ),
          ),
        ),
        const SizedBox(width: 4),
        InkWell(
          onTap: onTapInfo,
          borderRadius: BorderRadius.circular(999),
          child: const Padding(
            padding: EdgeInsets.all(6),
            child: Icon(
              Icons.info_outline_rounded,
              size: 17,
              color: CorosColors.muted,
            ),
          ),
        ),
      ],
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
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          decoration: BoxDecoration(
            color: active
                ? activeColor.withValues(alpha: 0.14)
                : CorosColors.buttonBg,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: active
                  ? activeColor.withValues(alpha: 0.65)
                  : CorosColors.grid,
              width: 0.85,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: active ? activeColor : CorosColors.muted,
            ),
          ),
        ),
      );
}

// =============================================================================
// HERO CONTEXT, BEGINNER VERDICT, KPI GRID & EMBEDDED SUB-SCORES
// =============================================================================

({String message, Color accent})? _beginnerSessionVerdict(
  AnalysisReport report,
) {
  final s = report.sessionSummary;
  if (s == null || s.turns.isEmpty) {
    return null;
  }
  final carve = s.meanCarvingIndex;
  final sym = s.symmetryScore;
  final edge = s.meanMaxEdgeDeg;
  final lvl = report.pisteDiagnostic?.estimatedLevel;
  final lvlPrefix = lvl != null ? 'Niv. $lvl · ' : '';

  if (carve >= 0.65) {
    return (
      message:
          '${lvlPrefix}Carving solide : tes skis accrochent bien sans chasser.',
      accent: CorosColors.pillGreenText,
    );
  }
  if (carve >= 0.40) {
    final detail = sym >= 0.80
        ? 'bon équilibre G/D, laisse les carres couper un peu plus.'
        : 'travaille la régularité entre virages gauches et droits.';
    return (
      message: '${lvlPrefix}Conduite mixte : $detail',
      accent: CorosColors.pillAmberText,
    );
  }
  if (edge >= 40.0) {
    return (
      message:
          '${lvlPrefix}Belle inclinaison mais dérapage fréquent : dose la pression en douceur.',
      accent: CorosColors.pillRedText,
    );
  }
  return (
    message:
        '${lvlPrefix}Virages surtout dérapés : cherche des courbes douces sur la carre.',
    accent: CorosColors.pillRedText,
  );
}

class _HeroContextSummary extends StatelessWidget {
  const _HeroContextSummary({required this.report});

  final AnalysisReport report;

  @override
  Widget build(BuildContext context) {
    final durS = report.summaryCache?.durationS ?? 0.0;
    final runsCount = report.runs.length;
    final imuRuns = report.geoMapData?.imuRunsCount ?? 0;
    final lines = <String>[];
    if (durS >= 10.0) {
      lines.add(formatElapsedHuman(durS));
    }
    if (runsCount > 0) {
      if (imuRuns > 0 && imuRuns < runsCount) {
        lines.add('$imuRuns/$runsCount desc. IMU');
      } else {
        lines.add('$runsCount ${runsCount > 1 ? 'descentes' : 'descente'}');
      }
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
                      ? Padding(
                          padding: EdgeInsets.only(right: c < 2 ? 6 : 0),
                          child: _KpiGridCell(item: rows[r][c]),
                        )
                      : const SizedBox.shrink(),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

/// Fixed-baseline KPI cell: value+unit never wrap onto two lines, keeping all
/// 3 columns vertically aligned even when a semantic badge (e.g. `Mixte`) is shown.
class _KpiGridCell extends StatelessWidget {
  const _KpiGridCell({required this.item});

  final KpiGridItem item;

  @override
  Widget build(BuildContext context) {
    final badgeColor = switch (item.badgeTone) {
      'green' => CorosColors.pillGreenText,
      'red' => CorosColors.pillRedText,
      _ => CorosColors.pillAmberText,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 26,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(item.value, style: CorosText.smNum),
                if (item.unit.isNotEmpty) ...[
                  const SizedBox(width: 2),
                  Text(item.unit, style: CorosText.unit),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 4),
        if (item.badgeText != null)
          Text.rich(
            TextSpan(
              style: CorosText.subLabel,
              children: [
                TextSpan(text: '${item.label} · '),
                TextSpan(
                  text: item.badgeText!,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: badgeColor,
                  ),
                ),
              ],
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          )
        else
          Text(
            item.label,
            style: CorosText.subLabel,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
      ],
    );
  }
}

class _EmbeddedSubscoresSection extends StatelessWidget {
  const _EmbeddedSubscoresSection({required this.summary});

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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Row(
          children: [
            Icon(Icons.bar_chart_rounded, size: 15, color: CorosColors.sky),
            SizedBox(width: 6),
            Text(
              'Sous-scores Slope',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: CorosColors.titleText,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        _SubscoreBar(
          label: capLabel,
          hint: 'Inclinaison des skis',
          value: summary.subscoreAngle,
          color: _semanticBarColor(summary.subscoreAngle),
        ),
        const SizedBox(height: 8),
        _SubscoreBar(
          label: 'Pureté Carving',
          hint: 'Accroche sans déraper',
          value: summary.subscoreCarve,
          color: _semanticBarColor(summary.subscoreCarve),
        ),
        const SizedBox(height: 8),
        _SubscoreBar(
          label: 'Transition / Rythme',
          hint: 'Fluidité entre virages',
          value: summary.subscoreTransition,
          color: _semanticBarColor(summary.subscoreTransition),
        ),
        const SizedBox(height: 8),
        _SubscoreBar(
          label: 'Symétrie Gauche / Droite',
          hint: 'Équilibre des deux côtés',
          value: summary.subscoreSymmetry,
          color: _semanticBarColor(summary.subscoreSymmetry),
        ),
      ],
    );
  }
}

class _SubscoreBar extends StatelessWidget {
  const _SubscoreBar({
    required this.label,
    required this.hint,
    required this.value,
    required this.color,
  });

  final String label;
  final String hint;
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
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: label,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: CorosColors.titleText,
                      ),
                    ),
                    TextSpan(
                      text: ' · $hint',
                      style: const TextStyle(
                        fontSize: 11,
                        color: CorosColors.muted,
                      ),
                    ),
                  ],
                ),
                maxLines: 1,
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
            minHeight: 5.5,
            backgroundColor: CorosColors.grid,
            valueColor: AlwaysStoppedAnimation<Color>(color),
          ),
        ),
      ],
    );
  }
}

// =============================================================================
// UNIFIED COACH CARD (DIAGNOSTIC PISTE + COLLAPSIBLE COMPLEMENTARY TIPS)
// =============================================================================

class _UnifiedCoachCard extends StatefulWidget {
  const _UnifiedCoachCard({
    required this.diagnostic,
    required this.extraTips,
  });

  final PisteDiagnostic diagnostic;
  final List<CoachTip> extraTips;

  @override
  State<_UnifiedCoachCard> createState() => _UnifiedCoachCardState();
}

class _UnifiedCoachCardState extends State<_UnifiedCoachCard> {
  bool _showExtraTips = false;

  @override
  Widget build(BuildContext context) {
    final diagnostic = widget.diagnostic;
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
            trailing: CorosPill(
              label: 'Niv. ${diagnostic.estimatedLevel} · $qPct%',
              tone: qTone,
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
                border: Border.all(color: CorosColors.pillGreenBorder),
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
          if (widget.extraTips.isNotEmpty) ...[
            const SizedBox(height: 10),
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => setState(() => _showExtraTips = !_showExtraTips),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    const Icon(
                      Icons.track_changes,
                      size: 14,
                      color: CorosColors.pillGreenText,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        _showExtraTips
                            ? 'Masquer les observations complémentaires'
                            : 'Voir ${widget.extraTips.length} '
                                '${widget.extraTips.length > 1 ? 'autres observations Coach' : 'autre observation Coach'}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: CorosColors.sky,
                        ),
                      ),
                    ),
                    Icon(
                      _showExtraTips
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      size: 18,
                      color: CorosColors.sky,
                    ),
                  ],
                ),
              ),
            ),
            if (_showExtraTips) ...[
              const SizedBox(height: 6),
              const Divider(height: 1, color: CorosColors.grid),
              const SizedBox(height: 10),
              for (var i = 0; i < widget.extraTips.length; i++) ...[
                if (i > 0) const Divider(height: 18, color: CorosColors.grid),
                _CoachTipTile(tip: widget.extraTips[i]),
              ],
            ],
          ],
        ],
      ),
    );
  }
}

class _FallbackCoachTipsCard extends StatelessWidget {
  const _FallbackCoachTipsCard({required this.tips});

  final List<CoachTip> tips;

  @override
  Widget build(BuildContext context) => CorosCard(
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
              if (i > 0) const Divider(height: 20, color: CorosColors.grid),
              _CoachTipTile(tip: tips[i]),
            ],
          ],
        ),
      );
}

class _CoachTipTile extends StatelessWidget {
  const _CoachTipTile({required this.tip});

  final CoachTip tip;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  tip.title,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: CorosColors.text,
                    height: 1.3,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              CorosPill(
                label: tip.metricBadge,
                tone: switch (tip.severity) {
                  'high' => PillTone.red,
                  'positive' => PillTone.green,
                  _ => PillTone.amber,
                },
              ),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            tip.detail,
            style: const TextStyle(
              fontSize: 12,
              color: CorosColors.muted,
              height: 1.4,
            ),
          ),
        ],
      );
}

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

// =============================================================================
// RUN-BY-RUN CARDS (DESCENTES TAB)
// =============================================================================

class _RunSummaryCard extends StatelessWidget {
  const _RunSummaryCard({
    required this.run,
    required this.timeLabel,
    required this.onOpenDetail,
    this.geoRun,
    this.onOpenMap,
    this.onInspectTurns,
  });

  final SkiRunSegment run;
  final GeoRunTrack? geoRun;
  final String timeLabel;
  final VoidCallback onOpenDetail;
  final VoidCallback? onOpenMap;
  final VoidCallback? onInspectTurns;

  @override
  Widget build(BuildContext context) {
    final hasImu = geoRun != null && geoRun!.turnsCount > 0;
    final score = geoRun?.slopeScore;
    final carvePct = geoRun?.meanCarvingPct;
    final carvedPct = hasImu ? (geoRun!.carvedFrac * 100).round() : 0;
    final mixedPct = hasImu ? (geoRun!.mixedFrac * 100).round() : 0;
    final skiddedPct = hasImu ? (geoRun!.skiddedFrac * 100).round() : 0;

    return InkWell(
      onTap: onOpenDetail,
      borderRadius: BorderRadius.circular(14),
      child: CorosCard(
        padding: const EdgeInsets.all(14),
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
                          Text(
                            'Descente #${run.runIndex}',
                            style: const TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                              color: CorosColors.text,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                          Text(timeLabel, style: CorosText.subLabel),
                          CorosPill(
                            label:
                                'Pente ${run.meanSlopeDeg.toStringAsFixed(0)}°',
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      _MetaChipRow(
                        spacing: 10,
                        items: [
                          _MetaStat(
                            value:
                                '${(run.distanceM / 1000.0).toStringAsFixed(2)} km',
                          ),
                          _MetaStat(
                            label: 'D-',
                            value: '${run.verticalDropM.round()} m',
                          ),
                          _MetaStat(value: formatElapsedHuman(run.durationS)),
                          _MetaStat(
                            value: '${run.maxSpeedKmh.toStringAsFixed(0)} km/h',
                            valueColor: CorosColors.pillGreenText,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (score != null)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Text(
                            score.round().toString(),
                            style: TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w700,
                              color: carvePct != null
                                  ? trackColorForCarving(carvePct / 100.0)
                                  : CorosColors.sky,
                              fontFeatures: const [
                                FontFeature.tabularFigures()
                              ],
                            ),
                          ),
                          const Text('/100', style: CorosText.subLabel),
                        ],
                      ),
                      Text(
                        '${geoRun!.turnsCount} virages',
                        style: CorosText.subLabel,
                      ),
                    ],
                  )
                else
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        run.maxSpeedKmh.toStringAsFixed(1),
                        style: const TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w700,
                          color: CorosColors.pillGreenText,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                      const Text('km/h max', style: CorosText.subLabel),
                    ],
                  ),
              ],
            ),
            if (hasImu) ...[
              const SizedBox(height: 10),
              _CarvingDistributionBar(
                carvedFrac: geoRun!.carvedFrac,
                mixedFrac: geoRun!.mixedFrac,
                skiddedFrac: geoRun!.skiddedFrac,
              ),
              const SizedBox(height: 5),
              Wrap(
                spacing: 10,
                runSpacing: 2,
                children: [
                  Text(
                    '$carvedPct% Pur',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: CorosColors.pillGreenText,
                    ),
                  ),
                  Text(
                    '$mixedPct% Mixte',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: CorosColors.pillAmberText,
                    ),
                  ),
                  Text(
                    '$skiddedPct% Dérapé',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: CorosColors.pillRedText,
                    ),
                  ),
                  if (geoRun!.meanEdgeDeg != null)
                    Text(
                      'Carre ${geoRun!.meanEdgeDeg!.toStringAsFixed(0)}°',
                      style: CorosText.subLabel,
                    ),
                ],
              ),
            ],
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: onOpenDetail,
                    icon: const Icon(Icons.analytics_outlined, size: 15),
                    label: const Text(
                      'Fiche HD',
                      overflow: TextOverflow.ellipsis,
                    ),
                    style: OutlinedButton.styleFrom(
                      backgroundColor: const Color(0xFF143044),
                      foregroundColor: CorosColors.sky,
                      side: BorderSide(
                        color: CorosColors.sky.withValues(alpha: 0.35),
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(9),
                      ),
                    ),
                  ),
                ),
                if (onOpenMap != null) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: onOpenMap,
                      icon: const Icon(Icons.map_outlined, size: 15),
                      label: const Text(
                        'Sur la piste',
                        overflow: TextOverflow.ellipsis,
                      ),
                      style: OutlinedButton.styleFrom(
                        backgroundColor: CorosColors.buttonBg,
                        foregroundColor: CorosColors.titleText,
                        side: const BorderSide(color: CorosColors.grid),
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(9),
                        ),
                      ),
                    ),
                  ),
                ],
                if (onInspectTurns != null) ...[
                  const SizedBox(width: 8),
                  IconButton(
                    onPressed: onInspectTurns,
                    tooltip: 'Voir les virages dans Technique',
                    icon: const Icon(
                      Icons.swap_calls_rounded,
                      size: 18,
                      color: CorosColors.muted,
                    ),
                    style: IconButton.styleFrom(
                      backgroundColor: CorosColors.buttonBg,
                      side: const BorderSide(color: CorosColors.grid),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(9),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _TurnSegmentRunCard extends StatelessWidget {
  const _TurnSegmentRunCard({
    required this.segment,
    required this.onInspectTurns,
  });

  final _TurnSegment segment;
  final VoidCallback onInspectTurns;

  @override
  Widget build(BuildContext context) {
    final turns = segment.turns;
    final n = turns.length;
    final carved = turns.where((t) => t.carvingIndex >= 0.65).length;
    final skidded = turns.where((t) => t.carvingIndex < 0.40).length;
    final mixed = n - carved - skidded;
    final meanEdge = n > 0
        ? turns.fold<double>(0.0, (s, t) => s + t.maxEdgeAngleDeg) / n
        : 0.0;

    return InkWell(
      onTap: onInspectTurns,
      borderRadius: BorderRadius.circular(14),
      child: CorosCard(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    segment.timeLabel != null
                        ? '${segment.label} · ${segment.timeLabel}'
                        : segment.label,
                    style: CorosText.cardTitle,
                  ),
                ),
                CorosPill(
                  label: '$n virages · ${meanEdge.toStringAsFixed(0)}°',
                  tone: PillTone.info,
                ),
              ],
            ),
            if (n > 0) ...[
              const SizedBox(height: 10),
              _CarvingDistributionBar(
                carvedFrac: carved / n,
                mixedFrac: mixed / n,
                skiddedFrac: skidded / n,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _CarvingDistributionBar extends StatelessWidget {
  const _CarvingDistributionBar({
    required this.carvedFrac,
    required this.mixedFrac,
    required this.skiddedFrac,
  });

  final double carvedFrac;
  final double mixedFrac;
  final double skiddedFrac;

  @override
  Widget build(BuildContext context) {
    final g = (carvedFrac * 1000).round();
    final a = (mixedFrac * 1000).round();
    final r = (skiddedFrac * 1000).round();
    if (g + a + r == 0) {
      return const SizedBox.shrink();
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: SizedBox(
        height: 7,
        child: Row(
          children: [
            if (g > 0)
              Expanded(
                flex: g,
                child: Container(color: CorosColors.pillGreenText),
              ),
            if (a > 0)
              Expanded(
                flex: a,
                child: Container(color: CorosColors.pillAmberText),
              ),
            if (r > 0)
              Expanded(
                flex: r,
                child: Container(color: const Color(0xFFF87171)),
              ),
          ],
        ),
      ),
    );
  }
}

// =============================================================================
// CHARTS WITH BEGINNER READING GUIDES
// =============================================================================

String? _chartReadingHint(String title) {
  final lower = title.toLowerCase();
  if (lower.contains('carre')) {
    return 'Gauche (−) / Droite (+) · plus le pic est haut, plus le ski est incliné';
  }
  if (lower.contains('vibration')) {
    return 'Carving silencieux < 100 mg · Dérapage / neige dure > 250 mg';
  }
  if (lower.contains('vitesse')) {
    return 'Vitesse mesurée en descente (toucher pour zoomer)';
  }
  if (lower.contains('cardiaque')) {
    return 'Effort cardiaque continu pendant la sortie';
  }
  return null;
}

class _InteractiveChartCard extends StatelessWidget {
  const _InteractiveChartCard({
    required this.series,
    required this.onExpand,
    this.readingHint,
    this.isHdRunScoped = false,
  });

  final ChartSeriesData series;
  final VoidCallback onExpand;
  final String? readingHint;
  final bool isHdRunScoped;

  @override
  Widget build(BuildContext context) {
    final hasCarvingColors = series.pointCarvingIndices != null &&
        series.pointCarvingIndices!.isNotEmpty;

    return InkWell(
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
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              series.title,
                              style: CorosText.cardTitle,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (isHdRunScoped) ...[
                            const SizedBox(width: 6),
                            const CorosPill(label: 'HD', tone: PillTone.info),
                          ],
                        ],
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
            if (readingHint != null) ...[
              const SizedBox(height: 6),
              Text(
                readingHint!,
                style: const TextStyle(
                  fontSize: 11,
                  color: CorosColors.muted,
                  height: 1.3,
                ),
              ),
            ],
            if (hasCarvingColors) ...[
              const SizedBox(height: 6),
              const Wrap(
                spacing: 10,
                runSpacing: 2,
                children: [
                  _LegendDot(
                    color: CorosColors.pillGreenText,
                    label: 'Carving',
                  ),
                  _LegendDot(
                    color: CorosColors.pillAmberText,
                    label: 'Mixte',
                  ),
                  _LegendDot(
                    color: Color(0xFFF87171),
                    label: 'Dérapé',
                  ),
                ],
              ),
            ],
            const SizedBox(height: 8),
            CorosLineChart(series: series),
          ],
        ),
      ),
    );
  }
}

// =============================================================================
// UNIFIED FRISE + TURNS TABLE (NO REDUNDANT 18-TILE GRID)
// =============================================================================

enum _TurnFilter { all, carved, skidded, steep, left, right }

enum _TurnSort { chrono, edgeDesc, carvingDesc, carvingAsc }

class _UnifiedTurnsExplorerCard extends StatefulWidget {
  const _UnifiedTurnsExplorerCard({
    required this.turns,
    required this.totalTurnsCount,
    required this.isAlpine,
    required this.timeOriginS,
    required this.onTapTurn,
    this.recordingStartLocal,
  });

  final List<TurnMetrics> turns;
  final int totalTurnsCount;
  final bool isAlpine;
  final double timeOriginS;
  final DateTime? recordingStartLocal;
  final void Function(TurnMetrics turn) onTapTurn;

  @override
  State<_UnifiedTurnsExplorerCard> createState() =>
      _UnifiedTurnsExplorerCardState();
}

class _UnifiedTurnsExplorerCardState extends State<_UnifiedTurnsExplorerCard> {
  static const int _pageSize = 20;

  _TurnFilter _filter = _TurnFilter.all;
  _TurnSort _sort = _TurnSort.chrono;
  int _visibleCount = _pageSize;

  @override
  void didUpdateWidget(covariant _UnifiedTurnsExplorerCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.turns != widget.turns) {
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
    final filtered = <TurnMetrics>[
      for (final t in widget.turns)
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
    final isFiltered = _filter != _TurnFilter.all;

    return CorosCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CardHeader(
            icon: Icons.timeline_rounded,
            iconColor: CorosColors.sky,
            title: 'Frise des Virages',
            trailing: CorosPill(
              label: isFiltered
                  ? '${filtered.length} / ${widget.turns.length}'
                  : '${widget.turns.length} '
                      '${widget.turns.length > 1 ? 'virages' : 'virage'}',
              tone: isFiltered ? PillTone.info : PillTone.muted,
            ),
          ),
          if (widget.isAlpine) ...[
            const SizedBox(height: 8),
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
          ],
          const SizedBox(height: 10),
          _TurnTrendChart(turns: widget.turns),
          const SizedBox(height: 12),
          // Filter chips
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
          // Sort pills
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
          // Fixed non-wrapping column header (CARVING width 72 prevents CARVIN/G wrap!)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'VIRAGE',
                    maxLines: 1,
                    softWrap: false,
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
                    width: 72,
                    child: Text(
                      'CARVING',
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.6,
                        color: CorosColors.muted,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                ],
                const SizedBox(
                  width: 62,
                  child: Text(
                    'CARRE',
                    textAlign: TextAlign.right,
                    maxLines: 1,
                    softWrap: false,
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
                timeLabel: formatEventTimestamp(
                  math.max(0.0, filtered[i].tApexS - widget.timeOriginS),
                  recordingStartLocal: widget.recordingStartLocal,
                ),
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
    required this.timeLabel,
    required this.onTap,
  });

  final TurnMetrics turn;
  final bool isAlpine;
  final String timeLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final carvePct = (turn.carvingIndex * 100).round();
    final tone = carvingToneForIndex(turn.carvingIndex);
    final arrow = turn.direction == 'right' ? '→' : '←';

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
                      const SizedBox(width: 6),
                      Text(
                        timeLabel,
                        style: const TextStyle(
                          fontSize: 11,
                          color: CorosColors.muted,
                          fontFeatures: [FontFeature.tabularFigures()],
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
                width: 72,
                child: Center(
                  child: CorosPill(
                    label: '$carvePct%',
                    tone: tone,
                    minWidth: 52,
                  ),
                ),
              ),
              const SizedBox(width: 4),
            ],
            SizedBox(
              width: 62,
              child: Text(
                '${turn.maxEdgeAngleDeg.toStringAsFixed(1)}°',
                textAlign: TextAlign.right,
                style: TextStyle(
                  fontSize: 17.5,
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

// =============================================================================
// SHARED WIDGETS (EVENTS, SEGMENTS, TREND CHART, CHIPS)
// =============================================================================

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

  const pauseThresholdS = 25.0;
  final chunks = <List<TurnMetrics>>[
    <TurnMetrics>[turns.first],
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
