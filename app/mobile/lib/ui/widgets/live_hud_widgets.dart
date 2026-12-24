import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slope_mobile/core/dsp/live_telemetry.dart';
import 'package:slope_mobile/core/models/ski_session.dart';
import 'package:slope_mobile/core/protocol/slope_protocol.dart';
import 'package:slope_mobile/services/slope_controller.dart';
import 'package:slope_mobile/theme/coros_theme.dart';
import 'package:slope_mobile/ui/widgets/coros_charts.dart';
import 'package:slope_mobile/ui/widgets/ski_discipline_icon.dart';
import 'package:slope_mobile/ui/widgets/ski_trail_map.dart';

/// Color helper for semantic live metric tones.
Color liveToneColor(LiveMetricTone tone) => switch (tone) {
      LiveMetricTone.good => CorosColors.neonGreen,
      LiveMetricTone.warn => CorosColors.amber,
      LiveMetricTone.alert => CorosColors.coral,
      LiveMetricTone.neutral => CorosColors.text,
    };

/// Glove-friendly press-and-hold action button with animated progress fill.
/// Prevents accidental taps (e.g. stopping a ski session in a pocket).
class HoldActionButton extends StatefulWidget {
  const HoldActionButton({
    required this.label,
    required this.onConfirmed,
    this.holdDuration = const Duration(milliseconds: 1500),
    this.bgColor = CorosColors.corosRed,
    this.fgColor = Colors.white,
    this.icon = Icons.stop_rounded,
    this.shortTapHint = 'Maintenir pour confirmer',
    super.key,
  });

  final String label;
  final VoidCallback? onConfirmed;
  final Duration holdDuration;
  final Color bgColor;
  final Color fgColor;
  final IconData icon;
  final String shortTapHint;

  @override
  State<HoldActionButton> createState() => _HoldActionButtonState();
}

