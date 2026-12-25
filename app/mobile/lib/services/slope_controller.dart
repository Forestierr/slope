import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:slope_mobile/core/dsp/analysis_engine.dart';
import 'package:slope_mobile/core/dsp/calibration.dart';
import 'package:slope_mobile/core/dsp/live_telemetry.dart';
import 'package:slope_mobile/core/formats/gps_formats.dart';
import 'package:slope_mobile/core/math/vec3.dart';
import 'package:slope_mobile/core/models/ski_session.dart';
import 'package:slope_mobile/core/protocol/slope_protocol.dart';
import 'package:slope_mobile/services/audio_coach_service.dart';
import 'package:slope_mobile/services/ble_ota_service.dart';
import 'package:slope_mobile/services/ble_transport.dart';
import 'package:slope_mobile/services/file_share_service.dart';
import 'package:slope_mobile/services/firmware_release_service.dart';
import 'package:slope_mobile/services/location_service.dart';
import 'package:slope_mobile/services/session_storage.dart';

/// Link lifecycle state for one boot sensor (`SLOPE-R` or `SLOPE-L`).
enum SensorLinkState { disconnected, connected, reconnecting }

/// Inter-boot clock synchronization quality relative to the `< 5 ms` invariant.
enum DualSyncQuality { unknown, good, warn, poor }

/// Immutable UI snapshot of one boot sensor (`SLOPE-R` or `SLOPE-L`).
class SensorConnectionSnapshot {
  const SensorConnectionSnapshot({
    required this.side,
    required this.deviceId,
    required this.deviceName,
    this.linkState = SensorLinkState.connected,
    this.supportsBleOta = false,
    this.status,
    this.lastRttMs,
    this.estimatedUncertaintyMs,
    this.clockDriftPpm,
    this.droppedPackets = 0,
    this.reconnectAttempts = 0,
  });

  final BootSide side;
  final String deviceId;
  final String deviceName;
  final SensorLinkState linkState;
  final bool supportsBleOta;
  final SlopeStatus? status;
  final double? lastRttMs;
  final double? estimatedUncertaintyMs;
  final double? clockDriftPpm;
  final int droppedPackets;
  final int reconnectAttempts;

  bool get isConnected => linkState == SensorLinkState.connected;
  bool get isReconnecting => linkState == SensorLinkState.reconnecting;
  bool get isRecording => status?.isRecording ?? false;
  bool get isAutoPaused => status?.isAutoPaused ?? false;
  int get flashBlocksUsed => status?.flashBlocksUsed ?? 0;

  SensorConnectionSnapshot copyWith({
    SensorLinkState? linkState,
    bool? supportsBleOta,
    SlopeStatus? status,
    double? lastRttMs,
    double? estimatedUncertaintyMs,
    double? clockDriftPpm,
    int? droppedPackets,
    int? reconnectAttempts,
  }) =>
      SensorConnectionSnapshot(
        side: side,
        deviceId: deviceId,
        deviceName: deviceName,
        linkState: linkState ?? this.linkState,
        supportsBleOta: supportsBleOta ?? this.supportsBleOta,
        status: status ?? this.status,
        lastRttMs: lastRttMs ?? this.lastRttMs,
        estimatedUncertaintyMs:
            estimatedUncertaintyMs ?? this.estimatedUncertaintyMs,
        clockDriftPpm: clockDriftPpm ?? this.clockDriftPpm,
        droppedPackets: droppedPackets ?? this.droppedPackets,
        reconnectAttempts: reconnectAttempts ?? this.reconnectAttempts,
      );
}

/// Detached recording buffer preserved across transient BLE disconnects.
class _RecordedImuBuffer {
  final List<double> t = [];
  final List<Vec3> acc = [];
  final List<Vec3> gyr = [];
  final List<double> vib = [];
  final List<double> pressurePa = [];
  bool hasBaro = false;
  bool isSimulated = false;

  void clear() {
    t.clear();
    acc.clear();
    gyr.clear();
    vib.clear();
    pressurePa.clear();
    hasBaro = false;
    isSimulated = false;
  }
}

class _ActiveSensor {
  _ActiveSensor({
    required this.side,
    required this.handle,
    required this.snapshot,
  });

  final BootSide side;
  final SlopeBleDeviceHandle handle;
  final ClockSynchronizer clockSync = ClockSynchronizer();
  final List<StreamSubscription<dynamic>> subscriptions = [];

  SensorConnectionSnapshot snapshot;
  int? lastSeq;
  int? lastT0Us;
  int wrap32Count = 0;

  Future<void> cancelSubscriptions() async {
    for (final sub in subscriptions) {
      await sub.cancel();
    }
    subscriptions.clear();
  }
}

/// Central controller coordinating BLE sensors, GPS recording, unified
/// [SkiSession] storage, user profile/settings, smart merge, and analysis.
class SlopeController extends ChangeNotifier {
  SlopeController({
    required SlopeBleTransport bleTransport,
    required SessionStorageService storage,
    required SlopeLocationService locationService,
    required FileShareService fileShareService,
    SlopeAudioCoachService? audioCoach,
    BleOtaService? otaService,
    FirmwareReleaseClient? firmwareReleaseClient,
    Duration reconnectBaseDelay = const Duration(seconds: 2),
  })  : _bleTransport = bleTransport,
        _storage = storage,
        _locationService = locationService,
        _fileShareService = fileShareService,
        _audioCoach = audioCoach ?? PlatformAudioCoachService(),
        _otaService = otaService ?? BleOtaService(),
        _firmwareReleaseClient =
            firmwareReleaseClient ?? GitHubFirmwareReleaseClient(),
        _reconnectBaseDelay = reconnectBaseDelay {
    _addLog(
      _bleTransport.isSupported
          ? 'Prêt. Connecte SLOPE-R / SLOPE-L en BLE 5 (104 Hz).'
          : 'BLE natif indisponible ici. Mode Analyse / Simulation actif.',
    );
  }

  static const int _maxHistorySamples = 75;
  static const int _maxLogLines = 80;

  final SlopeBleTransport _bleTransport;
  final SessionStorageService _storage;
  final SlopeLocationService _locationService;
  final FileShareService _fileShareService;
  final SlopeAudioCoachService _audioCoach;
  final BleOtaService _otaService;
  final FirmwareReleaseClient _firmwareReleaseClient;
  final Duration _reconnectBaseDelay;
  final LiveRunTelemetryTracker _liveCoachTracker = LiveRunTelemetryTracker();
  final LiveTelemetryEngine _liveTelemetry = LiveTelemetryEngine();

  final Map<BootSide, _ActiveSensor> _sensors = {};
  final Map<BootSide, SensorConnectionSnapshot> _reconnectingSensors = {};
  final Map<BootSide, Timer> _reconnectTimers = {};
  final Map<BootSide, _RecordedImuBuffer> _recordingBuffers = {};
  final Map<BootSide, _RecordedImuBuffer> _shockSyncBuffers = {};
  final Stopwatch _monotonicClock = Stopwatch()..start();
  Timer? _syncTimer;
  Timer? _sessionClockTimer;

  // Live telemetry state (Skier tab)
  final List<double> _vibHistory = [];
  final List<double> _loadHistory = [];
  final List<double> _baroAltHistory = [];
  final List<String> _bleLogs = [];
  final List<GpsFix> _liveGpsFixes = [];
  DateTime? _sessionStartedAt;
  double? _liveSpeedKmh;
  double? _liveAltitudeM;
  double _liveVerticalDropM = 0.0;
  double _liveDistanceKm = 0.0;
  int? _liveVibMg;
  double? _liveLoadG;
  double? _liveRollDps;
  double? _liveSensorPressureHpa;
  double? _liveSensorBaroAltM;
  double? _liveSensorTempC;
  double? _prevSensorBaroAltM;
  double? _lastSyncRttMs;
  String? _lastAudioCue;
  bool _hadDisconnectDuringRecording = false;
  int _reconnectSuccessCount = 0;
  bool _isShockSyncCapturing = false;
  ShockSyncCheckResult? _lastShockSyncResult;
  bool _disposed = false;

  // Navigation & operational flags
  // 0 = Progression, 1 = Activités, 2 = Skier (BLE), 3 = Profil
  int _selectedTabIndex = 0;
  bool _isScanning = false;
  bool _isDumping = false;
  String? _dumpProgressLabel;
  OtaProgress? _otaProgress;
  FirmwareReleaseInfo? _latestFirmwareRelease;
  bool _isCheckingFirmwareRelease = false;
  bool _isDownloadingFirmware = false;
  String? _firmwareReleaseError;
  bool _isAnalyzing = false;
  bool _isPhoneRecording = false;
  String? _errorBanner;

  // FlashDump active transfer state
  final Map<int, Map<int, Uint8List>> _dumpChunks = {};
  Completer<void>? _dumpCompleter;
  BootSide? _dumpActiveSide;

  // Unified sessions, profile, settings & inspection state
  List<SkiSession> _sessions = const [];
  List<StoredSessionFile> _storedFiles = const [];
  UserProfile _userProfile = const UserProfile();
  AppSettings _settings = const AppSettings();
  SkiSession? _activeSession;
  AnalysisReport? _currentReport;
  PendingMergeSuggestion? _pendingMergeSuggestion;
  int _reportRevision = 0;

