import 'package:flutter_map/flutter_map.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slope_mobile/core/dsp/analysis_engine.dart';
import 'package:slope_mobile/theme/coros_theme.dart';
import 'package:slope_mobile/ui/widgets/ski_trail_map.dart';

/// Interactive fullscreen OpenSnowMap ski trail map with pan/zoom/rotate,
/// layer style switcher (`Pistes Dark` / `Neige & Relief`), pistes toggle,
/// and per-run camera focus with live descent KPI readout.
class FullscreenMapScreen extends StatefulWidget {
  const FullscreenMapScreen({
    required this.geoData,
    required this.title,
    this.initialStyle = SkiMapStyle.darkPistes,
    this.initialRunIndex,
    super.key,
  });

  final GeoMapData geoData;
  final String title;
  final SkiMapStyle initialStyle;
  final int? initialRunIndex;

  @override
  State<FullscreenMapScreen> createState() => _FullscreenMapScreenState();
}

class _FullscreenMapScreenState extends State<FullscreenMapScreen> {
  final MapController _mapController = MapController();
  late final TileProvider _tileProvider;
  late SkiMapStyle _style;
  bool _showPistes = true;
  int? _selectedRunIndex;
  double _currentZoom = 13.5;

  @override
  void initState() {
    super.initState();
    _tileProvider = SkiMapTiles.createSafeTileProvider();
    _style = widget.initialStyle == SkiMapStyle.radarEnu
        ? SkiMapStyle.darkPistes
        : widget.initialStyle;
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
    setState(() => _selectedRunIndex = null);
    _mapController.fitCamera(
      CameraFit.bounds(
        bounds: boundsForGeoMap(widget.geoData),
        padding: const EdgeInsets.fromLTRB(36, 96, 36, 150),
        maxZoom: 16.5,
      ),
    );
  }

  void _focusRun(GeoRunTrack run) {
    setState(() => _selectedRunIndex = run.index);
    _mapController.fitCamera(
      CameraFit.bounds(
        bounds: boundsForGeoRun(run),
        padding: const EdgeInsets.fromLTRB(44, 104, 44, 170),
        maxZoom: 17.0,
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
                  padding: const EdgeInsets.fromLTRB(36, 96, 36, 150),
                  maxZoom: 16.5,
                ),
                minZoom: 5,
                maxZoom: 18.5,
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
                  selectedRunIndex: _selectedRunIndex,
                  isLightBase: isLight,
                  clusterRadiusMeters: _selectedRunIndex != null
                      ? 0.0
                      : _currentZoom < 13.5
                          ? 140.0
                          : _currentZoom < 15.0
                              ? 65.0
                              : _currentZoom < 16.2
                                  ? 25.0
                                  : 0.0,
                ),
              ],
            ),
          ),

          // Top floating style switcher + piste difficulty legend
          Positioned(
            top: 12,
            left: 14,
            right: 14,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    _StyleTogglePill(
                      label: 'Pistes Dark',
                      selected: _style == SkiMapStyle.darkPistes,
                      onTap: () =>
                          setState(() => _style = SkiMapStyle.darkPistes),
                    ),
                    _StyleTogglePill(
                      label: 'Topo Neige',
                      selected: _style == SkiMapStyle.snowRelief,
                      onTap: () =>
                          setState(() => _style = SkiMapStyle.snowRelief),
                    ),
                    _StyleTogglePill(
                      label: 'Satellite',
                      selected: _style == SkiMapStyle.satellite,
                      onTap: () =>
                          setState(() => _style = SkiMapStyle.satellite),
                    ),
                  ],
                ),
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

          // Bottom floating Run Selector + Selected Run KPI Card + Attribution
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
                  if (selected != null && selected.distanceM > 0) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xEB161B26),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: CorosColors.gpsFluo.withValues(alpha: 0.45),
                        ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: _RunKpi(
                              value:
                                  '${(selected.distanceM / 1000.0).toStringAsFixed(2)} km',
                              label: 'Run #${selected.index}',
                            ),
                          ),
                          Expanded(
                            child: _RunKpi(
                              value: '${selected.verticalDropM.round()} m',
                              label: 'D-',
                            ),
                          ),
                          Expanded(
                            child: _RunKpi(
                              value:
                                  '${selected.maxSpeedKmh.toStringAsFixed(1)} km/h',
                              label: 'Vmax',
                              color: CorosColors.neonGreen,
                            ),
                          ),
                          Expanded(
                            child: _RunKpi(
                              value:
                                  '${selected.meanSlopeDeg.toStringAsFixed(1)}°',
                              label: 'Pente',
                              color: CorosColors.sky,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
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
                              label: r.maxSpeedKmh > 0
                                  ? 'Run #${r.index} · ${r.maxSpeedKmh.round()} km/h'
                                  : 'Run #${r.index}',
                              selected: _selectedRunIndex == r.index,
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
            color: selected ? const Color(0xF01B2916) : const Color(0xE8161B26),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: selected ? CorosColors.gpsFluo : CorosColors.grid,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: selected ? CorosColors.gpsFluo : CorosColors.text,
            ),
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
