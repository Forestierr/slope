import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:slope_mobile/core/formats/gps_formats.dart';

/// Single phone GPS fix recorded during a live ski session.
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

/// Abstract GPS recorder interface for clean unit testing.
abstract class SlopeLocationService {
  bool get isRecording;
  int get pointCount;

  Future<bool> startRecording();
  Future<GpsTrack?> stopRecording();
  Future<void> dispose();
}

/// Production GPS recorder powered by `geolocator` with iOS/Android background settings.
class GeolocatorLocationService implements SlopeLocationService {
  StreamSubscription<Position>? _sub;
  final List<GpsFix> _fixes = <GpsFix>[];

  @override
  bool get isRecording => _sub != null;

  @override
  int get pointCount => _fixes.length;

  @override
  Future<bool> startRecording() async {
    if (kIsWeb || Platform.isLinux) {
      return false;
    }

    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      return false;
    }

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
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
          notificationText: 'Suivi GPS + capteurs BLE en arrière-plan',
          enableWakeLock: true,
        ),
      );
    } else {
      settings = const LocationSettings(
        accuracy: LocationAccuracy.bestForNavigation,
      );
    }

    _sub = Geolocator.getPositionStream(locationSettings: settings).listen(
      (pos) {
        _fixes.add(
          GpsFix(
            unixS: pos.timestamp.toUtc().millisecondsSinceEpoch / 1000.0,
            latDeg: pos.latitude,
            lonDeg: pos.longitude,
            altM: pos.altitude,
            speedMps: pos.speed >= 0 ? pos.speed : double.nan,
          ),
        );
      },
      onError: (_) {},
    );
    return true;
  }

  @override
  Future<GpsTrack?> stopRecording() async {
    await _sub?.cancel();
    _sub = null;

    if (_fixes.length < 2) {
      return null;
    }

    return buildGpsTrackFromGeodetic(
      tUnixS: [for (final f in _fixes) f.unixS],
      latDeg: [for (final f in _fixes) f.latDeg],
      lonDeg: [for (final f in _fixes) f.lonDeg],
      altM: [for (final f in _fixes) f.altM],
      speedMps: [for (final f in _fixes) f.speedMps],
    );
  }

  @override
  Future<void> dispose() async {
    await _sub?.cancel();
    _sub = null;
  }
}
