import 'package:flutter_map/flutter_map.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slope_mobile/core/dsp/analysis_engine.dart';
import 'package:slope_mobile/theme/coros_theme.dart';
import 'package:slope_mobile/ui/widgets/coros_charts.dart';
import 'package:slope_mobile/ui/widgets/ski_trail_map.dart';

/// Interactive fullscreen OpenSnowMap ski trail map with pan/zoom/rotate,
/// layer style switcher (`Pistes Dark` / `Topo Neige` / `Satellite`),
/// technique color modes (`Carving` / `Carre` / `Vitesse`), clickable turn &
/// jump/fall pins, and per-run camera focus with live descent KPI readout.
class FullscreenMapScreen extends StatefulWidget {
  const FullscreenMapScreen({
    required this.geoData,
    required this.title,
    this.initialStyle = SkiMapStyle.darkPistes,
    this.initialColorMode,
    this.initialRunIndex,
    this.onInspectTurn,
    super.key,
  });

  final GeoMapData geoData;
  final String title;
  final SkiMapStyle initialStyle;
  final TrackColorMode? initialColorMode;
  final int? initialRunIndex;
  final void Function(GeoTurnPin pin)? onInspectTurn;

  @override
  State<FullscreenMapScreen> createState() => _FullscreenMapScreenState();
}

class _FullscreenMapScreenState extends State<FullscreenMapScreen> {
  final MapController _mapController = MapController();
  late final TileProvider _tileProvider;
  late SkiMapStyle _style;
  late TrackColorMode _colorMode;
  bool _showPistes = true;
  int? _selectedRunIndex;
  GeoTurnPin? _selectedTurnPin;
  GeoEventPin? _selectedEventPin;
  double _currentZoom = 13.5;

  @override
  void initState() {
    super.initState();
    _tileProvider = SkiMapTiles.createSafeTileProvider();
    _style = widget.initialStyle == SkiMapStyle.radarEnu
        ? SkiMapStyle.darkPistes
        : widget.initialStyle;
    _colorMode = widget.initialColorMode ??
        (widget.geoData.hasTechniqueOverlay
            ? TrackColorMode.carving
            : TrackColorMode.speed);
    _selectedRunIndex = widget.initialRunIndex;
  }

  GeoRunTrack? get _selectedRun {
    if (_selectedRunIndex == null) {
      return null;
    }
    for (final r in widget.geoData.runs) {
      if (r.index == _selectedRunIndex) {
        return r;
      }
    }
    return null;
  }

  void _fitAll() {
    setState(() {
      _selectedRunIndex = null;
      _selectedTurnPin = null;
      _selectedEventPin = null;
    });
    _mapController.fitCamera(
      CameraFit.bounds(
        bounds: boundsForGeoMap(widget.geoData),
        padding: const EdgeInsets.fromLTRB(36, 118, 36, 170),
        maxZoom: 16.5,
      ),
    );
  }