  // Public getters
  bool get isBleSupported => _bleTransport.isSupported;
  int get selectedTabIndex => _selectedTabIndex;
  bool get isScanning => _isScanning;
  bool get isDumping => _isDumping;
  String? get dumpProgressLabel => _dumpProgressLabel;
  OtaProgress? get otaProgress => _otaProgress;
  bool get isOtaUpdating => _otaProgress?.isRunning ?? false;
  FirmwareReleaseInfo? get latestFirmwareRelease => _latestFirmwareRelease;
  bool get isCheckingFirmwareRelease => _isCheckingFirmwareRelease;
  bool get isDownloadingFirmware => _isDownloadingFirmware;
  String? get firmwareReleaseError => _firmwareReleaseError;
  bool get isAnalyzing => _isAnalyzing;
  SkiDiscipline get selectedDiscipline => _settings.defaultDiscipline;
  DisciplineHudLayout get activeHudLayout =>
      _settings.hudLayoutFor(_settings.defaultDiscipline);
  bool get recordPhoneGps => _settings.recordPhoneGps;
  bool get isPhoneRecording => _isPhoneRecording;
  DateTime? get sessionStartedAt => _sessionStartedAt;
  Duration get sessionElapsed => _sessionStartedAt != null
      ? DateTime.now().difference(_sessionStartedAt!)
      : Duration.zero;
  int get recordedGpsPoints => _locationService.pointCount;
  List<GpsFix> get liveGpsFixes => List.unmodifiable(_liveGpsFixes);
  LiveSessionMetrics get liveMetrics => _liveTelemetry.snapshot();
  double? get liveSpeedKmh => _liveSpeedKmh;
  double? get liveAltitudeM => _liveAltitudeM ?? _liveSensorBaroAltM;
  double get liveVerticalDropM => _liveVerticalDropM;
  double get liveDistanceKm => _liveDistanceKm;
  bool get hasSensorBaro => _liveSensorPressureHpa != null;
  double? get liveSensorPressureHpa => _liveSensorPressureHpa;
  double? get liveSensorBaroAltM => _liveSensorBaroAltM;
  double? get liveSensorTempC => _liveSensorTempC;
  List<double> get baroAltHistory => List.unmodifiable(_baroAltHistory);
  bool get isBarometerActive =>
      _locationService.isBarometerActive || hasSensorBaro;
  double? get liveBaroPressureHpa =>
      _locationService.liveBaroPressureHpa ?? _liveSensorPressureHpa;
  double? get liveBaroAltDeltaM => _locationService.liveBaroAltDeltaM;
  String? get lastAudioCue => _lastAudioCue;
  String? get errorBanner => _errorBanner;
  bool get hadDisconnectDuringRecording => _hadDisconnectDuringRecording;
  int get reconnectSuccessCount => _reconnectSuccessCount;
  bool get isShockSyncCapturing => _isShockSyncCapturing;
  ShockSyncCheckResult? get lastShockSyncResult => _lastShockSyncResult;

  UserProfile get userProfile => _userProfile;
  AppSettings get settings => _settings;
  List<SkiSession> get sessions => List.unmodifiable(_sessions);
  PersonalRecords get personalRecords =>
      PersonalRecords.fromSessions(_sessions);
  SkiSession? get activeSession => _activeSession;
  AnalysisReport? get currentReport => _currentReport;
  PendingMergeSuggestion? get pendingMergeSuggestion => _pendingMergeSuggestion;
  int get reportRevision => _reportRevision;

  SensorConnectionSnapshot? sensorFor(BootSide side) =>
      _sensors[side]?.snapshot;

  /// Returns either the active connected snapshot or a reconnecting snapshot.
  SensorConnectionSnapshot? sensorDisplayFor(BootSide side) =>
      _sensors[side]?.snapshot ?? _reconnectingSensors[side];

  bool isSensorReconnecting(BootSide side) =>
      _reconnectingSensors.containsKey(side);

  bool get anyReconnecting => _reconnectingSensors.isNotEmpty;

  bool get dualSensorsConnected =>
      _sensors.containsKey(BootSide.right) &&
      _sensors.containsKey(BootSide.left);

  /// Combined inter-boot clock uncertainty in ms (RSS of R and L sync bounds).
  double? get dualSyncResidualMs {
    final sR = _sensors[BootSide.right];
    final sL = _sensors[BootSide.left];
    if (sR == null || sL == null) {
      return null;
    }
    final uR = sR.clockSync.estimatedUncertaintyMs;
    final uL = sL.clockSync.estimatedUncertaintyMs;
    if (uR == null || uL == null) {
      return null;
    }
    return math.sqrt(uR * uR + uL * uL);
  }

  /// Evaluates dual-sensor alignment against the `< 5 ms` invariant.
  DualSyncQuality get dualSyncQuality {
    final ms = dualSyncResidualMs;
    if (ms == null) {
      return DualSyncQuality.unknown;
    }
    if (ms < 5.0) {
      return DualSyncQuality.good;
    }
    if (ms <= 10.0) {
      return DualSyncQuality.warn;
    }
    return DualSyncQuality.poor;
  }

  /// True when BLE drops occurred during the session and FlashDump is advised.
  bool get needsFlashRecovery =>
      _hadDisconnectDuringRecording ||
      connectedSensors.any((s) => s.droppedPackets >= 20);

  List<SensorConnectionSnapshot> get connectedSensors => [
        if (_sensors[BootSide.right] != null)
          _sensors[BootSide.right]!.snapshot,
        if (_sensors[BootSide.left] != null) _sensors[BootSide.left]!.snapshot,
      ];

  bool get anyConnected => _sensors.isNotEmpty;
  bool get anyRecording =>
      connectedSensors.any((s) => s.isRecording) || _isPhoneRecording;
  bool get allAutoPaused {
    final rec = connectedSensors.where((s) => s.isRecording).toList();
    return rec.isNotEmpty && rec.every((s) => s.isAutoPaused);
  }

  int get totalFlashBlocks =>
      connectedSensors.fold(0, (sum, s) => sum + s.flashBlocksUsed);

  int? get liveVibMg => _liveVibMg;
  double? get liveLoadG => _liveLoadG;
  double? get liveRollDps => _liveRollDps;
  double? get lastSyncRttMs => _lastSyncRttMs;
  List<double> get vibHistory => List.unmodifiable(_vibHistory);
  List<double> get loadHistory => List.unmodifiable(_loadHistory);
  List<String> get bleLogs => List.unmodifiable(_bleLogs);

  List<StoredSessionFile> get storedFiles => List.unmodifiable(_storedFiles);

  List<StoredSessionFile> get slpFiles =>
      _storedFiles.where((f) => f.extension == '.slp').toList();

  List<StoredSessionFile> get watchFiles => _storedFiles
      .where((f) => f.extension == '.fit' || f.extension == '.gpx')
      .toList();

  String get topbarStatus {
    if (anyReconnecting && anyRecording) {
      return '↻ Reconnexion BLE · ● REC';
    }
    if (!anyConnected) {
      return _isPhoneRecording ? 'GPS actif · ● REC' : 'Prêt · BLE / Analyse';
    }
    final recSuffix = anyRecording
        ? (allAutoPaused ? ' · Auto-pause' : ' · ● REC')
        : ' · Connecté';
    return '${_sensors.length} capteur(s)$recSuffix';
  }

  /// Loads profile, settings, unified sessions, and checks pending iOS Open-In imports.
  Future<void> initialize() async {
    try {
      _userProfile = await _storage.loadUserProfile();
      _settings = await _storage.loadAppSettings();
      await refreshLocalFiles();
      await checkPendingImports();
    } catch (err) {
      _setError('Initialisation : $err');
    }
  }

  /// Checks if iOS SceneDelegate copied a shared `.fit`/`.gpx`/`.slp` file
  /// (e.g. from COROS or Files) and either proposes a smart merge or opens it.
  Future<void> checkPendingImports() async {
    try {
      final pendingName = await _storage.consumePendingImport();
      if (pendingName == null) {
        return;
      }
      await refreshLocalFiles();
      final ext = _extractExtension(pendingName);
      _addLog('Fichier reçu depuis iOS : $pendingName');
      await _handleImportedFilename(pendingName, ext);
    } catch (err) {
      _setError('Import iOS : $err');
    }
  }

  void selectTab(int index) {
    if (index == _selectedTabIndex) {
      return;
    }
    _selectedTabIndex = index;
    notifyListeners();
  }

  void clearError() {
    _errorBanner = null;
    notifyListeners();
  }

  void dismissMergeSuggestion() {
    _pendingMergeSuggestion = null;
    notifyListeners();
  }

  void _addLog(String message) {
    final stamp = DateFormat('HH:mm:ss').format(DateTime.now());
    _bleLogs.insert(0, '[$stamp] $message');
    if (_bleLogs.length > _maxLogLines) {
      _bleLogs.removeRange(_maxLogLines, _bleLogs.length);
    }
    notifyListeners();
  }

  void _setError(String message) {
    _errorBanner = message;
    _addLog('Erreur : $message');
  }

  // ==========================================================================
  // 1. User Profile, Gear & App Settings
  // ==========================================================================

  Future<void> updateUserProfile(UserProfile updated) async {
    _userProfile = updated;
    await _storage.saveUserProfile(updated);
    notifyListeners();
  }

  Future<void> addSkiGear(SkiGear gear) async {
    final list = [..._userProfile.gear, gear];
    await updateUserProfile(
      _userProfile.copyWith(
        gear: list,
        defaultGearId: _userProfile.defaultGearId ?? gear.id,
      ),
    );
  }

  Future<void> updateSkiGear(SkiGear updated) async {
    final list = [
      for (final g in _userProfile.gear) g.id == updated.id ? updated : g,
    ];
    await updateUserProfile(_userProfile.copyWith(gear: list));
  }

