import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slope_mobile/core/dsp/simulator.dart';
import 'package:slope_mobile/core/formats/gps_formats.dart';
import 'package:slope_mobile/core/math/vec3.dart';
import 'package:slope_mobile/core/models/ski_session.dart';
import 'package:slope_mobile/core/protocol/slope_protocol.dart';
import 'package:slope_mobile/main.dart';
import 'package:slope_mobile/services/audio_coach_service.dart';
import 'package:slope_mobile/services/barometer_service.dart';
import 'package:slope_mobile/services/ble_ota_service.dart';
import 'package:slope_mobile/services/ble_transport.dart';
import 'package:slope_mobile/services/file_share_service.dart';
import 'package:slope_mobile/services/firmware_release_service.dart';
import 'package:slope_mobile/services/location_service.dart';
import 'package:slope_mobile/services/session_storage.dart';
import 'package:slope_mobile/services/slope_controller.dart';

class _FakeDeviceHandle implements SlopeBleDeviceHandle {
  _FakeDeviceHandle({required this.id, required this.name});

  @override
  final String id;

  @override
  final String name;

  @override
  bool get supportsBleOta => true;

  final connectionCtrl = StreamController<bool>.broadcast();
  final statusCtrl = StreamController<Uint8List>.broadcast();
  final liveCtrl = StreamController<Uint8List>.broadcast();
  final syncCtrl = StreamController<Uint8List>.broadcast();
  final dumpCtrl = StreamController<Uint8List>.broadcast();
  final otaCtrl = StreamController<Uint8List>.broadcast();

  final List<int> writtenOpcodes = [];
  Uint8List flashBlocksToDump = Uint8List(0);

  // Simulated ESP32-C3 OTA receiver state
  int? dropOtaOffsetOnce;
  int _otaTotalSize = 0;
  int _otaWindowBytes = SlopeProtocol.otaDefaultWindowBytes;
  Uint8List _otaExpectedSha = Uint8List(32);
  final List<int> _otaReceived = [];
  int _otaWindowAccum = 0;
  bool _otaResyncPending = false;
  Uint8List? lastFlashedFirmware;

  @override
  Stream<bool> get connectionStream => connectionCtrl.stream;

  @override
  Stream<Uint8List> get statusNotifications => statusCtrl.stream;

  @override
  Stream<Uint8List> get liveDataNotifications => liveCtrl.stream;

  @override
  Stream<Uint8List> get syncNotifications => syncCtrl.stream;

  @override
  Stream<Uint8List> get flashDumpNotifications => dumpCtrl.stream;

  @override
  Stream<Uint8List> get otaControlNotifications => otaCtrl.stream;

  void _emitOtaAck(OtaStatus status, int nextOffset) {
    final b = Uint8List(8);
    final bd = ByteData.sublistView(b);
    bd.setUint8(0, status.code);
    bd.setUint16(2, SlopeProtocol.otaMaxPayloadBytes, Endian.little);
    bd.setUint32(4, nextOffset, Endian.little);
    otaCtrl.add(b);
  }

  @override
  Future<Uint8List> readStatus() async {
    final b = Uint8List(20);
    final bd = ByteData.sublistView(b);
    bd.setUint8(0, 0);
    bd.setUint8(1, 5);
    bd.setUint8(2, 1);
    bd.setUint8(3, SlopeProtocol.flagBootRight | SlopeProtocol.flagBaroPresent);
    bd.setUint16(4, 4050, Endian.little);
    bd.setInt16(6, -500, Endian.little);
    bd.setUint32(8, flashBlocksToDump.length ~/ 256, Endian.little);
    bd.setUint32(16, 1013250, Endian.little);
    return b;
  }

  @override
  Future<void> writeConfig(Uint8List payload) async {
    writtenOpcodes.add(payload.first);
  }

  @override
  Future<void> writeSync(Uint8List payload) async {
    final t1 = ByteData.sublistView(payload).getUint64(0, Endian.little);
    final resp = Uint8List(16);
    ByteData.sublistView(resp).setUint64(0, t1, Endian.little);
    ByteData.sublistView(resp).setUint64(8, t1 + 5000, Endian.little);
    syncCtrl.add(resp);
  }