  void _focusRun(GeoRunTrack run) {
    setState(() {
      _selectedRunIndex = run.index;
      _selectedTurnPin = null;
      _selectedEventPin = null;
    });
    _mapController.fitCamera(
      CameraFit.bounds(
        bounds: boundsForGeoRun(run),
        padding: const EdgeInsets.fromLTRB(44, 118, 44, 195),
        maxZoom: 17.5,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isLight = _style == SkiMapStyle.snowRelief;
    final selected = _selectedRun;
    final initialBounds = selected != null
        ? boundsForGeoRun(selected)
        : boundsForGeoMap(widget.geoData);
    final hasTech = widget.geoData.hasTechniqueOverlay;
    final effectiveColorMode = (!hasTech &&
            (_colorMode == TrackColorMode.carving ||
                _colorMode == TrackColorMode.edgeAngle))
        ? TrackColorMode.speed
        : _colorMode;
    final colorLegend = legendItemsForColorMode(effectiveColorMode);
    final showTurnPins =
        hasTech && (_selectedRunIndex != null || _currentZoom >= 15.2);

    return Scaffold(
      appBar: AppBar(
        centerTitle: false,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.title,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              '${widget.geoData.titlePill} · ${widget.geoData.altPill}',
              style: CorosText.subLabel,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: Icon(
              _showPistes ? Icons.downhill_skiing : Icons.layers_clear_outlined,
              size: 20,
              color: _showPistes ? CorosColors.gpsFluo : CorosColors.muted,
            ),
            tooltip: _showPistes ? 'Masquer les pistes' : 'Afficher les pistes',
            onPressed: () => setState(() => _showPistes = !_showPistes),
          ),
          IconButton(
            icon: const Icon(Icons.my_location, size: 20),
            tooltip: 'Recentrer toute la sortie',
            onPressed: _fitAll,
          ),
        ],
      ),
      body: Stack(
        children: [
          Positioned.fill(
            child: FlutterMap(
              mapController: _mapController,
              options: MapOptions(
                backgroundColor:
                    isLight ? const Color(0xFFE2E8F0) : CorosColors.bg,
                initialCameraFit: CameraFit.bounds(
                  bounds: initialBounds,
                  padding: const EdgeInsets.fromLTRB(36, 118, 36, 170),
                  maxZoom: 16.5,
                ),
                minZoom: 5,
                maxZoom: 18.5,
                onTap: (_, __) {
                  if (_selectedTurnPin != null || _selectedEventPin != null) {
                    setState(() {
                      _selectedTurnPin = null;
                      _selectedEventPin = null;
                    });
                  }
                },
                onPositionChanged: (camera, _) {
                  if ((camera.zoom - _currentZoom).abs() >= 0.4) {
                    setState(() => _currentZoom = camera.zoom);
                  }
                },
              ),
              children: [
                ...buildSkiTileLayers(
                  style: _style,
                  tileProvider: _tileProvider,
                  showPistesOverlay: _showPistes,
                ),
                ...buildSkiTrackLayers(
                  geoData: widget.geoData,
                  colorMode: effectiveColorMode,
                  selectedRunIndex: _selectedRunIndex,
                  isLightBase: isLight,
                  clusterRadiusMeters: _selectedRunIndex != null
                      ? 0.0
                      : _currentZoom < 13.5
                          ? 185.0
                          : _currentZoom < 15.0
                              ? 85.0
                              : _currentZoom < 16.2
                                  ? 30.0
                                  : 0.0,
                  showTurnPins: showTurnPins,
                  selectedTurnIndex: _selectedTurnPin?.turnIndex,
                  onTapTurnPin: (pin) => setState(() {
                    _selectedTurnPin = pin;
                    _selectedEventPin = null;
                  }),
                  onTapEventPin: (ev) => setState(() {
                    _selectedEventPin = ev;
                    _selectedTurnPin = null;
                  }),
                ),
              ],
            ),
          ),

          // Top floating style switcher + color mode selector + piste difficulty legend
          Positioned(
            top: 12,
            left: 14,
            right: 14,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _StyleTogglePill(
                        label: 'Pistes Dark',
                        selected: _style == SkiMapStyle.darkPistes,
                        onTap: () =>
                            setState(() => _style = SkiMapStyle.darkPistes),
                      ),
                      const SizedBox(width: 6),
                      _StyleTogglePill(
                        label: 'Topo Neige',
                        selected: _style == SkiMapStyle.snowRelief,
                        onTap: () =>
                            setState(() => _style = SkiMapStyle.snowRelief),
                      ),
                      const SizedBox(width: 6),
                      _StyleTogglePill(
                        label: 'Satellite',
                        selected: _style == SkiMapStyle.satellite,
                        onTap: () =>
                            setState(() => _style = SkiMapStyle.satellite),
                      ),
                    ],
                  ),
                ),
                if (hasTech) ...[
                  const SizedBox(height: 8),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final mode in TrackColorMode.values) ...[
                          if (mode != TrackColorMode.values.first)
                            const SizedBox(width: 6),
                          _ColorModePill(
                            label: mode.label,
                            selected: effectiveColorMode == mode,
                            onTap: () => setState(() => _colorMode = mode),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
                if (_showPistes) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xDD0D111A),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.12),
                      ),
                    ),
                    child: const Wrap(
                      spacing: 10,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        _LegendDot(color: Color(0xFF22C55E), label: 'Verte'),
                        _LegendDot(color: Color(0xFF3B82F6), label: 'Bleue'),
                        _LegendDot(color: Color(0xFFEF4444), label: 'Rouge'),
                        _LegendDot(color: Color(0xFF94A3B8), label: 'Noire'),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),