  Future<void> removeSkiGear(String gearId) async {
    final list = _userProfile.gear.where((g) => g.id != gearId).toList();
    if (list.isEmpty) {
      await updateUserProfile(
        _userProfile.copyWith(gear: const [], clearDefaultGearId: true),
      );
      return;
    }
    await updateUserProfile(
      _userProfile.copyWith(
        gear: list,
        defaultGearId: _userProfile.defaultGearId == gearId
            ? list.first.id
            : _userProfile.defaultGearId,
      ),
    );
  }

  Future<void> updateSettings(AppSettings updated) async {
    _settings = updated;
    notifyListeners();
    await _storage.saveAppSettings(updated);
  }

  /// Selects the snow sport before a session and aligns sensor auto-pause
  /// (ON for alpine/freeride piste lifts, OFF for touring/cross-country climbs).
  Future<void> setSelectedDiscipline(SkiDiscipline discipline) async {
    await updateSettings(_settings.copyWith(defaultDiscipline: discipline));
    await setAutoPauseOnSensors(discipline.prefersAutoPause);
  }

  Future<void> setRecordPhoneGps(bool enabled) =>
      updateSettings(_settings.copyWith(recordPhoneGps: enabled));

  Future<void> setAutoPauseOnSensors(bool enabled) async {
    await updateSettings(_settings.copyWith(autoPauseSensors: enabled));
    final opcode =
        enabled ? ConfigOpcode.setAutoPauseOn : ConfigOpcode.setAutoPauseOff;
    for (final s in _sensors.values) {
      try {
        await s.handle.writeConfig(Uint8List.fromList([opcode.byte]));
      } catch (_) {}
    }
    if (_sensors.isNotEmpty) {
      _addLog('Auto-pause capteurs : ${enabled ? 'ON' : 'OFF'}');
    }
  }

  /// Persists a user-customized live HUD layout for [discipline].
  Future<void> updateHudLayout(
    SkiDiscipline discipline,
    DisciplineHudLayout layout,
  ) =>
      updateSettings(_settings.withHudLayout(discipline, layout));

  /// Restores the sport-specific default live HUD layout for [discipline].
  Future<void> resetHudLayout(SkiDiscipline discipline) =>
      updateSettings(_settings.resetHudLayout(discipline));

  // ==========================================================================
  // 2. BLE Dual-Sensor Connection, Disconnect Protection & Auto-Reconnect
  // ==========================================================================

  /// Connects [side] if disconnected, or disconnects it if connected.
  ///
  /// When [anyRecording] is true, disconnecting an active sensor is **blocked**
  /// unless [forceDisconnect] is explicitly true (protects against accidental
  /// taps with gloves or in a pocket).
  Future<bool> toggleSensorConnection(
    BootSide side, {
    bool forceDisconnect = false,
  }) async {
    final existing = _sensors[side];
    if (existing != null) {
      if (anyRecording && !forceDisconnect) {
        _addLog(
          '🔒 Déconnexion bloquée pendant l\'enregistrement (${side.bleName}).',
        );
        return false;
      }
      _cancelReconnect(side);
      await _disconnectSensor(side);
      return true;
    }
    if (_reconnectingSensors.containsKey(side) && forceDisconnect) {
      _cancelReconnect(side);
      _addLog('Reconnexion automatique annulée pour ${side.bleName}.');
      notifyListeners();
      return true;
    }
    if (_isScanning) {
      return false;
    }

    _isScanning = true;
    _errorBanner = null;
    _addLog('Recherche de ${side.bleName}...');

    try {
      final excluded = {for (final s in _sensors.values) s.handle.id};
      final handle = await _bleTransport.scanAndConnect(
        preferredSide: side,
        excludeDeviceIds: excluded,
        onLog: _addLog,
      );
      if (handle == null) {
        _addLog('Aucun capteur ${side.bleName} trouvé.');
        return false;
      }

      if (excluded.contains(handle.id)) {
        _addLog(
          'Refusé : ${handle.name} est déjà connecté sur l\'autre chaussure.',
        );
        await handle.disconnect();
        return false;
      }

      await _attachSensorHandle(side, handle);
      return true;
    } catch (err) {
      _setError('BLE ${side.bleName} : $err');
      return false;
    } finally {
      _isScanning = false;
      if (!_disposed) {
        notifyListeners();
      }
    }
  }

  Future<void> _attachSensorHandle(
    BootSide side,
    SlopeBleDeviceHandle handle, {
    bool isReconnect = false,
  }) async {
    _cancelReconnect(side);
    final previous = _sensors.remove(side);
    if (previous != null) {
      await previous.cancelSubscriptions();
    }
    final active = _ActiveSensor(
      side: side,
      handle: handle,
      snapshot: SensorConnectionSnapshot(
        side: side,
        deviceId: handle.id,
        deviceName: handle.name,
        supportsBleOta: handle.supportsBleOta,
      ),
    );
    _sensors[side] = active;

    try {
      final initialBytes = await handle.readStatus();
      _handleStatusBytes(active, initialBytes);
    } catch (_) {}

    active.subscriptions.add(
      handle.connectionStream.listen((connected) {
        if (!connected && _sensors[side] == active) {
          unawaited(_handleUnexpectedDisconnect(side));
        }
      }),
    );
    active.subscriptions.add(
      handle.statusNotifications.listen(
        (bytes) => _handleStatusBytes(active, bytes),
      ),
    );
    active.subscriptions.add(
      handle.liveDataNotifications.listen(
        (bytes) => _handleLiveDataBytes(active, bytes),
      ),
    );
    active.subscriptions.add(
      handle.syncNotifications.listen(
        (bytes) => _handleSyncBytes(active, bytes),
      ),
    );
    active.subscriptions.add(
      handle.flashDumpNotifications.listen(
        (bytes) => _handleDumpBytes(side, bytes),
      ),
    );

    _ensureSyncTimerRunning();
    await _sendSyncPing(active);

    if (isReconnect) {
      _reconnectSuccessCount++;
      _addLog(
        '✓ ${handle.name} (${side.code}) reconnecté automatiquement. Sync relancée.',
      );
    } else {
      _addLog(
        'Connecté à ${handle.name} (${side.code}). Flux 104 Hz + Sync actifs'
        '${handle.supportsBleOta ? ' · OTA BLE prêt' : ''}.',
      );
    }
  }

  void _cancelReconnect(BootSide side) {
    _reconnectTimers.remove(side)?.cancel();
    _reconnectingSensors.remove(side);
  }

  void _cancelAllReconnects() {
    for (final timer in _reconnectTimers.values) {
      timer.cancel();
    }
    _reconnectTimers.clear();
    _reconnectingSensors.clear();
  }

  Future<void> _disconnectSensor(BootSide side) async {
    final active = _sensors.remove(side);
    if (active == null) {
      return;
    }
    await active.cancelSubscriptions();
    try {
      await active.handle.disconnect();
    } catch (_) {}
    _stopSyncTimerIfIdle();
    _liveTelemetry.setDualSyncMs(dualSyncResidualMs);
    _addLog('${active.snapshot.deviceName} (${side.code}) déconnecté.');
  }

  Future<void> _handleUnexpectedDisconnect(BootSide side) async {
    final active = _sensors.remove(side);
    if (active == null) {
      return;
    }
    await active.cancelSubscriptions();
    _stopSyncTimerIfIdle();
    _liveTelemetry.setDualSyncMs(dualSyncResidualMs);
    if (_otaProgress?.side == side &&
        _otaProgress?.stage == OtaStage.rebooting) {
      _otaProgress = OtaProgress(
        side: side,
        fileName: _otaProgress!.fileName,
        stage: OtaStage.completed,
        bytesSent: _otaProgress!.totalBytes,
        totalBytes: _otaProgress!.totalBytes,
        bytesPerSecond: _otaProgress!.bytesPerSecond,
        retries: _otaProgress!.retries,
        statusMessage:
            'Mise à jour installée ! Reconnecte ${side.bleName} pour vérifier la nouvelle version.',
      );
      _addLog(
        '${side.bleName} a redémarré après OTA — prêt pour reconnexion.',
      );
      return;
    }

    // During an active recording, keep the detached recording buffer intact
    // and trigger automatic BLE recovery (the sensor Flash keeps recording).
    if ((_isPhoneRecording || active.snapshot.isRecording) && !_disposed) {
      _hadDisconnectDuringRecording = true;
      _reconnectingSensors[side] = active.snapshot.copyWith(
        linkState: SensorLinkState.reconnecting,
        reconnectAttempts: 1,
      );
      _addLog(
        '⚠ ${active.snapshot.deviceName} (${side.code}) déconnecté — '
        'reconnexion auto active (mémoire Flash capteur préservée).',
      );
      _scheduleAutoReconnect(
        side: side,
        deviceId: active.snapshot.deviceId,
        deviceName: active.snapshot.deviceName,
        attempt: 1,
      );
      return;
    }

    _addLog('${active.snapshot.deviceName} (${side.code}) déconnecté.');
  }

  void _scheduleAutoReconnect({
    required BootSide side,
    required String deviceId,
    required String deviceName,
    required int attempt,
  }) {
    if (_disposed || !anyRecording || _sensors.containsKey(side)) {
      _cancelReconnect(side);
      return;
    }
    final factor = math.min(1 << math.min(attempt - 1, 3), 8);
    final delayMs = math.min(
      _reconnectBaseDelay.inMilliseconds * factor,
      15000,
    );
    _reconnectTimers[side]?.cancel();
    _reconnectTimers[side] = Timer(Duration(milliseconds: delayMs), () {
      unawaited(
        _attemptAutoReconnect(
          side: side,
          deviceId: deviceId,
          deviceName: deviceName,
          attempt: attempt,
        ),
      );
    });
  }

