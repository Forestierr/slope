import 'dart:async';
import 'dart:convert';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:slope_mobile/core/dsp/analysis_engine.dart';
import 'package:slope_mobile/core/dsp/calibration.dart';
import 'package:slope_mobile/core/formats/gps_formats.dart';
import 'package:slope_mobile/core/math/vec3.dart';
import 'package:slope_mobile/core/protocol/slope_protocol.dart';
import 'package:slope_mobile/services/ble_transport.dart';
import 'package:slope_mobile/services/file_share_service.dart';
import 'package:slope_mobile/services/location_service.dart';
import 'package:slope_mobile/services/session_storage.dart';

/// Immutable UI snapshot of one connected boot sensor (`SLOPE-R` or `SLOPE-L`).
class SensorConnectionSnapshot {
  const SensorConnectionSnapshot({
    required this.side,
    required this.deviceId,
    required this.deviceName,
    this.status,
    this.lastRttMs,
    this.droppedPackets = 0,
  });

  final BootSide side;
  final String deviceId;
  final String deviceName;
  final SlopeStatus? status;
  final double? lastRttMs;
  final int droppedPackets;

  bool get isRecording => status?.isRecording ?? false;
  bool get isAutoPaused => status?.isAutoPaused ?? false;
  int get flashBlocksUsed => status?.flashBlocksUsed ?? 0;

  SensorConnectionSnapshot copyWith({
    SlopeStatus? status,
    double? lastRttMs,
    int? droppedPackets,
  }) =>
      SensorConnectionSnapshot(
        side: side,
        deviceId: deviceId,
        deviceName: deviceName,
        status: status ?? this.status,
        lastRttMs: lastRttMs ?? this.lastRttMs,
        droppedPackets: droppedPackets ?? this.droppedPackets,
      );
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

  // Live backup buffer recorded on phone while `isRecording` is active.
  final List<double> recT = [];
  final List<Vec3> recAcc = [];
  final List<Vec3> recGyr = [];
  final List<double> recVib = [];

  Future<void> cancelSubscriptions() async {
    for (final sub in subscriptions) {
      await sub.cancel();
    }
    subscriptions.clear();
  }
}

