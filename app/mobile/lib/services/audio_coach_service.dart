import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:slope_mobile/core/dsp/metrics.dart';
import 'package:slope_mobile/core/math/vec3.dart';
import 'package:slope_mobile/core/models/ski_session.dart';

/// Concise, numbers-only French telemetry formatter for audio coaching.
/// Zero fluff or praise: delivers pure actionable metrics in the earbuds.
abstract final class TelemetrySpeechFormatter {
  static String formatTurnCue({
    required AudioCoachFocus focus,
    required double peakEdgeDeg,
    required double carvingPct,
    double? leftMeanDeg,
    double? rightMeanDeg,
  }) =>
      switch (focus) {
        AudioCoachFocus.edgeAngle => '${peakEdgeDeg.round()} degrés',
        AudioCoachFocus.carving => 'Carving ${carvingPct.round()} pour cent',
        AudioCoachFocus.symmetry =>
          (leftMeanDeg != null && rightMeanDeg != null)
              ? 'Gauche ${leftMeanDeg.round()}, droite ${rightMeanDeg.round()}'
              : '${peakEdgeDeg.round()} degrés',
      };

  static String formatEndOfRunCue({
    double? slopeScore,
    double? meanEdgeDeg,
    double? carvingPct,
    double? maxSpeedKmh,
    double? dropM,
  }) {
    final parts = <String>[];
    if (slopeScore != null && slopeScore > 0) {
      parts.add('Score ${slopeScore.round()}');
    }
    if (meanEdgeDeg != null && meanEdgeDeg > 0) {
      parts.add('Carre ${meanEdgeDeg.round()} degrés');
    }
    if (carvingPct != null && carvingPct > 0) {
      parts.add('Carving ${carvingPct.round()} pour cent');
    }
    if (maxSpeedKmh != null && maxSpeedKmh >= 10) {
      parts.add('${maxSpeedKmh.round()} kilomètres heure');
    }
    if (dropM != null && dropM >= 20) {
      parts.add('Moins ${dropM.round()} mètres');
    }
    return parts.join('. ');
  }

  /// Short external-cue spoken prompt for a persistent Piste defect (`docs/model.md` § 8.5).
  static String formatDiagnosticCue(PisteFocusFeedback focus) =>
      '${focus.title}. ${focus.message}';
}

/// Abstract audio speech service for clean dependency injection & testing.
abstract class SlopeAudioCoachService {
  Future<void> speak(
    String text, {
    bool duckMusic = true,
    String language = 'fr-FR',
    double rate = 0.54,
  });

  Future<void> stop();
}

/// Native iOS `AVSpeechSynthesizer` (with `AVAudioSession` music ducking)
/// and optional `spd-say` fallback on Linux desktop.
class PlatformAudioCoachService implements SlopeAudioCoachService {
  static const MethodChannel _channel = MethodChannel('slope/tts');

  @override
  Future<void> speak(
    String text, {
    bool duckMusic = true,
    String language = 'fr-FR',
    double rate = 0.54,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty || kIsWeb) {
      return;
    }
    if (Platform.isIOS) {
      try {
        await _channel.invokeMethod<bool>('speak', <String, Object>{
          'text': trimmed,
          'language': language,
          'duckMusic': duckMusic,
          'rate': rate,
        });
      } on MissingPluginException {
        // Ignore on unsupported runner.
      } catch (_) {}
      return;
    }
    if (Platform.isLinux) {
      // Optional non-blocking speech on Fedora desktop if speech-dispatcher exists.
      try {
        await Process.start('spd-say', ['-l', 'fr', trimmed]);
      } catch (_) {}
    }
  }

  @override
  Future<void> stop() async {
    if (kIsWeb || !Platform.isIOS) {
      return;
    }
    try {
      await _channel.invokeMethod<bool>('stop');
    } on MissingPluginException {
      // Ignore.
    } catch (_) {}
  }
}

/// Lightweight online turn & descent tracker fed by 104 Hz BLE packets and
/// optional GPS/barometer telemetry to emit concise audio cues live or at end-of-run.
class LiveRunTelemetryTracker {
  LiveRunTelemetryTracker({
    this.minCueIntervalS = 1.8,
    this.endOfRunStillS = 4.0,
    this.diagnosticCooldownS = 30.0,
    this.minConsecutiveDefectTurns = 4,
    this.skierLevel = 2,
  });

  final double minCueIntervalS;
  final double endOfRunStillS;
  final double diagnosticCooldownS;
  final int minConsecutiveDefectTurns;
  final int skierLevel;