  Future<void> _attemptAutoReconnect({
    required BootSide side,
    required String deviceId,
    required String deviceName,
    required int attempt,
  }) async {
    if (_disposed || !anyRecording || _sensors.containsKey(side)) {
      _cancelReconnect(side);
      return;
    }
    final prev = _reconnectingSensors[side];
    if (prev != null) {
      _reconnectingSensors[side] = prev.copyWith(reconnectAttempts: attempt);
      notifyListeners();
    }
    try {
      final excluded = {for (final s in _sensors.values) s.handle.id};
      final handle = await _bleTransport.reconnectById(
        deviceId: deviceId,
        preferredSide: side,
        excludeDeviceIds: excluded,
      );
      if (_disposed || !anyRecording) {
        if (handle != null) {
          await handle.disconnect();
        }
        return;
      }
      if (handle != null && !excluded.contains(handle.id)) {
        await _attachSensorHandle(side, handle, isReconnect: true);
        if (!_disposed) {
          notifyListeners();
        }
        return;
      }
    } catch (_) {}

    if (!_disposed && anyRecording && !_sensors.containsKey(side)) {
      _scheduleAutoReconnect(
        side: side,
        deviceId: deviceId,
        deviceName: deviceName,
        attempt: attempt + 1,
      );
    }
  }

  /// Starts capturing synchronized `SLOPE-R` & `SLOPE-L` samples for a pre-run
  /// 3-shock `< 5 ms` alignment check (`docs/validation-protocol.md`).
  void startShockSyncCheck() {
    if (!dualSensorsConnected) {
      _setError('Connecte SLOPE-R et SLOPE-L pour tester la synchro 3 chocs.');
      return;
    }
    _shockSyncBuffers[BootSide.right] = _RecordedImuBuffer();
    _shockSyncBuffers[BootSide.left] = _RecordedImuBuffer();
    _lastShockSyncResult = null;
    _isShockSyncCapturing = true;
    _addLog('Test synchro 3 chocs démarré : tape 3× tes chaussures ensemble.');
  }

  /// Evaluates the captured 3-shock window and returns the `< 5 ms` verdict.
  ShockSyncCheckResult? finishShockSyncCheck() {
    if (!_isShockSyncCapturing) {
      return _lastShockSyncResult;
    }
    _isShockSyncCapturing = false;
    final bufR = _shockSyncBuffers[BootSide.right];
    final bufL = _shockSyncBuffers[BootSide.left];
    if (bufR == null || bufL == null || bufR.t.isEmpty || bufL.t.isEmpty) {
      _lastShockSyncResult = const ShockSyncCheckResult(
        matchedShocks: 0,
        rightShocks: 0,
        leftShocks: 0,
      );
      _addLog('Test synchro : aucun échantillon reçu sur les deux capteurs.');
      return _lastShockSyncResult;
    }
    final res = checkShockSyncAlignment(bufR.t, bufR.acc, bufL.t, bufL.acc);
    _lastShockSyncResult = res;
    if (res.passedTarget5ms) {
      _addLog(
        '✓ Synchro validée (${res.matchedShocks} chocs · '
        'moy ${res.meanDeltaMs!.toStringAsFixed(1)} ms, '
        'max ${res.maxDeltaMs!.toStringAsFixed(1)} ms < 5 ms).',
      );
    } else if (res.matchedShocks > 0) {
      _addLog(
        '⚠ Écart synchro élevé (${res.matchedShocks} chocs · '
        'max ${res.maxDeltaMs!.toStringAsFixed(1)} ms). Patiente 10 s et réessaie.',
      );
    } else {
      _addLog(
        'Test synchro : aucun choc simultané détecté '
        '(R:${res.rightShocks}, L:${res.leftShocks}).',
      );
    }
    return res;
  }

  void _ensureSyncTimerRunning() {
    _syncTimer ??= Timer.periodic(const Duration(seconds: 10), (_) {
      if (isOtaUpdating) {
        return;
      }
      for (final active in _sensors.values) {
        unawaited(_sendSyncPing(active));
      }
    });
  }

  void _stopSyncTimerIfIdle() {
    if (_sensors.isEmpty) {
      _syncTimer?.cancel();
      _syncTimer = null;
      _liveSensorPressureHpa = null;
      _liveSensorBaroAltM = null;
      _liveSensorTempC = null;
      _prevSensorBaroAltM = null;
      _baroAltHistory.clear();
    }
  }

  Future<void> _sendSyncPing(_ActiveSensor active) async {
    try {
      final t1Us = _monotonicClock.elapsedMicroseconds;
      await active.handle.writeSync(encodeSyncRequest(t1Us));
    } catch (_) {}
  }

  /// Standard ISA hypsometric altitude (m) from pressure in Pa (QNH 1013.25 hPa).
  static double pressurePaToAltitudeM(double pressurePa) {
    if (!pressurePa.isFinite || pressurePa <= 0.0) {
      return 0.0;
    }
    return 44330.0 * (1.0 - math.pow(pressurePa / 101325.0, 0.19029495));
  }

  void _handleStatusBytes(_ActiveSensor active, Uint8List bytes) {
    if (_sensors[active.side] != active) {
      return;
    }
    try {
      final status = parseStatusPayload(bytes);
      active.snapshot = active.snapshot.copyWith(status: status);

      final isPrimarySide = active.side == BootSide.right ||
          !_sensors.containsKey(BootSide.right);
      if (isPrimarySide) {
        _liveSensorTempC = status.tempC;
        final pPa = status.pressurePa;
        if (status.hasBaro && pPa != null && pPa.isFinite && pPa > 0.0) {
          final altM = pressurePaToAltitudeM(pPa);
          _liveSensorPressureHpa = pPa / 100.0;
          _liveSensorBaroAltM = altM;
          _baroAltHistory.add(altM);
          if (_baroAltHistory.length > _maxHistorySamples) {
            _baroAltHistory.removeAt(0);
          }

          // When recording without phone GPS, feed the sensor BMP390/BMP388
          // altitude directly into the live Skier HUD (Altitude, D+, D-, VAM).
          if (anyRecording && !_locationService.isRecording) {
            double? deltaAlt;
            if (_prevSensorBaroAltM != null) {
              final rawDelta = altM - _prevSensorBaroAltM!;
              if (rawDelta.isFinite &&
                  rawDelta.abs() >= 0.25 &&
                  rawDelta.abs() < 40.0) {
                deltaAlt = rawDelta;
                _prevSensorBaroAltM = altM;
                if (rawDelta < -0.3) {
                  _liveVerticalDropM += -rawDelta;
                }
              }
            } else {
              _prevSensorBaroAltM = altM;
            }
            final nowS = _monotonicClock.elapsedMicroseconds * 1e-6;
            _liveTelemetry.updateKinematics(
              timeS: nowS,
              altitudeM: altM,
              deltaAltM: deltaAlt,
            );
            _liveCoachTracker.updateKinematics(altM: altM);
          }
        }
      }
      notifyListeners();
    } catch (_) {}
  }

