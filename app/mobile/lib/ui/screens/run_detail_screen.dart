import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:slope_mobile/core/dsp/analysis_engine.dart';
import 'package:slope_mobile/core/dsp/metrics.dart';
import 'package:slope_mobile/theme/coros_theme.dart';
import 'package:slope_mobile/ui/screens/fullscreen_chart_screen.dart';
import 'package:slope_mobile/ui/screens/fullscreen_map_screen.dart';
import 'package:slope_mobile/ui/widgets/coros_charts.dart';
import 'package:slope_mobile/ui/widgets/ski_trail_map.dart';

/// Dedicated per-descent analysis screen ("Fiche Descente") combining:
/// - Zoomed carving-colored ski trail map with live synced replay skier cursor
/// - Play/Pause & touch-drag scrubber synchronized across map + HD curves
/// - Run Hero Score + Vert/Ambre/Rouge carving bar + key run stats
/// - High-definition (~10–15 Hz) carving-colored Edge Angle & P95-capped Vibration charts
/// - Normalized Left vs Right Average Turn Profile (`Entrée / Apex / Sortie`)
/// - Clickable turns of this descent opening crisp HD turn zoom
class RunDetailScreen extends StatefulWidget {
  const RunDetailScreen({
    required this.run,
    required this.report,
    required this.sessionTitle,
    required this.useOpenSkiMap,
    this.geoRun,
    this.initialReplayFrac,
    super.key,
  });

  final SkiRunSegment run;
  final AnalysisReport report;
  final String sessionTitle;
  final bool useOpenSkiMap;
  final GeoRunTrack? geoRun;
  final double? initialReplayFrac;

  @override
  State<RunDetailScreen> createState() => _RunDetailScreenState();
}

class _RunDetailScreenState extends State<RunDetailScreen> {
  double? _replayFrac;
  bool _isPlaying = false;
  double _speedMultiplier = 1.0;
  Timer? _playTimer;

  @override
  void initState() {
    super.initState();
    _replayFrac = widget.initialReplayFrac?.clamp(0.0, 1.0);
  }

  @override
  void dispose() {
    _playTimer?.cancel();
    super.dispose();
  }

  void _setReplayFrac(double frac, {bool pause = true}) {
    if (pause && _isPlaying) {
      _playTimer?.cancel();
      _playTimer = null;
      _isPlaying = false;
    }
    setState(() {
      _replayFrac = frac.clamp(0.0, 1.0);
    });
  }

  void _togglePlay(double spanS) {
    if (_isPlaying) {
      _playTimer?.cancel();
      _playTimer = null;
      setState(() => _isPlaying = false);
      return;
    }
    final safeSpan = math.max(spanS, 1.0);
    setState(() {
      if (_replayFrac == null || _replayFrac! >= 0.995) {
        _replayFrac = 0.0;
      }
      _isPlaying = true;
    });
    _playTimer?.cancel();
    _playTimer = Timer.periodic(const Duration(milliseconds: 40), (_) {
      if (!mounted) {
        _playTimer?.cancel();
        return;
      }
      final step = (0.04 * _speedMultiplier) / safeSpan;
      final next = (_replayFrac ?? 0.0) + step;
      if (next >= 1.0) {
        _playTimer?.cancel();
        _playTimer = null;
        setState(() {
          _replayFrac = 1.0;
          _isPlaying = false;
        });
      } else {
        setState(() => _replayFrac = next);
      }
    });
  }

  void _cycleSpeed() {
    setState(() {
      _speedMultiplier = _speedMultiplier < 1.5 ? 2.0 : 1.0;
    });
  }

