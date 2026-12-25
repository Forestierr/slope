/// Real-time multi-discipline telemetry engine fed by 104 Hz BLE IMU packets
/// and phone GPS/barometer updates (`docs/model.md` § 7–9).
///
/// Always active during a recording session (even when `AudioCoachMode.off`),
/// providing live KPIs for all 6 [SkiDiscipline]s and customizable HUD slots.
library;

import 'dart:math' as math;

import 'package:slope_mobile/core/dsp/metrics.dart';
import 'package:slope_mobile/core/math/vec3.dart';
import 'package:slope_mobile/core/models/ski_session.dart';

/// Semantic tone for coloring live metric badges/values in the cockpit.
enum LiveMetricTone { neutral, good, warn, alert }

/// Formatted reading for one [LiveMetricId] ready to render in Hero or Grid UI.
class LiveMetricReading {
  const LiveMetricReading({
    required this.id,
    required this.label,
    required this.value,
    this.unit = '',
    this.subLabel,
    this.tone = LiveMetricTone.neutral,
  });

  final LiveMetricId id;
  final String label;
  final String value;
  final String unit;
  final String? subLabel;
  final LiveMetricTone tone;
}

/// Immutable snapshot of all real-time telemetry metrics during an active session.
class LiveSessionMetrics {
  const LiveSessionMetrics({
    this.speedKmh,
    this.maxSpeedKmh = 0.0,
    this.altitudeM,
    this.verticalDropM = 0.0,
    this.elevationGainM = 0.0,
    this.distanceKm = 0.0,
    this.vamMph,
    this.slopeGradeDeg,
    this.runsCount = 0,
    this.turnsCount = 0,
    this.lastTurnEdgeDeg,
    this.maxEdgeDeg,
    this.rollingCarvingPct,
    this.symmetryPct,
    this.lastFlatTransitionS,
    this.rhythmCv,
    this.snowProxyLabel,
    this.pitchOscDeg,
    this.vibMg,
    this.loadG,
    this.rollDps,
    this.jumpsCount = 0,
    this.lastJumpAirtimeS,
    this.lastJumpTrick,
    this.lastJumpImpactG,
    this.lastJumpSaturated16g = false,
    this.maxAirtimeS = 0.0,
    this.completedRotationsPct,
    this.mogulContactPct,
    this.cadenceSpm,
    this.kickTurnsCount = 0,
    this.stopDurationS = 0.0,
    this.glideRatioPct,
    this.flatGlidePct,
    this.pushEdgeDeg,
    this.cycleLengthM,
    this.slipCount = 0,
    this.dualSyncMs,
  });

  static const LiveSessionMetrics empty = LiveSessionMetrics();

  final double? speedKmh;
  final double maxSpeedKmh;
  final double? altitudeM;
  final double verticalDropM;
  final double elevationGainM;
  final double distanceKm;
  final double? vamMph;
  final double? slopeGradeDeg;
  final int runsCount;

  // Alpine / Freeride IMU metrics
  final int turnsCount;
  final double? lastTurnEdgeDeg;
  final double? maxEdgeDeg;
  final double? rollingCarvingPct;
  final double? symmetryPct;
  final double? lastFlatTransitionS;
  final double? rhythmCv;
  final String? snowProxyLabel;
  final double? pitchOscDeg;
  final int? vibMg;
  final double? loadG;
  final double? rollDps;

  // Freestyle / Drops metrics (`freefall` + `vib_collapse` + `>= 16 g`)
  final int jumpsCount;
  final double? lastJumpAirtimeS;
  final String? lastJumpTrick;
  final double? lastJumpImpactG;
  final bool lastJumpSaturated16g;
  final double maxAirtimeS;
  final double? completedRotationsPct;
  final double? mogulContactPct;

  // Rando & Nordic metrics
  final double? cadenceSpm;
  final int kickTurnsCount;
  final double stopDurationS;
  final double? glideRatioPct;
  final double? flatGlidePct;
  final double? pushEdgeDeg;
  final double? cycleLengthM;
  final int slipCount;

  // Dual-sensor sync quality
  final double? dualSyncMs;

