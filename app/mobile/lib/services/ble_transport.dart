import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:slope_mobile/core/protocol/slope_protocol.dart';

/// Connected BLE peripheral exposing the Slope GATT characteristics (+ optional v0.5 BLE OTA).
abstract class SlopeBleDeviceHandle {
  String get id;
  String get name;

  bool get supportsBleOta;

  Stream<bool> get connectionStream;
  Stream<Uint8List> get statusNotifications;
  Stream<Uint8List> get liveDataNotifications;
  Stream<Uint8List> get syncNotifications;
  Stream<Uint8List> get flashDumpNotifications;
  Stream<Uint8List> get otaControlNotifications;

  Future<Uint8List> readStatus();
  Future<void> writeConfig(Uint8List payload);
  Future<void> writeSync(Uint8List payload);
  Future<void> writeFlashDumpRequest(Uint8List payload);
  Future<void> writeOtaControl(Uint8List payload);
  Future<void> writeOtaData(Uint8List payload);
  Future<void> disconnect();
}

/// Abstract BLE transport allowing real `flutter_blue_plus` or test fakes.
abstract class SlopeBleTransport {
  bool get isSupported;

  /// Scans and connects to a Slope boot sensor matching [preferredSide],
  /// skipping any device ID present in [excludeDeviceIds].
  Future<SlopeBleDeviceHandle?> scanAndConnect({
    required BootSide preferredSide,
    Set<String> excludeDeviceIds = const {},
    Duration timeout = const Duration(seconds: 10),
    void Function(String message)? onLog,
  });

  /// Attempts to reconnect directly to a previously connected sensor [deviceId]
  /// (falling back to a short scan for [preferredSide] if needed).
  Future<SlopeBleDeviceHandle?> reconnectById({
    required String deviceId,
    required BootSide preferredSide,
    Set<String> excludeDeviceIds = const {},
    Duration timeout = const Duration(seconds: 6),
    void Function(String message)? onLog,
  });
}

/// Production BLE transport powered by `flutter_blue_plus` (iOS, Android, Linux).
class FlutterBluePlusTransport implements SlopeBleTransport {
  static final Guid _serviceGuid = Guid(SlopeProtocol.uuidService);
  static final Guid _configGuid = Guid(SlopeProtocol.uuidCharConfig);
  static final Guid _liveGuid = Guid(SlopeProtocol.uuidCharLiveData);
  static final Guid _syncGuid = Guid(SlopeProtocol.uuidCharSync);
  static final Guid _dumpGuid = Guid(SlopeProtocol.uuidCharFlashDump);
  static final Guid _statusGuid = Guid(SlopeProtocol.uuidCharStatus);
  static final Guid _otaCtrlGuid = Guid(SlopeProtocol.uuidCharOtaCtrl);
  static final Guid _otaDataGuid = Guid(SlopeProtocol.uuidCharOtaData);

  @override
  bool get isSupported =>
      !kIsWeb && (Platform.isIOS || Platform.isAndroid || Platform.isLinux);

  bool _matchesSlopeName(String rawName, BootSide preferredSide) {
    final upper = rawName.trim().toUpperCase();
    return upper == preferredSide.bleName ||
        upper == 'SLOPE-U' ||
        upper.startsWith('SLOPE-');
  }