  String _formatReplayClock(
    double tRelS, {
    required double runStartRelS,
    DateTime? recordingStartLocal,
  }) {
    if (recordingStartLocal != null) {
      final dt = recordingStartLocal.add(
        Duration(milliseconds: (math.max(0.0, tRelS) * 1000.0).round()),
      );
      final hh = dt.hour.toString().padLeft(2, '0');
      final mm = dt.minute.toString().padLeft(2, '0');
      final ss = dt.second.toString().padLeft(2, '0');
      return '$hh:$mm:$ss';
    }
    final elapsed = math.max(0, (tRelS - runStartRelS).round());
    final m = elapsed ~/ 60;
    final s = elapsed % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  double? _sampleCarvingAtX(ChartSeriesData series, double x) {
    final indices = series.pointCarvingIndices;
    final xs = series.xs;
    if (indices == null || xs.isEmpty || indices.isEmpty) {
      return null;
    }
    final len = math.min(xs.length, indices.length);
    if (x <= xs.first) {
      return indices.first;
    }
    if (x >= xs[len - 1]) {
      return indices[len - 1];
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
    final nearest = (x - xs[lo]).abs() <= (xs[hi] - x).abs() ? lo : hi;
    return indices[nearest] ?? indices[lo] ?? indices[hi];
  }

  @override
  Widget build(BuildContext context) {
    final run = widget.run;
    final report = widget.report;
    final geoRun = widget.geoRun;

    final runTurns = [
      for (final t in report.turns)
        if (t.tApexS >= run.tStartS - 3.0 &&
            t.tApexS <= run.tStartS + run.durationS + 3.0)
          t,
    ];
    final hdSeries = report.runSeriesByRunIndex[run.runIndex];
    final hasHdSeries = hdSeries != null && hdSeries.length >= 2;
    final hasImu = (geoRun?.turnsCount ?? 0) > 0 || runTurns.isNotEmpty;
    final timeLabel = formatEventTimestamp(
      math.max(0.0, run.tStartS - report.timeOriginS),
      recordingStartLocal: report.recordingStartLocal,
    );
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    // Matching ENU track for offline Radar ENU replay cursor.
    MapRunTrack? enuRun;
    final mapData = report.mapData;
    if (mapData != null) {
      for (final r in mapData.runs) {
        if (r.index == run.runIndex) {
          enuRun = r;
          break;
        }
      }
    }

    // Unified replay time window in aligned relative seconds (`tS - timeOriginS`).
    double replayXMin;
    double replayXMax;
    if (hasHdSeries && hdSeries[0].xs.length >= 2) {
      replayXMin = hdSeries[0].xs.first;
      replayXMax = hdSeries[0].xs.last;
    } else if (geoRun != null && geoRun.timesS.length >= 2) {
      replayXMin = geoRun.timesS.first;
      replayXMax = geoRun.timesS.last;
    } else if (enuRun != null && enuRun.timesS.length >= 2) {
      replayXMin = enuRun.timesS.first;
      replayXMax = enuRun.timesS.last;
    } else {
      replayXMin = math.max(0.0, run.tStartS - report.timeOriginS);
      replayXMax = replayXMin + math.max(1.0, run.durationS);
    }
    final replaySpanS = math.max(1.0, replayXMax - replayXMin);
    final canReplay = hasHdSeries ||
        (geoRun != null && geoRun.timesS.length >= 2) ||
        (enuRun != null && enuRun.timesS.length >= 2);

    // Sample live cursor & telemetry when replay is active.
    final activeFrac = _replayFrac;
    double? replayTRel;
    (double, double)? cursorLatLon;
    (double, double)? cursorEnu;
    double? liveEdgeDeg;
    double? liveVibMg;
    double? liveSpeedKmh;
    double? liveCarvingIdx;

    if (activeFrac != null) {
      replayTRel = replayXMin + activeFrac * replaySpanS;
      final geoPos = geoRun?.positionAtTime(replayTRel);
      if (geoPos != null) {
        cursorLatLon = (geoPos.lat, geoPos.lon);
        liveSpeedKmh = geoPos.speedKmh;
      }
      cursorEnu = enuRun?.positionAtTime(replayTRel);
      if (hasHdSeries) {
        liveEdgeDeg = sampleSeriesAtX(hdSeries[0], replayTRel);
        liveVibMg = sampleSeriesAtX(hdSeries[1], replayTRel);
        liveCarvingIdx = _sampleCarvingAtX(hdSeries[0], replayTRel) ??
            (liveVibMg < 100.0
                ? 0.80
                : liveVibMg <= 250.0
                    ? 0.50
                    : 0.25);
      }
    }

    final runProfile = report.turnProfileForRun(run.runIndex);

    void openChart(
      int primaryIndex, {
      int? overlayIndex,
      double? focusStartX,
      double? focusEndX,
      String? subtitle,
    }) {
      final seriesList = hasHdSeries ? hdSeries : report.allSeries;
      if (seriesList.isEmpty) {
        return;
      }
      unawaited(
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => FullscreenChartScreen(
              allSeries: seriesList,
              initialPrimaryIndex: primaryIndex,
              initialOverlayIndex: overlayIndex,
              initialFocusStartX: focusStartX,
              initialFocusEndX: focusEndX,
              subtitle: subtitle ?? 'Descente #${run.runIndex} · $timeLabel',
            ),
          ),
        ),
      );
    }

    void openTurnZoom(TurnMetrics turn) {
      final startRel = (turn.tStartS - report.timeOriginS) - 1.0;
      final endRel = (turn.tEndS - report.timeOriginS) + 1.0;
      final seriesList = hasHdSeries ? hdSeries : report.allSeries;
      openChart(
        0,
        overlayIndex: seriesList.length > 1 ? 1 : null,
        focusStartX: startRel,
        focusEndX: endRel,
        subtitle: 'Descente #${run.runIndex} · Virage #${turn.turnIndex} '
            '${turn.sideFr} · ${turn.maxEdgeAngleDeg.toStringAsFixed(1)}°',
      );
    }

    void openTurnPinZoom(GeoTurnPin pin) {
      final startRel = (pin.tStartS - report.timeOriginS) - 1.0;
      final endRel = (pin.tEndS - report.timeOriginS) + 1.0;
      final seriesList = hasHdSeries ? hdSeries : report.allSeries;
      openChart(
        0,
        overlayIndex: seriesList.length > 1 ? 1 : null,
        focusStartX: startRel,
        focusEndX: endRel,
        subtitle: 'Descente #${run.runIndex} · Virage #${pin.turnIndex} '
            '${pin.sideFr} · ${pin.maxEdgeAngleDeg.toStringAsFixed(1)}°',
      );
    }

    void openMap({
      SkiMapStyle style = SkiMapStyle.darkPistes,
      TrackColorMode? colorMode,
    }) {
      final geo = report.geoMapData;
      if (geo == null) {
        return;
      }
      unawaited(
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => FullscreenMapScreen(
              geoData: geo,
              title: 'Descente #${run.runIndex} · ${widget.sessionTitle}',
              initialStyle: style,
              initialColorMode: colorMode ??
                  (hasImu ? TrackColorMode.carving : TrackColorMode.speed),
              initialRunIndex: run.runIndex,
              onInspectTurn: openTurnPinZoom,
            ),
          ),
        ),
      );
    }

    final score = geoRun?.slopeScore;
    final meanCarvePct = geoRun?.meanCarvingPct;
    final carvedPct = geoRun != null ? (geoRun.carvedFrac * 100).round() : 0;
    final mixedPct = geoRun != null ? (geoRun.mixedFrac * 100).round() : 0;
    final skiddedPct = geoRun != null ? (geoRun.skiddedFrac * 100).round() : 0;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Descente #${run.runIndex}',
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
            Text(
              '$timeLabel · Pente ${run.meanSlopeDeg.toStringAsFixed(1)}° · '
              'D- ${run.verticalDropM.round()} m',
              style: CorosText.subLabel,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
        actions: [
          if (report.geoMapData != null)
            IconButton(
              icon: const Icon(Icons.map_outlined, size: 20),
              tooltip: 'Ouvrir la carte plein écran',
              onPressed: openMap,
            ),
        ],
      ),
      body: SafeArea(
        bottom: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: ListView(
              padding: EdgeInsets.fromLTRB(16, 6, 16, 32 + bottomInset),
              children: [
                // 1. Zoomed Carving-colored Trail Map with Live Replay Cursor
                if (report.geoMapData != null && widget.useOpenSkiMap) ...[
                  CorosSkiTrailMap(
                    geoData: report.geoMapData!,
                    fallbackEnuData: report.mapData,
                    focusRunIndex: run.runIndex,
                    cursorLatLon: cursorLatLon,
                    cursorEnu: cursorEnu,
                    height: 235,
                    onExpandFullscreen: (style, colorMode) =>
                        openMap(style: style, colorMode: colorMode),
                  ),
                  const SizedBox(height: 10),
                ] else if (report.mapData != null) ...[
                  CorosEnuMap(
                    mapData: report.mapData!,
                    focusRunIndex: run.runIndex,
                    cursorEnu: cursorEnu,
                    height: 235,
                  ),
                  const SizedBox(height: 10),
                ],

                // 2. Synchronized Map <-> Curve Replay Scrubber & Live Telemetry HUD
                if (canReplay) ...[
                  _RunReplayControlCard(
                    replayFrac: activeFrac,
                    isPlaying: _isPlaying,
                    speedMultiplier: _speedMultiplier,
                    timeLabel: replayTRel != null
                        ? _formatReplayClock(
                            replayTRel,
                            runStartRelS: replayXMin,
                            recordingStartLocal: report.recordingStartLocal,
                          )
                        : 'Replay',
                    liveEdgeDeg: liveEdgeDeg,
                    liveVibMg: liveVibMg,
                    liveSpeedKmh: liveSpeedKmh,
                    liveCarvingIdx: liveCarvingIdx,
                    onTogglePlay: () => _togglePlay(replaySpanS),
                    onCycleSpeed: _cycleSpeed,
                    onScrub: _setReplayFrac,
                  ),
                  const SizedBox(height: 12),
                ],

                // 3. Run Hero KPI + Carving Distribution Bar + Grid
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
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    CorosPill(
                                      label: 'Descente #${run.runIndex}',
                                      tone: hasImu
                                          ? PillTone.green
                                          : PillTone.info,
                                    ),
                                    CorosPill(
                                      label:
                                          'Pente ${run.meanSlopeDeg.toStringAsFixed(0)}°',
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.baseline,
                                    textBaseline: TextBaseline.alphabetic,
                                    children: [
                                      Text(
                                        score != null
                                            ? score.toStringAsFixed(1)
                                            : run.maxSpeedKmh
                                                .toStringAsFixed(1),
                                        style: CorosText.heroNum,
                                      ),
                                      const SizedBox(width: 5),
                                      Text(
                                        score != null ? '/100' : 'km/h',
                                        style: CorosText.unit,
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  score != null
                                      ? 'Score de la descente'
                                      : 'Vitesse maximale',
                                  style: CorosText.subLabel,
                                ),
                              ],
                            ),
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                formatElapsedHuman(run.durationS),
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: CorosColors.titleText,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(timeLabel, style: CorosText.subLabel),
                              if (runTurns.isNotEmpty) ...[
                                const SizedBox(height: 3),
                                Text(
                                  '${runTurns.length} virages',
                                  style: CorosText.subLabel,
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                      if (hasImu && geoRun != null) ...[
                        const SizedBox(height: 12),
                        _RunCarvingProportionBar(
                          carvedFrac: geoRun.carvedFrac,
                          mixedFrac: geoRun.mixedFrac,
                          skiddedFrac: geoRun.skiddedFrac,
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 12,
                          runSpacing: 2,
                          children: [
                            Text(
                              '$carvedPct% Carving pur',
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: CorosColors.pillGreenText,
                              ),
                            ),
                            Text(
                              '$mixedPct% Mixte',
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: CorosColors.pillAmberText,
                              ),
                            ),
                            Text(
                              '$skiddedPct% Dérapé',
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: CorosColors.pillRedText,
                              ),
                            ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 12),
                      const Divider(height: 1, color: CorosColors.grid),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: _RunStatTile(
                              value:
                                  '${(run.distanceM / 1000.0).toStringAsFixed(2)} km',
                              label: 'Distance',
                            ),
                          ),
                          Expanded(
                            child: _RunStatTile(
                              value: '${run.verticalDropM.round()} m',
                              label: 'Dénivelé D-',
                            ),
                          ),
                          Expanded(
                            child: _RunStatTile(
                              value:
                                  '${run.maxSpeedKmh.toStringAsFixed(0)} km/h',
                              label: 'Vmax',
                              color: CorosColors.pillGreenText,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: _RunStatTile(
                              value:
                                  '${run.avgSpeedKmh.toStringAsFixed(0)} km/h',
                              label: 'Vitesse moy',
                            ),
                          ),
                          Expanded(
                            child: _RunStatTile(
                              value: geoRun?.meanEdgeDeg != null
                                  ? '${geoRun!.meanEdgeDeg!.toStringAsFixed(1)}°'
                                  : '${run.p90SlopeDeg.toStringAsFixed(0)}°',
                              label: geoRun?.meanEdgeDeg != null
                                  ? 'Carre moy'
                                  : 'Pente max',
                              color: CorosColors.sky,
                            ),
                          ),
                          Expanded(
                            child: _RunStatTile(
                              value: meanCarvePct != null
                                  ? '${meanCarvePct.round()}%'
                                  : run.avgHrBpm > 0
                                      ? '${run.avgHrBpm.round()} bpm'
                                      : '--',
                              label:
                                  meanCarvePct != null ? 'Carving' : 'FC moy',
                              color: meanCarvePct != null
                                  ? trackColorForCarving(meanCarvePct / 100.0)
                                  : CorosColors.titleText,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                // 4. HD Per-Descent Biomechanical Curves (Interactive Crosshair!)
                if (hasHdSeries) ...[
                  _RunHdChartCard(
                    series: hdSeries[0],
                    hint:
                        'Glissez sur la courbe pour déplacer le skieur sur la carte · Vert = carving, Rouge = dérapé',
                    showCarvingLegend: hdSeries[0].pointCarvingIndices != null,
                    crosshairFrac: activeFrac,
                    onScrubFrac: _setReplayFrac,
                    onExpand: () => openChart(0, overlayIndex: 1),
                  ),
                  const SizedBox(height: 12),
                  _RunHdChartCard(
                    series: hdSeries[1],
                    hint:
                        'Bandes seuils : < 100 mg carving silencieux · > 250 mg dérapage (échelle P95)',
                    crosshairFrac: activeFrac,
                    onScrubFrac: _setReplayFrac,
                    onExpand: () => openChart(1, overlayIndex: 0),
                  ),
                  const SizedBox(height: 12),
                ],

                // 5. Normalized Average Turn Profile (Left vs Right)
                if (runProfile != null && runProfile.hasData) ...[
                  AverageTurnProfileCard(
                    profile: runProfile,
                    subtitle:
                        'Descente #${run.runIndex} · Symétrie & phases du virage',
                  ),
                  const SizedBox(height: 12),
                ],

                // 6. Turns of this Descent (tap -> crisp HD turn zoom!)
                if (runTurns.isNotEmpty) ...[
                  CorosCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            const Icon(
                              Icons.swap_calls_rounded,
                              size: 17,
                              color: CorosColors.sky,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Virages de la descente (${runTurns.length})',
                                style: CorosText.cardTitle,
                              ),
                            ),
                            const CorosPill(
                              label: 'Zoom HD',
                              tone: PillTone.info,
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        const Divider(height: 1, color: CorosColors.grid),
                        for (var i = 0; i < runTurns.length; i++) ...[
                          if (i > 0)
                            const Divider(height: 1, color: CorosColors.grid),
                          _RunTurnRow(
                            turn: runTurns[i],
                            timeLabel: formatEventTimestamp(
                              math.max(
                                0.0,
                                runTurns[i].tApexS - report.timeOriginS,
                              ),
                              recordingStartLocal: report.recordingStartLocal,
                            ),
                            onTap: () => openTurnZoom(runTurns[i]),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RunReplayControlCard extends StatelessWidget {
  const _RunReplayControlCard({
    required this.replayFrac,
    required this.isPlaying,
    required this.speedMultiplier,
    required this.timeLabel,
    required this.onTogglePlay,
    required this.onCycleSpeed,
    required this.onScrub,
    this.liveEdgeDeg,
    this.liveVibMg,
    this.liveSpeedKmh,
    this.liveCarvingIdx,
  });

  final double? replayFrac;
  final bool isPlaying;
  final double speedMultiplier;
  final String timeLabel;
  final double? liveEdgeDeg;
  final double? liveVibMg;
  final double? liveSpeedKmh;
  final double? liveCarvingIdx;
  final VoidCallback onTogglePlay;
  final VoidCallback onCycleSpeed;
  final ValueChanged<double> onScrub;

  @override
  Widget build(BuildContext context) {
    final isActive = replayFrac != null;
    final carveTone =
        liveCarvingIdx != null ? carvingToneForIndex(liveCarvingIdx!) : null;
    final carveLabel = switch (carveTone) {
      PillTone.green => 'Carving',
      PillTone.red => 'Dérapé',
      PillTone.amber => 'Mixte',
      _ => null,
    };
    final edgeSide = liveEdgeDeg == null
        ? ''
        : liveEdgeDeg! >= 0
            ? ' D'
            : ' G';
    final edgeColor = liveEdgeDeg == null
        ? CorosColors.titleText
        : liveEdgeDeg! >= 0
            ? CorosColors.orange
            : CorosColors.cyan;

    return CorosCard(
      elevated: true,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              InkWell(
                onTap: onTogglePlay,
                borderRadius: BorderRadius.circular(999),
                child: Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isPlaying
                        ? CorosColors.cyan
                        : CorosColors.cyan.withValues(alpha: 0.16),
                    border: Border.all(
                      color: CorosColors.cyan.withValues(alpha: 0.65),
                    ),
                  ),
                  child: Icon(
                    isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    size: 20,
                    color: isPlaying ? CorosColors.bg : CorosColors.cyan,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              InkWell(
                onTap: onCycleSpeed,
                borderRadius: BorderRadius.circular(999),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: CorosColors.bg.withValues(alpha: 0.7),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: CorosColors.grid),
                  ),
                  child: Text(
                    '${speedMultiplier.round()}x',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: CorosColors.titleText,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 3.5,
                    activeTrackColor: CorosColors.cyan,
                    inactiveTrackColor: CorosColors.grid,
                    thumbColor: Colors.white,
                    overlayColor: CorosColors.cyan.withValues(alpha: 0.2),
                    thumbShape:
                        const RoundSliderThumbShape(enabledThumbRadius: 6.5),
                    overlayShape:
                        const RoundSliderOverlayShape(overlayRadius: 14),
                  ),
                  child: Slider(
                    value: (replayFrac ?? 0.0).clamp(0.0, 1.0),
                    onChanged: onScrub,
                  ),
                ),
              ),
              Text(
                timeLabel,
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: CorosColors.text,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (isActive)
            Wrap(
              spacing: 10,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (liveEdgeDeg != null)
                  _LiveHudChip(
                    label: 'Carre',
                    value: '${liveEdgeDeg!.abs().toStringAsFixed(1)}°$edgeSide',
                    valueColor: edgeColor,
                  ),
                if (liveSpeedKmh != null)
                  _LiveHudChip(
                    label: 'Vitesse',
                    value: '${liveSpeedKmh!.toStringAsFixed(0)} km/h',
                  ),
                if (liveVibMg != null)
                  _LiveHudChip(
                    label: 'Vib.',
                    value: '${liveVibMg!.round()} mg',
                  ),
                if (carveLabel != null && carveTone != null)
                  CorosPill(label: carveLabel, tone: carveTone),
              ],
            )
          else
            const Text(
              'Replay synchro : lancez ▶ ou glissez le curseur / une courbe pour suivre le skieur sur la piste.',
              style: TextStyle(
                fontSize: 11,
                color: CorosColors.muted,
                height: 1.3,
              ),
            ),
        ],
      ),
    );
  }
}

class _LiveHudChip extends StatelessWidget {
  const _LiveHudChip({
    required this.label,
    required this.value,
    this.valueColor = CorosColors.text,
  });

  final String label;
  final String value;
  final Color valueColor;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '$label ',
            style: const TextStyle(fontSize: 11, color: CorosColors.muted),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: valueColor,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      );
}

class _RunCarvingProportionBar extends StatelessWidget {
  const _RunCarvingProportionBar({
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
        height: 8,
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

class _RunStatTile extends StatelessWidget {
  const _RunStatTile({
    required this.value,
    required this.label,
    this.color = CorosColors.text,
  });

  final String value;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: color,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: CorosText.subLabel,
          ),
        ],
      );
}

class _RunHdChartCard extends StatelessWidget {
  const _RunHdChartCard({
    required this.series,
    required this.hint,
    required this.onExpand,
    this.crosshairFrac,
    this.onScrubFrac,
    this.showCarvingLegend = false,
  });

  final ChartSeriesData series;
  final String hint;
  final VoidCallback onExpand;
  final double? crosshairFrac;
  final ValueChanged<double>? onScrubFrac;
  final bool showCarvingLegend;

  void _handleScrub(double localX, double width) {
    final cb = onScrubFrac;
    if (cb == null || width <= 60) {
      return;
    }
    const padL = 44.0;
    const padR = 12.0;
    final pw = math.max(1.0, width - padL - padR);
    final frac = ((localX - padL) / pw).clamp(0.0, 1.0);
    cb(frac);
  }

  @override
  Widget build(BuildContext context) => CorosCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              onTap: onExpand,
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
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
                              const SizedBox(width: 6),
                              const CorosPill(
                                label: 'HD',
                                tone: PillTone.info,
                              ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(series.statsLabel, style: CorosText.subLabel),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: CorosColors.bg.withValues(alpha: 0.55),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: CorosColors.grid),
                      ),
                      child: const Icon(
                        Icons.open_in_full_rounded,
                        size: 14,
                        color: CorosColors.sky,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              hint,
              style: const TextStyle(
                fontSize: 11,
                color: CorosColors.muted,
                height: 1.3,
              ),
            ),
            if (showCarvingLegend) ...[
              const SizedBox(height: 6),
              const Wrap(
                spacing: 10,
                children: [
                  _MiniDotLegend(
                    color: CorosColors.pillGreenText,
                    label: 'Carving',
                  ),
                  _MiniDotLegend(
                    color: CorosColors.pillAmberText,
                    label: 'Mixte',
                  ),
                  _MiniDotLegend(
                    color: Color(0xFFF87171),
                    label: 'Dérapé',
                  ),
                ],
              ),
            ],
            const SizedBox(height: 8),
            LayoutBuilder(
              builder: (_, constraints) => GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (d) =>
                    _handleScrub(d.localPosition.dx, constraints.maxWidth),
                onHorizontalDragDown: (d) =>
                    _handleScrub(d.localPosition.dx, constraints.maxWidth),
                onHorizontalDragUpdate: (d) =>
                    _handleScrub(d.localPosition.dx, constraints.maxWidth),
                child: CorosLineChart(
                  series: series,
                  height: 185,
                  crosshairFrac: crosshairFrac,
                ),
              ),
            ),
          ],
        ),
      );
}