  /// Formats any [LiveMetricId] into a ready-to-render [LiveMetricReading].
  LiveMetricReading readMetric(LiveMetricId id) => switch (id) {
        LiveMetricId.carvingQuality => LiveMetricReading(
            id: id,
            label: id.label,
            value: rollingCarvingPct != null
                ? '${rollingCarvingPct!.round()}'
                : '--',
            unit: '%',
            subLabel: rollingCarvingPct == null
                ? 'En attente de virages'
                : rollingCarvingPct! >= 75
                    ? 'Carving propre'
                    : rollingCarvingPct! >= 50
                        ? 'Mixte'
                        : 'Dérapage',
            tone: rollingCarvingPct == null
                ? LiveMetricTone.neutral
                : rollingCarvingPct! >= 75
                    ? LiveMetricTone.good
                    : rollingCarvingPct! >= 50
                        ? LiveMetricTone.warn
                        : LiveMetricTone.alert,
          ),
        LiveMetricId.maxEdgeAngle => LiveMetricReading(
            id: id,
            label: id.label,
            value: maxEdgeDeg != null ? '${maxEdgeDeg!.round()}' : '--',
            unit: '°',
            subLabel: lastTurnEdgeDeg != null
                ? 'dernier : ${lastTurnEdgeDeg!.round()}°'
                : 'pic session',
          ),
        LiveMetricId.lastEdgeAngle => LiveMetricReading(
            id: id,
            label: id.shortLabel,
            value:
                lastTurnEdgeDeg != null ? '${lastTurnEdgeDeg!.round()}' : '--',
            unit: '°',
            subLabel: maxEdgeDeg != null ? 'max ${maxEdgeDeg!.round()}°' : null,
          ),
        LiveMetricId.speed => LiveMetricReading(
            id: id,
            label: id.label,
            value: speedKmh != null ? speedKmh!.toStringAsFixed(1) : '--',
            unit: 'km/h',
            subLabel: maxSpeedKmh >= 5.0
                ? 'max ${maxSpeedKmh.toStringAsFixed(1)}'
                : null,
          ),
        LiveMetricId.maxSpeed => LiveMetricReading(
            id: id,
            label: id.label,
            value: maxSpeedKmh >= 1.0 ? maxSpeedKmh.toStringAsFixed(1) : '--',
            unit: 'km/h',
          ),
        LiveMetricId.pace => LiveMetricReading(
            id: id,
            label: id.label,
            value: _formatPace(speedKmh),
            unit: 'min/km',
            subLabel: speedKmh != null && speedKmh! > 1.0
                ? '${speedKmh!.toStringAsFixed(1)} km/h'
                : null,
          ),
        LiveMetricId.verticalDrop => LiveMetricReading(
            id: id,
            label: id.shortLabel,
            value: verticalDropM >= 1.0 ? '-${verticalDropM.round()}' : '0',
            unit: 'm',
            subLabel: runsCount > 0
                ? '$runsCount descente${runsCount > 1 ? 's' : ''}'
                : null,
          ),
        LiveMetricId.elevationGain => LiveMetricReading(
            id: id,
            label: id.shortLabel,
            value: elevationGainM >= 1.0 ? '+${elevationGainM.round()}' : '0',
            unit: 'm',
          ),
        LiveMetricId.altitude => LiveMetricReading(
            id: id,
            label: id.label,
            value: altitudeM != null ? '${altitudeM!.round()}' : '--',
            unit: 'm',
          ),
        LiveMetricId.distance => LiveMetricReading(
            id: id,
            label: id.label,
            value: distanceKm.toStringAsFixed(2),
            unit: 'km',
          ),
        LiveMetricId.runsCount => LiveMetricReading(
            id: id,
            label: id.label,
            value: '$runsCount',
          ),
        LiveMetricId.turnsCount => LiveMetricReading(
            id: id,
            label: id.label,
            value: '$turnsCount',
            subLabel:
                symmetryPct != null ? 'sym. ${symmetryPct!.round()}%' : null,
          ),
        LiveMetricId.flatTransition => LiveMetricReading(
            id: id,
            label: id.shortLabel,
            value: lastFlatTransitionS != null
                ? lastFlatTransitionS!.toStringAsFixed(2)
                : '--',
            unit: 's',
            tone: lastFlatTransitionS == null
                ? LiveMetricTone.neutral
                : lastFlatTransitionS! <= 0.25
                    ? LiveMetricTone.good
                    : lastFlatTransitionS! <= 0.35
                        ? LiveMetricTone.warn
                        : LiveMetricTone.alert,
          ),
        LiveMetricId.loadG => LiveMetricReading(
            id: id,
            label: id.shortLabel,
            value: loadG != null ? loadG!.toStringAsFixed(2) : '--',
            unit: 'g',
          ),
        LiveMetricId.vibrationMg => LiveMetricReading(
            id: id,
            label: id.shortLabel,
            value: vibMg != null ? '$vibMg' : '--',
            unit: 'mg',
          ),
        LiveMetricId.rollRate => LiveMetricReading(
            id: id,
            label: id.shortLabel,
            value: rollDps != null ? '${rollDps!.round()}' : '--',
            unit: '°/s',
          ),
        LiveMetricId.symmetryLR => LiveMetricReading(
            id: id,
            label: id.shortLabel,
            value: symmetryPct != null ? '${symmetryPct!.round()}' : '--',
            unit: '%',
            tone: symmetryPct == null
                ? LiveMetricTone.neutral
                : symmetryPct! >= 88
                    ? LiveMetricTone.good
                    : symmetryPct! >= 78
                        ? LiveMetricTone.warn
                        : LiveMetricTone.alert,
          ),
        LiveMetricId.snowProxy => LiveMetricReading(
            id: id,
            label: id.label,
            value: snowProxyLabel ?? '--',
            subLabel: vibMg != null ? 'vib $vibMg mg' : 'proxy 50–190 Hz',
          ),
        LiveMetricId.rhythmControl => LiveMetricReading(
            id: id,
            label: id.label,
            value: rhythmCv == null
                ? '--'
                : rhythmCv! < 0.18
                    ? 'Fluide'
                    : rhythmCv! < 0.32
                        ? 'Régulier'
                        : 'Haché',
            subLabel: rhythmCv != null
                ? 'CV ${rhythmCv!.toStringAsFixed(2)}'
                : 'en attente',
            tone: rhythmCv == null
                ? LiveMetricTone.neutral
                : rhythmCv! < 0.20
                    ? LiveMetricTone.good
                    : rhythmCv! < 0.35
                        ? LiveMetricTone.warn
                        : LiveMetricTone.alert,
          ),
        LiveMetricId.pitchStability => LiveMetricReading(
            id: id,
            label: id.shortLabel,
            value: pitchOscDeg != null ? pitchOscDeg!.toStringAsFixed(1) : '--',
            unit: '°',
          ),
        LiveMetricId.lastJumpAirtime => LiveMetricReading(
            id: id,
            label: id.label,
            value: lastJumpAirtimeS != null
                ? lastJumpAirtimeS!.toStringAsFixed(2)
                : '--',
            unit: 's',
            subLabel: lastJumpTrick ?? 'aucun saut',
            tone: lastJumpAirtimeS != null
                ? LiveMetricTone.good
                : LiveMetricTone.neutral,
          ),
        LiveMetricId.lastJumpImpact => LiveMetricReading(
            id: id,
            label: id.label,
            value: lastJumpSaturated16g
                ? '≥ 16'
                : lastJumpImpactG != null
                    ? lastJumpImpactG!.toStringAsFixed(1)
                    : '--',
            unit: 'g',
            subLabel: lastJumpSaturated16g
                ? 'Capteur ±16 g saturé'
                : lastJumpImpactG != null && lastJumpImpactG! >= 6.0
                    ? 'Impact fort'
                    : 'réception',
            tone: lastJumpSaturated16g ||
                    (lastJumpImpactG != null && lastJumpImpactG! >= 6.0)
                ? LiveMetricTone.alert
                : LiveMetricTone.neutral,
          ),
        LiveMetricId.jumpsCount => LiveMetricReading(
            id: id,
            label: id.shortLabel,
            value: '$jumpsCount',
          ),
        LiveMetricId.maxAirtime => LiveMetricReading(
            id: id,
            label: id.shortLabel,
            value: maxAirtimeS > 0 ? maxAirtimeS.toStringAsFixed(2) : '--',
            unit: 's',
            subLabel: maxAirtimeS > 0
                ? '≈ ${(0.125 * 9.80665 * maxAirtimeS * maxAirtimeS).toStringAsFixed(1)} m'
                : null,
          ),
        LiveMetricId.rotationCompletion => LiveMetricReading(
            id: id,
            label: id.shortLabel,
            value: completedRotationsPct != null
                ? '${completedRotationsPct!.round()}'
                : '--',
            unit: '%',
          ),
        LiveMetricId.mogulContact => LiveMetricReading(
            id: id,
            label: id.shortLabel,
            value:
                mogulContactPct != null ? '${mogulContactPct!.round()}' : '--',
            unit: '%',
          ),
        LiveMetricId.vam => LiveMetricReading(
            id: id,
            label: id.label,
            value: vamMph != null ? '${vamMph!.round()}' : '--',
            unit: 'm/h',
            subLabel: 'fenêtre 60 s',
          ),
        LiveMetricId.cadence => LiveMetricReading(
            id: id,
            label: id.label,
            value: cadenceSpm != null ? '${cadenceSpm!.round()}' : '--',
            unit: 'ppm',
          ),
        LiveMetricId.kickTurns => LiveMetricReading(
            id: id,
            label: id.shortLabel,
            value: '$kickTurnsCount',
          ),
        LiveMetricId.stopDuration => LiveMetricReading(
            id: id,
            label: id.shortLabel,
            value: _formatShortDuration(stopDurationS),
          ),
        LiveMetricId.slopeGrade => LiveMetricReading(
            id: id,
            label: id.shortLabel,
            value: slopeGradeDeg != null
                ? '${slopeGradeDeg!.abs().round()}'
                : '--',
            unit: '°',
          ),
        LiveMetricId.glideRatio => LiveMetricReading(
            id: id,
            label: id.label,
            value: glideRatioPct != null ? '${glideRatioPct!.round()}' : '--',
            unit: '%',
          ),
        LiveMetricId.flatGlide => LiveMetricReading(
            id: id,
            label: id.label,
            value: flatGlidePct != null ? '${flatGlidePct!.round()}' : '--',
            unit: '%',
          ),
        LiveMetricId.cycleLength => LiveMetricReading(
            id: id,
            label: id.shortLabel,
            value:
                cycleLengthM != null ? cycleLengthM!.toStringAsFixed(1) : '--',
            unit: 'm',
          ),
        LiveMetricId.pushEdgeAngle => LiveMetricReading(
            id: id,
            label: id.shortLabel,
            value: pushEdgeDeg != null ? '${pushEdgeDeg!.round()}' : '--',
            unit: '°',
          ),
        LiveMetricId.slipCount => LiveMetricReading(
            id: id,
            label: id.shortLabel,
            value: '$slipCount',
          ),
        LiveMetricId.dualSyncMs => LiveMetricReading(
            id: id,
            label: id.shortLabel,
            value: dualSyncMs != null ? dualSyncMs!.toStringAsFixed(1) : '--',
            unit: 'ms',
            tone: dualSyncMs == null
                ? LiveMetricTone.neutral
                : dualSyncMs! < 5.0
                    ? LiveMetricTone.good
                    : dualSyncMs! <= 10.0
                        ? LiveMetricTone.warn
                        : LiveMetricTone.alert,
          ),
      };