/// Central controller coordinating BLE sensors, GPS recording, local storage,
/// file import/export, and the Isolate-backed ski analysis engine.
class SlopeController extends ChangeNotifier {
  SlopeController({
    required SlopeBleTransport bleTransport,
    required SessionStorageService storage,
    required SlopeLocationService locationService,
    required FileShareService fileShareService,
  })  : _bleTransport = bleTransport,
        _storage = storage,
        _locationService = locationService,
        _fileShareService = fileShareService {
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

  final Map<BootSide, _ActiveSensor> _sensors = {};
  final Stopwatch _monotonicClock = Stopwatch()..start();
  Timer? _syncTimer;

  // Live telemetry state (Tab 1)
  final List<double> _vibHistory = [];
  final List<double> _loadHistory = [];
  final List<String> _bleLogs = [];
  int? _liveVibMg;
  double? _liveLoadG;
  double? _liveRollDps;
  double? _lastSyncRttMs;

  // Operational flags
  int _selectedTabIndex = 0;
  bool _isScanning = false;
  bool _isDumping = false;
  String? _dumpProgressLabel;
  bool _isAnalyzing = false;
  bool _recordPhoneGps = true;
  bool _isPhoneRecording = false;
  String? _errorBanner;

  // FlashDump active transfer state
  final Map<int, Map<int, Uint8List>> _dumpChunks = {};
  Completer<void>? _dumpCompleter;
  BootSide? _dumpActiveSide;

  // Analysis & stored files state (Tabs 2 & 3)
  AnalysisReport? _currentReport;
  List<StoredSessionFile> _storedFiles = const [];

  // Public getters
  bool get isBleSupported => _bleTransport.isSupported;
  int get selectedTabIndex => _selectedTabIndex;
  bool get isScanning => _isScanning;
  bool get isDumping => _isDumping;
  String? get dumpProgressLabel => _dumpProgressLabel;
  bool get isAnalyzing => _isAnalyzing;
  bool get recordPhoneGps => _recordPhoneGps;
  bool get isPhoneRecording => _isPhoneRecording;
  int get recordedGpsPoints => _locationService.pointCount;
  String? get errorBanner => _errorBanner;

  SensorConnectionSnapshot? sensorFor(BootSide side) =>
      _sensors[side]?.snapshot;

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

  AnalysisReport? get currentReport => _currentReport;
  List<StoredSessionFile> get storedFiles => List.unmodifiable(_storedFiles);

  List<StoredSessionFile> get slpFiles =>
      _storedFiles.where((f) => f.extension == '.slp').toList();

  List<StoredSessionFile> get watchFiles => _storedFiles
      .where((f) => f.extension == '.fit' || f.extension == '.gpx')
      .toList();

  String get topbarStatus {
    if (!anyConnected) {
      return _isPhoneRecording
          ? 'GPS téléphone · ● REC'
          : 'Prêt · BLE / Analyse';
    }
    final recSuffix = anyRecording
        ? (allAutoPaused ? ' · Auto-pause' : ' · ● REC')
        : ' · Connecté';
    return '${_sensors.length} capteur(s) BLE$recSuffix';
  }

  /// Loads initial local files and opens any file shared via iOS Open-In.
  Future<void> initialize() async {
    await refreshLocalFiles();
    await checkPendingImports();
  }

  /// Checks if iOS SceneDelegate copied a shared `.fit`/`.gpx`/`.slp` file
  /// (e.g. from COROS or Files) and automatically opens it for analysis.
  Future<void> checkPendingImports() async {
    try {
      final pendingName = await _storage.consumePendingImport();
      if (pendingName == null) {
        return;
      }
      await refreshLocalFiles();
      final match = _storedFiles.where((f) => f.name == pendingName).toList();
      if (match.isNotEmpty) {
        _addLog('Fichier reçu depuis iOS : $pendingName');
        await openStoredFile(match.first);
      }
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

  void setRecordPhoneGps(bool enabled) {
    _recordPhoneGps = enabled;
    notifyListeners();
  }

  void clearError() {
    _errorBanner = null;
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
  // 1. BLE Dual-Sensor Connection & Sync
  // ==========================================================================

  Future<void> toggleSensorConnection(BootSide side) async {
    final existing = _sensors[side];
    if (existing != null) {
      await _disconnectSensor(side);
      return;
    }
    if (_isScanning) {
      return;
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
        return;
      }

      if (excluded.contains(handle.id)) {
        _addLog(
          'Refusé : ${handle.name} est déjà connecté sur l\'autre chaussure.',
        );
        await handle.disconnect();
        return;
      }

      final active = _ActiveSensor(
        side: side,
        handle: handle,
        snapshot: SensorConnectionSnapshot(
          side: side,
          deviceId: handle.id,
          deviceName: handle.name,
        ),
      );
      _sensors[side] = active;

      // Read initial Status payload.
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

      _addLog(
        'Connecté à ${handle.name} (${side.code}). Flux 104 Hz + Sync actifs.',
      );
    } catch (err) {
      _setError('BLE ${side.bleName} : $err');
    } finally {
      _isScanning = false;
      notifyListeners();
    }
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
    _addLog('${active.snapshot.deviceName} (${side.code}) déconnecté.');
  }

  Future<void> _handleUnexpectedDisconnect(BootSide side) async {
    final active = _sensors.remove(side);
    if (active == null) {
      return;
    }
    await active.cancelSubscriptions();
    _stopSyncTimerIfIdle();
    _addLog('${active.snapshot.deviceName} (${side.code}) déconnecté.');
  }

  void _ensureSyncTimerRunning() {
    _syncTimer ??= Timer.periodic(const Duration(seconds: 10), (_) {
      for (final active in _sensors.values) {
        unawaited(_sendSyncPing(active));
      }
    });
  }

  void _stopSyncTimerIfIdle() {
    if (_sensors.isEmpty) {
      _syncTimer?.cancel();
      _syncTimer = null;
    }
  }

  Future<void> _sendSyncPing(_ActiveSensor active) async {
    try {
      final t1Us = _monotonicClock.elapsedMicroseconds;
      await active.handle.writeSync(encodeSyncRequest(t1Us));
    } catch (_) {}
  }

  void _handleStatusBytes(_ActiveSensor active, Uint8List bytes) {
    try {
      final status = parseStatusPayload(bytes);
      active.snapshot = active.snapshot.copyWith(status: status);
      notifyListeners();
    } catch (_) {}
  }

  void _handleLiveDataBytes(_ActiveSensor active, Uint8List bytes) {
    try {
      final packet = parseLivePacket(bytes);
      if (packet.samples.isEmpty) {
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
      active.lastSeq = packet.seq;

      // Buffer live samples on phone when recording is active (anti-loss backup).
      if (_isPhoneRecording || packet.isFlashActive) {
        for (var k = 0; k < packet.samples.length; k++) {
          final s = packet.samples[k];
          final tSensS = (packet.t0Us + k * packet.dtUs) * 1e-6;
          active.recT.add(active.clockSync.mapSingle(tSensS));
          active.recAcc.add(s.accelMps2);
          active.recGyr.add(s.gyroRads);
          active.recVib.add(s.vibRmsMps2);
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

  void _handleSyncBytes(_ActiveSensor active, Uint8List bytes) {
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
        active.snapshot = active.snapshot.copyWith(lastRttMs: rttMs);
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
  // 2. Session Control (Start / Stop / Erase / FlashDump)
  // ==========================================================================

  Future<void> startRecordingSession() async {
    if (_isDumping) {
      return;
    }
    _errorBanner = null;
    for (final s in _sensors.values) {
      s.recT.clear();
      s.recAcc.clear();
      s.recGyr.clear();
      s.recVib.clear();
      await s.handle
          .writeConfig(Uint8List.fromList([ConfigOpcode.startRecording.byte]));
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
          ),
        );
      }
    }

    var gpsStarted = false;
    if (_recordPhoneGps) {
      gpsStarted = await _locationService.startRecording();
    }
    _isPhoneRecording = true;

    _addLog(
      '● Enregistrement démarré '
      '(${_sensors.length} capteur(s) BLE${gpsStarted ? ' + GPS actif' : ''}).',
    );
  }

  Future<void> stopRecordingSession() async {
    if (_isDumping) {
      return;
    }
    _errorBanner = null;
    for (final s in _sensors.values) {
      await s.handle
          .writeConfig(Uint8List.fromList([ConfigOpcode.stopRecording.byte]));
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
          ),
        );
      }
    }

    _isPhoneRecording = false;
    final stamp = DateTime.now();

    // Save recorded phone GPS track (if captured) as both .gpx and .fit.
    final gpsTrack = await _locationService.stopRecording();
    String? savedFitName;
    Uint8List? savedFitBytes;
    if (gpsTrack != null && gpsTrack.length >= 2) {
      final fitBytes = exportFitBytes(gpsTrack);
      savedFitName = _storage.formatTrackFilename('.fit', stamp);
      await _storage.saveFile(savedFitName, fitBytes);
      savedFitBytes = fitBytes;
      _addLog(
        'Trace GPS sauvegardée (${gpsTrack.length} pts) → $savedFitName',
      );
    }

    // Save live BLE stream backup as .slp if enough samples were captured.
    String? savedSlpName;
    Uint8List? savedSlpBytes;
    for (final s in _sensors.values) {
      if (s.recT.length >= SlopeProtocol.flashBlockSamples) {
        final stream = ImuStream(
          tS: List<double>.from(s.recT),
          accelMps2: List<Vec3>.from(s.recAcc),
          gyroRads: List<Vec3>.from(s.recGyr),
          vibRmsMps2: List<double>.from(s.recVib),
          bootSide: s.side,
          isSimulated: s.snapshot.status?.isSimulated ?? false,
        );
        final slpBytes = encodeSlpBlocks(stream);
        final fname = _storage.formatSlpFilename(s.side, stamp);
        await _storage.saveFile(fname, slpBytes);
        savedSlpName ??= fname;
        savedSlpBytes ??= slpBytes;
        _addLog('Flux live sauvegardé (${s.recT.length} éch.) → $fname');
      }
    }

    await refreshLocalFiles();
    _addLog('■ Enregistrement arrêté.');

    // Auto-analyze if we have live data + GPS, or live data alone.
    if (savedSlpBytes != null &&
        savedSlpName != null &&
        savedFitBytes != null &&
        savedFitName != null) {
      await _runAnalysisTask(
        () => AnalysisEngine.analyzeFused(
          slpBytes: savedSlpBytes!,
          slpName: savedSlpName!,
          watchBytes: savedFitBytes!,
          watchName: savedFitName!,
        ),
      );
    } else if (savedSlpBytes != null && savedSlpName != null) {
      await _runAnalysisTask(
        () => AnalysisEngine.analyzeSlp(savedSlpBytes!, savedSlpName!),
      );
    } else if (savedFitBytes != null && savedFitName != null) {
      await _runAnalysisTask(
        () => AnalysisEngine.analyzeWatchFile(
          bytes: savedFitBytes!,
          filename: savedFitName!,
        ),
      );
    }
  }

  Future<void> eraseSensorsFlash() async {
    if (_isDumping || anyRecording || !anyConnected) {
      return;
    }
    for (final s in _sensors.values) {
      await s.handle
          .writeConfig(Uint8List.fromList([ConfigOpcode.eraseFlash.byte]));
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
  /// saves `.slp` files locally, and automatically runs single or dual-boot analysis.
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

    await refreshLocalFiles();

    final right = dumped[BootSide.right];
    final left = dumped[BootSide.left];
    if (right != null && left != null) {
      _addLog('Analyse bi-capteur SLOPE-R + SLOPE-L...');
      await _runAnalysisTask(
        () => AnalysisEngine.analyzeDualSlp(
          rightBytes: right.$2,
          rightName: right.$1,
          leftBytes: left.$2,
        ),
      );
    } else if (right != null || left != null) {
      final single = (right ?? left)!;
      await _runAnalysisTask(
        () => AnalysisEngine.analyzeSlp(single.$2, single.$1),
      );
    }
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

    // Validate CRC-16 before saving.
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
  // 3. Offline Analysis, Simulation, File Import & Sharing
  // ==========================================================================

  Future<void> refreshLocalFiles() async {
    try {
      _storedFiles = await _storage.listFiles();
      notifyListeners();
    } catch (err) {
      _setError('Lecture fichiers locaux : $err');
    }
  }

  Future<void> runSimulation(String mode) =>
      _runAnalysisTask(() => AnalysisEngine.runSimulation(mode));

  Future<void> openStoredFile(StoredSessionFile file) async {
    await _runAnalysisTask(() async {
      final bytes = await _storage.readFileBytes(file.name);
      if (file.extension == '.slp') {
        return AnalysisEngine.analyzeSlp(bytes, file.name);
      }
      return AnalysisEngine.analyzeWatchFile(bytes: bytes, filename: file.name);
    });
  }

  Future<void> fuseStoredFiles(String slpName, String watchName) async {
    await _runAnalysisTask(() async {
      final slpBytes = await _storage.readFileBytes(slpName);
      final watchBytes = await _storage.readFileBytes(watchName);
      return AnalysisEngine.analyzeFused(
        slpBytes: slpBytes,
        slpName: slpName,
        watchBytes: watchBytes,
        watchName: watchName,
      );
    });
  }

  Future<void> analyzeDualStoredFiles(
    String rightName,
    String leftName, {
    String? watchName,
  }) async {
    await _runAnalysisTask(() async {
      final rightBytes = await _storage.readFileBytes(rightName);
      final leftBytes = await _storage.readFileBytes(leftName);
      final watchBytes =
          watchName != null ? await _storage.readFileBytes(watchName) : null;
      return AnalysisEngine.analyzeDualSlp(
        rightBytes: rightBytes,
        rightName: rightName,
        leftBytes: leftBytes,
        watchBytes: watchBytes,
        watchName: watchName,
      );
    });
  }

  Future<void> importExternalFile() async {
    try {
      final picked = await _fileShareService.pickTelemetryFile();
      if (picked == null) {
        return;
      }
      final saved = await _storage.saveFile(picked.name, picked.bytes);
      await refreshLocalFiles();
      await openStoredFile(saved);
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

  Future<void> _runAnalysisTask(Future<AnalysisReport> Function() task) async {
    _isAnalyzing = true;
    _errorBanner = null;
    notifyListeners();
    try {
      _currentReport = await task();
      _selectedTabIndex = 1; // Switch directly to Analysis tab (matches PWA)
    } catch (err) {
      _setError('Analyse : $err');
    } finally {
      _isAnalyzing = false;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _syncTimer?.cancel();
    for (final s in _sensors.values) {
      unawaited(s.cancelSubscriptions());
    }
    unawaited(_locationService.dispose());
    super.dispose();
  }
}