class _MiniDotLegend extends StatelessWidget {
  const _MiniDotLegend({required this.color, required this.label});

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
            style: const TextStyle(fontSize: 10.5, color: CorosColors.muted),
          ),
        ],
      );
}

class _RunTurnRow extends StatelessWidget {
  const _RunTurnRow({
    required this.turn,
    required this.timeLabel,
    required this.onTap,
  });

  final TurnMetrics turn;
  final String timeLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final carvePct = (turn.carvingIndex * 100).round();
    final tone = carvingToneForIndex(turn.carvingIndex);
    final arrow = turn.direction == 'right' ? '→' : '←';
    final angleColor = tone == PillTone.green
        ? CorosColors.sky
        : tone == PillTone.amber
            ? CorosColors.titleText
            : CorosColors.muted;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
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
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            color: CorosColors.titleText,
                          ),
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
                  const SizedBox(height: 3),
                  Text(
                    '${turn.durationS.toStringAsFixed(2)} s · '
                    '${turn.meanLoadG.toStringAsFixed(2)} g · '
                    '${(turn.meanVibRmsG * 1000).round()} mg',
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: CorosColors.muted,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(
              width: 68,
              child: Center(
                child: CorosPill(
                  label: '$carvePct%',
                  tone: tone,
                  minWidth: 50,
                ),
              ),
            ),
            SizedBox(
              width: 58,
              child: Text(
                '${turn.maxEdgeAngleDeg.toStringAsFixed(1)}°',
                textAlign: TextAlign.right,
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: angleColor,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
            const SizedBox(width: 2),
            const Icon(Icons.chevron_right, size: 16, color: CorosColors.muted),
          ],
        ),
      ),
    );
  }
}