  static String _formatPace(double? speedKmh) {
    if (speedKmh == null || speedKmh < 1.5) {
      return '--:--';
    }
    final minPerKm = 60.0 / speedKmh;
    if (minPerKm > 30.0) {
      return '--:--';
    }
    final mins = minPerKm.floor();
    final secs = ((minPerKm - mins) * 60.0).round().clamp(0, 59);
    return '$mins:${secs.toString().padLeft(2, '0')}';
  }

  static String _formatShortDuration(double seconds) {
    final s = math.max(0, seconds.round());
    final m = s ~/ 60;
    final rem = s % 60;
    return '$m:${rem.toString().padLeft(2, '0')}';
  }
}

/// Stateful online multi-discipline telemetry tracker fed by 104 Hz BLE IMU
/// samples and phone GPS/barometer updates.
class LiveTelemetryEngine {
  // Kinematics
  double? _speedKmh;
  double? _lastSpeedFixS;
  double _maxSpeedKmh = 0.0;
  double? _altitudeM;
  double? _altAnchorM;
  double _verticalDropM = 0.0;
  double _elevationGainM = 0.0;
  double _distanceKm = 0.0;
  double? _slopeGradeDeg;
  int _runsCount = 0;
  bool _inActiveDescent = false;
  double _descentAccumM = 0.0;
  final List<(double tS, double altM)> _vamWindow = [];