  @override
  Future<void> writeFlashDumpRequest(Uint8List payload) async {
    final blocks = flashBlocksToDump.length ~/ 256;
    for (var b = 0; b < blocks; b++) {
      for (var c = 0; c < 2; c++) {
        final chunk = Uint8List(134);
        final bd = ByteData.sublistView(chunk);
        bd.setUint32(0, b, Endian.little);
        bd.setUint8(4, c);
        bd.setUint8(5, 2);
        chunk.setRange(
          6,
          134,
          flashBlocksToDump.sublist(b * 256 + c * 128, b * 256 + (c + 1) * 128),
        );
        dumpCtrl.add(chunk);
      }
    }
    final eof = Uint8List(6);
    ByteData.sublistView(
      eof,
    ).setUint32(0, SlopeProtocol.dumpEofBlockIdx, Endian.little);
    eof[4] = 0xFF;
    dumpCtrl.add(eof);
  }

  @override
  Future<void> writeOtaControl(Uint8List payload) async {
    final op = payload.first;
    if (op == OtaOpcode.start.byte) {
      final bd = ByteData.sublistView(payload);
      _otaTotalSize = bd.getUint32(1, Endian.little);
      _otaExpectedSha = Uint8List.fromList(payload.sublist(5, 37));
      _otaWindowBytes = bd.getUint16(37, Endian.little);
      _otaReceived.clear();
      _otaWindowAccum = 0;
      _otaResyncPending = false;
      _emitOtaAck(OtaStatus.okReady, 0);
    } else if (op == OtaOpcode.commit.byte) {
      final actual = Uint8List.fromList(_otaReceived);
      final digest = computeSha256(actual);
      var match = actual.length == _otaTotalSize && digest.length == 32;
      for (var i = 0; i < 32 && match; i++) {
        if (digest[i] != _otaExpectedSha[i]) {
          match = false;
        }
      }
      if (!match) {
        _emitOtaAck(OtaStatus.errSha256Mismatch, actual.length);
        return;
      }
      lastFlashedFirmware = actual;
      _emitOtaAck(OtaStatus.commitOkRebooting, actual.length);
    } else if (op == OtaOpcode.abort.byte) {
      _otaReceived.clear();
      _emitOtaAck(OtaStatus.aborted, 0);
    }
  }

  @override
  Future<void> writeOtaData(Uint8List payload) async {
    final offset = ByteData.sublistView(payload).getUint32(0, Endian.little);
    final data = payload.sublist(4);
    if (dropOtaOffsetOnce == offset) {
      dropOtaOffsetOnce = null;
      return; // Simulate dropped BLE packet
    }
    if (_otaResyncPending) {
      return;
    }
    if (offset == _otaReceived.length) {
      _otaReceived.addAll(data);
      _otaWindowAccum += data.length;
      if (_otaWindowAccum >= _otaWindowBytes ||
          _otaReceived.length == _otaTotalSize) {
        _otaWindowAccum = 0;
        _emitOtaAck(OtaStatus.ackWindow, _otaReceived.length);
      }
    } else if (offset > _otaReceived.length) {
      _otaResyncPending = true;
      _otaWindowAccum = 0;
      scheduleMicrotask(() {
        _otaResyncPending = false;
        _emitOtaAck(OtaStatus.ackWindow, _otaReceived.length);
      });
    }
  }

  @override
  Future<void> disconnect() async {
    connectionCtrl.add(false);
    await connectionCtrl.close();
    await statusCtrl.close();
    await liveCtrl.close();
    await syncCtrl.close();
    await dumpCtrl.close();
    await otaCtrl.close();
  }
}

class _FakeBleTransport implements SlopeBleTransport {
  _FakeBleTransport(this.device);

  final _FakeDeviceHandle device;

  @override
  bool get isSupported => true;

  @override
  Future<SlopeBleDeviceHandle?> scanAndConnect({
    required BootSide preferredSide,
    Set<String> excludeDeviceIds = const {},
    Duration timeout = const Duration(seconds: 10),
    void Function(String message)? onLog,
  }) async {
    if (excludeDeviceIds.contains(device.id)) {
      return null;
    }
    return device;
  }
}

class _FakeLocationService implements SlopeLocationService {
  bool _recording = false;
  bool _baroActive = false;
  final List<GpsFix> _fixes = [];

  @override
  bool get isRecording => _recording;

  @override
  int get pointCount =>
      _fixes.isNotEmpty ? _fixes.length : (_recording ? 12 : 0);

  @override
  List<GpsFix> get liveFixes => List.unmodifiable(_fixes);

  @override
  GpsFix? get latestFix => _fixes.isNotEmpty ? _fixes.last : null;

  @override
  bool get isBarometerActive => _baroActive;

  @override
  double? get liveBaroPressureHpa => _baroActive ? 812.5 : null;

  @override
  double? get liveBaroAltDeltaM => _baroActive ? -42.3 : null;

