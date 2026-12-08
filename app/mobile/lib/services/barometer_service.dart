import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Single barometer reading from iPhone `CMAltimeter` (±0.1 m relative altitude).
class BarometerSample {
  const BarometerSample({
    required this.unixS,
    required this.relativeAltM,
    required this.pressureKpa,
  });

  final double unixS;
  final double relativeAltM;
  final double pressureKpa;

  double get pressureHpa => pressureKpa * 10.0;
}

/// Complementary barometer + GPS altitude fuser.
///
/// Anchors high-resolution `CMAltimeter` relative altitude (±0.1 m) to absolute
/// sea-level GPS elevation with a slow drift-correction gain (`alpha = 0.02`),
/// eliminating ±10 m GPS altitude jitter on slope angle and vertical drop.
class BaroGpsAltitudeFuser {
  BaroGpsAltitudeFuser({this.gpsAnchorGain = 0.02});

  final double gpsAnchorGain;
  double? _altOffsetM;
  BarometerSample? _latestBaro;

  BarometerSample? get latestSample => _latestBaro;

  void reset() {
    _altOffsetM = null;
    _latestBaro = null;
  }

  /// Updates the latest relative barometer reading.
  void updateBarometer(BarometerSample sample) {
    _latestBaro = sample;
  }

  /// Fuses a raw GPS altitude [gpsAltM] with the latest barometer reading.
  /// Returns [gpsAltM] unchanged if no barometer sample has been received yet.
  double fuseGpsAltitude(double gpsAltM) {
    final baro = _latestBaro;
    if (baro == null || !gpsAltM.isFinite) {
      return gpsAltM;
    }
    if (_altOffsetM == null) {
      _altOffsetM = gpsAltM - baro.relativeAltM;
      return gpsAltM;
    }
    final baroAbsM = _altOffsetM! + baro.relativeAltM;
    // Gently pull offset toward GPS to cancel long-term barometric weather drift
    // without letting single-fix GPS vertical noise corrupt slope gradients.
    final err = gpsAltM - baroAbsM;
    _altOffsetM = _altOffsetM! + gpsAnchorGain * err;
    return _altOffsetM! + baro.relativeAltM;
  }

  /// Current fused absolute altitude in meters (null before first GPS anchor).
  double? get currentAbsoluteAltM {
    final baro = _latestBaro;
    final off = _altOffsetM;
    if (baro == null || off == null) {
      return null;
    }
    return off + baro.relativeAltM;
  }
}

/// Abstract barometer sensor interface for deterministic unit testing.
abstract class SlopeBarometerService {
  Future<bool> isAvailable();
  Stream<BarometerSample> get samples;
}

/// Production iOS `CMAltimeter` bridge (safe no-op on Linux / unsupported devices).
class PlatformBarometerService implements SlopeBarometerService {
  static const MethodChannel _method = MethodChannel('slope/barometer');
  static const EventChannel _events = EventChannel('slope/barometer/stream');

  Stream<BarometerSample>? _broadcastStream;

  @override
  Future<bool> isAvailable() async {
    if (kIsWeb || !Platform.isIOS) {
      return false;
    }
    try {
      final res = await _method.invokeMethod<bool>('isAvailable');
      return res ?? false;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  @override
  Stream<BarometerSample> get samples {
    if (kIsWeb || !Platform.isIOS) {
      return const Stream<BarometerSample>.empty();
    }
    _broadcastStream ??= _events
        .receiveBroadcastStream()
        .where((event) => event is Map)
        .map((event) {
          final map = (event as Map).cast<Object?, Object?>();
          return BarometerSample(
            unixS: (map['unixS'] as num?)?.toDouble() ??
                DateTime.now().toUtc().millisecondsSinceEpoch / 1000.0,
            relativeAltM: (map['relativeAltM'] as num?)?.toDouble() ?? 0.0,
            pressureKpa: (map['pressureKpa'] as num?)?.toDouble() ?? 101.325,
          );
        })
        .handleError((Object _) {})
        .asBroadcastStream();
    return _broadcastStream!;
  }
}