  // Raw latest IMU
  int? _vibMg;
  double? _loadG;
  double? _rollDps;
  double? _dualSyncMs;

  // Turn tracking (independent of audio coaching mode)
  double _smoothEdgeDeg = 0.0;
  int _activeTurnSign = 0;
  double _turnStartS = 0.0;
  double _turnPeakEdgeDeg = 0.0;
  double _turnVibSumMg = 0.0;
  int _turnVibCount = 0;
  double? _flatStartS;
  double? _lastFlatTransitionS;
  int _turnsCount = 0;
  double? _lastTurnEdgeDeg;
  double? _maxEdgeDeg;
  final List<double> _recentCarvingPcts = [];
  final List<double> _recentTurnDurationsS = [];
  final List<double> _leftPeaksDeg = [];
  final List<double> _rightPeaksDeg = [];

  // Snow proxy & pitch stability
  final List<double> _recentNormVibG = [];
  final List<double> _recentPitchDeg = [];

  // Online jump detector (freefall OR vib_collapse + >= 16g saturation)
  bool _inAir = false;
  bool _airHadFreefall = false;
  double _airStartS = 0.0;
  double _airYawDeg = 0.0;
  double _airPitchDeg = 0.0;
  double _airRollDeg = 0.0;
  double? _prevSampleS;
  bool _pendingLandingCheck = false;
  double _pendingAirTimeS = 0.0;
  double _pendingLandingDeadlineS = 0.0;
  double _pendingLandingPeakG = 0.0;
  bool _pendingLandingSat16g = false;
  double _pendingYawDeg = 0.0;
  double _pendingPitchDeg = 0.0;
  double _pendingRollDeg = 0.0;
  int _jumpsCount = 0;
  double? _lastJumpAirtimeS;
  String? _lastJumpTrick;
  double? _lastJumpImpactG;
  bool _lastJumpSaturated16g = false;
  double _maxAirtimeS = 0.0;
  int _spinJumpsCount = 0;
  int _completedSpinCount = 0;
  int _mogulSamples = 0;
  int _mogulContactSamples = 0;

  // Rando & Nordic trackers
  double _stopDurationS = 0.0;
  double _kickYawAccumDeg = 0.0;
  double _kickWindowStartS = 0.0;
  double _lastKickTurnS = -999.0;
  int _kickTurnsCount = 0;
  bool _strideAbove = false;
  double? _lastStrideCrossS;
  final List<double> _strideIntervalsS = [];
  int _nordicTotalSamples = 0;
  int _nordicGlideSamples = 0;
  int _nordicFlatGlideSamples = 0;
  double _pushEdgeSumDeg = 0.0;
  int _pushEdgeCount = 0;
  int _slipCount = 0;
  bool _wasSlip = false;