  void _handleLiveDataBytes(_ActiveSensor active, Uint8List bytes) {
    if (_sensors[active.side] != active) {
      return;
    }
    try {
      final packet = parseLivePacket(bytes);
      if (packet.samples.isEmpty) {
        return;
      }

      // Guard against duplicate BLE notifications (e.g. CoreBluetooth/FBP replay on reconnect).
      if (active.lastSeq == packet.seq && active.lastT0Us == packet.t0Us) {
        return;
      }

      if (active.lastSeq != null) {
        final expected = (active.lastSeq! + 1) & 0xFFFF;
        if (packet.seq != expected) {
          final delta = (packet.seq - expected) & 0xFFFF;
          if (delta > 0 && delta < 500) {
            active.snapshot = active.snapshot.copyWith(
              droppedPackets: active.snapshot.droppedPackets + delta,
            );
          }
        }
      }
      if (active.lastT0Us != null &&
          packet.t0Us < active.lastT0Us! &&
          (active.lastT0Us! - packet.t0Us) > 0x80000000) {
        active.wrap32Count++;
      }
      active.lastSeq = packet.seq;
      active.lastT0Us = packet.t0Us;

      final isPrimarySide = active.side == BootSide.right ||
          !_sensors.containsKey(BootSide.right);
      final isRec = _isPhoneRecording || packet.isFlashActive;

      if (isRec || _isShockSyncCapturing) {
        final recBuf = isRec
            ? _recordingBuffers.putIfAbsent(
                active.side,
                _RecordedImuBuffer.new,
              )
            : null;
        if (recBuf != null && (active.snapshot.status?.isSimulated ?? false)) {
          recBuf.isSimulated = true;
        }
        final shockBuf =
            _isShockSyncCapturing ? _shockSyncBuffers[active.side] : null;

        final statusPressPa = active.snapshot.status?.pressurePa;
        final hasValidBaro = (active.snapshot.status?.hasBaro ?? false) &&
            statusPressPa != null &&
            statusPressPa.isFinite &&
            statusPressPa > 0.0;

        final nowPhoneS = _monotonicClock.elapsedMicroseconds * 1e-6;
        final dtS = packet.dtUs > 0
            ? packet.dtUs * 1e-6
            : (1.0 / SlopeProtocol.streamOdrHz);
        final hasSync = active.clockSync.hasExchange;
        final t0Sens32S = packet.t0Us * 1e-6;
        final t0Sens64S = hasSync
            ? active.clockSync.unwrapSensorTimestamp32(t0Sens32S)
            : (t0Sens32S + active.wrap32Count * uint32UsWrapS);

        for (var k = 0; k < packet.samples.length; k++) {
          final s = packet.samples[k];
          final double tPhoneS;
          if (hasSync) {
            tPhoneS = active.clockSync.mapSingle(t0Sens64S + k * dtS);
          } else {
            // Before the first Sync exchange completes (e.g. right after reconnect),
            // anchor samples on the phone monotonic clock instead of raw sensor uptime.
            tPhoneS = nowPhoneS - (packet.samples.length - 1 - k) * dtS;
          }

          if (recBuf != null) {
            final safeT = (recBuf.t.isNotEmpty && tPhoneS <= recBuf.t.last)
                ? recBuf.t.last + dtS
                : tPhoneS;
            recBuf.t.add(safeT);
            recBuf.acc.add(s.accelMps2);
            recBuf.gyr.add(s.gyroRads);
            recBuf.vib.add(s.vibRmsMps2);
            if (hasValidBaro) {
              recBuf.hasBaro = true;
              recBuf.pressurePa.add(statusPressPa);
            } else {
              recBuf.pressurePa.add(double.nan);
            }
          }
          if (shockBuf != null) {
            shockBuf.t.add(tPhoneS);
            shockBuf.acc.add(s.accelMps2);
            shockBuf.gyr.add(s.gyroRads);
            shockBuf.vib.add(s.vibRmsMps2);
          }

          if (isRec && isPrimarySide) {
            // Always update real-time cockpit telemetry even if audio coach is OFF.
            _liveTelemetry.addImuSample(
              timeS: tPhoneS,
              accelG: s.accelG,
              gyroDps: s.gyroDps,
              vibRmsMg: s.vibRmsMg,
              isAutoPaused: packet.isAutoPaused,
            );
            if (_settings.audioCoachMode != AudioCoachMode.off) {
              final cue = _liveCoachTracker.addSample(
                timeS: tPhoneS,
                accelG: s.accelG,
                gyroDps: s.gyroDps,
                vibRmsMg: s.vibRmsMg,
                mode: _settings.audioCoachMode,
                focus: _settings.audioCoachFocus,
                isAutoPaused: packet.isAutoPaused,
              );
              if (cue != null) {
                unawaited(_speakCoachCue(cue));
              }
            }
          }
        }
      }

      final last = packet.samples.last;
      final loadG = last.accelG.norm;
      _liveVibMg = last.vibRmsMg;
      _liveLoadG = loadG;
      _liveRollDps = last.gyroDps.x;

      _vibHistory.add(last.vibRmsMg.toDouble());
      if (_vibHistory.length > _maxHistorySamples) {
        _vibHistory.removeAt(0);
      }
      _loadHistory.add(loadG);
      if (_loadHistory.length > _maxHistorySamples) {
        _loadHistory.removeAt(0);
      }
      notifyListeners();
    } catch (_) {}
  }

  /// Speaks a concise numbers-only telemetry test readout matching current settings.
  Future<void> testAudioCoachCue() async {
    final cue = _settings.audioCoachMode == AudioCoachMode.realtime
        ? TelemetrySpeechFormatter.formatTurnCue(
            focus: _settings.audioCoachFocus,
            peakEdgeDeg: 51,
            carvingPct: 82,
            leftMeanDeg: 49,
            rightMeanDeg: 52,
          )
        : TelemetrySpeechFormatter.formatEndOfRunCue(
            slopeScore: 84,
            meanEdgeDeg: 51,
            carvingPct: 78,
            maxSpeedKmh: 62,
            dropM: 420,
          );
    await _speakCoachCue(cue);
  }

  Future<void> _speakCoachCue(String text) async {
    final clean = text.trim();
    if (clean.isEmpty) {
      return;
    }
    _lastAudioCue = clean;
    _addLog('🔊 $clean');
    await _audioCoach.speak(
      clean,
      duckMusic: _settings.audioDuckMusic,
    );
  }

  void _handleSyncBytes(_ActiveSensor active, Uint8List bytes) {
    if (_sensors[active.side] != active) {
      return;
    }
    try {
      final frame = parseSyncFrame(bytes);
      final t3Us = _monotonicClock.elapsedMicroseconds;
      final accepted = active.clockSync.addExchange(
        frame.t1PhoneUs * 1e-6,
        frame.t2SensorUs * 1e-6,
        t3Us * 1e-6,
      );
      if (accepted) {
        final rttMs = active.clockSync.lastRttMs;
        _lastSyncRttMs = rttMs;
        active.snapshot = active.snapshot.copyWith(
          lastRttMs: rttMs,
          estimatedUncertaintyMs: active.clockSync.estimatedUncertaintyMs,
          clockDriftPpm: active.clockSync.estimatedDriftPpm,
        );
        _liveTelemetry.setDualSyncMs(dualSyncResidualMs);
        notifyListeners();
      }
    } catch (_) {}
  }

  void _handleDumpBytes(BootSide side, Uint8List bytes) {
    if (_dumpActiveSide != null && _dumpActiveSide != side) {
      return;
    }
    try {
      final chunk = parseDumpChunk(bytes);
      if (chunk.isEof) {
        if (_dumpCompleter != null && !_dumpCompleter!.isCompleted) {
          _dumpCompleter!.complete();
        }
        return;
      }
      _dumpChunks.putIfAbsent(
              chunk.blockIdx, () => <int, Uint8List>{})[chunk.chunkId] =
          chunk.payload;
      _dumpProgressLabel =
          '↓ Transfert ${side.bleName} (${_dumpChunks.length} blocs)...';
      notifyListeners();
    } catch (_) {}
  }

  // ==========================================================================
  // 3. Session Recording & FlashDump (creates unified SkiSession automatically)
  // ==========================================================================

  Future<void> startRecordingSession() async {
    if (_isDumping || isOtaUpdating) {
      return;
    }
    _errorBanner = null;
    _cancelAllReconnects();
    _isShockSyncCapturing = false;
    _hadDisconnectDuringRecording = false;
    _reconnectSuccessCount = 0;
    _recordingBuffers.clear();
    _liveCoachTracker.reset();
    _liveTelemetry.reset();
    _liveTelemetry.setDualSyncMs(dualSyncResidualMs);
    _lastAudioCue = null;
    _liveGpsFixes.clear();
    _liveSpeedKmh = null;
    _liveAltitudeM = null;
    _prevSensorBaroAltM = _liveSensorBaroAltM;
    _liveVerticalDropM = 0.0;
    _liveDistanceKm = 0.0;
    _sessionStartedAt = DateTime.now();
    _sessionClockTimer?.cancel();
    _sessionClockTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => notifyListeners(),
    );

    final autoPauseOp = _settings.autoPauseSensors
        ? ConfigOpcode.setAutoPauseOn
        : ConfigOpcode.setAutoPauseOff;
    for (final s in _sensors.values) {
      _recordingBuffers[s.side] = _RecordedImuBuffer()
        ..isSimulated = s.snapshot.status?.isSimulated ?? false;
      try {
        await s.handle.writeConfig(Uint8List.fromList([autoPauseOp.byte]));
      } catch (_) {}
      await s.handle.writeConfig(
        Uint8List.fromList([ConfigOpcode.startRecording.byte]),
      );
      final st = s.snapshot.status;
      if (st != null) {
        s.snapshot = s.snapshot.copyWith(
          status: SlopeStatus(
            fwMajor: st.fwMajor,
            fwMinor: st.fwMinor,
            bootSide: st.bootSide,
            stateFlags: (st.stateFlags | SlopeProtocol.flagFlashActive) &
                ~SlopeProtocol.flagAutoPaused,
            battMv: st.battMv,
            tempC: st.tempC,
            flashBlocksUsed: st.flashBlocksUsed,
            sampleCounter: st.sampleCounter,
            pressurePa: st.pressurePa,
          ),
        );
      }
    }

    var gpsStarted = false;
    if (_settings.recordPhoneGps) {
      gpsStarted = await _locationService.startRecording(
        useBarometer: _settings.useIphoneBarometer,
        onKinematics: ({double? altM, double? speedMps}) {
          _liveCoachTracker.updateKinematics(altM: altM, speedMps: speedMps);
          final nowS = _monotonicClock.elapsedMicroseconds * 1e-6;
          _liveTelemetry.updateKinematics(
            timeS: nowS,
            altitudeM: altM,
            speedMps: speedMps,
          );
          if (altM != null && altM.isFinite) {
            _liveAltitudeM = altM;
          }
          if (speedMps != null && speedMps.isFinite && speedMps >= 0) {
            _liveSpeedKmh = speedMps * 3.6;
          }
        },
        onFix: _handleLiveGpsFix,
      );
    }
    if (!gpsStarted && _liveSensorBaroAltM != null) {
      final nowS = _monotonicClock.elapsedMicroseconds * 1e-6;
      _liveTelemetry.updateKinematics(
        timeS: nowS,
        altitudeM: _liveSensorBaroAltM,
      );
      _liveCoachTracker.updateKinematics(altM: _liveSensorBaroAltM);
    }
    _isPhoneRecording = true;

