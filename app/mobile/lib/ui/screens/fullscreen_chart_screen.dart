import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:slope_mobile/core/dsp/analysis_engine.dart';
import 'package:slope_mobile/theme/coros_theme.dart';
import 'package:slope_mobile/ui/widgets/coros_charts.dart';

/// Fullscreen interactive telemetry chart supporting:
/// - Touch scrubbing with live crosshair HUD readout
/// - Horizontal zoom (+/-, Reset, and pan slider)
/// - Multi-axis comparison by overlaying any second metric from the session
class FullscreenChartScreen extends StatefulWidget {
  const FullscreenChartScreen({
    required this.allSeries,
    this.initialPrimaryIndex = 0,
    this.initialOverlayIndex,
    this.initialFocusStartX,
    this.initialFocusEndX,
    this.subtitle,
    super.key,
  });

  final List<ChartSeriesData> allSeries;
  final int initialPrimaryIndex;
  final int? initialOverlayIndex;
  final double? initialFocusStartX;
  final double? initialFocusEndX;
  final String? subtitle;

  @override
  State<FullscreenChartScreen> createState() => _FullscreenChartScreenState();
}

class _FullscreenChartScreenState extends State<FullscreenChartScreen> {
  late int _primaryIndex;
  int? _overlayIndex;
  double _viewStart = 0.0;
  double _viewEnd = 1.0;
  double? _crosshairFrac;
  double _baseStart = 0.0;
  double _baseEnd = 1.0;

  ChartSeriesData get _primary => widget.allSeries[_primaryIndex];
  ChartSeriesData? get _overlay =>
      _overlayIndex != null ? widget.allSeries[_overlayIndex!] : null;

  @override
  void initState() {
    super.initState();
    _primaryIndex = widget.initialPrimaryIndex.clamp(
      0,
      math.max(0, widget.allSeries.length - 1),
    );
    if (widget.initialOverlayIndex != null &&
        widget.initialOverlayIndex != _primaryIndex &&
        widget.initialOverlayIndex! < widget.allSeries.length) {
      _overlayIndex = widget.initialOverlayIndex;
    }

    // Apply optional initial focus window (e.g. when tapping a specific ski turn).
    if (widget.initialFocusStartX != null &&
        widget.initialFocusEndX != null &&
        _primary.xs.length >= 2) {
      final fullMin = _primary.xs.reduce(math.min);
      final fullMax = _primary.xs.reduce(math.max);
      final span = math.max(fullMax - fullMin, 1e-6);
      final s =
          ((widget.initialFocusStartX! - fullMin) / span).clamp(0.0, 0.98);
      final e = ((widget.initialFocusEndX! - fullMin) / span).clamp(
        s + 0.015,
        1.0,
      );
      _viewStart = s;
      _viewEnd = e;
      _crosshairFrac = 0.5;
    }
  }

  (double xMin, double xMax) _visibleXRange() {
    if (_primary.xs.isEmpty) {
      return (0.0, 1.0);
    }
    final fullMin = _primary.xs.reduce(math.min);
    final fullMax = _primary.xs.reduce(math.max);
    final span = math.max(fullMax - fullMin, 1e-6);
    return (fullMin + _viewStart * span, fullMin + _viewEnd * span);
  }

  void _zoomBy(double factor) {
    final center = 0.5 * (_viewStart + _viewEnd);
    final currentSpan = _viewEnd - _viewStart;
    final nextSpan = (currentSpan / factor).clamp(0.015, 1.0);
    var s = center - 0.5 * nextSpan;
    var e = center + 0.5 * nextSpan;
    if (s < 0.0) {
      e -= s;
      s = 0.0;
    }
    if (e > 1.0) {
      s -= e - 1.0;
      e = 1.0;
    }
    setState(() {
      _viewStart = s.clamp(0.0, 0.985);
      _viewEnd = e.clamp(_viewStart + 0.015, 1.0);
    });
  }

  void _resetZoom() {
    setState(() {
      _viewStart = 0.0;
      _viewEnd = 1.0;
      _crosshairFrac = null;
    });
  }