  @override
  Future<bool> startRecording({
    bool useBarometer = true,
    void Function({double? altM, double? speedMps})? onKinematics,
    void Function(GpsFix fix)? onFix,
  }) async {
    _recording = true;
    _baroActive = useBarometer;
    _fixes.clear();
    const f1 = GpsFix(
      unixS: 1700000000.0,
      latDeg: 45.8326,
      lonDeg: 6.8652,
      altM: 2250.0,
      speedMps: 12.0,
    );
    const f2 = GpsFix(
      unixS: 1700000002.0,
      latDeg: 45.8320,
      lonDeg: 6.8654,
      altM: 2238.0,
      speedMps: 14.5,
    );
    _fixes.addAll([f1, f2]);
    onFix?.call(f1);
    onFix?.call(f2);
    return true;
  }

  @override
  Future<GpsTrack?> stopRecording() async {
    _recording = false;
    _baroActive = false;
    return simulateSkiRun(durationSkiS: 6.0, staticStartS: 1.0).gps1Hz;
  }

  @override
  Future<void> dispose() async {}
}

class _FakeAudioCoachService implements SlopeAudioCoachService {
  final List<String> spokenCues = [];
  bool lastDuckMusic = false;

  @override
  Future<void> speak(
    String text, {
    bool duckMusic = true,
    String language = 'fr-FR',
    double rate = 0.54,
  }) async {
    spokenCues.add(text);
    lastDuckMusic = duckMusic;
  }

  @override
  Future<void> stop() async {}
}

class _FakeFileShareService extends FileShareService {
  PickedTelemetryFile? nextPickedFile;