  void reset() {
    _speedKmh = null;
    _lastSpeedFixS = null;
    _maxSpeedKmh = 0.0;
    _altitudeM = null;
    _altAnchorM = null;
    _verticalDropM = 0.0;
    _elevationGainM = 0.0;
    _distanceKm = 0.0;
    _slopeGradeDeg = null;
    _runsCount = 0;
    _inActiveDescent = false;
    _descentAccumM = 0.0;
    _vamWindow.clear();

    _vibMg = null;
    _loadG = null;
    _rollDps = null;
    _dualSyncMs = null;

    _smoothEdgeDeg = 0.0;
    _activeTurnSign = 0;
    _turnStartS = 0.0;
    _turnPeakEdgeDeg = 0.0;
    _turnVibSumMg = 0.0;
    _turnVibCount = 0;
    _flatStartS = null;
    _lastFlatTransitionS = null;
    _turnsCount = 0;
    _lastTurnEdgeDeg = null;
    _maxEdgeDeg = null;
    _recentCarvingPcts.clear();
    _recentTurnDurationsS.clear();
    _leftPeaksDeg.clear();
    _rightPeaksDeg.clear();

    _recentNormVibG.clear();
    _recentPitchDeg.clear();

    _inAir = false;
    _airHadFreefall = false;
    _airStartS = 0.0;
    _airYawDeg = 0.0;
    _airPitchDeg = 0.0;
    _airRollDeg = 0.0;
    _prevSampleS = null;
    _pendingLandingCheck = false;
    _pendingAirTimeS = 0.0;
    _pendingLandingDeadlineS = 0.0;
    _pendingLandingPeakG = 0.0;
    _pendingLandingSat16g = false;
    _pendingYawDeg = 0.0;
    _pendingPitchDeg = 0.0;
    _pendingRollDeg = 0.0;
    _jumpsCount = 0;
    _lastJumpAirtimeS = null;
    _lastJumpTrick = null;
    _lastJumpImpactG = null;
    _lastJumpSaturated16g = false;
    _maxAirtimeS = 0.0;
    _spinJumpsCount = 0;
    _completedSpinCount = 0;
    _mogulSamples = 0;
    _mogulContactSamples = 0;

    _stopDurationS = 0.0;
    _kickYawAccumDeg = 0.0;
    _kickWindowStartS = 0.0;
    _lastKickTurnS = -999.0;
    _kickTurnsCount = 0;
    _strideAbove = false;
    _lastStrideCrossS = null;
    _strideIntervalsS.clear();
    _nordicTotalSamples = 0;
    _nordicGlideSamples = 0;
    _nordicFlatGlideSamples = 0;
    _pushEdgeSumDeg = 0.0;
    _pushEdgeCount = 0;
    _slipCount = 0;
    _wasSlip = false;
  }

  void setDualSyncMs(double? syncMs) {
    _dualSyncMs = syncMs;
  }

  /// Updates kinematics from phone GPS/barometer fixes.
  void updateKinematics({
    required double timeS,
    double? speedMps,
    double? altitudeM,
    double? deltaDistM,
    double? deltaAltM,
  }) {
    if (speedMps != null && speedMps.isFinite && speedMps >= 0) {
      final kmh = speedMps * 3.6;
      _speedKmh = kmh;
      _lastSpeedFixS = timeS;
      if (kmh > _maxSpeedKmh) {
        _maxSpeedKmh = kmh;
      }
    }
    if (deltaDistM != null && deltaDistM.isFinite && deltaDistM >= 0) {
      _distanceKm += deltaDistM / 1000.0;
    }
    if (deltaAltM != null &&
        deltaAltM.isFinite &&
        deltaDistM != null &&
        deltaDistM > 2.0) {
      final gradeRad = math.atan2(deltaAltM.abs(), deltaDistM);
      _slopeGradeDeg = gradeRad * 180.0 / math.pi;
    }
    if (altitudeM != null && altitudeM.isFinite) {
      // Hysteresis anchor (0.8 m) rejects baro/GPS jitter while accurately
      // accumulating slow ski-touring climbs (e.g. 0.25 m/s = 900 m/h VAM).
      final anchor = _altAnchorM;
      if (anchor == null) {
        _altAnchorM = altitudeM;
      } else {
        final step = altitudeM - anchor;
        if (step.abs() >= 0.8 && step.abs() < 40.0) {
          if (step < 0) {
            _verticalDropM += -step;
            _descentAccumM += -step;
            if (!_inActiveDescent && _descentAccumM >= 25.0) {
              _inActiveDescent = true;
              _runsCount++;
            }
          } else {
            _elevationGainM += step;
            if (_inActiveDescent && step > 1.5) {
              _inActiveDescent = false;
              _descentAccumM = 0.0;
            }
          }
          _altAnchorM = altitudeM;
        }
      }
      _altitudeM = altitudeM;
      _vamWindow.add((timeS, altitudeM));
      while (_vamWindow.length > 2 && timeS - _vamWindow.first.$1 > 65.0) {
        _vamWindow.removeAt(0);
      }
    }
  }