  void _panBy(double deltaFrac) {
    final span = _viewEnd - _viewStart;
    if (span >= 0.999) {
      return;
    }
    var s = _viewStart + deltaFrac;
    if (s < 0.0) {
      s = 0.0;
    }
    if (s + span > 1.0) {
      s = 1.0 - span;
    }
    setState(() {
      _viewStart = s;
      _viewEnd = s + span;
    });
  }

  @override
  Widget build(BuildContext context) {
    final (xMin, xMax) = _visibleXRange();
    final cf = _crosshairFrac ?? 0.5;
    final xSample = xMin + cf * (xMax - xMin);
    final pVal = sampleSeriesAtX(_primary, xSample);
    final oVal = _overlay != null ? sampleSeriesAtX(_overlay!, xSample) : null;
    final zoomPct = (1.0 / math.max(_viewEnd - _viewStart, 0.01));

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _primary.title,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              overflow: TextOverflow.ellipsis,
            ),
            if (widget.subtitle != null)
              Text(widget.subtitle!, style: CorosText.subLabel),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.zoom_out, size: 20),
            tooltip: 'Dézoomer',
            onPressed:
                (_viewEnd - _viewStart) >= 0.99 ? null : () => _zoomBy(0.6),
          ),
          IconButton(
            icon: const Icon(Icons.zoom_in, size: 20),
            tooltip: 'Zoomer',
            onPressed: () => _zoomBy(1.7),
          ),
          TextButton(
            onPressed: _resetZoom,
            child: Text(
              '${zoomPct.toStringAsFixed(1)}x',
              style: const TextStyle(
                color: CorosColors.sky,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 1. Live Crosshair Readout HUD
              CorosCard(
                elevated: true,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _crosshairFrac != null ? 'Curseur' : 'Milieu',
                            style: CorosText.subLabel,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            formatChartXLabel(
                              xSample,
                              xUnit: _primary.xUnit,
                              visibleSpan: math.max(xMax - xMin, 1e-3),
                              xOriginLocal: _primary.xOriginLocal,
                            ),
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _HudValueBadge(
                        label: _shortLabel(_primary.title),
                        value: '${pVal.toStringAsFixed(1)} ${_primary.yUnit}',
                        color: Color(_primary.colorHex),
                      ),
                    ),
                    if (_overlay != null && oVal != null) ...[
                      const SizedBox(width: 8),
                      Expanded(
                        child: _HudValueBadge(
                          label: _shortLabel(_overlay!.title),
                          value:
                              '${oVal.toStringAsFixed(1)} ${_overlay!.yUnit}',
                          color: Color(_overlay!.colorHex),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // 2. Interactive Chart Surface (Touch Scrubbing + Pinch Zoom)
              Expanded(
                child: CorosCard(
                  padding: const EdgeInsets.fromLTRB(8, 14, 8, 10),
                  child: LayoutBuilder(
                    builder: (ctx, constraints) {
                      const padL = 42.0;
                      final padR = _overlay != null ? 42.0 : 12.0;
                      final plotW = math.max(
                        1.0,
                        constraints.maxWidth - padL - padR,
                      );

                      void updateCrosshair(Offset localPos) {
                        final frac = ((localPos.dx - padL) / plotW).clamp(
                          0.0,
                          1.0,
                        );
                        setState(() => _crosshairFrac = frac);
                      }

                      return GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTapDown: (d) => updateCrosshair(d.localPosition),
                        onScaleStart: (_) {
                          _baseStart = _viewStart;
                          _baseEnd = _viewEnd;
                        },
                        onScaleUpdate: (d) {
                          if ((d.scale - 1.0).abs() > 0.03) {
                            final baseSpan = _baseEnd - _baseStart;
                            final center = 0.5 * (_baseStart + _baseEnd);
                            final nextSpan = (baseSpan / d.scale).clamp(
                              0.015,
                              1.0,
                            );
                            final s = (center - 0.5 * nextSpan).clamp(
                              0.0,
                              1.0 - nextSpan,
                            );
                            setState(() {
                              _viewStart = s;
                              _viewEnd = s + nextSpan;
                            });
                          } else {
                            updateCrosshair(d.localFocalPoint);
                          }
                        },
                        child: CorosLineChart(
                          series: _primary,
                          overlaySeries: _overlay,
                          height: constraints.maxHeight,
                          viewStartFrac: _viewStart,
                          viewEndFrac: _viewEnd,
                          crosshairFrac: _crosshairFrac,
                        ),
                      );
                    },
                  ),
                ),
              ),

              // 3. Pan Scrollbar when zoomed
              if ((_viewEnd - _viewStart) < 0.99) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.chevron_left),
                      onPressed: () => _panBy(-0.15 * (_viewEnd - _viewStart)),
                    ),
                    Expanded(
                      child: Slider(
                        value: _viewStart /
                            math.max(1e-6, 1.0 - (_viewEnd - _viewStart)),
                        activeColor: CorosColors.sky,
                        inactiveColor: CorosColors.grid,
                        onChanged: (v) {
                          final span = _viewEnd - _viewStart;
                          setState(() {
                            _viewStart = v * (1.0 - span);
                            _viewEnd = _viewStart + span;
                          });
                        },
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.chevron_right),
                      onPressed: () => _panBy(0.15 * (_viewEnd - _viewStart)),
                    ),
                  ],
                ),
              ] else
                const Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: Text(
                    'Glisse ton doigt sur le graphe pour inspecter · Pince ou utilise + / − pour zoomer',
                    textAlign: TextAlign.center,
                    style: CorosText.subLabel,
                  ),
                ),

              // 4. Overlay Comparison Selector
              if (widget.allSeries.length > 1) ...[
                const SizedBox(height: 12),
                const Text(
                  'Superposer une 2ᵉ donnée pour comparer :',
                  style: CorosText.subLabel,
                ),
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _OverlayChip(
                        label: 'Aucune',
                        color: CorosColors.muted,
                        selected: _overlayIndex == null,
                        onTap: () => setState(() => _overlayIndex = null),
                      ),
                      for (var i = 0; i < widget.allSeries.length; i++)
                        if (i != _primaryIndex) ...[
                          const SizedBox(width: 8),
                          _OverlayChip(
                            label: _shortLabel(widget.allSeries[i].title),
                            color: Color(widget.allSeries[i].colorHex),
                            selected: _overlayIndex == i,
                            onTap: () => setState(() {
                              _overlayIndex = _overlayIndex == i ? null : i;
                            }),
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
    );
  }

  String _shortLabel(String raw) {
    final lower = raw.toLowerCase();
    if (lower.contains('carre')) {
      return 'Carre 3D';
    }
    if (lower.contains('vibration')) {
      return 'Vibration';
    }
    if (lower.contains('charge')) {
      return 'Charge G';
    }
    if (lower.contains('vitesse de roulis') || lower.contains('gyro')) {
      return 'Gyro X';
    }
    if (lower.contains('vitesse')) {
      return 'Vitesse';
    }
    if (lower.contains('altitude')) {
      return 'Altitude';
    }
    if (lower.contains('cardiaque')) {
      return 'FC (bpm)';
    }
    final idx = raw.indexOf('(');
    return idx > 0 ? raw.substring(0, idx).trim() : raw;
  }
}

class _HudValueBadge extends StatelessWidget {
  const _HudValueBadge({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            label,
            style: TextStyle(fontSize: 11, color: color),
            overflow: TextOverflow.ellipsis,
            maxLines: 1,
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: color,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
            overflow: TextOverflow.ellipsis,
            maxLines: 1,
          ),
        ],
      );
}

class _OverlayChip extends StatelessWidget {
  const _OverlayChip({
    required this.label,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: selected ? color.withValues(alpha: 0.22) : CorosColors.card,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: selected ? color : CorosColors.grid,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: selected ? CorosColors.text : CorosColors.muted,
                ),
              ),
            ],
          ),
        ),
      );
}