  @override
  Future<PickedTelemetryFile?> pickTelemetryFile() async => nextPickedFile;
}

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('slope_mobile_test_');
  });

  tearDown(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  test(
    'SlopeController handles BLE connect, live telemetry, Start/Stop, FlashDump, and unified SkiSessions',
    () async {
      final sim = simulateSkiRun(durationSkiS: 3.0, staticStartS: 1.0);
      final slpRaw = encodeSlpBlocks(sim.imu104);

      final fakeDev = _FakeDeviceHandle(id: 'AA:BB:CC:01', name: 'SLOPE-R')
        ..flashBlocksToDump = slpRaw;
      final controller = SlopeController(
        bleTransport: _FakeBleTransport(fakeDev),
        storage: SessionStorageService(overrideDirectory: tempDir),
        locationService: _FakeLocationService(),
        fileShareService: FileShareService(),
      );

      await controller.initialize();
      await controller.toggleSensorConnection(BootSide.right);
      expect(controller.anyConnected, isTrue);
      expect(controller.sensorFor(BootSide.right)?.status?.battMv, 4050);

      // Emit one LiveData packet -> updates vibration & load telemetry.
      final livePkt = Uint8List(SlopeProtocol.livePacketSize);
      final bd = ByteData.sublistView(livePkt);
      bd.setUint16(0, 1, Endian.little);
      bd.setUint32(2, 500000, Endian.little);
      bd.setUint16(6, 9615, Endian.little);
      bd.setUint8(8, 10);
      bd.setUint8(9, SlopeProtocol.flagBootRight);
      const lastOff = 10 + 9 * 14;
      bd.setInt16(lastOff + 4, (32767 / 16.0).round(), Endian.little);
      bd.setUint16(lastOff + 12, 82, Endian.little);
      fakeDev.liveCtrl.add(livePkt);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(controller.liveVibMg, 82);
      expect(controller.vibHistory, isNotEmpty);

      // Start & Stop session -> saves GPS .fit inside ONE unified SkiSession.
      await controller.startRecordingSession();
      expect(
          fakeDev.writtenOpcodes, contains(ConfigOpcode.startRecording.byte));
      await controller.stopRecordingSession();
      expect(fakeDev.writtenOpcodes, contains(ConfigOpcode.stopRecording.byte));
      expect(controller.watchFiles, isNotEmpty);
      expect(controller.sessions.length, 1);
      expect(controller.sessions.first.sources.hasGps, isTrue);

      // FlashDump -> saves .slp inside a unified SkiSession & increments reportRevision.
      final revBefore = controller.reportRevision;
      await controller.runFlashDumpBle();
      expect(controller.slpFiles, isNotEmpty);
      expect(controller.currentReport, isNotNull);
      expect(controller.reportRevision, greaterThan(revBefore));
      expect(controller.sessions.length, 2);

      controller.dispose();
    },
  );

  test(
    'Smart Merge suggests fusing a same-day COROS .fit into an existing IMU session and persists profile/gear',
    () async {
      final sim = simulateSkiRun(durationSkiS: 6.0, staticStartS: 1.5);
      final slpBytes = encodeSlpBlocks(sim.imu104);
      final fitBytes = exportFitBytes(sim.gps1Hz);

      final storage = SessionStorageService(overrideDirectory: tempDir);
      final fakeShare = _FakeFileShareService();
      final fakeDev = _FakeDeviceHandle(id: 'AA:BB:CC:09', name: 'SLOPE-R')
        ..flashBlocksToDump = slpBytes;

      final controller = SlopeController(
        bleTransport: _FakeBleTransport(fakeDev),
        storage: storage,
        locationService: _FakeLocationService(),
        fileShareService: fakeShare,
      );
      await controller.initialize();

      // Update profile, add ski gear, and tweak audio settings.
      await controller.updateUserProfile(
        controller.userProfile.copyWith(
          displayName: 'Alex Alpin',
          skiLevel: 'Expert',
          weightKg: 78,
        ),
      );
      await controller.addSkiGear(
        const SkiGear(
          id: 'gear_head',
          name: 'Head Supershape e-Speed',
          category: 'Piste / Carving',
          lengthCm: 177,
          radiusM: 14.0,
        ),
      );
      await controller.updateSettings(
        controller.settings.copyWith(
          audioCoachMode: AudioCoachMode.realtime,
          useIphoneBarometer: true,
        ),
      );

      // Connect and dump an IMU-only session.
      await controller.toggleSensorConnection(BootSide.right);
      await controller.runFlashDumpBle();
      expect(controller.sessions.length, 1);
      expect(controller.sessions.first.sources.hasRightSlp, isTrue);
      expect(controller.sessions.first.sources.hasGps, isFalse);

      // Import a COROS .fit file -> should trigger PendingMergeSuggestion!
      fakeShare.nextPickedFile = PickedTelemetryFile(
        name: 'coros_morning_ski.fit',
        bytes: fitBytes,
      );
      await controller.importExternalFile();
      expect(controller.pendingMergeSuggestion, isNotNull);
      expect(
        controller.pendingMergeSuggestion!.importedFileName,
        'coros_morning_ski.fit',
      );

      // Accept smart merge -> ONE fused SkiSession (SLOPE-R + GPS) analyzed in 3D!
      await controller.confirmMergeSuggestion();
      expect(controller.pendingMergeSuggestion, isNull);
      expect(controller.sessions.length, 1);
      expect(controller.sessions.first.sources.isFused, isTrue);
      expect(controller.currentReport, isNotNull);
      expect(
          controller.currentReport!.allSeries.length, greaterThanOrEqualTo(3));

      controller.dispose();

      // Verify profile, gear, settings, and fused session reload from disk.
      final reloadedProfile = await storage.loadUserProfile();
      final reloadedSettings = await storage.loadAppSettings();
      final reloadedSessions = await storage.loadSessions();
      expect(reloadedProfile.displayName, 'Alex Alpin');
      expect(reloadedProfile.gear.length, 2);
      expect(reloadedSettings.audioCoachMode, AudioCoachMode.realtime);
      expect(reloadedSessions.length, 1);
      expect(reloadedSessions.first.sources.isFused, isTrue);
    },
  );

  testWidgets(
    'SlopeApp renders 4-tab COROS UX, runs 3D simulation, and opens interactive FullscreenChartScreen with overlay',
    (tester) async {
      // Simulate iPhone 15 narrow viewport (393x852) to catch any overflow.
      tester.view.physicalSize = const Size(393 * 2, 852 * 2);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final fakeDev = _FakeDeviceHandle(id: 'AA:BB:CC:02', name: 'SLOPE-R');
      final controller = SlopeController(
        bleTransport: _FakeBleTransport(fakeDev),
        storage: SessionStorageService(overrideDirectory: tempDir),
        locationService: _FakeLocationService(),
        fileShareService: FileShareService(),
      );

      await tester.pumpWidget(SlopeApp(controller: controller));
      await tester.pumpAndSettle();

      // Verify 4 COROS bottom tabs.
      expect(find.text('SLOPE'), findsOneWidget);
      expect(find.text('Progression'), findsOneWidget);
      expect(find.text('Activités'), findsOneWidget);
      expect(find.text('Skier'), findsAtLeastNWidgets(1));
      expect(find.text('Profil'), findsOneWidget);

      // Switch to Skier tab -> verify BLE connect buttons.
      await tester.tap(find.text('Skier').last);
      await tester.pumpAndSettle();
      expect(find.text('Connecter SLOPE-R'), findsOneWidget);
      expect(find.text('Connecter SLOPE-L'), findsOneWidget);

      // Switch to Profil tab -> verify COROS settings menu.
      await tester.tap(find.text('Profil'));
      await tester.pumpAndSettle();
      expect(find.text('Matériel (Skis & Chaussures)'), findsOneWidget);
      expect(find.text('Coaching Audio'), findsOneWidget);

      // Return to Progression, verify CTA, and run 3D Carving Simulation -> auto-pushes SessionDetailScreen.
      await tester.tap(find.text('Progression'));
      await tester.pumpAndSettle();
      expect(find.text('Démo Carving 3D'), findsOneWidget);
      await tester.runAsync(() => controller.runSimulation('carving'));
      await tester.pumpAndSettle();

      expect(find.text('Score Slope'), findsOneWidget);
      expect(find.text('Copier Strava'), findsOneWidget);
      expect(controller.currentReport?.geoMapData, isNotNull);
      expect(find.text('Pistes Dark'), findsOneWidget);

      // Open interactive FullscreenMapScreen, toggle style & verify piste legend.
      await tester.tap(find.text('Carte'));
      await tester.pumpAndSettle();
      expect(find.text('Topo Neige'), findsOneWidget);
      expect(find.text('Satellite'), findsOneWidget);
      expect(find.text('Verte'), findsOneWidget);
      expect(find.text('Noire'), findsOneWidget);
      await tester.tap(find.text('Satellite'));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();

      // Scroll down to first interactive chart card and tap to open FullscreenChartScreen.
      final chartFinder = find.text('Angle de Carre 3D (°)');
      await tester.scrollUntilVisible(
        chartFinder,
        250,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      await tester.tap(chartFinder);
      await tester.pumpAndSettle();

      expect(
        find.text('Superposer une 2ᵉ donnée pour comparer :'),
        findsOneWidget,
      );

      // Select overlay chip ("Vibration...") and verify zoom button works cleanly.
      await tester.tap(find.textContaining('Vibration').first);
      await tester.pumpAndSettle();
      expect(find.text('1.0x'), findsOneWidget);

      controller.dispose();
    },
  );

  test(
    'BaroGpsAltitudeFuser anchors ±0.1m barometer to GPS and rejects vertical GPS spikes',
    () {
      final fuser = BaroGpsAltitudeFuser();

      // First barometer sample at 0.0 m relative, GPS anchor at 2200.0 m.
      fuser.updateBarometer(
        const BarometerSample(unixS: 1, relativeAltM: 0.0, pressureKpa: 78.0),
      );
      expect(fuser.fuseGpsAltitude(2200.0), closeTo(2200.0, 1e-6));

      // Skier descends 15.4 m on barometer while GPS suffers a +12 m vertical spike.
      fuser.updateBarometer(
        const BarometerSample(
            unixS: 2, relativeAltM: -15.4, pressureKpa: 78.15),
      );
      final fused = fuser.fuseGpsAltitude(2184.6 + 12.0);
      // With alpha=0.02, a +12 m GPS spike only moves altitude by 0.24 m!
      expect(fused, closeTo(2184.6 + 0.24, 0.05));
    },
  );

  test(
    'AudioCoach emits strictly concise numeric cues in realtime and at end-of-run',
    () async {
      // 1. Verify concise numbers-only formatting.
      expect(
        TelemetrySpeechFormatter.formatTurnCue(
          focus: AudioCoachFocus.edgeAngle,
          peakEdgeDeg: 48.6,
          carvingPct: 83.2,
        ),
        '49 degrés',
      );
      expect(
        TelemetrySpeechFormatter.formatTurnCue(
          focus: AudioCoachFocus.carving,
          peakEdgeDeg: 48.6,
          carvingPct: 83.2,
        ),
        'Carving 83 pour cent',
      );
      expect(
        TelemetrySpeechFormatter.formatEndOfRunCue(
          slopeScore: 84.2,
          meanEdgeDeg: 51.1,
          carvingPct: 78.4,
          maxSpeedKmh: 62.3,
          dropM: 420.0,
        ),
        'Score 84. Carre 51 degrés. Carving 78 pour cent. 62 kilomètres heure. Moins 420 mètres',
      );

      // 2. Verify LiveRunTelemetryTracker emits realtime turn cue on synthetic turns.
      final tracker = LiveRunTelemetryTracker();
      final realtimeCues = <String>[];
      for (var i = 0; i < 600; i++) {
        final t = i / 100.0;
        final angleRad =
            (45.0 * math.pi / 180.0) * math.sin(2.0 * math.pi * 0.4 * t);
        final acc = Vec3(0.0, math.sin(angleRad), math.cos(angleRad));
        final cue = tracker.addSample(
          timeS: t,
          accelG: acc,
          gyroDps: const Vec3(40.0, 0.0, 0.0),
          vibRmsMg: 85,
          mode: AudioCoachMode.realtime,
          focus: AudioCoachFocus.edgeAngle,
        );
        if (cue != null) {
          realtimeCues.add(cue);
        }
      }
      expect(realtimeCues, isNotEmpty);
      expect(realtimeCues.first, endsWith('degrés'));

      // 3. Verify SlopeController.testAudioCoachCue invokes audio service with duckMusic.
      final fakeAudio = _FakeAudioCoachService();
      final fakeDev = _FakeDeviceHandle(id: 'AA:BB:CC:03', name: 'SLOPE-R');
      final controller = SlopeController(
        bleTransport: _FakeBleTransport(fakeDev),
        storage: SessionStorageService(overrideDirectory: tempDir),
        locationService: _FakeLocationService(),
        fileShareService: FileShareService(),
        audioCoach: fakeAudio,
      );
      await controller.initialize();
      await controller.testAudioCoachCue();
      expect(fakeAudio.spokenCues.length, 1);
      expect(fakeAudio.lastDuckMusic, isTrue);
      expect(controller.lastAudioCue, fakeAudio.spokenCues.first);
      controller.dispose();
    },
  );

  test(
    'BLE-only OTA streams firmware.bin with packet-loss resync, SHA-256 and reboot completion',
    () async {
      final fakeDev = _FakeDeviceHandle(id: 'AA:BB:CC:04', name: 'SLOPE-R')
        ..dropOtaOffsetOnce =
            240; // Drop 2nd chunk of 1st window to test resync

      final controller = SlopeController(
        bleTransport: _FakeBleTransport(fakeDev),
        storage: SessionStorageService(overrideDirectory: tempDir),
        locationService: _FakeLocationService(),
        fileShareService: FileShareService(),
        otaService: BleOtaService(
          windowBytes: 960,
          chunkDelay: Duration.zero,
        ),
      );
      await controller.initialize();
      await controller.toggleSensorConnection(BootSide.right);
      expect(controller.sensorFor(BootSide.right)?.supportsBleOta, isTrue);

      // 1. Reject non-ESP32 binary magic byte before touching BLE
      final badRes = await controller.startFirmwareOta(
        side: BootSide.right,
        firmwareBytes: Uint8List.fromList([0x00, 0x01, 0x02, 0x03]),
        fileName: 'not_esp32.bin',
      );
      expect(badRes?.stage, OtaStage.failed);
      expect(fakeDev.lastFlashedFirmware, isNull);

      // 2. Valid ESP32-C3 image (magic 0xE9, 5000 bytes spanning 6 windows)
      final firmware = Uint8List(5000);
      firmware[0] = BleOtaService.esp32ImageMagic;
      for (var i = 1; i < firmware.length; i++) {
        firmware[i] = (i * 31 + 7) & 0xFF;
      }

      final okRes = await controller.startFirmwareOta(
        side: BootSide.right,
        firmwareBytes: firmware,
        fileName: 'slope_esp32c3_v0.5.0.bin',
      );
      expect(okRes?.stage, OtaStage.rebooting);
      expect(okRes?.retries, greaterThanOrEqualTo(1));
      expect(fakeDev.lastFlashedFirmware, firmware);

      // 3. Sensor disconnects to reboot -> OTA card transitions to completed
      fakeDev.connectionCtrl.add(false);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(controller.otaProgress?.stage, OtaStage.completed);

      controller.dispose();
    },
  );

  test(
    'GitHub Releases discovery parses manifest and downloads firmware for BLE OTA',
    () async {
      final firmware = Uint8List(4200);
      firmware[0] = BleOtaService.esp32ImageMagic;
      for (var i = 1; i < firmware.length; i++) {
        firmware[i] = (i * 19 + 5) & 0xFF;
      }
      final shaHex = computeSha256(firmware)
          .map((b) => b.toRadixString(16).padLeft(2, '0'))
          .join();

      // 1. Parse GitHub Releases API JSON (skips draft & non-firmware releases)
      final parsed = FirmwareReleaseInfo.selectFromGitHubReleases([
        {
          'tag_name': 'fw-v9.9.9',
          'draft': true,
          'assets': [
            {
              'name': 'slope-esp32c3-v9.9.9.bin',
              'browser_download_url': 'https://example.invalid/draft.bin',
            },
          ],
        },
        {
          'tag_name': 'mobile-v0.5.0',
          'draft': false,
          'assets': [
            {
              'name': 'slope-android.apk',
              'browser_download_url': 'https://example.invalid/app.apk',
            },
          ],
        },
        {
          'tag_name': 'fw-v0.6.0',
          'draft': false,
          'prerelease': false,
          'body': 'Fallback body notes',
          'published_at': '2026-12-09T15:00:00Z',
          'assets': [
            {
              'name': 'slope-esp32c3-v0.6.0.bin',
              'size': firmware.length,
              'browser_download_url': 'https://example.invalid/fw.bin',
            },
            {
              'name': 'firmware-manifest.json',
              'browser_download_url': 'https://example.invalid/manifest.json',
            },
          ],
        },
      ]);
      expect(parsed, isNotNull);
      expect(parsed!.manifestUrl, 'https://example.invalid/manifest.json');
      final release = parsed.release.withManifest({
        'version': '0.6.0',
        'major': 0,
        'minor': 6,
        'patch': 0,
        'size_bytes': firmware.length,
        'sha256': shaHex,
        'notes': 'Amélioration filtre BMP390',
      });
      expect(release.displayVersion, 'v0.6.0');
      expect(release.expectedSha256, shaHex);
      expect(release.releaseNotes, 'Amélioration filtre BMP390');

      // 2. End-to-end checkLatestFirmwareRelease -> downloadAndInstallReleaseOta
      final fakeDev = _FakeDeviceHandle(id: 'AA:BB:CC:05', name: 'SLOPE-R');
      final controller = SlopeController(
        bleTransport: _FakeBleTransport(fakeDev),
        storage: SessionStorageService(overrideDirectory: tempDir),
        locationService: _FakeLocationService(),
        fileShareService: FileShareService(),
        otaService: BleOtaService(windowBytes: 960, chunkDelay: Duration.zero),
        firmwareReleaseClient: _FakeFirmwareReleaseClient(
          release: release,
          firmwareBytes: firmware,
        ),
      );
      await controller.initialize();
      await controller.toggleSensorConnection(BootSide.right);
      expect(
        release.isNewerThan(controller.sensorFor(BootSide.right)?.status),
        isTrue,
      );

      final found = await controller.checkLatestFirmwareRelease();
      expect(found?.version, '0.6.0');

      final res = await controller.downloadAndInstallReleaseOta(
        side: BootSide.right,
      );
      expect(res?.stage, OtaStage.rebooting);
      expect(fakeDev.lastFlashedFirmware, firmware);
      controller.dispose();
    },
  );

  test(
    'Profile avoids SS initials, supports gear edit/delete, sport selector and live session map telemetry',
    () async {
      // 1. Default profile & legacy "Skieur Slope" never produce "SS" initials.
      expect(const UserProfile().initials, 'SA');
      expect(const UserProfile(displayName: 'Skieur Slope').initials, 'SL');
      expect(
        UserProfile.fromJson({'displayName': 'Skieur Slope'}).initials,
        'SA',
      );

      final fakeDev = _FakeDeviceHandle(id: 'AA:BB:CC:06', name: 'SLOPE-R');
      final controller = SlopeController(
        bleTransport: _FakeBleTransport(fakeDev),
        storage: SessionStorageService(overrideDirectory: tempDir),
        locationService: _FakeLocationService(),
        fileShareService: FileShareService(),
      );
      await controller.initialize();
      await controller.toggleSensorConnection(BootSide.right);

      // 2. Gear edit and full delete (including last remaining gear item).
      final initialGear = controller.userProfile.gear.first;
      await controller.updateSkiGear(
        SkiGear(
          id: initialGear.id,
          name: 'Black Crows Mirus Cor',
          category: 'All-Mountain',
          lengthCm: 178,
          radiusM: 13.0,
          bootModel: 'Tecnica Mach1 130',
        ),
      );
      expect(controller.userProfile.gear.first.name, 'Black Crows Mirus Cor');
      await controller.removeSkiGear(initialGear.id);
      expect(controller.userProfile.gear, isEmpty);
      expect(controller.userProfile.defaultGearId, isNull);

      // 3. Selecting Touring disables auto-pause on connected sensors; Alpine re-enables it.
      await controller.setSelectedDiscipline(SkiDiscipline.touring);
      expect(controller.selectedDiscipline, SkiDiscipline.touring);
      expect(controller.settings.autoPauseSensors, isFalse);
      expect(fakeDev.writtenOpcodes.last, ConfigOpcode.setAutoPauseOff.byte);

      await controller.setSelectedDiscipline(SkiDiscipline.alpine);
      expect(controller.settings.autoPauseSensors, isTrue);
      expect(fakeDev.writtenOpcodes.last, ConfigOpcode.setAutoPauseOn.byte);

      // 4. Starting a session populates live GPS fixes, speed, altitude, drop & distance.
      await controller.startRecordingSession();
      expect(controller.liveGpsFixes.length, 2);
      expect(controller.liveSpeedKmh, closeTo(14.5 * 3.6, 0.1));
      expect(controller.liveAltitudeM, closeTo(2238.0, 0.1));
      expect(controller.liveVerticalDropM, closeTo(12.0, 0.1));
      expect(controller.liveDistanceKm, greaterThan(0.05));

      await controller.stopRecordingSession();
      expect(controller.activeSession?.discipline, SkiDiscipline.alpine);
      controller.dispose();
    },
  );

  testWidgets(
    'Compact iPhone bottom sheets rise high enough so last action button is reachable',
    (tester) async {
      // Simulate compact iPhone SE viewport (375x667) with Face-ID style bottom safe area.
      tester.view.physicalSize = const Size(375 * 2, 667 * 2);
      tester.view.devicePixelRatio = 2.0;
      tester.view.viewPadding = const FakeViewPadding(
        top: 47 * 2,
        bottom: 34 * 2,
      );
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewPadding);

      final fakeAudio = _FakeAudioCoachService();
      final fakeDev = _FakeDeviceHandle(id: 'AA:BB:CC:07', name: 'SLOPE-R');
      final controller = SlopeController(
        bleTransport: _FakeBleTransport(fakeDev),
        storage: SessionStorageService(overrideDirectory: tempDir),
        locationService: _FakeLocationService(),
        fileShareService: FileShareService(),
        audioCoach: fakeAudio,
      );

      await tester.pumpWidget(SlopeApp(controller: controller));
      await tester.pumpAndSettle();

      // Open Profil -> Coaching Audio and tap the bottom-most test button.
      await tester.tap(find.text('Profil'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Coaching Audio'));
      await tester.pumpAndSettle();

      final testBtn = find.text('Tester l\'annonce (valeurs)');
      await tester.ensureVisible(testBtn);
      await tester.pumpAndSettle();
      await tester.tap(testBtn);
      await tester.pumpAndSettle();
      expect(fakeAudio.spokenCues.length, 1);

      // Dismiss sheet, switch to Skier -> verify 6 custom sport icons & open Réglages.
      Navigator.of(tester.element(testBtn)).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Skier').last);
      await tester.pumpAndSettle();

      // All 6 snow sports must render cleanly in the 3x2 grid on compact iPhone.
      for (final d in SkiDiscipline.values) {
        expect(find.text(d.shortLabel), findsOneWidget);
      }
      expect(SkiDiscipline.values.length, 6);
      expect(SkiDiscipline.fromId('cross_country'),
          SkiDiscipline.crossCountryClassic);
      expect(SkiDiscipline.freestyle.prefersAutoPause, isTrue);
      expect(SkiDiscipline.touring.prefersAutoPause, isFalse);
      expect(SkiDiscipline.crossCountryClassic.prefersAutoPause, isFalse);
      expect(SkiDiscipline.crossCountrySkate.prefersAutoPause, isFalse);

      await tester.tap(find.text('Skating'));
      await tester.pumpAndSettle();
      expect(controller.selectedDiscipline, SkiDiscipline.crossCountrySkate);

      await tester.tap(find.text('Réglages'));
      await tester.pumpAndSettle();

      final lastToggle = find.text('Calque pistes & remontées OpenSnowMap');
      await tester.ensureVisible(lastToggle);
      await tester.pumpAndSettle();
      expect(lastToggle, findsOneWidget);

      controller.dispose();
    },
  );
}

class _FakeFirmwareReleaseClient implements FirmwareReleaseClient {
  _FakeFirmwareReleaseClient({
    required this.release,
    required this.firmwareBytes,
  });

  final FirmwareReleaseInfo release;
  final Uint8List firmwareBytes;

  @override
  Future<FirmwareReleaseInfo?> fetchLatestEsp32Release({
    String repoSlug = FirmwareReleaseClient.defaultRepoSlug,
  }) async =>
      release;

  @override
  Future<Uint8List> downloadFirmware(FirmwareReleaseInfo release) async =>
      firmwareBytes;
}