  /// Feeds one 104 Hz primary IMU sample into all real-time estimators.
  void addImuSample({
    required double timeS,
    required Vec3 accelG,
    required Vec3 gyroDps,
    required int vibRmsMg,
    bool isAutoPaused = false,
  }) {
    final rawDt =
        _prevSampleS != null ? (timeS - _prevSampleS!) : (1.0 / 104.0);
    final hasTimeGap = _prevSampleS != null && (rawDt <= 0.0 || rawDt > 0.15);
    final dt = rawDt.clamp(0.0, 0.25);
    _prevSampleS = timeS;

    final accNormG = accelG.norm;
    final axisMaxG = math.max(
      accelG.x.abs(),
      math.max(accelG.y.abs(), accelG.z.abs()),
    );
    final omegaRads = gyroDps.norm * math.pi / 180.0;
    final spinFlipOmegaRads = math.sqrt(
          gyroDps.y * gyroDps.y + gyroDps.z * gyroDps.z,
        ) *
        math.pi /
        180.0;
    final vibG = vibRmsMg / 1000.0;

    _vibMg = vibRmsMg;
    _loadG = accNormG;
    _rollDps = gyroDps.x;

    // 1. Online edge & pitch proxies
    final rawEdgeDeg =
        math.atan2(accelG.y, math.max(0.25, accelG.z.abs())) * 180.0 / math.pi;
    _smoothEdgeDeg = 0.85 * _smoothEdgeDeg + 0.15 * rawEdgeDeg;
    final rawPitchDeg =
        math.atan2(accelG.x, math.max(0.25, accelG.z.abs())) * 180.0 / math.pi;
    _pushBounded(_recentPitchDeg, rawPitchDeg, 120);

    // Snow hardness proxy (normalized at 10 m/s when speed known)
    if (!isAutoPaused) {
      final speedMps = (_speedKmh ?? 0.0) / 3.6;
      final normVib =
          speedMps >= 3.0 ? vibG / math.max(speedMps / 10.0, 0.5) : vibG;
      _pushBounded(_recentNormVibG, normVib, 160);
    }

    // 2. Turn segmentation + flat transition time
    final absEdge = _smoothEdgeDeg.abs();
    final sign = _smoothEdgeDeg >= 0 ? 1 : -1;

    if (absEdge < 5.0 && !isAutoPaused) {
      _flatStartS ??= timeS;
    } else if (_flatStartS != null) {
      final flatDur = timeS - _flatStartS!;
      if (flatDur >= 0.04 && flatDur <= 2.5) {
        _lastFlatTransitionS = flatDur;
      }
      _flatStartS = null;
    }

    if (_activeTurnSign == 0) {
      if (absEdge >= 15.0 && !isAutoPaused) {
        _activeTurnSign = sign;
        _turnStartS = timeS;
        _turnPeakEdgeDeg = absEdge;
        _turnVibSumMg = vibRmsMg.toDouble();
        _turnVibCount = 1;
      }
    } else if (sign == _activeTurnSign && absEdge >= 8.0 && !isAutoPaused) {
      if (absEdge > _turnPeakEdgeDeg) {
        _turnPeakEdgeDeg = absEdge;
      }
      _turnVibSumMg += vibRmsMg.toDouble();
      _turnVibCount++;
    } else {
      final dur = timeS - _turnStartS;
      if (dur >= 0.40 && _turnPeakEdgeDeg >= 15.0 && _turnVibCount > 0) {
        final meanVib = _turnVibSumMg / _turnVibCount;
        // Calibrated for real winter snow boot vibrations (~350 mg clean carving .. ~1500 mg skidding).
        final carvingPct =
            ((1.0 - (meanVib - 350.0) / 1150.0).clamp(0.0, 1.0)) * 100.0;
        _turnsCount++;
        _lastTurnEdgeDeg = _turnPeakEdgeDeg;
        if (_maxEdgeDeg == null || _turnPeakEdgeDeg > _maxEdgeDeg!) {
          _maxEdgeDeg = _turnPeakEdgeDeg;
        }
        _pushBounded(_recentCarvingPcts, carvingPct, 12);
        _pushBounded(_recentTurnDurationsS, dur, 16);
        if (_activeTurnSign < 0) {
          _pushBounded(_leftPeaksDeg, _turnPeakEdgeDeg, 24);
        } else {
          _pushBounded(_rightPeaksDeg, _turnPeakEdgeDeg, 24);
        }
      }
      _activeTurnSign = (absEdge >= 15.0 && !isAutoPaused) ? sign : 0;
      if (_activeTurnSign != 0) {
        _turnStartS = timeS;
        _turnPeakEdgeDeg = absEdge;
        _turnVibSumMg = vibRmsMg.toDouble();
        _turnVibCount = 1;
      }
    }

    // 3. Online Jump detection (freefall OR vib_collapse during 3D rotation + >= 16g)
    // Rejects walking footsteps (speed < 10.8 km/h when known, or vib_collapse without >= 120° rotation)
    // and breaks airborne tracking on any BLE timestamp gap (> 0.15 s) or airtime > 4.0 s.
    final hasFreshSpeed = _speedKmh != null &&
        _lastSpeedFixS != null &&
        (timeS - _lastSpeedFixS!).abs() <= 5.0;
    final speedOkForJump = !hasFreshSpeed || _speedKmh! >= 10.8;
    final isFreefallSample = accNormG < 0.35;
    final isRotAirSample = vibG < 0.025 && spinFlipOmegaRads >= 3.0;
    final isAirSample = !isAutoPaused &&
        !hasTimeGap &&
        speedOkForJump &&
        (isFreefallSample || isRotAirSample);
    if (isAirSample) {
      if (!_inAir) {
        _inAir = true;
        _airHadFreefall = false;
        _airStartS = timeS;
        _airYawDeg = 0.0;
        _airPitchDeg = 0.0;
        _airRollDeg = 0.0;
      }
      if (isFreefallSample) {
        _airHadFreefall = true;
      }
      _airRollDeg += gyroDps.x * dt;
      _airPitchDeg += gyroDps.y * dt;
      _airYawDeg += gyroDps.z * dt;
    } else if (_inAir) {
      final airDur = timeS - _airStartS;
      final hadFreefall = _airHadFreefall;
      _inAir = false;
      _airHadFreefall = false;
      final maxRotDeg = math.max(
        _airRollDeg.abs(),
        math.max(_airPitchDeg.abs(), _airYawDeg.abs()),
      );
      if (!hasTimeGap &&
          airDur >= 0.25 &&
          airDur <= 4.0 &&
          (hadFreefall || maxRotDeg >= 120.0)) {
        _pendingLandingCheck = true;
        _pendingAirTimeS = airDur;
        _pendingLandingDeadlineS = timeS + 0.35;
        _pendingLandingPeakG = accNormG;
        _pendingLandingSat16g = axisMaxG >= 15.6 || accNormG >= 15.6;
        _pendingYawDeg = _airYawDeg;
        _pendingPitchDeg = _airPitchDeg;
        _pendingRollDeg = _airRollDeg;
      }
    }

    if (_pendingLandingCheck) {
      if (accNormG > _pendingLandingPeakG) {
        _pendingLandingPeakG = accNormG;
      }
      if (axisMaxG >= 15.6 || accNormG >= 15.6) {
        _pendingLandingSat16g = true;
      }
      if (timeS >= _pendingLandingDeadlineS) {
        _pendingLandingCheck = false;
        if (_pendingLandingPeakG >= 1.6) {
          _jumpsCount++;
          _lastJumpAirtimeS = _pendingAirTimeS;
          _lastJumpImpactG = _pendingLandingPeakG;
          _lastJumpSaturated16g = _pendingLandingSat16g;
          _lastJumpTrick = classifyTrick(
            _pendingYawDeg,
            _pendingPitchDeg,
            _pendingRollDeg,
          );
          if (_pendingAirTimeS > _maxAirtimeS) {
            _maxAirtimeS = _pendingAirTimeS;
          }
          if (_pendingYawDeg.abs() >= 90.0) {
            _spinJumpsCount++;
            final nearest180 = (_pendingYawDeg.abs() / 180.0).round() * 180.0;
            if ((_pendingYawDeg.abs() - nearest180).abs() <= 30.0) {
              _completedSpinCount++;
            }
          }
        }
      }
    }

    // Mogul snow contact ratio
    if (!isAutoPaused) {
      _mogulSamples++;
      if (accNormG > 0.65) {
        _mogulContactSamples++;
      }
    }

    // 4. Rando & Nordic online estimators
    if (omegaRads < 0.12) {
      _stopDurationS += dt;
    }

    // Cadence via gyro norm rising-edge crossings (0.35 - 2.2 Hz band)
    if (omegaRads > 0.75 && !_strideAbove) {
      _strideAbove = true;
      if (_lastStrideCrossS != null) {
        final interval = timeS - _lastStrideCrossS!;
        if (interval >= 0.45 && interval <= 2.8) {
          _pushBounded(_strideIntervalsS, interval, 12);
        }
      }
      _lastStrideCrossS = timeS;
    } else if (omegaRads < 0.40) {
      _strideAbove = false;
    }

    // Kick turns (~180° yaw at low speed)
    final slowSpeed = (_speedKmh ?? 0.0) < 4.5;
    if (slowSpeed && !isAutoPaused) {
      if (timeS - _kickWindowStartS > 8.0) {
        _kickWindowStartS = timeS;
        _kickYawAccumDeg = 0.0;
      }
      _kickYawAccumDeg += gyroDps.z * dt;
      if (_kickYawAccumDeg.abs() >= 135.0 && (timeS - _lastKickTurnS) > 3.0) {
        _kickTurnsCount++;
        _lastKickTurnS = timeS;
        _kickYawAccumDeg = 0.0;
        _kickWindowStartS = timeS;
      }
    } else {
      _kickYawAccumDeg = 0.0;
      _kickWindowStartS = timeS;
    }

    // Nordic glide / flat-glide / ZUPT slip proxy
    if (!isAutoPaused && omegaRads >= 0.08) {
      _nordicTotalSamples++;
      final isZupt = omegaRads < 0.35 && (accNormG - 1.0).abs() < 0.12;
      final isRecovery = !isZupt && omegaRads > 1.2;
      final isGlide = !isZupt && !isRecovery;
      if (isGlide) {
        _nordicGlideSamples++;
        if (absEdge < 5.0) {
          _nordicFlatGlideSamples++;
        }
      }
      if (absEdge >= 12.0) {
        _pushEdgeSumDeg += absEdge;
        _pushEdgeCount++;
      }
      final isSlip =
          !isZupt && omegaRads < 0.8 && (accNormG - 1.0).abs() > 0.35;
      if (isSlip && !_wasSlip) {
        _slipCount++;
      }
      _wasSlip = isSlip;
    }
  }