    final baroSuffix =
        _locationService.isBarometerActive ? ' + Baro ±0.1m' : '';
    _addLog(
      '● Session ${_settings.defaultDiscipline.label} démarrée '
      '(${_sensors.length} capteur(s) BLE${gpsStarted ? ' + GPS$baroSuffix' : ''}).',
    );
  }

  void _handleLiveGpsFix(GpsFix fix) {
    double? deltaDistM;
    double? deltaAltM;
    if (_liveGpsFixes.isNotEmpty) {
      final prev = _liveGpsFixes.last;
      final dM = _haversineMeters(
        prev.latDeg,
        prev.lonDeg,
        fix.latDeg,
        fix.lonDeg,
      );
      if (dM.isFinite && dM < 250.0) {
        _liveDistanceKm += dM / 1000.0;
        deltaDistM = dM;
      }
      final dAlt = fix.altM - prev.altM;
      if (dAlt.isFinite && dAlt.abs() < 40.0) {
        deltaAltM = dAlt;
        if (dAlt < -0.3) {
          _liveVerticalDropM += -dAlt;
        }
      }
    }
    _liveGpsFixes.add(fix);
    if (fix.altM.isFinite) {
      _liveAltitudeM = fix.altM;
    }
    if (fix.speedMps.isFinite && fix.speedMps >= 0) {
      _liveSpeedKmh = fix.speedMps * 3.6;
    }
    _liveTelemetry.updateKinematics(
      timeS: fix.unixS,
      altitudeM: fix.altM,
      speedMps: fix.speedMps,
      deltaDistM: deltaDistM,
      deltaAltM: deltaAltM,
    );
    notifyListeners();
  }

  static double _haversineMeters(
    double lat1,
    double lon1,
    double lat2,
    double lon2,
  ) {
    const earthR = 6371000.0;
    final dLat = (lat2 - lat1) * math.pi / 180.0;
    final dLon = (lon2 - lon1) * math.pi / 180.0;
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(lat1 * math.pi / 180.0) *
            math.cos(lat2 * math.pi / 180.0) *
            math.sin(dLon / 2) *
            math.sin(dLon / 2);
    return 2.0 * earthR * math.atan2(math.sqrt(a), math.sqrt(1.0 - a));
  }

  Future<void> stopRecordingSession() async {
    if (_isDumping) {
      return;
    }
    _errorBanner = null;
    _cancelAllReconnects();
    _sessionClockTimer?.cancel();
    _sessionClockTimer = null;
    _sessionStartedAt = null;

    for (final s in _sensors.values) {
      try {
        await s.handle.writeConfig(
          Uint8List.fromList([ConfigOpcode.stopRecording.byte]),
        );
      } catch (_) {}
      final st = s.snapshot.status;
      if (st != null) {
        s.snapshot = s.snapshot.copyWith(
          status: SlopeStatus(
            fwMajor: st.fwMajor,
            fwMinor: st.fwMinor,
            bootSide: st.bootSide,
            stateFlags: st.stateFlags &
                ~(SlopeProtocol.flagFlashActive | SlopeProtocol.flagAutoPaused),
            battMv: st.battMv,
            tempC: st.tempC,
            flashBlocksUsed: st.flashBlocksUsed,
            sampleCounter: st.sampleCounter,
            pressurePa: st.pressurePa,
          ),
        );
      }
    }

    _isPhoneRecording = false;
    final stamp = DateTime.now();

    final finalCue =
        _liveCoachTracker.flushEndOfRunCue(_settings.audioCoachMode);
    if (finalCue != null) {
      unawaited(_speakCoachCue(finalCue));
    }

    String? savedFitName;
    final gpsTrack = _locationService.isRecording
        ? await _locationService.stopRecording()
        : null;
    if (gpsTrack != null && gpsTrack.length >= 2) {
      final fitBytes = exportFitBytes(gpsTrack);
      savedFitName = _storage.formatTrackFilename('.fit', stamp);
      await _storage.saveFile(savedFitName, fitBytes);
      _addLog(
        'Trace GPS sauvegardée (${gpsTrack.length} pts) → $savedFitName',
      );
    }

    // Persist detached buffers so transient BLE disconnects never discard samples.
    String? savedRightSlp;
    String? savedLeftSlp;
    for (final entry in _recordingBuffers.entries) {
      final side = entry.key;
      final buf = entry.value;
      if (buf.t.length >= SlopeProtocol.flashBlockSamples) {
        final stream = ImuStream(
          tS: List<double>.from(buf.t),
          accelMps2: List<Vec3>.from(buf.acc),
          gyroRads: List<Vec3>.from(buf.gyr),
          vibRmsMps2: List<double>.from(buf.vib),
          pressurePa: buf.hasBaro ? List<double>.from(buf.pressurePa) : null,
          bootSide: side,
          isSimulated: buf.isSimulated,
        );
        final slpBytes = encodeSlpBlocks(stream);
        final fname = _storage.formatSlpFilename(side, stamp);
        await _storage.saveFile(fname, slpBytes);
        if (side == BootSide.left) {
          savedLeftSlp = fname;
        } else {
          savedRightSlp = fname;
        }
        _addLog('Flux live sauvegardé (${buf.t.length} éch.) → $fname');
      }
    }
    _recordingBuffers.clear();

    if (needsFlashRecovery) {
      _addLog(
        '■ Enregistrement arrêté. Coupures BLE détectées : '
        'lance « Importer Flash » pour récupérer 100 % des blocs sans trou.',
      );
    } else {
      _addLog('■ Enregistrement arrêté.');
    }

    final sources = SessionSources(
      slpRightFile: savedRightSlp,
      slpLeftFile: savedLeftSlp,
      gpsFile: savedFitName,
    );
    if (sources.allFilenames.isNotEmpty) {
      final session = SkiSession(
        id: 'sess_${stamp.millisecondsSinceEpoch}',
        title: _storage.formatSessionTitle(stamp),
        createdAtUtc: stamp.toUtc(),
        discipline: _settings.defaultDiscipline,
        gearId: _userProfile.defaultGearId,
        sources: sources,
      );
      await _upsertSession(session);
      await openSession(session);
    } else {
      await refreshLocalFiles();
    }
  }

  Future<void> eraseSensorsFlash() async {
    if (_isDumping || anyRecording || !anyConnected) {
      return;
    }
    for (final s in _sensors.values) {
      await s.handle.writeConfig(
        Uint8List.fromList([ConfigOpcode.eraseFlash.byte]),
      );
      final st = s.snapshot.status;
      if (st != null) {
        s.snapshot = s.snapshot.copyWith(
          status: SlopeStatus(
            fwMajor: st.fwMajor,
            fwMinor: st.fwMinor,
            bootSide: st.bootSide,
            stateFlags: st.stateFlags &
                ~(SlopeProtocol.flagFlashActive | SlopeProtocol.flagAutoPaused),
            battMv: st.battMv,
            tempC: st.tempC,
            flashBlocksUsed: 0,
            sampleCounter: st.sampleCounter,
          ),
        );
      }
    }
    _addLog('Mémoire Flash effacée (${_sensors.length} capteur(s)).');
  }

  /// Downloads Flash pages (134-byte chunks) from all connected sensors,
  /// creates ONE unified [SkiSession] linking `SLOPE-R` & `SLOPE-L`, and opens it.
  Future<void> runFlashDumpBle() async {
    if (_isDumping || !anyConnected) {
      return;
    }
    _isDumping = true;
    _errorBanner = null;
    notifyListeners();

    final stamp = DateTime.now();
    final dumped = <BootSide, (String name, Uint8List bytes)>{};

    try {
      final targets = [
        if (_sensors[BootSide.right] != null) _sensors[BootSide.right]!,
        if (_sensors[BootSide.left] != null) _sensors[BootSide.left]!,
      ];

      for (var i = 0; i < targets.length; i++) {
        final sensor = targets[i];
        final label = targets.length > 1 ? '(${i + 1}/${targets.length})' : '';
        final res = await _dumpSingleSensor(sensor, stamp, label);
        if (res != null) {
          dumped[sensor.side] = res;
        }
      }
    } catch (err) {
      _setError('FlashDump : $err');
    } finally {
      _isDumping = false;
      _dumpProgressLabel = null;
      _dumpActiveSide = null;
      _dumpCompleter = null;
      notifyListeners();
    }

    if (dumped.isEmpty) {
      await refreshLocalFiles();
      return;
    }

    final session = SkiSession(
      id: 'sess_${stamp.millisecondsSinceEpoch}',
      title: _storage.formatSessionTitle(stamp, 'FlashDump'),
      createdAtUtc: stamp.toUtc(),
      gearId: _userProfile.defaultGearId,
      sources: SessionSources(
        slpRightFile: dumped[BootSide.right]?.$1,
        slpLeftFile: dumped[BootSide.left]?.$1,
      ),
    );
    await _upsertSession(session);
    await openSession(session);
  }

  Future<(String, Uint8List)?> _dumpSingleSensor(
    _ActiveSensor sensor,
    DateTime stamp,
    String idxLabel,
  ) async {
    _dumpChunks.clear();
    _dumpActiveSide = sensor.side;
    _dumpProgressLabel =
        '↓ Transfert ${sensor.side.bleName} $idxLabel...'.trim();
    _addLog('Téléchargement FlashDump ${sensor.side.bleName} $idxLabel...');

    final completer = Completer<void>();
    _dumpCompleter = completer;

    await sensor.handle.writeFlashDumpRequest(encodeDumpRequest());
    await completer.future.timeout(
      const Duration(seconds: 60),
      onTimeout: () {},
    );

    final sortedKeys = _dumpChunks.keys.toList()..sort();
    final completeKeys = sortedKeys
        .where((k) => _dumpChunks[k]?[0] != null && _dumpChunks[k]?[1] != null)
        .toList();

    if (completeKeys.isEmpty) {
      _addLog('${sensor.side.bleName} : aucun bloc reçu (Flash vide ?).');
      return null;
    }

    final out = Uint8List(completeKeys.length * SlopeProtocol.flashBlockSize);
    for (var i = 0; i < completeKeys.length; i++) {
      final chunks = _dumpChunks[completeKeys[i]]!;
      out.setRange(i * 256, i * 256 + 128, chunks[0]!);
      out.setRange(i * 256 + 128, i * 256 + 256, chunks[1]!);
    }

    decodeSlpBytes(out);
    final fname = _storage.formatSlpFilename(sensor.side, stamp);
    await _storage.saveFile(fname, out);
    _addLog(
      'FlashDump ${sensor.side.bleName} OK : ${completeKeys.length} blocs '
      '(${out.length} o) → $fname',
    );
    return (fname, out);
  }

  // ==========================================================================
  // 3b. BLE-Only Firmware OTA Update (ESP32-C3 dual-slot anti-brick)
  // ==========================================================================

  /// Streams a firmware `.bin` file to a connected sensor over BLE only
  /// (`OtaControl` + `OtaData`), without Wi-Fi or USB data wires.
  Future<OtaProgress?> startFirmwareOta({
    required BootSide side,
    required Uint8List firmwareBytes,
    required String fileName,
    bool verifyEsp32Header = true,
  }) async {
    if (isOtaUpdating || _isDumping) {
      return _otaProgress;
    }
    final active = _sensors[side];
    if (active == null) {
      _setError('${side.bleName} non connecté.');
      return null;
    }
    if (anyRecording) {
      _setError(
          'Arrête l\'enregistrement avant de lancer une mise à jour OTA.');
      return null;
    }

    _errorBanner = null;
    final result = await _otaService.performUpdate(
      side: side,
      handle: active.handle,
      firmwareBytes: firmwareBytes,
      fileName: fileName,
      verifyEsp32Header: verifyEsp32Header,
      onLog: _addLog,
      onProgress: (progress) {
        _otaProgress = progress;
        notifyListeners();
      },
    );
    if (result.errorMessage != null) {
      _errorBanner = 'OTA ${side.bleName} : ${result.errorMessage}';
      notifyListeners();
    }
    return result;
  }

  /// Requests cancellation of an in-progress BLE OTA transfer.
  void abortFirmwareOta() {
    if (isOtaUpdating) {
      _otaService.requestCancel();
      _addLog('Demande d\'annulation OTA envoyée...');
    }
  }

  /// Checks GitHub Releases (`Forestierr/slope`) for the latest published
  /// ESP32-C3 OTA firmware binary (`fw-v*`).
  Future<FirmwareReleaseInfo?> checkLatestFirmwareRelease() async {
    if (_isCheckingFirmwareRelease) {
      return _latestFirmwareRelease;
    }
    _isCheckingFirmwareRelease = true;
    _firmwareReleaseError = null;
    notifyListeners();
    try {
      final info = await _firmwareReleaseClient.fetchLatestEsp32Release();
      _latestFirmwareRelease = info;
      if (info != null) {
        _addLog(
          'Firmware GitHub disponible : ${info.displayVersion} '
          '(${(info.sizeBytes / 1024).toStringAsFixed(0)} Ko).',
        );
      } else {
        _firmwareReleaseError =
            'Aucune release firmware ESP32-C3 publiée sur GitHub.';
      }
      return info;
    } catch (err) {
      _firmwareReleaseError = 'Vérification GitHub impossible : $err';
      _addLog(_firmwareReleaseError!);
      return null;
    } finally {
      _isCheckingFirmwareRelease = false;
      notifyListeners();
    }
  }

  /// Downloads (or loads from verified offline cache) a GitHub firmware release
  /// and immediately flashes it over BLE-only OTA.
  Future<OtaProgress?> downloadAndInstallReleaseOta({
    required BootSide side,
    FirmwareReleaseInfo? release,
  }) async {
    if (isOtaUpdating || _isDownloadingFirmware || _isDumping) {
      return _otaProgress;
    }
    final target =
        release ?? _latestFirmwareRelease ?? await checkLatestFirmwareRelease();
    if (target == null) {
      return null;
    }

    _isDownloadingFirmware = true;
    _firmwareReleaseError = null;
    _errorBanner = null;
    _addLog('Téléchargement ${target.fileName} depuis GitHub...');
    notifyListeners();

    Uint8List bytes;
    try {
      bytes = await _firmwareReleaseClient.downloadFirmware(target);
      _addLog(
        'Firmware vérifié (${(bytes.length / 1024).toStringAsFixed(0)} Ko'
        '${target.expectedSha256 != null ? ', SHA-256 OK' : ''}).',
      );
    } catch (err) {
      _firmwareReleaseError = 'Téléchargement échoué : $err';
      _setError(_firmwareReleaseError!);
      return null;
    } finally {
      _isDownloadingFirmware = false;
      notifyListeners();
    }

    return startFirmwareOta(
      side: side,
      firmwareBytes: bytes,
      fileName: target.fileName,
    );
  }

  /// Dismisses the finished/failed OTA status card from the UI.
  void clearOtaStatus() {
    if (!isOtaUpdating) {
      _otaProgress = null;
      notifyListeners();
    }
  }

  // ==========================================================================
  // 4. Unified SkiSession Management, Smart Merge & Analysis
  // ==========================================================================

  Future<void> refreshLocalFiles() async {
    try {
      _storedFiles = await _storage.listFiles();
      _sessions = await _storage.loadSessions();
      if (_activeSession != null) {
        final match =
            _sessions.where((s) => s.id == _activeSession!.id).toList();
        _activeSession = match.isNotEmpty ? match.first : null;
      }
      notifyListeners();
    } catch (err) {
      _setError('Lecture fichiers locaux : $err');
    }
  }

  Future<void> _upsertSession(SkiSession session) async {
    final next = [
      session,
      for (final s in _sessions)
        if (s.id != session.id) s,
    ]..sort((a, b) => b.createdAtUtc.compareTo(a.createdAtUtc));
    _sessions = next;
    await _storage.saveSessions(next);
    _storedFiles = await _storage.listFiles();
    notifyListeners();
  }

  /// Opens and runs the richest available analysis for a unified [SkiSession].
  Future<AnalysisReport?> openSession(SkiSession session) async {
    _activeSession = session;
    final report = await _runAnalysisTask(() async {
      final src = session.sources;
      if (src.hasAnySlp && src.hasGps) {
        final slpName = src.primarySlpFile!;
        final slpBytes = await _storage.readFileBytes(slpName);
        final gpsBytes = await _storage.readFileBytes(src.gpsFile!);
        return AnalysisEngine.analyzeFused(
          slpBytes: slpBytes,
          slpName: slpName,
          watchBytes: gpsBytes,
          watchName: src.gpsFile!,
        );
      }
      if (src.isDualBoot) {
        final rBytes = await _storage.readFileBytes(src.slpRightFile!);
        final lBytes = await _storage.readFileBytes(src.slpLeftFile!);
        return AnalysisEngine.analyzeDualSlp(
          rightBytes: rBytes,
          rightName: src.slpRightFile!,
          leftBytes: lBytes,
        );
      }
      if (src.hasAnySlp) {
        final slpName = src.primarySlpFile!;
        final bytes = await _storage.readFileBytes(slpName);
        return AnalysisEngine.analyzeSlp(bytes, slpName);
      }
      if (src.hasGps) {
        final bytes = await _storage.readFileBytes(src.gpsFile!);
        return AnalysisEngine.analyzeWatchFile(
          bytes: bytes,
          filename: src.gpsFile!,
        );
      }
      throw StateError('Aucune source de données attachée à cette session.');
    });

    if (report != null && report.summaryCache != null) {
      final updated = session.copyWith(summaryCache: report.summaryCache);
      _activeSession = updated;
      await _upsertSession(updated);
    }
    return report;
  }

  Future<void> updateSessionMetadata(
    SkiSession session, {
    String? title,
    SkiDiscipline? discipline,
    String? gearId,
  }) async {
    final updated = session.copyWith(
      title: title,
      discipline: discipline,
      gearId: gearId,
    );
    if (_activeSession?.id == session.id) {
      _activeSession = updated;
    }
    await _upsertSession(updated);
  }

  Future<void> deleteSession(SkiSession session) async {
    try {
      final remaining = _sessions.where((s) => s.id != session.id).toList();
      final stillReferenced = <String>{
        for (final s in remaining) ...s.sources.allFilenames,
      };
      for (final fname in session.sources.allFilenames) {
        if (!stillReferenced.contains(fname)) {
          await _storage.deleteFile(fname);
        }
      }
      if (_activeSession?.id == session.id) {
        _activeSession = null;
        _currentReport = null;
      }
      _sessions = remaining;
      await _storage.saveSessions(remaining);
      _storedFiles = await _storage.listFiles();
      notifyListeners();
    } catch (err) {
      _setError('Suppression session : $err');
    }
  }

  /// Attaches an existing stored file (`.fit`/`.gpx`/`.slp`) into [session] and re-analyzes.
  Future<void> attachFileToSession(
    SkiSession session,
    String filename, {
    BootSide? slpSide,
  }) async {
    final ext = _extractExtension(filename);
    final SessionSources nextSources;
    if (ext == '.slp') {
      final useLeft = slpSide == BootSide.left ||
          (slpSide == null && session.sources.hasRightSlp);
      nextSources = useLeft
          ? session.sources.copyWith(slpLeftFile: filename)
          : session.sources.copyWith(slpRightFile: filename);
    } else {
      nextSources = session.sources.copyWith(gpsFile: filename);
    }

    // Remove any single-file orphan session that only held `filename`.
    final cleaned = <SkiSession>[];
    for (final s in _sessions) {
      if (s.id != session.id &&
          s.sources.allFilenames.length == 1 &&
          s.sources.allFilenames.first == filename) {
        continue;
      }
      cleaned.add(s);
    }
    _sessions = cleaned;

    final updated = session.copyWith(sources: nextSources);
    await _upsertSession(updated);
    await openSession(updated);
  }

  /// Opens file picker and directly attaches the picked file into [session].
  Future<void> importAndAttachToSession(
    SkiSession session, {
    BootSide? preferredSlpSide,
  }) async {
    try {
      final picked = await _fileShareService.pickTelemetryFile();
      if (picked == null) {
        return;
      }
      final saved = await _storage.saveFile(picked.name, picked.bytes);
      await attachFileToSession(
        session,
        saved.name,
        slpSide: preferredSlpSide,
      );
    } catch (err) {
      _setError('Association fichier : $err');
    }
  }

  /// Merges [source] session's files into [target] session and removes [source].
  Future<void> mergeSessions(SkiSession target, SkiSession source) async {
    if (target.id == source.id) {
      return;
    }
    final mergedSources = SessionSources(
      slpRightFile: target.sources.slpRightFile ?? source.sources.slpRightFile,
      slpLeftFile: target.sources.slpLeftFile ?? source.sources.slpLeftFile,
      gpsFile: target.sources.gpsFile ?? source.sources.gpsFile,
    );
    _sessions = _sessions.where((s) => s.id != source.id).toList();
    final updated = target.copyWith(sources: mergedSources);
    await _upsertSession(updated);
    await openSession(updated);
  }

  /// Accepts a smart merge suggestion proposed on file import.
  Future<void> confirmMergeSuggestion() async {
    final sug = _pendingMergeSuggestion;
    if (sug == null) {
      return;
    }
    _pendingMergeSuggestion = null;
    notifyListeners();
    await attachFileToSession(sug.candidateSession, sug.importedFileName);
  }

  /// Declines a smart merge suggestion and opens the imported file as its own session.
  Future<void> declineMergeAndOpenStandalone() async {
    final sug = _pendingMergeSuggestion;
    if (sug == null) {
      return;
    }
    _pendingMergeSuggestion = null;
    notifyListeners();
    await _createAndOpenStandaloneForFile(
      sug.importedFileName,
      sug.importedExtension,
    );
  }

  Future<void> _handleImportedFilename(String filename, String ext) async {
    final candidate = _findMergeCandidate(ext);
    if (candidate != null) {
      _pendingMergeSuggestion = PendingMergeSuggestion(
        importedFileName: filename,
        importedExtension: ext,
        candidateSession: candidate,
      );
      notifyListeners();
      return;
    }
    await _createAndOpenStandaloneForFile(filename, ext);
  }

  SkiSession? _findMergeCandidate(String importedExt) {
    final now = DateTime.now().toUtc();
    for (final s in _sessions) {
      final ageHours = now.difference(s.createdAtUtc).inHours.abs();
      if (ageHours > 24) {
        continue;
      }
      if ((importedExt == '.fit' || importedExt == '.gpx') &&
          s.sources.hasAnySlp &&
          !s.sources.hasGps) {
        return s;
      }
      if (importedExt == '.slp' && s.sources.hasGps && !s.sources.hasAnySlp) {
        return s;
      }
    }
    return null;
  }

  Future<void> _createAndOpenStandaloneForFile(
    String filename,
    String ext,
  ) async {
    await refreshLocalFiles();
    final match = _sessions
        .where((s) => s.sources.allFilenames.contains(filename))
        .toList();
    if (match.isNotEmpty) {
      await openSession(match.first);
      return;
    }
    final now = DateTime.now().toUtc();
    final isLeft = filename.toUpperCase().contains('_L_') ||
        filename.toUpperCase().contains('SLOPE-L');
    final sources = ext == '.slp'
        ? (isLeft
            ? SessionSources(slpLeftFile: filename)
            : SessionSources(slpRightFile: filename))
        : SessionSources(gpsFile: filename);
    final session = SkiSession(
      id: 'sess_${now.millisecondsSinceEpoch}',
      title: filename.replaceAll(
          RegExp(r'\.(fit|gpx|slp)$', caseSensitive: false), ''),
      createdAtUtc: now,
      gearId: _userProfile.defaultGearId,
      sources: sources,
    );
    await _upsertSession(session);
    await openSession(session);
  }

  Future<AnalysisReport?> runSimulation(String mode) {
    _activeSession = null;
    return _runAnalysisTask(() => AnalysisEngine.runSimulation(mode));
  }

  Future<void> openStoredFile(StoredSessionFile file) async {
    await _createAndOpenStandaloneForFile(file.name, file.extension);
  }

  Future<void> fuseStoredFiles(String slpName, String watchName) async {
    final now = DateTime.now().toUtc();
    final session = SkiSession(
      id: 'sess_${now.millisecondsSinceEpoch}',
      title: _storage.formatSessionTitle(now.toLocal(), 'Fusion'),
      createdAtUtc: now,
      gearId: _userProfile.defaultGearId,
      sources: SessionSources(slpRightFile: slpName, gpsFile: watchName),
    );
    await _upsertSession(session);
    await openSession(session);
  }

  Future<void> importExternalFile() async {
    try {
      final picked = await _fileShareService.pickTelemetryFile();
      if (picked == null) {
        return;
      }
      final saved = await _storage.saveFile(picked.name, picked.bytes);
      await refreshLocalFiles();
      await _handleImportedFilename(saved.name, saved.extension);
    } catch (err) {
      _setError('Import fichier : $err');
    }
  }

  Future<void> deleteStoredFile(StoredSessionFile file) async {
    try {
      await _storage.deleteFile(file.name);
      await refreshLocalFiles();
    } catch (err) {
      _setError('Suppression impossible : $err');
    }
  }

  Future<void> shareStoredFile(
    StoredSessionFile file, {
    Rect? sharePositionOrigin,
  }) async {
    try {
      await _fileShareService.shareFiles(
        [file.path],
        subject: 'Slope — ${file.name}',
        sharePositionOrigin: sharePositionOrigin,
      );
    } catch (err) {
      _setError('Partage impossible : $err');
    }
  }

  Future<void> exportAndShareCurrentReportFit({
    Rect? sharePositionOrigin,
  }) async {
    final report = _currentReport;
    if (report == null || report.sourceTrack == null) {
      _setError('Aucune trace GPS disponible pour export .fit.');
      return;
    }
    try {
      final bytes = exportFitBytes(report.sourceTrack!);
      final file = await _storage.writeExportFile(
        _storage.formatTrackFilename('.fit'),
        bytes,
      );
      await _fileShareService.shareFiles(
        [file.path],
        subject: 'Slope FIT — ${report.title}',
        text: report.stravaSummary,
        sharePositionOrigin: sharePositionOrigin,
      );
    } catch (err) {
      _setError('Export .fit : $err');
    }
  }

  Future<void> exportAndShareCurrentReportGpx({
    Rect? sharePositionOrigin,
  }) async {
    final report = _currentReport;
    if (report == null || report.sourceTrack == null) {
      _setError('Aucune trace GPS disponible pour export .gpx.');
      return;
    }
    try {
      final xml = exportGpxString(report.sourceTrack!, name: report.title);
      final file = await _storage.writeExportFile(
        _storage.formatTrackFilename('.gpx'),
        Uint8List.fromList(utf8.encode(xml)),
      );
      await _fileShareService.shareFiles(
        [file.path],
        subject: 'Slope GPX — ${report.title}',
        sharePositionOrigin: sharePositionOrigin,
      );
    } catch (err) {
      _setError('Export .gpx : $err');
    }
  }

  Future<void> exportAndShareCurrentReportSlp({
    Rect? sharePositionOrigin,
  }) async {
    final report = _currentReport;
    if (report == null || report.sourceSlpBytes == null) {
      _setError('Aucun flux IMU brut disponible pour export .slp.');
      return;
    }
    try {
      final file = await _storage.writeExportFile(
        _storage.formatSlpFilename(BootSide.right),
        report.sourceSlpBytes!,
      );
      await _fileShareService.shareFiles(
        [file.path],
        subject: 'Slope IMU — ${report.title}',
        sharePositionOrigin: sharePositionOrigin,
      );
    } catch (err) {
      _setError('Export .slp : $err');
    }
  }

  Future<void> shareCurrentStravaSummary({Rect? sharePositionOrigin}) async {
    final summary = _currentReport?.stravaSummary;
    if (summary == null || summary.isEmpty) {
      return;
    }
    try {
      await _fileShareService.shareText(
        summary,
        subject: 'Analyse Slope',
        sharePositionOrigin: sharePositionOrigin,
      );
    } catch (err) {
      _setError('Partage Strava : $err');
    }
  }

  Future<AnalysisReport?> _runAnalysisTask(
    Future<AnalysisReport> Function() task,
  ) async {
    _isAnalyzing = true;
    _currentReport = null;
    _errorBanner = null;
    notifyListeners();
    try {
      final report = await task();
      _currentReport = report;
      _reportRevision++;
      return report;
    } catch (err) {
      _setError('Analyse : $err');
      return null;
    } finally {
      _isAnalyzing = false;
      notifyListeners();
    }
  }

  String _extractExtension(String name) {
    final dot = name.lastIndexOf('.');
    return dot < 0 ? '' : name.substring(dot).toLowerCase();
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelAllReconnects();
    _syncTimer?.cancel();
    _sessionClockTimer?.cancel();
    for (final s in _sensors.values) {
      unawaited(s.cancelSubscriptions());
    }
    unawaited(_audioCoach.stop());
    unawaited(_locationService.dispose());
    super.dispose();
  }
}