class _HoldActionButtonState extends State<HoldActionButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim;
  bool _showShortHint = false;
  Timer? _hintTimer;
  bool _triggered = false;

  @override
  void initState() {
    super.initState();
    _anim = AnimationController(vsync: this, duration: widget.holdDuration)
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed && !_triggered) {
          _triggered = true;
          unawaited(HapticFeedback.heavyImpact());
          widget.onConfirmed?.call();
        }
      });
  }

  @override
  void didUpdateWidget(covariant HoldActionButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.holdDuration != widget.holdDuration) {
      _anim.duration = widget.holdDuration;
    }
  }

  @override
  void dispose() {
    _hintTimer?.cancel();
    _anim.dispose();
    super.dispose();
  }

  void _startHold() {
    if (!mounted || widget.onConfirmed == null) {
      return;
    }
    _triggered = false;
    _hintTimer?.cancel();
    setState(() => _showShortHint = false);
    unawaited(HapticFeedback.selectionClick());
    unawaited(_anim.forward(from: 0.0));
  }

  void _cancelHold({required bool showHint}) {
    if (!mounted) {
      return;
    }
    if (_triggered) {
      _anim.value = 0.0;
      _triggered = false;
      return;
    }
    final wasHolding = _anim.value > 0.0 || _anim.isAnimating;
    _anim.stop();
    _anim.value = 0.0;
    if (showHint && wasHolding && mounted) {
      setState(() => _showShortHint = true);
      _hintTimer?.cancel();
      _hintTimer = Timer(const Duration(seconds: 2), () {
        if (mounted) {
          setState(() => _showShortHint = false);
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onConfirmed != null;
    final baseBg =
        enabled ? widget.bgColor.withValues(alpha: 0.24) : CorosColors.buttonBg;
    final fillBg = widget.bgColor;
    final fg = enabled ? widget.fgColor : CorosColors.muted;

    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: enabled ? (_) => _startHold() : null,
      onPointerUp: enabled ? (_) => _cancelHold(showHint: true) : null,
      onPointerCancel: enabled ? (_) => _cancelHold(showHint: false) : null,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Container(
          height: 50,
          decoration: BoxDecoration(
            color: baseBg,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: enabled
                  ? widget.bgColor.withValues(alpha: 0.75)
                  : CorosColors.grid,
              width: 1.2,
            ),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              AnimatedBuilder(
                animation: _anim,
                builder: (ctx, _) => FractionallySizedBox(
                  alignment: Alignment.centerLeft,
                  widthFactor: _anim.value.clamp(0.0, 1.0),
                  child: Container(color: fillBg),
                ),
              ),
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(widget.icon, size: 19, color: fg),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          _showShortHint ? widget.shortTapHint : widget.label,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: fg,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Dedicated high-contrast, glove-friendly recording cockpit shown on the Skier
/// tab whenever `controller.anyRecording` is true.
class LiveRecordingCockpit extends StatefulWidget {
  const LiveRecordingCockpit({
    required this.controller,
    super.key,
  });

  final SlopeController controller;

  @override
  State<LiveRecordingCockpit> createState() => _LiveRecordingCockpitState();
}

class _LiveRecordingCockpitState extends State<LiveRecordingCockpit> {
  // 0 = Télémétrie, 1 = Carte Pistes, 2 = Signal
  int _viewIndex = 0;
  bool _screenLocked = false;

  String _formatElapsed(Duration d) {
    final totalS = math.max(0, d.inSeconds);
    final h = totalS ~/ 3600;
    final m = (totalS % 3600) ~/ 60;
    final s = totalS % 60;
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final discipline = c.selectedDiscipline;
    final layout = c.activeHudLayout;
    final metrics = c.liveMetrics;
    final heroReadings = [
      for (final id in layout.heroSlots) metrics.readMetric(id),
    ];
    final gridReadings = [
      for (final id in layout.gridSlots) metrics.readMetric(id),
    ];

    final snapR = c.sensorDisplayFor(BootSide.right);
    final snapL = c.sensorDisplayFor(BootSide.left);
    final allAutoPaused = c.allAutoPaused;

    return Stack(
      children: [
        ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
          children: [
            // 1. Compact Top Status & Dual-Sensor Header
            _CockpitHeaderCard(
              discipline: discipline,
              elapsedText: _formatElapsed(c.sessionElapsed),
              isAutoPaused: allAutoPaused,
              snapR: snapR,
              snapL: snapL,
              dualSyncMs: c.dualSyncResidualMs,
              dualSyncQuality: c.dualSyncQuality,
              singleRttMs: c.lastSyncRttMs,
              gpsEnabled: c.recordPhoneGps,
              gpsFixCount: c.liveGpsFixes.length,
              sensorPressureHpa: c.liveSensorPressureHpa,
              sensorBaroAltM: c.liveSensorBaroAltM,
              onTapSensors: () => showActiveSensorsSheet(context, c),
              onTapCustomize: () => showHudCustomizerSheet(context, c),
            ),

            // 1b. Auto-reconnect safety banner (if a BLE drop occurred)
            if (c.anyReconnecting) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: CorosColors.pillAmberBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: CorosColors.amber.withValues(alpha: 0.55),
                  ),
                ),
                child: const Row(
                  children: [
                    SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: CorosColors.pillAmberText,
                      ),
                    ),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Reconnexion BLE en cours — la mémoire Flash du capteur '
                        'continue d\'enregistrer sans perte.',
                        style: TextStyle(
                          fontSize: 12,
                          color: CorosColors.pillAmberText,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 10),

            // 2. Glove-friendly View Switcher (Télémétrie / Carte / Signal)
            _CockpitViewSwitcher(
              selectedIndex: _viewIndex,
              onSelected: (idx) => setState(() => _viewIndex = idx),
            ),
            const SizedBox(height: 10),

            // 3. Active View Body
            if (_viewIndex == 0) ...[
              // Hero 2-card zone
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: _LiveHeroMetricCard(
                      reading: heroReadings[0],
                      onLongPress: () => showHudCustomizerSheet(context, c),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _LiveHeroMetricCard(
                      reading: heroReadings[1],
                      onLongPress: () => showHudCustomizerSheet(context, c),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),

              // 2x3 Customizable Grid Card
              CorosCard(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
                child: Column(
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (var i = 0; i < 3; i++)
                          Expanded(
                            child: _LiveGridMetricCell(
                              reading: gridReadings[i],
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    const Divider(height: 1, color: CorosColors.grid),
                    const SizedBox(height: 10),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (var i = 3; i < 6; i++)
                          Expanded(
                            child: _LiveGridMetricCell(
                              reading: gridReadings[i],
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),

              // Audio cue + Pocket Screen Lock bar
              Row(
                children: [
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: CorosColors.card,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: CorosColors.grid),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.volume_up_outlined,
                            size: 15,
                            color: CorosColors.sky,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              c.lastAudioCue ?? 'Coaching audio en attente...',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: c.lastAudioCue != null
                                    ? CorosColors.sky
                                    : CorosColors.muted,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  InkWell(
                    onTap: () => setState(() => _screenLocked = true),
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: CorosColors.buttonBg,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: CorosColors.grid),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.lock_outline,
                            size: 15,
                            color: CorosColors.text,
                          ),
                          SizedBox(width: 5),
                          Text(
                            'Verrou',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: CorosColors.text,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ] else if (_viewIndex == 1) ...[
              LiveSessionMapCard(
                disciplineLabel: discipline.label,
                elapsed: c.sessionElapsed,
                fixes: c.liveGpsFixes,
                gpsEnabled: c.recordPhoneGps,
                speedKmh: c.liveSpeedKmh,
                altitudeM: c.liveAltitudeM,
                verticalDropM: c.liveVerticalDropM,
                distanceKm: c.liveDistanceKm,
                vibMg: c.liveVibMg,
                loadG: c.liveLoadG,
                isAutoPaused: allAutoPaused,
                useOpenSkiMap: c.settings.useOpenSkiMap,
                mapHeight: 310,
                customHudReadings: [
                  heroReadings[0],
                  heroReadings[1],
                  gridReadings[0],
                ],
              ),
            ] else ...[
              _LiveSignalDiagnosticsView(controller: c),
            ],

            const SizedBox(height: 14),

            // 4. Protected Hold-to-Stop Control (1.5 s hold prevents pocket stop)
            HoldActionButton(
              label: 'Maintenir 1,5 s pour arrêter',
              shortTapHint: 'Maintiens appuyé 1,5 s pour arrêter',
              onConfirmed: c.isDumping || c.isOtaUpdating
                  ? null
                  : () => unawaited(c.stopRecordingSession()),
            ),
          ],
        ),

        // 5. Pocket / Gloves Screen-Lock Shield
        if (_screenLocked)
          Positioned.fill(
            child: Container(
              color: CorosColors.bg.withValues(alpha: 0.94),
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 28),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.lock,
                        size: 18,
                        color: CorosColors.amber,
                      ),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'Écran verrouillé · Mode poche',
                          style: CorosText.cardTitle,
                        ),
                      ),
                      Text(
                        _formatElapsed(c.sessionElapsed),
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Expanded(
                        child: _LiveHeroMetricCard(reading: heroReadings[0]),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _LiveHeroMetricCard(reading: heroReadings[1]),
                      ),
                    ],
                  ),
                  const Spacer(),
                  const Text(
                    'Touches et déconnexions BLE bloquées pendant la descente.',
                    textAlign: TextAlign.center,
                    style: CorosText.subLabel,
                  ),
                  const SizedBox(height: 12),
                  HoldActionButton(
                    label: 'Maintenir 1 s pour déverrouiller',
                    shortTapHint: 'Maintiens 1 s pour déverrouiller',
                    holdDuration: const Duration(milliseconds: 1000),
                    bgColor: CorosColors.sky,
                    icon: Icons.lock_open,
                    onConfirmed: () => setState(() => _screenLocked = false),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _CockpitHeaderCard extends StatelessWidget {
  const _CockpitHeaderCard({
    required this.discipline,
    required this.elapsedText,
    required this.isAutoPaused,
    required this.snapR,
    required this.snapL,
    required this.dualSyncMs,
    required this.dualSyncQuality,
    required this.singleRttMs,
    required this.gpsEnabled,
    required this.gpsFixCount,
    required this.onTapSensors,
    required this.onTapCustomize,
    this.sensorPressureHpa,
    this.sensorBaroAltM,
  });

  final SkiDiscipline discipline;
  final String elapsedText;
  final bool isAutoPaused;
  final SensorConnectionSnapshot? snapR;
  final SensorConnectionSnapshot? snapL;
  final double? dualSyncMs;
  final DualSyncQuality dualSyncQuality;
  final double? singleRttMs;
  final bool gpsEnabled;
  final int gpsFixCount;
  final double? sensorPressureHpa;
  final double? sensorBaroAltM;
  final VoidCallback onTapSensors;
  final VoidCallback onTapCustomize;

  @override
  Widget build(BuildContext context) {
    final (syncLabel, syncTone) = dualSyncMs != null
        ? (
            '⇄ ${dualSyncMs!.toStringAsFixed(1)} ms',
            switch (dualSyncQuality) {
              DualSyncQuality.good => PillTone.green,
              DualSyncQuality.warn => PillTone.amber,
              DualSyncQuality.poor => PillTone.red,
              DualSyncQuality.unknown => PillTone.muted,
            },
          )
        : singleRttMs != null
            ? ('RTT ${singleRttMs!.round()} ms', PillTone.muted)
            : ('IMU / GPS', PillTone.muted);

    return CorosCard(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color:
                      isAutoPaused ? CorosColors.amber : CorosColors.corosRed,
                ),
              ),
              const SizedBox(width: 7),
              SkiDisciplineIcon(
                discipline: discipline,
                size: 16,
                color: CorosColors.sky,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  discipline.shortLabel,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: CorosColors.text,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Text(
                elapsedText,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: CorosColors.text,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: 8),
              InkWell(
                onTap: onTapSensors,
                borderRadius: BorderRadius.circular(8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _MiniSensorBadge(code: 'R', snapshot: snapR),
                    const SizedBox(width: 4),
                    _MiniSensorBadge(code: 'L', snapshot: snapL),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    CorosPill(label: syncLabel, tone: syncTone),
                    if (isAutoPaused)
                      const CorosPill(
                        label: '⏸ Auto-pause',
                        tone: PillTone.amber,
                      ),
                    if (gpsEnabled)
                      CorosPill(
                        label: gpsFixCount > 0 ? 'GPS OK' : 'GPS...',
                        tone: gpsFixCount > 0 ? PillTone.green : PillTone.muted,
                      ),
                    if (sensorPressureHpa != null)
                      CorosPill(
                        label: sensorBaroAltM != null
                            ? 'Baro ${sensorPressureHpa!.toStringAsFixed(1)} hPa · ${sensorBaroAltM!.round()} m'
                            : 'Baro ${sensorPressureHpa!.toStringAsFixed(1)} hPa',
                        tone: PillTone.green,
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              InkWell(
                onTap: onTapCustomize,
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: CorosColors.buttonBg,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.dashboard_customize_outlined,
                        size: 13,
                        color: CorosColors.sky,
                      ),
                      SizedBox(width: 4),
                      Text(
                        'HUD',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: CorosColors.sky,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MiniSensorBadge extends StatelessWidget {
  const _MiniSensorBadge({required this.code, required this.snapshot});

  final String code;
  final SensorConnectionSnapshot? snapshot;

  @override
  Widget build(BuildContext context) {
    final isConn = snapshot != null && snapshot!.isConnected;
    final isReconn = snapshot != null && snapshot!.isReconnecting;
    final dotColor = isReconn
        ? CorosColors.amber
        : isConn
            ? CorosColors.neonGreen
            : CorosColors.muted;
    final borderColor = isReconn
        ? CorosColors.amber.withValues(alpha: 0.65)
        : isConn
            ? CorosColors.neonGreen.withValues(alpha: 0.55)
            : CorosColors.grid;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: CorosColors.bg,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: borderColor),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            code,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: isConn || isReconn ? CorosColors.text : CorosColors.muted,
            ),
          ),
          const SizedBox(width: 3),
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(shape: BoxShape.circle, color: dotColor),
          ),
        ],
      ),
    );
  }
}

class _CockpitViewSwitcher extends StatelessWidget {
  const _CockpitViewSwitcher({
    required this.selectedIndex,
    required this.onSelected,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    const labels = [
      (Icons.speed, 'Télémétrie'),
      (Icons.map_outlined, 'Carte'),
      (Icons.show_chart, 'Signal'),
    ];
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: CorosColors.card,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: CorosColors.grid),
      ),
      child: Row(
        children: [
          for (var i = 0; i < labels.length; i++)
            Expanded(
              child: InkWell(
                onTap: () => onSelected(i),
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  decoration: BoxDecoration(
                    color: selectedIndex == i
                        ? const Color(0xFF1A3248)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        labels[i].$1,
                        size: 14,
                        color: selectedIndex == i
                            ? CorosColors.sky
                            : CorosColors.muted,
                      ),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          labels[i].$2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: selectedIndex == i
                                ? CorosColors.sky
                                : CorosColors.muted,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _LiveHeroMetricCard extends StatelessWidget {
  const _LiveHeroMetricCard({
    required this.reading,
    this.onLongPress,
  });

  final LiveMetricReading reading;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final valueColor = liveToneColor(reading.tone);
    final borderColor = switch (reading.tone) {
      LiveMetricTone.good => CorosColors.neonGreen.withValues(alpha: 0.4),
      LiveMetricTone.warn => CorosColors.amber.withValues(alpha: 0.45),
      LiveMetricTone.alert => CorosColors.coral.withValues(alpha: 0.5),
      LiveMetricTone.neutral => CorosColors.grid,
    };

    return GestureDetector(
      onLongPress: onLongPress,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
        decoration: BoxDecoration(
          color: CorosColors.cardElev,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: borderColor),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              reading.label.toUpperCase(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.5,
                color: CorosColors.muted,
              ),
            ),
            const SizedBox(height: 8),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    reading.value,
                    style: TextStyle(
                      fontSize: 32,
                      fontWeight: FontWeight.w700,
                      color: valueColor,
                      height: 1.0,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  if (reading.unit.isNotEmpty) ...[
                    const SizedBox(width: 4),
                    Text(reading.unit, style: CorosText.unit),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 6),
            Text(
              reading.subLabel ?? ' ',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, color: CorosColors.muted),
            ),
          ],
        ),
      ),
    );
  }
}

class _LiveGridMetricCell extends StatelessWidget {
  const _LiveGridMetricCell({required this.reading});

  final LiveMetricReading reading;

  @override
  Widget build(BuildContext context) {
    final valueColor = liveToneColor(reading.tone);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            reading.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: CorosText.subLabel,
          ),
          const SizedBox(height: 3),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  reading.value,
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                    color: valueColor,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (reading.unit.isNotEmpty) ...[
                  const SizedBox(width: 3),
                  Text(
                    reading.unit,
                    style: const TextStyle(
                      fontSize: 11,
                      color: CorosColors.muted,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (reading.subLabel != null) ...[
            const SizedBox(height: 2),
            Text(
              reading.subLabel!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 10, color: CorosColors.muted),
            ),
          ],
        ],
      ),
    );
  }
}

class _LiveSignalDiagnosticsView extends StatelessWidget {
  const _LiveSignalDiagnosticsView({required this.controller});

  final SlopeController controller;

  @override
  Widget build(BuildContext context) {
    final vibMg = controller.liveVibMg;
    final (styleLabel, styleTone) = vibMg == null
        ? ('En attente', PillTone.muted)
        : vibMg < 100
            ? ('Carving propre', PillTone.green)
            : vibMg > 250
                ? ('Dérapage', PillTone.red)
                : ('Mixte', PillTone.amber);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CorosCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Vibration Neige (50–190 Hz)',
                      style: CorosText.cardTitle,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  CorosPill(label: styleLabel, tone: styleTone),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  SizedBox(
                    width: 108,
                    child: Text(
                      '${vibMg ?? '--'} mg',
                      style: CorosText.smNum,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: VibrationSpectrumChart(
                      values: controller.vibHistory,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              CorosRangeGauge(valueMg: (vibMg ?? 0).toDouble()),
            ],
          ),
        ),
        const SizedBox(height: 10),
        CorosCard(
          child: Row(
            children: [
              SizedBox(
                width: 112,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      controller.liveLoadG != null
                          ? '${controller.liveLoadG!.toStringAsFixed(2)} g'
                          : '-- g',
                      style: CorosText.smNum,
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Roll ${controller.liveRollDps?.round() ?? '--'} °/s',
                      style: CorosText.subLabel,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Expanded(child: LoadSparkline(values: controller.loadHistory)),
            ],
          ),
        ),
        const SizedBox(height: 10),
        CorosCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Journal BLE', style: CorosText.cardTitle),
              const SizedBox(height: 6),
              Container(
                constraints: const BoxConstraints(maxHeight: 110),
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: CorosColors.bg,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: SingleChildScrollView(
                  child: Text(
                    controller.bleLogs.join('\n'),
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 10.5,
                      color: CorosColors.muted,
                      height: 1.35,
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
}

/// Grouped catalog used by the HUD metric customizer sheet.
const List<(String category, List<LiveMetricId> metrics)> _metricCatalogGroups =
    [
  (
    'Général & GPS',
    [
      LiveMetricId.speed,
      LiveMetricId.maxSpeed,
      LiveMetricId.pace,
      LiveMetricId.verticalDrop,
      LiveMetricId.elevationGain,
      LiveMetricId.altitude,
      LiveMetricId.distance,
      LiveMetricId.runsCount,
      LiveMetricId.slopeGrade,
    ],
  ),
  (
    'Ski Alpin & Carving',
    [
      LiveMetricId.carvingQuality,
      LiveMetricId.maxEdgeAngle,
      LiveMetricId.lastEdgeAngle,
      LiveMetricId.turnsCount,
      LiveMetricId.flatTransition,
      LiveMetricId.loadG,
      LiveMetricId.vibrationMg,
      LiveMetricId.rollRate,
      LiveMetricId.symmetryLR,
    ],
  ),
  (
    'Freeride & Freestyle',
    [
      LiveMetricId.snowProxy,
      LiveMetricId.rhythmControl,
      LiveMetricId.pitchStability,
      LiveMetricId.lastJumpAirtime,
      LiveMetricId.lastJumpImpact,
      LiveMetricId.jumpsCount,
      LiveMetricId.maxAirtime,
      LiveMetricId.rotationCompletion,
      LiveMetricId.mogulContact,
    ],
  ),
  (
    'Rando & Ski de fond',
    [
      LiveMetricId.vam,
      LiveMetricId.cadence,
      LiveMetricId.kickTurns,
      LiveMetricId.stopDuration,
      LiveMetricId.glideRatio,
      LiveMetricId.flatGlide,
      LiveMetricId.cycleLength,
      LiveMetricId.pushEdgeAngle,
      LiveMetricId.slipCount,
    ],
  ),
  (
    'Dual-Sensor',
    [
      LiveMetricId.dualSyncMs,
    ],
  ),
];

/// Opens the per-discipline live HUD customization modal bottom sheet.
Future<void> showHudCustomizerSheet(
  BuildContext context,
  SlopeController controller,
) async {
  await showCorosBottomSheet<void>(
    context: context,
    padding: const EdgeInsets.fromLTRB(18, 4, 18, 24),
    builder: (sheetCtx) => ListenableBuilder(
      listenable: controller,
      builder: (ctx, _) {
        final discipline = controller.selectedDiscipline;
        final layout = controller.activeHudLayout;
        final isCustom = controller.settings.hasCustomHudLayout(discipline);

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.dashboard_customize_outlined,
                  size: 19,
                  color: CorosColors.sky,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Personnaliser · ${discipline.label}',
                    style: CorosText.cardTitle,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                TextButton(
                  onPressed: () => Navigator.of(sheetCtx).pop(),
                  child: const Text('OK'),
                ),
              ],
            ),
            const Text(
              'Tape sur une case pour choisir la métrique affichée en direct '
              '(sauvegardé indépendamment pour chaque sport).',
              style: CorosText.subLabel,
            ),
            const SizedBox(height: 14),
            const Text('2 KPI Héros (grands chiffres)',
                style: CorosText.subLabel),
            const SizedBox(height: 6),
            Row(
              children: [
                for (var i = 0; i < layout.heroSlots.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Expanded(
                    child: _CustomizableSlotTile(
                      slotTitle: 'Héros ${i + 1}',
                      metric: layout.heroSlots[i],
                      highlighted: true,
                      onTap: () => _pickMetricForSlot(
                        ctx,
                        title: 'Choisir Héros ${i + 1}',
                        current: layout.heroSlots[i],
                        onPicked: (m) => unawaited(
                          controller.updateHudLayout(
                            discipline,
                            layout.copyWithHeroSlot(i, m),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 14),
            const Text('Grille 6 tuiles (2 × 3)', style: CorosText.subLabel),
            const SizedBox(height: 6),
            for (var row = 0; row < 2; row++) ...[
              if (row > 0) const SizedBox(height: 8),
              Row(
                children: [
                  for (var col = 0; col < 3; col++) ...[
                    if (col > 0) const SizedBox(width: 8),
                    Expanded(
                      child: _CustomizableSlotTile(
                        slotTitle: 'Tuile ${row * 3 + col + 1}',
                        metric: layout.gridSlots[row * 3 + col],
                        onTap: () {
                          final idx = row * 3 + col;
                          unawaited(
                            _pickMetricForSlot(
                              ctx,
                              title: 'Choisir Tuile ${idx + 1}',
                              current: layout.gridSlots[idx],
                              onPicked: (m) => unawaited(
                                controller.updateHudLayout(
                                  discipline,
                                  layout.copyWithGridSlot(idx, m),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ],
              ),
            ],
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: isCustom
                  ? () => unawaited(controller.resetHudLayout(discipline))
                  : null,
              icon: const Icon(Icons.restart_alt, size: 16),
              label: Text(
                isCustom
                    ? 'Réinitialiser par défaut (${discipline.shortLabel})'
                    : 'Affichage par défaut actif',
              ),
              style: OutlinedButton.styleFrom(
                foregroundColor: CorosColors.sky,
                side: BorderSide(
                  color: isCustom
                      ? CorosColors.sky.withValues(alpha: 0.55)
                      : CorosColors.grid,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}

class _CustomizableSlotTile extends StatelessWidget {
  const _CustomizableSlotTile({
    required this.slotTitle,
    required this.metric,
    required this.onTap,
    this.highlighted = false,
  });

  final String slotTitle;
  final LiveMetricId metric;
  final VoidCallback onTap;
  final bool highlighted;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            color: highlighted ? const Color(0xFF1A283A) : CorosColors.card,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: highlighted
                  ? CorosColors.sky.withValues(alpha: 0.55)
                  : CorosColors.grid,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      slotTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 10,
                        color: CorosColors.muted,
                      ),
                    ),
                  ),
                  const Icon(
                    Icons.edit,
                    size: 11,
                    color: CorosColors.sky,
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                metric.shortLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: CorosColors.text,
                ),
              ),
              if (metric.unit.isNotEmpty)
                Text(
                  metric.unit,
                  style: const TextStyle(
                    fontSize: 10,
                    color: CorosColors.muted,
                  ),
                ),
            ],
          ),
        ),
      );
}

Future<void> _pickMetricForSlot(
  BuildContext context, {
  required String title,
  required LiveMetricId current,
  required ValueChanged<LiveMetricId> onPicked,
}) async {
  await showCorosBottomSheet<void>(
    context: context,
    padding: const EdgeInsets.fromLTRB(18, 4, 18, 24),
    builder: (pickerCtx) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: CorosText.cardTitle),
        const SizedBox(height: 10),
        for (final group in _metricCatalogGroups) ...[
          Padding(
            padding: const EdgeInsets.only(top: 6, bottom: 6),
            child: Text(group.$1, style: CorosText.subLabel),
          ),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final m in group.$2)
                ChoiceChip(
                  label: Text(
                    m.unit.isNotEmpty ? '${m.label} (${m.unit})' : m.label,
                  ),
                  selected: m == current,
                  selectedColor: const Color(0xFF1A3248),
                  backgroundColor: CorosColors.card,
                  labelStyle: TextStyle(
                    fontSize: 11.5,
                    color: m == current ? CorosColors.sky : CorosColors.text,
                    fontWeight:
                        m == current ? FontWeight.w700 : FontWeight.w500,
                  ),
                  side: BorderSide(
                    color: m == current
                        ? CorosColors.sky.withValues(alpha: 0.7)
                        : CorosColors.grid,
                  ),
                  onSelected: (_) {
                    onPicked(m);
                    Navigator.of(pickerCtx).pop();
                  },
                ),
            ],
          ),
        ],
      ],
    ),
  );
}

/// Protected live sensors drawer shown during recording: read-only telemetry
/// by default, allows connecting missing sensors, and requires confirmation
/// before forcing a disconnect.
Future<void> showActiveSensorsSheet(
  BuildContext context,
  SlopeController controller,
) async {
  await showCorosBottomSheet<void>(
    context: context,
    padding: const EdgeInsets.fromLTRB(18, 4, 18, 24),
    builder: (sheetCtx) => ListenableBuilder(
      listenable: controller,
      builder: (ctx, _) {
        final dualMs = controller.dualSyncResidualMs;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.bluetooth, size: 19, color: CorosColors.cyan),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Capteurs en enregistrement',
                    style: CorosText.cardTitle,
                  ),
                ),
                TextButton(
                  onPressed: () => Navigator.of(sheetCtx).pop(),
                  child: const Text('OK'),
                ),
              ],
            ),
            const Text(
              'La déconnexion directe est verrouillée pendant la descente. '
              'En cas de coupure BLE, la reconnexion auto et la Flash capteur '
              'protègent la session.',
              style: CorosText.subLabel,
            ),
            if (dualMs != null) ...[
              const SizedBox(height: 10),
              CorosPill(
                label: 'Synchro inter-pieds : ${dualMs.toStringAsFixed(1)} ms '
                    '(${dualMs < 5.0 ? 'OK < 5 ms' : 'à surveiller'})',
                tone: dualMs < 5.0
                    ? PillTone.green
                    : dualMs <= 10.0
                        ? PillTone.amber
                        : PillTone.red,
              ),
            ],
            const SizedBox(height: 12),
            for (final side in const [BootSide.right, BootSide.left]) ...[
              _ActiveSensorProtectedTile(
                side: side,
                snapshot: controller.sensorDisplayFor(side),
                isScanning: controller.isScanning,
                onConnect: () =>
                    unawaited(controller.toggleSensorConnection(side)),
                onForceDisconnect: () =>
                    _confirmForceDisconnect(ctx, controller, side),
              ),
              const SizedBox(height: 8),
            ],
          ],
        );
      },
    ),
  );
}

class _ActiveSensorProtectedTile extends StatelessWidget {
  const _ActiveSensorProtectedTile({
    required this.side,
    required this.snapshot,
    required this.isScanning,
    required this.onConnect,
    required this.onForceDisconnect,
  });

  final BootSide side;
  final SensorConnectionSnapshot? snapshot;
  final bool isScanning;
  final VoidCallback onConnect;
  final VoidCallback onForceDisconnect;

  @override
  Widget build(BuildContext context) {
    final st = snapshot?.status;
    final batt = st == null
        ? '--'
        : st.battMv > 0
            ? '${(st.battMv / 1000.0).toStringAsFixed(2)} V'
            : 'USB';
    final rttStr = snapshot?.lastRttMs != null
        ? 'RTT ${snapshot!.lastRttMs!.toStringAsFixed(1)} ms'
        : 'Sync en cours';
    final driftStr = snapshot?.clockDriftPpm != null
        ? ' · ${snapshot!.clockDriftPpm!.toStringAsFixed(0)} ppm'
        : '';

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: CorosColors.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: CorosColors.grid),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                side.bleName,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 8),
              CorosPill(
                label: snapshot == null
                    ? 'Non connecté'
                    : snapshot!.isReconnecting
                        ? '↻ Reconnexion #${snapshot!.reconnectAttempts}'
                        : '● Protégé',
                tone: snapshot == null
                    ? PillTone.muted
                    : snapshot!.isReconnecting
                        ? PillTone.amber
                        : PillTone.green,
              ),
              const Spacer(),
              Text(batt, style: CorosText.subLabel),
            ],
          ),
          const SizedBox(height: 6),
          if (snapshot != null)
            Text(
              '$rttStr$driftStr · Paquets perdus : ${snapshot!.droppedPackets}'
              '${st != null ? ' · Flash ${st.flashBlocksUsed} blocs' : ''}',
              style: CorosText.subLabel,
            )
          else
            const Text(
              'Tu peux connecter ce capteur même pendant l\'enregistrement.',
              style: CorosText.subLabel,
            ),
          const SizedBox(height: 8),
          if (snapshot == null)
            ElevatedButton.icon(
              onPressed: isScanning ? null : onConnect,
              icon: const Icon(Icons.bluetooth_searching, size: 15),
              label: Text('Connecter ${side.bleName}'),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF123247),
                foregroundColor: CorosColors.cyan,
                elevation: 0,
              ),
            )
          else
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: onForceDisconnect,
                icon: const Icon(Icons.link_off, size: 15),
                label: Text(
                  snapshot!.isReconnecting
                      ? 'Annuler reconnexion'
                      : 'Forcer la déconnexion',
                ),
                style: TextButton.styleFrom(
                  foregroundColor: CorosColors.coral,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 30),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

Future<void> _confirmForceDisconnect(
  BuildContext context,
  SlopeController controller,
  BootSide side,
) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: CorosColors.cardElev,
      title: Text('Déconnecter ${side.bleName} ?'),
      content: const Text(
        'Une session est en cours d\'enregistrement.\n\n'
        'Si tu forces la déconnexion BLE, le capteur continuera d\'écrire sur sa '
        'mémoire Flash interne, mais la télémétrie en direct pour ce pied sera '
        'interrompue.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('Garder connecté'),
        ),
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          style: TextButton.styleFrom(foregroundColor: CorosColors.corosRed),
          child: const Text('Forcer déconnexion'),
        ),
      ],
    ),
  );
  if (confirmed ?? false) {
    await controller.toggleSensorConnection(side, forceDisconnect: true);
  }
}

/// Pre-run guided modal to validate `< 5 ms` dual-sensor alignment via 3 boot
/// taps (`docs/validation-protocol.md`).
Future<void> showShockSyncSheet(
  BuildContext context,
  SlopeController controller,
) async {
  await showCorosBottomSheet<void>(
    context: context,
    padding: const EdgeInsets.fromLTRB(18, 4, 18, 24),
    builder: (sheetCtx) => ListenableBuilder(
      listenable: controller,
      builder: (ctx, _) {
        final dualMs = controller.dualSyncResidualMs;
        final capturing = controller.isShockSyncCapturing;
        final res = controller.lastShockSyncResult;
        final bothConnected = controller.dualSensorsConnected;

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.sync, size: 19, color: CorosColors.cyan),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Validation synchro bi-pieds (< 5 ms)',
                    style: CorosText.cardTitle,
                  ),
                ),
                TextButton(
                  onPressed: () => Navigator.of(sheetCtx).pop(),
                  child: const Text('Fermer'),
                ),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              'Protocole terrain : démarre la capture, tape 3 fois tes deux '
              'chaussures l\'une contre l\'autre (espacés de ~0,5 s), puis '
              'analyse l\'écart temporel mesuré.',
              style: CorosText.subLabel,
            ),
            const SizedBox(height: 12),
            if (dualMs != null)
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: CorosColors.card,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: CorosColors.grid),
                ),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Incertitude NTP BLE (ping-pong 10 s)',
                        style: CorosText.subLabel,
                      ),
                    ),
                    CorosPill(
                      label: '${dualMs.toStringAsFixed(1)} ms',
                      tone: dualMs < 5.0
                          ? PillTone.green
                          : dualMs <= 10.0
                              ? PillTone.amber
                              : PillTone.red,
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            if (res != null) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: res.passedTarget5ms
                      ? CorosColors.pillGreenBg
                      : CorosColors.pillAmberBg,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: (res.passedTarget5ms
                            ? CorosColors.neonGreen
                            : CorosColors.amber)
                        .withValues(alpha: 0.55),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      res.passedTarget5ms
                          ? '✓ Synchro validée (< 5 ms)'
                          : res.matchedShocks > 0
                              ? '⚠ Écart supérieur à 5 ms'
                              : 'Aucun choc simultané détecté',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: res.passedTarget5ms
                            ? CorosColors.neonGreen
                            : CorosColors.pillAmberText,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      res.matchedShocks > 0
                          ? '${res.matchedShocks} choc(s) appariés · '
                              'Moy ${res.meanDeltaMs!.toStringAsFixed(1)} ms · '
                              'Max ${res.maxDeltaMs!.toStringAsFixed(1)} ms'
                          : 'Chocs détectés : R=${res.rightShocks}, L=${res.leftShocks}',
                      style: CorosText.subLabel,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],
            ElevatedButton.icon(
              onPressed: !bothConnected
                  ? null
                  : capturing
                      ? controller.finishShockSyncCheck
                      : controller.startShockSyncCheck,
              icon: Icon(capturing ? Icons.check_circle_outline : Icons.bolt),
              label: Text(
                capturing ? 'Analyser les 3 chocs' : 'Démarrer le test 3 chocs',
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: capturing
                    ? const Color(0xFF1A3F2B)
                    : const Color(0xFF123247),
                foregroundColor:
                    capturing ? CorosColors.neonGreen : CorosColors.cyan,
                elevation: 0,
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}