  /// Builds an immutable [LiveSessionMetrics] snapshot for the UI.
  LiveSessionMetrics snapshot() {
    double? vam;
    if (_vamWindow.length >= 2) {
      final dt = _vamWindow.last.$1 - _vamWindow.first.$1;
      if (dt >= 8.0) {
        final dAlt = _vamWindow.last.$2 - _vamWindow.first.$2;
        if (dAlt > 0.5) {
          vam = dAlt / (dt / 3600.0);
        }
      }
    }

    double? symPct;
    if (_leftPeaksDeg.isNotEmpty && _rightPeaksDeg.isNotEmpty) {
      final ml = _mean(_leftPeaksDeg)!;
      final mr = _mean(_rightPeaksDeg)!;
      symPct = (1.0 - (ml - mr).abs() / math.max(math.max(ml, mr), 1e-3)).clamp(
            0.0,
            1.0,
          ) *
          100.0;
    }

    double? rhythmCv;
    if (_recentTurnDurationsS.length >= 3) {
      final m = _mean(_recentTurnDurationsS)!;
      if (m > 1e-3) {
        rhythmCv = _std(_recentTurnDurationsS, m) / m;
      }
    }

    String? snowLabel;
    if (_recentNormVibG.length >= 15) {
      final med = _median(_recentNormVibG);
      snowLabel = med < 0.06
          ? 'Poudreuse'
          : med < 0.16
              ? 'Variable'
              : 'Neige dure';
    }

    double? pitchOsc;
    if (_recentPitchDeg.length >= 10) {
      final m = _mean(_recentPitchDeg)!;
      pitchOsc = _std(_recentPitchDeg, m);
    }

    double? cadenceSpm;
    double? cycleLengthM;
    if (_strideIntervalsS.isNotEmpty) {
      final meanInt = _mean(_strideIntervalsS)!;
      if (meanInt > 0.2) {
        cadenceSpm = 60.0 / meanInt;
        if (_speedKmh != null && _speedKmh! > 1.0) {
          cycleLengthM = (_speedKmh! / 3.6) * meanInt;
        }
      }
    }

    final glidePct = _nordicTotalSamples >= 20
        ? 100.0 * _nordicGlideSamples / _nordicTotalSamples
        : null;
    final flatGlidePct = _nordicGlideSamples >= 10
        ? 100.0 * _nordicFlatGlideSamples / _nordicGlideSamples
        : null;

    return LiveSessionMetrics(
      speedKmh: _speedKmh,
      maxSpeedKmh: _maxSpeedKmh,
      altitudeM: _altitudeM,
      verticalDropM: _verticalDropM,
      elevationGainM: _elevationGainM,
      distanceKm: _distanceKm,
      vamMph: vam,
      slopeGradeDeg: _slopeGradeDeg,
      runsCount: _runsCount,
      turnsCount: _turnsCount,
      lastTurnEdgeDeg: _lastTurnEdgeDeg,
      maxEdgeDeg: _maxEdgeDeg,
      rollingCarvingPct: _mean(_recentCarvingPcts),
      symmetryPct: symPct,
      lastFlatTransitionS: _lastFlatTransitionS,
      rhythmCv: rhythmCv,
      snowProxyLabel: snowLabel,
      pitchOscDeg: pitchOsc,
      vibMg: _vibMg,
      loadG: _loadG,
      rollDps: _rollDps,
      jumpsCount: _jumpsCount,
      lastJumpAirtimeS: _lastJumpAirtimeS,
      lastJumpTrick: _lastJumpTrick,
      lastJumpImpactG: _lastJumpImpactG,
      lastJumpSaturated16g: _lastJumpSaturated16g,
      maxAirtimeS: _maxAirtimeS,
      completedRotationsPct: _spinJumpsCount > 0
          ? 100.0 * _completedSpinCount / _spinJumpsCount
          : null,
      mogulContactPct: _mogulSamples >= 30
          ? 100.0 * _mogulContactSamples / _mogulSamples
          : null,
      cadenceSpm: cadenceSpm,
      kickTurnsCount: _kickTurnsCount,
      stopDurationS: _stopDurationS,
      glideRatioPct: glidePct,
      flatGlidePct: flatGlidePct,
      pushEdgeDeg:
          _pushEdgeCount >= 10 ? _pushEdgeSumDeg / _pushEdgeCount : null,
      cycleLengthM: cycleLengthM,
      slipCount: _slipCount,
      dualSyncMs: _dualSyncMs,
    );
  }

  static void _pushBounded(List<double> list, double v, int maxLen) {
    list.add(v);
    if (list.length > maxLen) {
      list.removeAt(0);
    }
  }

  static double? _mean(List<double> values) {
    if (values.isEmpty) {
      return null;
    }
    var sum = 0.0;
    for (final v in values) {
      sum += v;
    }
    return sum / values.length;
  }

  static double _std(List<double> values, double mean) {
    var sumSq = 0.0;
    for (final v in values) {
      final d = v - mean;
      sumSq += d * d;
    }
    return math.sqrt(sumSq / values.length);
  }

  static double _median(List<double> values) {
    final sorted = List<double>.from(values)..sort();
    final mid = sorted.length ~/ 2;
    return sorted.length.isOdd
        ? sorted[mid]
        : 0.5 * (sorted[mid - 1] + sorted[mid]);
  }
}