  // Turn tracking state
  double _smoothEdgeDeg = 0.0;
  int _activeTurnSign = 0; // -1 = left, +1 = right, 0 = neutral
  double _turnStartS = 0.0;
  double _turnPeakEdgeDeg = 0.0;
  double _turnVibSumMg = 0.0;
  int _turnVibCount = 0;
  double _lastCueTimeS = -999.0;
  double _lastDiagnosticCueTimeS = -999.0;
  final List<double> _recentSkidSeverities = [];

  // Current descent accumulation
  double? _runStartS;
  double _lastActiveMotionS = 0.0;
  bool _runAnnounced = false;
  final List<double> _turnEdgesDeg = [];
  final List<double> _turnCarvingPcts = [];
  final List<double> _leftPeaksDeg = [];
  final List<double> _rightPeaksDeg = [];

  // Optional GPS / Barometer kinematics
  double? _runPeakAltM;
  double? _lastAltM;
  double _runDropM = 0.0;
  double _runMaxSpeedKmh = 0.0;

  void reset() {
    _smoothEdgeDeg = 0.0;
    _activeTurnSign = 0;
    _turnStartS = 0.0;
    _turnPeakEdgeDeg = 0.0;
    _turnVibSumMg = 0.0;
    _turnVibCount = 0;
    _lastCueTimeS = -999.0;
    _lastDiagnosticCueTimeS = -999.0;
    _recentSkidSeverities.clear();
    _resetRunAccumulators();
  }

  /// Evaluates the 30 s / >= 4 consecutive turns diagnostic audio gate (`docs/model.md` § 8.5).
  /// Returns a concise external-cue prompt only when a defect persists with high data quality.
  String? evaluateLiveDiagnosticCue({
    required double timeS,
    required double qualityOverall,
  }) {
    if (skierLevel <= 1) {
      return null; // Pas de feedback d'angle/dérapage pour un débutant niveau 1
    }
    final ok = shouldEmitLiveAudioCue(
      _recentSkidSeverities,
      timeS - _lastDiagnosticCueTimeS,
      qualityOverall,
      minIntervalS: diagnosticCooldownS,
      minConsecutiveTurns: minConsecutiveDefectTurns,
    );
    if (!ok) {
      return null;
    }
    _lastDiagnosticCueTimeS = timeS;
    return 'Dérapage détecté sur $minConsecutiveDefectTurns virages. '
        'Cherche à dessiner deux rails fins dans la neige.';
  }

  void _resetRunAccumulators() {
    _runStartS = null;
    _runAnnounced = false;
    _turnEdgesDeg.clear();
    _turnCarvingPcts.clear();
    _leftPeaksDeg.clear();
    _rightPeaksDeg.clear();
    _runPeakAltM = _lastAltM;
    _runDropM = 0.0;
    _runMaxSpeedKmh = 0.0;
  }

  /// Updates live altitude (barometer-fused) and speed from phone GPS.
  void updateKinematics({double? altM, double? speedMps}) {
    if (altM != null && altM.isFinite) {
      if (_lastAltM != null && altM < _lastAltM!) {
        _runDropM += _lastAltM! - altM;
      }
      _runPeakAltM =
          _runPeakAltM == null ? altM : math.max(_runPeakAltM!, altM);
      _lastAltM = altM;
    }
    if (speedMps != null && speedMps.isFinite && speedMps > 0) {
      final kmh = speedMps * 3.6;
      if (kmh > _runMaxSpeedKmh) {
        _runMaxSpeedKmh = kmh;
      }
    }
  }