          // Bottom floating Inspector (Turn / Event / Run KPI) + Color Legend + Run Selector
          Positioned(
            left: 14,
            right: 14,
            bottom: 16,
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_selectedTurnPin != null) ...[
                    _TurnPinInspectorCard(
                      pin: _selectedTurnPin!,
                      onClose: () => setState(() => _selectedTurnPin = null),
                      onInspect: widget.onInspectTurn != null
                          ? () => widget.onInspectTurn!(_selectedTurnPin!)
                          : null,
                    ),
                    const SizedBox(height: 8),
                  ] else if (_selectedEventPin != null) ...[
                    _EventPinInspectorCard(
                      event: _selectedEventPin!,
                      onClose: () => setState(() => _selectedEventPin = null),
                    ),
                    const SizedBox(height: 8),
                  ] else if (selected != null &&
                      (selected.distanceM > 0 || selected.hasImuData)) ...[
                    _SelectedRunHudCard(run: selected),
                    const SizedBox(height: 8),
                  ],

                  // Active track color legend (Carving/Skidding, Edge, or Speed)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xE00D111A),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.14),
                        ),
                      ),
                      child: Wrap(
                        spacing: 10,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            '${effectiveColorMode.label} :',
                            style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: CorosColors.muted,
                            ),
                          ),
                          for (final item in colorLegend)
                            _LegendDot(color: item.$1, label: item.$2),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),

                  if (widget.geoData.runs.length > 1) ...[
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          _RunChip(
                            label: 'Toutes (${widget.geoData.runs.length})',
                            selected: _selectedRunIndex == null,
                            onTap: _fitAll,
                          ),
                          for (final r in widget.geoData.runs) ...[
                            const SizedBox(width: 8),
                            _RunChip(
                              label: r.slopeScore != null
                                  ? 'Run #${r.index} · ${r.slopeScore!.round()}/100'
                                  : r.maxSpeedKmh > 0
                                      ? 'Run #${r.index} · ${r.maxSpeedKmh.round()} km/h'
                                      : 'Run #${r.index}',
                              selected: _selectedRunIndex == r.index,
                              accentDot: r.hasImuData
                                  ? trackColorForCarving(
                                      r.meanCarvingPct != null
                                          ? r.meanCarvingPct! / 100.0
                                          : null,
                                    )
                                  : null,
                              onTap: () => _focusRun(r),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),
                  ],
                  const Align(
                    alignment: Alignment.centerRight,
                    child: Text(
                      '© OpenStreetMap contributors · OpenSnowMap (CC-BY-SA)',
                      style: TextStyle(
                        fontSize: 9.5,
                        color: CorosColors.muted,
                        backgroundColor: Color(0xCC0D111A),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ColorModePill extends StatelessWidget {
  const _ColorModePill({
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
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          decoration: BoxDecoration(
            color: selected ? const Color(0xF0133A2E) : const Color(0xDD161B26),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: selected ? CorosColors.pillGreenText : CorosColors.grid,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: selected ? CorosColors.pillGreenText : CorosColors.muted,
            ),
          ),
        ),
      );
}

class _SelectedRunHudCard extends StatelessWidget {
  const _SelectedRunHudCard({required this.run});

  final GeoRunTrack run;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: const Color(0xF0161B26),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: (run.hasImuData
                    ? CorosColors.pillGreenText
                    : CorosColors.gpsFluo)
                .withValues(alpha: 0.45),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                if (run.slopeScore != null)
                  Expanded(
                    child: _RunKpi(
                      value: '${run.slopeScore!.round()}/100',
                      label: 'Score #${run.index}',
                      color: CorosColors.sky,
                    ),
                  )
                else
                  Expanded(
                    child: _RunKpi(
                      value:
                          '${(run.distanceM / 1000.0).toStringAsFixed(2)} km',
                      label: 'Run #${run.index}',
                    ),
                  ),
                if (run.meanCarvingPct != null)
                  Expanded(
                    child: _RunKpi(
                      value: '${run.meanCarvingPct!.round()}%',
                      label: 'Carving',
                      color: trackColorForCarving(run.meanCarvingPct! / 100.0),
                    ),
                  )
                else
                  Expanded(
                    child: _RunKpi(
                      value: '${run.verticalDropM.round()} m',
                      label: 'D-',
                    ),
                  ),
                Expanded(
                  child: _RunKpi(
                    value: run.meanEdgeDeg != null
                        ? '${run.meanEdgeDeg!.toStringAsFixed(1)}°'
                        : '${run.maxSpeedKmh.toStringAsFixed(1)} km/h',
                    label: run.meanEdgeDeg != null ? 'Carre moy' : 'Vmax',
                    color: run.meanEdgeDeg != null
                        ? CorosColors.titleText
                        : CorosColors.neonGreen,
                  ),
                ),
                Expanded(
                  child: _RunKpi(
                    value: '${run.meanSlopeDeg.toStringAsFixed(1)}°',
                    label: 'Pente',
                    color: CorosColors.sky,
                  ),
                ),
              ],
            ),
            if (run.turnsCount > 0) ...[
              const SizedBox(height: 8),
              _RunCarvingBar(
                carvedFrac: run.carvedFrac,
                mixedFrac: run.mixedFrac,
                skiddedFrac: run.skiddedFrac,
              ),
            ],
          ],
        ),
      );
}