  @override
  Future<SlopeBleDeviceHandle?> scanAndConnect({
    required BootSide preferredSide,
    Set<String> excludeDeviceIds = const {},
    Duration timeout = const Duration(seconds: 10),
    void Function(String message)? onLog,
  }) async {
    if (!isSupported) {
      throw UnsupportedError('BLE natif indisponible sur cette plateforme.');
    }

    // Wait for BlueZ / CoreBluetooth to leave the initial `unknown` adapter state.
    final adapterState = await FlutterBluePlus.adapterState
        .firstWhere((s) => s != BluetoothAdapterState.unknown)
        .timeout(
          const Duration(seconds: 4),
          onTimeout: () => FlutterBluePlus.adapterStateNow,
        );

    if (adapterState != BluetoothAdapterState.on) {
      throw StateError(
        'Bluetooth non actif (état: ${adapterState.name}). '
        'Active le Bluetooth sur ton appareil.',
      );
    }

    // 1. Check app-connected and OS-connected devices (BlueZ / CoreBluetooth / Android).
    // Note: BLE peripherals stop advertising once connected to the OS!
    BluetoothDevice? found;
    final existingCandidates = <BluetoothDevice>[
      ...FlutterBluePlus.connectedDevices,
    ];
    try {
      existingCandidates.addAll(
        await FlutterBluePlus.systemDevices([_serviceGuid]),
      );
    } catch (_) {}
    if (Platform.isLinux || Platform.isAndroid) {
      try {
        existingCandidates
            .addAll(await FlutterBluePlus.systemDevices(const []));
      } catch (_) {}
    }

    final seenExisting = <String>{};
    BluetoothDevice? existingFallback;
    for (final dev in existingCandidates) {
      final devId = dev.remoteId.str;
      if (!seenExisting.add(devId) || excludeDeviceIds.contains(devId)) {
        continue;
      }
      final name = dev.platformName.trim();
      if (!_matchesSlopeName(name, preferredSide)) {
        continue;
      }
      if (name.toUpperCase() == preferredSide.bleName) {
        found = dev;
        onLog?.call(
          'Capteur trouvé via le système : $name ($devId)',
        );
        break;
      }
      existingFallback ??= dev;
    }
    if (found == null && existingFallback != null) {
      found = existingFallback;
      onLog?.call(
        'Capteur trouvé via le système : '
        '${found.platformName} (${found.remoteId.str})',
      );
    }

    // 2. If found via OS cache on Linux while disconnected, run a brief discovery
    // so BlueZ receives a fresh LE advertisement before calling Device1.Connect().
    var foundFromOsCache = found != null;
    if (found != null && Platform.isLinux && !found.isConnected) {
      try {
        onLog?.call(
          'Rafraîchissement scan BlueZ (2s) pour ${preferredSide.bleName}...',
        );
        if (FlutterBluePlus.isScanningNow) {
          await FlutterBluePlus.stopScan();
        }
        await FlutterBluePlus.startScan(timeout: const Duration(seconds: 2));
        await Future<void>.delayed(const Duration(milliseconds: 2200));
      } catch (_) {
      } finally {
        if (FlutterBluePlus.isScanningNow) {
          await FlutterBluePlus.stopScan();
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }

    // 3. Otherwise perform an unfiltered BLE scan (avoids BlueZ/iOS 128-bit UUID filter drops).
    if (found == null) {
      foundFromOsCache = false;
      final completer = Completer<BluetoothDevice?>();
      BluetoothDevice? fallbackCandidate;
      final seenSlopeNames = <String>{};

      final sub = FlutterBluePlus.onScanResults.listen((results) {
        for (final r in results) {
          final dev = r.device;
          final devId = dev.remoteId.str;
          if (excludeDeviceIds.contains(devId)) {
            continue;
          }
          final advName = r.advertisementData.advName.trim().isNotEmpty
              ? r.advertisementData.advName.trim()
              : dev.platformName.trim();
          final hasService = r.advertisementData.serviceUuids.any(
            (g) => g == _serviceGuid,
          );
          final isSlopeName = _matchesSlopeName(advName, preferredSide);

          if (!hasService && !isSlopeName) {
            continue;
          }

          final display = advName.isNotEmpty ? advName : devId;
          if (seenSlopeNames.add(devId)) {
            onLog?.call('Détecté $display ($devId, RSSI ${r.rssi} dBm)');
          }

          if (advName.toUpperCase() == preferredSide.bleName) {
            if (!completer.isCompleted) {
              completer.complete(dev);
            }
            return;
          }
          fallbackCandidate ??= dev;
        }
      });

      try {
        if (FlutterBluePlus.isScanningNow) {
          await FlutterBluePlus.stopScan();
        }
        onLog?.call(
          'Scan BLE ouvert (${timeout.inSeconds}s) pour ${preferredSide.bleName}...',
        );
        await FlutterBluePlus.startScan(timeout: timeout);

        found = await completer.future.timeout(
          timeout,
          onTimeout: () => fallbackCandidate,
        );
      } finally {
        await sub.cancel();
        if (FlutterBluePlus.isScanningNow) {
          await FlutterBluePlus.stopScan();
        }
      }
      // Brief settle delay after StopDiscovery so BlueZ/Android radio is idle.
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }

    if (found == null) {
      return null;
    }

    return _connectAndDiscover(
      found,
      foundFromOsCache: foundFromOsCache,
      onLog: onLog,
    );
  }

  @override
  Future<SlopeBleDeviceHandle?> reconnectById({
    required String deviceId,
    required BootSide preferredSide,
    Set<String> excludeDeviceIds = const {},
    Duration timeout = const Duration(seconds: 6),
    void Function(String message)? onLog,
  }) async {
    if (!isSupported) {
      return null;
    }
    try {
      final dev = BluetoothDevice.fromId(deviceId);
      onLog?.call(
          'Reconnexion directe à ${preferredSide.bleName} ($deviceId)...');
      return await _connectAndDiscover(
        dev,
        connectTimeout: timeout,
        onLog: onLog,
      );
    } catch (_) {
      // Fallback to a short scan for the same boot side if direct reconnect fails.
      return scanAndConnect(
        preferredSide: preferredSide,
        excludeDeviceIds: excludeDeviceIds,
        timeout: timeout,
        onLog: onLog,
      );
    }
  }

  Future<SlopeBleDeviceHandle> _connectAndDiscover(
    BluetoothDevice found, {
    bool foundFromOsCache = false,
    Duration connectTimeout = const Duration(seconds: 15),
    void Function(String message)? onLog,
  }) async {
    final displayName =
        found.platformName.isNotEmpty ? found.platformName : found.remoteId.str;
    onLog?.call(
      'Connexion GATT à $displayName (${found.remoteId.str})'
      '${foundFromOsCache ? ' [cache OS]' : ''}...',
    );

    if (!found.isConnected) {
      await found.connect(timeout: connectTimeout);
    }

    if (Platform.isAndroid) {
      try {
        await found.requestMtu(247);
      } catch (_) {}
    }

    onLog?.call('Découverte des services GATT...');
    final services = await found.discoverServices();
    final slopeSvc = services.firstWhere(
      (s) => s.uuid == _serviceGuid,
      orElse: () => throw StateError(
        'Service GATT Slope (${SlopeProtocol.uuidService}) introuvable '
        '(${services.length} services trouvés).',
      ),
    );

    BluetoothCharacteristic findChar(Guid uuid, String label) =>
        slopeSvc.characteristics.firstWhere(
          (c) => c.uuid == uuid,
          orElse: () =>
              throw StateError('Caractéristique GATT $label introuvable.'),
        );

    BluetoothCharacteristic? findOptionalChar(Guid uuid) {
      for (final c in slopeSvc.characteristics) {
        if (c.uuid == uuid) {
          return c;
        }
      }
      return null;
    }

    final chrConfig = findChar(_configGuid, 'Config');
    final chrLive = findChar(_liveGuid, 'LiveData');
    final chrSync = findChar(_syncGuid, 'Sync');
    final chrDump = findChar(_dumpGuid, 'FlashDump');
    final chrStatus = findChar(_statusGuid, 'Status');
    final chrOtaCtrl = findOptionalChar(_otaCtrlGuid);
    final chrOtaData = findOptionalChar(_otaDataGuid);

    onLog?.call('Activation des notifications (Status, Live, Sync, Dump)...');
    await chrStatus.setNotifyValue(true);
    await chrLive.setNotifyValue(true);
    await chrSync.setNotifyValue(true);
    await chrDump.setNotifyValue(true);
    if (chrOtaCtrl != null && chrOtaData != null) {
      await chrOtaCtrl.setNotifyValue(true);
      onLog?.call('Service OTA BLE v0.5 détecté.');
    }

    return _FbpDeviceHandle(
      device: found,
      chrConfig: chrConfig,
      chrLive: chrLive,
      chrSync: chrSync,
      chrDump: chrDump,
      chrStatus: chrStatus,
      chrOtaCtrl: chrOtaCtrl,
      chrOtaData: chrOtaData,
    );
  }
}

class _FbpDeviceHandle implements SlopeBleDeviceHandle {
  _FbpDeviceHandle({
    required BluetoothDevice device,
    required BluetoothCharacteristic chrConfig,
    required BluetoothCharacteristic chrLive,
    required BluetoothCharacteristic chrSync,
    required BluetoothCharacteristic chrDump,
    required BluetoothCharacteristic chrStatus,
    BluetoothCharacteristic? chrOtaCtrl,
    BluetoothCharacteristic? chrOtaData,
  })  : _device = device,
        _chrConfig = chrConfig,
        _chrLive = chrLive,
        _chrSync = chrSync,
        _chrDump = chrDump,
        _chrStatus = chrStatus,
        _chrOtaCtrl = chrOtaCtrl,
        _chrOtaData = chrOtaData;

  final BluetoothDevice _device;
  final BluetoothCharacteristic _chrConfig;
  final BluetoothCharacteristic _chrLive;
  final BluetoothCharacteristic _chrSync;
  final BluetoothCharacteristic _chrDump;
  final BluetoothCharacteristic _chrStatus;
  final BluetoothCharacteristic? _chrOtaCtrl;
  final BluetoothCharacteristic? _chrOtaData;

  @override
  String get id => _device.remoteId.str;

  @override
  String get name =>
      _device.platformName.isNotEmpty ? _device.platformName : id;

  @override
  bool get supportsBleOta => _chrOtaCtrl != null && _chrOtaData != null;

  @override
  Stream<bool> get connectionStream => _device.connectionState.map(
        (s) => s == BluetoothConnectionState.connected,
      );

  @override
  Stream<Uint8List> get statusNotifications =>
      _chrStatus.onValueReceived.map(Uint8List.fromList);

  @override
  Stream<Uint8List> get liveDataNotifications =>
      _chrLive.onValueReceived.map(Uint8List.fromList);

  @override
  Stream<Uint8List> get syncNotifications =>
      _chrSync.onValueReceived.map(Uint8List.fromList);

  @override
  Stream<Uint8List> get flashDumpNotifications =>
      _chrDump.onValueReceived.map(Uint8List.fromList);

  @override
  Stream<Uint8List> get otaControlNotifications => _chrOtaCtrl != null
      ? _chrOtaCtrl.onValueReceived.map(Uint8List.fromList)
      : const Stream<Uint8List>.empty();

  @override
  Future<Uint8List> readStatus() async =>
      Uint8List.fromList(await _chrStatus.read());

  @override
  Future<void> writeConfig(Uint8List payload) => _chrConfig.write(payload);

  @override
  Future<void> writeSync(Uint8List payload) => _chrSync.write(
        payload,
        withoutResponse: _chrSync.properties.writeWithoutResponse,
      );

  @override
  Future<void> writeFlashDumpRequest(Uint8List payload) =>
      _chrDump.write(payload);

  @override
  Future<void> writeOtaControl(Uint8List payload) {
    final chr = _chrOtaCtrl;
    if (chr == null) {
      throw UnsupportedError('OTA BLE non supporté par ce capteur.');
    }
    return chr.write(payload);
  }

  @override
  Future<void> writeOtaData(Uint8List payload) {
    final chr = _chrOtaData;
    if (chr == null) {
      throw UnsupportedError('OTA BLE non supporté par ce capteur.');
    }
    return chr.write(
      payload,
      withoutResponse: chr.properties.writeWithoutResponse,
    );
  }

  @override
  Future<void> disconnect() => _device.disconnect();
}
