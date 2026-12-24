import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:slope_mobile/core/formats/gps_formats.dart';
import 'package:slope_mobile/services/barometer_service.dart';

/// Single phone GPS fix recorded during a live ski session (with barometer-fused altitude).
class GpsFix {
  const GpsFix({
    required this.unixS,
    required this.latDeg,
    required this.lonDeg,
    required this.altM,
    required this.speedMps,
  });

  final double unixS;
  final double latDeg;
  final double lonDeg;
  final double altM;
  final double speedMps;
}

/// Abstract GPS (+ optional barometer) recorder interface for clean unit testing.
abstract class SlopeLocationService {
  bool get isRecording;
  int get pointCount;
  List<GpsFix> get liveFixes;
  GpsFix? get latestFix;
  bool get isBarometerActive;
  double? get liveBaroPressureHpa;
  double? get liveBaroAltDeltaM;

  Future<bool> startRecording({
    bool useBarometer = true,
    void Function({double? altM, double? speedMps})? onKinematics,
    void Function(GpsFix fix)? onFix,
  });

  Future<GpsTrack?> stopRecording();
  Future<void> dispose();
}

/// Production GPS recorder powered by `geolocator` + iPhone `CMAltimeter`
/// barometer fusion for ±0.1 m vertical precision in background mode.
class GeolocatorLocationService implements SlopeLocationService {
  GeolocatorLocationService({SlopeBarometerService? barometerService})
      : _barometer = barometerService ?? PlatformBarometerService();

  final SlopeBarometerService _barometer;
  final BaroGpsAltitudeFuser _altFuser = BaroGpsAltitudeFuser();

  StreamSubscription<Position>? _gpsSub;
  StreamSubscription<BarometerSample>? _baroSub;
  final List<GpsFix> _fixes = <GpsFix>[];
  bool _baroActive = false;

  @override
  bool get isRecording => _gpsSub != null;

  @override
  int get pointCount => _fixes.length;

  @override
  List<GpsFix> get liveFixes => List.unmodifiable(_fixes);

  @override
  GpsFix? get latestFix => _fixes.isNotEmpty ? _fixes.last : null;

  @override
  bool get isBarometerActive => _baroActive;

  @override
  double? get liveBaroPressureHpa => _altFuser.latestSample?.pressureHpa;

  @override
  double? get liveBaroAltDeltaM => _altFuser.latestSample?.relativeAltM;

  @override
  Future<bool> startRecording({
    bool useBarometer = true,
    void Function({double? altM, double? speedMps})? onKinematics,
    void Function(GpsFix fix)? onFix,
  }) async {
    _altFuser.reset();
    _baroActive = false;

    if (useBarometer && await _barometer.isAvailable()) {
      _baroActive = true;
      _baroSub = _barometer.samples.listen((sample) {
        _altFuser.updateBarometer(sample);
        final absAlt = _altFuser.currentAbsoluteAltM;
        if (absAlt != null) {
          onKinematics?.call(altM: absAlt);
        }
      });
    }

    if (kIsWeb || Platform.isLinux) {
      return false;
    }

    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      await _stopBarometer();
      return false;
    }

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      await _stopBarometer();
      return false;
    }

    _fixes.clear();
    final LocationSettings settings;
    if (Platform.isIOS) {
      settings = AppleSettings(
        accuracy: LocationAccuracy.bestForNavigation,
        activityType: ActivityType.fitness,
        showBackgroundLocationIndicator: true,
      );
    } else if (Platform.isAndroid) {
      settings = AndroidSettings(
        accuracy: LocationAccuracy.bestForNavigation,
        intervalDuration: const Duration(seconds: 1),
        foregroundNotificationConfig: const ForegroundNotificationConfig(
          notificationTitle: 'Slope — Enregistrement ski actif',
          notificationText: 'Suivi GPS + baromètre + capteurs BLE',
          enableWakeLock: true,
        ),
      );
    } else {
      settings = const LocationSettings(
        accuracy: LocationAccuracy.bestForNavigation,
      );
    }

    _gpsSub = Geolocator.getPositionStream(locationSettings: settings).listen(
      (pos) {
        final fusedAltM = _baroActive
            ? _altFuser.fuseGpsAltitude(pos.altitude)
            : pos.altitude;
        final speedMps = pos.speed >= 0 ? pos.speed : double.nan;
        final fix = GpsFix(
          unixS: pos.timestamp.toUtc().millisecondsSinceEpoch / 1000.0,
          latDeg: pos.latitude,
          lonDeg: pos.longitude,
          altM: fusedAltM,
          speedMps: speedMps,
        );
        _fixes.add(fix);
        onKinematics?.call(
          altM: fusedAltM,
          speedMps: speedMps.isFinite ? speedMps : null,
        );
        onFix?.call(fix);
      },
      onError: (_) {},
    );
    return true;
  }

  Future<void> _stopBarometer() async {
    await _baroSub?.cancel();
    _baroSub = null;
    _baroActive = false;
  }

  @override
  Future<GpsTrack?> stopRecording() async {
    final wasRecording = _gpsSub != null;
    await _gpsSub?.cancel();
    _gpsSub = null;
    await _stopBarometer();
    _altFuser.reset();

    if (!wasRecording || _fixes.length < 2) {
      _fixes.clear();
      return null;
    }

    final snapshot = List<GpsFix>.from(_fixes);
    _fixes.clear();
    return buildGpsTrackFromGeodetic(
      tUnixS: [for (final f in snapshot) f.unixS],
      latDeg: [for (final f in snapshot) f.latDeg],
      lonDeg: [for (final f in snapshot) f.lonDeg],
      altM: [for (final f in snapshot) f.altM],
      speedMps: [for (final f in snapshot) f.speedMps],
    );
  }

  @override
  Future<void> dispose() async {
    await _gpsSub?.cancel();
    _gpsSub = null;
    await _stopBarometer();
    _altFuser.reset();
    _fixes.clear();
  }
}