class _RunCarvingBar extends StatelessWidget {
  const _RunCarvingBar({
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
        height: 6,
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

class _TurnPinInspectorCard extends StatelessWidget {
  const _TurnPinInspectorCard({
    required this.pin,
    required this.onClose,
    this.onInspect,
  });

  final GeoTurnPin pin;
  final VoidCallback onClose;
  final VoidCallback? onInspect;

  @override
  Widget build(BuildContext context) {
    final tone = carvingToneForIndex(pin.carvingIndex);
    final pct = (pin.carvingIndex * 100).round();
    final verdict = switch (tone) {
      PillTone.green => 'Carving pur',
      PillTone.red => 'Dérapé',
      _ => 'Mixte',
    };
    final arrow = pin.direction == 'right' ? '→' : '←';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xF5161B26),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: trackColorForCarving(pin.carvingIndex).withValues(alpha: 0.65),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Text(
                      'Virage #${pin.turnIndex} · $arrow ${pin.sideFr}',
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: CorosColors.text,
                      ),
                    ),
                    const SizedBox(width: 8),
                    CorosPill(label: '$pct% $verdict', tone: tone),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'Angle de carre max : ${pin.maxEdgeAngleDeg.toStringAsFixed(1)}°',
                  style: CorosText.subLabel,
                ),
              ],
            ),
          ),
          if (onInspect != null) ...[
            TextButton(
              onPressed: onInspect,
              child: const Text(
                'Courbe',
                style: TextStyle(
                  color: CorosColors.sky,
                  fontWeight: FontWeight.w700,
                  fontSize: 12.5,
                ),
              ),
            ),
          ],
          IconButton(
            icon: const Icon(Icons.close, size: 17, color: CorosColors.muted),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            onPressed: onClose,
          ),
        ],
      ),
    );
  }
}

class _EventPinInspectorCard extends StatelessWidget {
  const _EventPinInspectorCard({
    required this.event,
    required this.onClose,
  });

  final GeoEventPin event;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final isFall = event.kind == GeoEventKind.fall;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xF5161B26),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: (isFall ? CorosColors.corosRed : CorosColors.sky)
              .withValues(alpha: 0.65),
        ),
      ),
      child: Row(
        children: [
          Icon(
            isFall ? Icons.warning_amber_rounded : Icons.bolt_rounded,
            size: 18,
            color: isFall ? CorosColors.pillRedText : CorosColors.sky,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  event.label,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: CorosColors.text,
                  ),
                ),
                const SizedBox(height: 2),
                Text(event.detail, style: CorosText.subLabel),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close, size: 17, color: CorosColors.muted),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            onPressed: onClose,
          ),
        ],
      ),
    );
  }
}

class _StyleTogglePill extends StatelessWidget {
  const _StyleTogglePill({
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
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: selected ? const Color(0xF0143044) : const Color(0xDD161B26),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: selected ? CorosColors.sky : CorosColors.grid,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: selected ? CorosColors.sky : CorosColors.muted,
            ),
          ),
        ),
      );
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
          const SizedBox(width: 4),
          Text(
            label,
            style:
                const TextStyle(fontSize: 10.5, color: CorosColors.titleText),
          ),
        ],
      );
}

class _RunChip extends StatelessWidget {
  const _RunChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.accentDot,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Color? accentDot;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: selected ? const Color(0xF01B2916) : const Color(0xE8161B26),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: selected ? CorosColors.gpsFluo : CorosColors.grid,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (accentDot != null) ...[
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: accentDot,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: selected ? CorosColors.gpsFluo : CorosColors.text,
                ),
              ),
            ],
          ),
        ),
      );
}

class _RunKpi extends StatelessWidget {
  const _RunKpi({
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
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: color,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
            overflow: TextOverflow.ellipsis,
          ),
          Text(label,
              style: CorosText.subLabel, overflow: TextOverflow.ellipsis),
        ],
      );
}