  /// Processes one 104 Hz sample and returns a spoken cue string if triggered.
  String? addSample({
    required double timeS,
    required Vec3 accelG,
    required Vec3 gyroDps,
    required int vibRmsMg,
    required AudioCoachMode mode,
    required AudioCoachFocus focus,
    bool isAutoPaused = false,
  }) {
    if (mode == AudioCoachMode.off) {
      return null;
    }

    // Fast tilt/edge proxy from lateral specific force + roll-rate sign.
    final rawEdgeDeg =
        math.atan2(accelG.y, math.max(0.25, accelG.z.abs())) * 180.0 / math.pi;
    _smoothEdgeDeg = 0.85 * _smoothEdgeDeg + 0.15 * rawEdgeDeg;

    final gyroMag = gyroDps.norm;
    final isMoving =
        !isAutoPaused && (gyroMag > 14.0 || _smoothEdgeDeg.abs() > 14.0);

    if (isMoving) {
      _runStartS ??= timeS;
      _lastActiveMotionS = timeS;
      _runAnnounced = false;
    }

    // Turn detection state machine (hysteresis: enter at 15°, exit below 8°).
    String? realtimeCue;
    final absEdge = _smoothEdgeDeg.abs();
    final sign = _smoothEdgeDeg >= 0 ? 1 : -1;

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
      // Turn completed!
      final dur = timeS - _turnStartS;
      if (dur >= 0.45 && _turnPeakEdgeDeg >= 15.0 && _turnVibCount > 0) {
        final meanVib = _turnVibSumMg / _turnVibCount;
        final carvingPct =
            ((1.0 - (meanVib - 60.0) / 240.0).clamp(0.0, 1.0)) * 100.0;
        _turnEdgesDeg.add(_turnPeakEdgeDeg);
        _turnCarvingPcts.add(carvingPct);
        // Sévérité sigmoïde de dérapage pour le gate temps réel (30 s / >= 4 virages)
        final skidSev =
            1.0 / (1.0 + math.exp(-(8.0 * ((1.0 - carvingPct / 100.0) - 0.45))));
        _recentSkidSeverities.add(skidSev);
        if (_recentSkidSeverities.length > 16) {
          _recentSkidSeverities.removeAt(0);
        }
        if (_activeTurnSign < 0) {
          _leftPeaksDeg.add(_turnPeakEdgeDeg);
        } else {
          _rightPeaksDeg.add(_turnPeakEdgeDeg);
        }

        if (mode == AudioCoachMode.realtime &&
            (timeS - _lastCueTimeS) >= minCueIntervalS) {
          _lastCueTimeS = timeS;
          realtimeCue = TelemetrySpeechFormatter.formatTurnCue(
            focus: focus,
            peakEdgeDeg: _turnPeakEdgeDeg,
            carvingPct: carvingPct,
            leftMeanDeg: _mean(_leftPeaksDeg),
            rightMeanDeg: _mean(_rightPeaksDeg),
          );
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

    if (realtimeCue != null) {
      return realtimeCue;
    }

    // Automatic end-of-run detection when skier stops / enters auto-pause.
    if (mode == AudioCoachMode.endOfRun &&
        !_runAnnounced &&
        _runStartS != null &&
        !isMoving) {
      final stillDur = timeS - _lastActiveMotionS;
      final runDur = _lastActiveMotionS - _runStartS!;
      final hasEnoughData = _turnEdgesDeg.length >= 2 || _runDropM >= 25.0;
      if (stillDur >= endOfRunStillS && runDur >= 8.0 && hasEnoughData) {
        final cue = _buildCurrentRunSummaryCue();
        _runAnnounced = true;
        _resetRunAccumulators();
        return cue;
      }
    }

    return null;
  }

  /// Flushes a final end-of-run readout on manual Stop if a run was recorded.
  String? flushEndOfRunCue(AudioCoachMode mode) {
    if (mode == AudioCoachMode.off || _runAnnounced) {
      return null;
    }
    if (_turnEdgesDeg.isEmpty && _runDropM < 20.0) {
      return null;
    }
    final cue = _buildCurrentRunSummaryCue();
    _runAnnounced = true;
    _resetRunAccumulators();
    return cue;
  }

  String? _buildCurrentRunSummaryCue() {
    final meanEdge = _mean(_turnEdgesDeg);
    final meanCarve = _mean(_turnCarvingPcts);
    double? score;
    if (meanEdge != null && meanCarve != null) {
      final cap = levelTargetEdgeDeg[skierLevel.clamp(1, 4)] ?? 60.0;
      final edgeTerm = (meanEdge / cap).clamp(0.0, 1.0) * 55.0;
      final carveTerm = (meanCarve / 100.0).clamp(0.0, 1.0) * 45.0;
      score = (edgeTerm + carveTerm).clamp(0.0, 100.0);
    }
    final text = TelemetrySpeechFormatter.formatEndOfRunCue(
      slopeScore: score,
      meanEdgeDeg: meanEdge,
      carvingPct: meanCarve,
      maxSpeedKmh: _runMaxSpeedKmh >= 10 ? _runMaxSpeedKmh : null,
      dropM: _runDropM >= 20 ? _runDropM : null,
    );
    return text.isEmpty ? null : text;
  }

  double? _mean(List<double> values) {
    if (values.isEmpty) {
      return null;
    }
    var sum = 0.0;
    for (final v in values) {
      sum += v;
    }
    return sum / values.length;
  }
}
