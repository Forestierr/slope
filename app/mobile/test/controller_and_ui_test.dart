import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slope_mobile/core/dsp/analysis_engine.dart';
import 'package:slope_mobile/core/dsp/metrics.dart';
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
import 'package:slope_mobile/theme/coros_theme.dart';
import 'package:slope_mobile/ui/screens/run_detail_screen.dart';
import 'package:slope_mobile/ui/screens/session_detail_screen.dart';
import 'package:slope_mobile/ui/widgets/coros_charts.dart';
import 'package:slope_mobile/ui/widgets/discipline_detail_cards.dart';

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
  _FakeBleTransport(
    this.device, {
    this.leftDevice,
    this.reconnectFactory,
  });

  final _FakeDeviceHandle device;
  final _FakeDeviceHandle? leftDevice;
  final Future<SlopeBleDeviceHandle?> Function(String deviceId, BootSide side)?
      reconnectFactory;
  int reconnectCalls = 0;

  @override
  bool get isSupported => true;

  @override
  Future<SlopeBleDeviceHandle?> scanAndConnect({
    required BootSide preferredSide,
    Set<String> excludeDeviceIds = const {},
    Duration timeout = const Duration(seconds: 10),
    void Function(String message)? onLog,
  }) async {
    final candidate = (preferredSide == BootSide.left && leftDevice != null)
        ? leftDevice!
        : device;
    if (excludeDeviceIds.contains(candidate.id)) {
      return null;
    }
    return candidate;
  }

  @override
  Future<SlopeBleDeviceHandle?> reconnectById({
    required String deviceId,
    required BootSide preferredSide,
    Set<String> excludeDeviceIds = const {},
    Duration timeout = const Duration(seconds: 6),
    void Function(String message)? onLog,
  }) async {
    reconnectCalls++;
    if (reconnectFactory != null) {
      return reconnectFactory!(deviceId, preferredSide);
    }
    return scanAndConnect(
      preferredSide: preferredSide,
      excludeDeviceIds: excludeDeviceIds,
      timeout: timeout,
      onLog: onLog,
    );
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

      // Switch to Technique tab, scroll to first interactive chart card and tap to open FullscreenChartScreen.
      await tester.tap(find.text('Technique'));
      await tester.pumpAndSettle();
      final techScrollable = find
          .descendant(
            of: find.byType(ListView).last,
            matching: find.byType(Scrollable),
          )
          .first;
      final chartFinder = find.text('Angle de Carre 3D (°)');
      await tester.scrollUntilVisible(
        chartFinder,
        250,
        scrollable: techScrollable,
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

  test(
    'Phase 1: Customizable HUD layout persists per sport and resets cleanly',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('slope_hud_test_');
      addTearDown(() => tempDir.delete(recursive: true));

      final storage = SessionStorageService(overrideDirectory: tempDir);
      final controller = SlopeController(
        bleTransport:
            _FakeBleTransport(_FakeDeviceHandle(id: 'R1', name: 'SLOPE-R')),
        storage: storage,
        locationService: _FakeLocationService(),
        fileShareService: FileShareService(),
      );
      await controller.initialize();

      // Default alpine layout
      expect(
        controller.activeHudLayout.heroSlots,
        [LiveMetricId.carvingQuality, LiveMetricId.maxEdgeAngle],
      );

      // Customize Hero slot 0 and Grid slot 5 for alpine
      final custom = controller.activeHudLayout
          .copyWithHeroSlot(0, LiveMetricId.symmetryLR)
          .copyWithGridSlot(5, LiveMetricId.dualSyncMs);
      await controller.updateHudLayout(SkiDiscipline.alpine, custom);
      expect(
          controller.settings.hasCustomHudLayout(SkiDiscipline.alpine), isTrue);

      // Reload from disk in a fresh controller to verify persistence
      final reloaded = SlopeController(
        bleTransport:
            _FakeBleTransport(_FakeDeviceHandle(id: 'R1', name: 'SLOPE-R')),
        storage: storage,
        locationService: _FakeLocationService(),
        fileShareService: FileShareService(),
      );
      await reloaded.initialize();
      expect(reloaded.activeHudLayout.heroSlots[0], LiveMetricId.symmetryLR);
      expect(reloaded.activeHudLayout.gridSlots[5], LiveMetricId.dualSyncMs);

      // Reset returns to sport defaults
      await reloaded.resetHudLayout(SkiDiscipline.alpine);
      expect(
          reloaded.settings.hasCustomHudLayout(SkiDiscipline.alpine), isFalse);
      expect(
          reloaded.activeHudLayout.heroSlots[0], LiveMetricId.carvingQuality);

      controller.dispose();
      reloaded.dispose();
    },
  );

  test(
    'Phase 1: Disconnect protection blocks accidental tap and auto-reconnect preserves buffers',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('slope_rec_prot_');
      addTearDown(() => tempDir.delete(recursive: true));

      final dev1 = _FakeDeviceHandle(id: 'DEV-R', name: 'SLOPE-R');
      final dev2 = _FakeDeviceHandle(id: 'DEV-R', name: 'SLOPE-R');
      final transport = _FakeBleTransport(
        dev1,
        reconnectFactory: (_, __) async => dev2,
      );
      final controller = SlopeController(
        bleTransport: transport,
        storage: SessionStorageService(overrideDirectory: tempDir),
        locationService: _FakeLocationService(),
        fileShareService: FileShareService(),
        reconnectBaseDelay: const Duration(milliseconds: 25),
      );
      await controller.initialize();
      // Keep audio coach OFF to also prove liveMetrics still updates!
      await controller.updateSettings(
        controller.settings.copyWith(audioCoachMode: AudioCoachMode.off),
      );

      expect(await controller.toggleSensorConnection(BootSide.right), isTrue);
      await controller.startRecordingSession();
      expect(controller.anyRecording, isTrue);

      // 1. Accidental disconnect attempt during recording MUST be blocked.
      expect(await controller.toggleSensorConnection(BootSide.right), isFalse);
      expect(controller.sensorFor(BootSide.right), isNotNull);

      // Emit 10 samples BEFORE unexpected BLE disconnect (including a turn-like load).
      dev1.liveCtrl.add(
        _encodeTestLivePacket(
          seq: 1,
          t0Us: 1000000,
          ayG: 0.9,
          azG: 1.4,
          vibMg: 75,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(controller.liveMetrics.vibMg, 75);

      // 2. Simulate unexpected BLE drop during recording.
      dev1.connectionCtrl.add(false);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(controller.hadDisconnectDuringRecording, isTrue);
      expect(controller.needsFlashRecovery, isTrue);
      expect(controller.isSensorReconnecting(BootSide.right), isTrue);

      // 3. Wait for fast auto-reconnect -> dev2 attaches automatically.
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(transport.reconnectCalls, greaterThanOrEqualTo(1));
      expect(controller.sensorFor(BootSide.right), isNotNull);
      expect(controller.isSensorReconnecting(BootSide.right), isFalse);
      expect(controller.reconnectSuccessCount, 1);

      // Emit 10 more samples AFTER reconnect -> total 20 samples (>= 16 block minimum).
      dev2.liveCtrl.add(
        _encodeTestLivePacket(
          seq: 2,
          t0Us: 2000000,
          ayG: -0.9,
          azG: 1.4,
          vibMg: 85,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));

      // 4. Stop recording -> detached buffer must persist ALL 20 samples into .slp!
      await controller.stopRecordingSession();
      expect(controller.anyRecording, isFalse);
      expect(controller.slpFiles, isNotEmpty);

      // 5. Explicit forceDisconnect works even if recording again.
      await controller.startRecordingSession();
      expect(
        await controller.toggleSensorConnection(
          BootSide.right,
          forceDisconnect: true,
        ),
        isTrue,
      );
      expect(controller.sensorFor(BootSide.right), isNull);
      await controller.stopRecordingSession();

      controller.dispose();
    },
  );

  test(
    'Phase 1: Dual-sensor SLOPE-R + SLOPE-L sync < 5 ms and 3-shock check',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('slope_dual_sync_');
      addTearDown(() => tempDir.delete(recursive: true));

      final devR = _FakeDeviceHandle(id: 'DEV-R', name: 'SLOPE-R');
      final devL = _FakeDeviceHandle(id: 'DEV-L', name: 'SLOPE-L');
      final controller = SlopeController(
        bleTransport: _FakeBleTransport(devR, leftDevice: devL),
        storage: SessionStorageService(overrideDirectory: tempDir),
        locationService: _FakeLocationService(),
        fileShareService: FileShareService(),
      );
      await controller.initialize();

      expect(await controller.toggleSensorConnection(BootSide.right), isTrue);
      expect(await controller.toggleSensorConnection(BootSide.left), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(controller.dualSensorsConnected, isTrue);
      expect(controller.dualSyncResidualMs, isNotNull);
      expect(controller.dualSyncResidualMs!, lessThan(5.0));
      expect(controller.dualSyncQuality, DualSyncQuality.good);

      // Run guided 3-shock pre-run check.
      controller.startShockSyncCheck();
      expect(controller.isShockSyncCapturing, isTrue);

      for (var k = 0; k < 3; k++) {
        final tUs = 1000000 + k * 600000;
        devR.liveCtrl.add(
          _encodeTestLivePacket(seq: k + 1, t0Us: tUs, count: 4, azG: 8.5),
        );
        // Left delayed by +1.5 ms (< 5 ms target).
        devL.liveCtrl.add(
          _encodeTestLivePacket(
            seq: k + 1,
            t0Us: tUs + 1500,
            count: 4,
            azG: 8.5,
          ),
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final verdict = controller.finishShockSyncCheck();
      expect(verdict, isNotNull);
      expect(verdict!.matchedShocks, 3);
      expect(verdict.passedTarget5ms, isTrue);
      expect(controller.lastShockSyncResult, isNotNull);

      controller.dispose();
    },
  );

  testWidgets(
    'Phase 2: Live cockpit adapts per sport, customizes HUD, locks screen, and requires hold-to-stop',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final tempDir = Directory.systemTemp.createTempSync('slope_p2_ui_');
      addTearDown(() => tempDir.deleteSync(recursive: true));

      final devR = _FakeDeviceHandle(id: 'DEV-R', name: 'SLOPE-R');
      final devL = _FakeDeviceHandle(id: 'DEV-L', name: 'SLOPE-L');
      final controller = SlopeController(
        bleTransport: _FakeBleTransport(devR, leftDevice: devL),
        storage: SessionStorageService(overrideDirectory: tempDir),
        locationService: _FakeLocationService(),
        fileShareService: FileShareService(),
      );

      await tester.pumpWidget(SlopeApp(controller: controller));
      await tester.pumpAndSettle();

      // Switch to Skier tab & connect both sensors to expose the 3-shock test.
      await tester.tap(find.text('Skier').last);
      await tester.pumpAndSettle();

      expect(await controller.toggleSensorConnection(BootSide.right), isTrue);
      expect(await controller.toggleSensorConnection(BootSide.left), isTrue);
      await tester.pump(const Duration(milliseconds: 250));

      // 1. Open guided 3-shock sync sheet from dual-sensor card.
      expect(find.text('Test 3 chocs'), findsOneWidget);
      await tester.tap(find.text('Test 3 chocs'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Validation synchro bi-pieds (< 5 ms)'), findsOneWidget);
      await tester.tap(find.text('Fermer'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      // 2. Customize Hero slot 1 via HUD bottom sheet, then reset.
      await tester.tap(find.text('HUD'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Personnaliser · Ski Piste'), findsOneWidget);

      await tester.tap(find.text('Héros 1'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      final symChip = find.text('Symétrie G/D (%)');
      await tester.ensureVisible(symChip);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(symChip);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(controller.activeHudLayout.heroSlots[0], LiveMetricId.symmetryLR);

      await tester.tap(find.text('Réinitialiser par défaut (Piste)'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        controller.activeHudLayout.heroSlots[0],
        LiveMetricId.carvingQuality,
      );
      await tester.tap(find.text('OK'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      // 3. Start recording -> LiveRecordingCockpit appears with Alpine Hero KPIs.
      await tester.tap(find.text('● Démarrer · Ski Piste'));
      await tester.pump(const Duration(milliseconds: 250));
      expect(controller.anyRecording, isTrue);
      expect(find.text('QUALITÉ CARVING'), findsOneWidget);
      expect(find.text('ANGLE CARRE MAX'), findsOneWidget);

      // Switch to Signal view and back to Télémétrie (no layout overflow).
      await tester.tap(find.text('Signal'));
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('Vibration Neige (50–190 Hz)'), findsOneWidget);
      await tester.tap(find.text('Télémétrie'));
      await tester.pump(const Duration(milliseconds: 150));

      // 4. Short tap on Hold-to-Stop MUST NOT stop recording!
      final stopBtn = find.text('Maintenir 1,5 s pour arrêter');
      await tester.ensureVisible(stopBtn);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(stopBtn);
      await tester.pump(const Duration(milliseconds: 200));
      expect(controller.anyRecording, isTrue);
      expect(
        find.text('Maintiens appuyé 1,5 s pour arrêter'),
        findsOneWidget,
      );
      // Let the 2 s short-tap hint timer expire cleanly.
      await tester.pump(const Duration(seconds: 2));

      // 5. Pocket lock overlay blocks touches until held 1 s.
      await tester.tap(find.text('Verrou'));
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('Écran verrouillé · Mode poche'), findsOneWidget);

      final unlockBtn = find.text('Maintenir 1 s pour déverrouiller');
      final unlockGesture = await tester.startGesture(
        tester.getCenter(unlockBtn),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1150));
      await unlockGesture.up();
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('Écran verrouillé · Mode poche'), findsNothing);

      // 6. Holding Stop for > 1.5 s cleanly stops recording!
      final stopFinder = find.text('Maintenir 1,5 s pour arrêter');
      await tester.ensureVisible(stopFinder);
      await tester.pump(const Duration(milliseconds: 100));
      final stopGesture = await tester.startGesture(
        tester.getCenter(stopFinder),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1650));
      await stopGesture.up();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pump(const Duration(milliseconds: 150));
      expect(controller.anyRecording, isFalse);

      controller.dispose();
    },
  );

  testWidgets(
    'Phase 3: SessionDetailScreen adapts hero KPIs and cards across all 6 disciplines',
    (tester) async {
      tester.view.physicalSize = const Size(390, 1500);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final tempDir = Directory.systemTemp.createTempSync('slope_p3_ui_');
      addTearDown(() => tempDir.deleteSync(recursive: true));

      final storage = SessionStorageService(overrideDirectory: tempDir);
      final sim = simulateSkiRun(durationSkiS: 14.0);
      final slpBytes = encodeSlpBlocks(sim.imu104);
      final fitBytes = exportFitBytes(sim.gps1Hz);
      final session = SkiSession(
        id: 'sess_p3_adaptive',
        title: 'Test Adaptatif',
        createdAtUtc: DateTime.utc(2026, 12, 11, 10),
        sources: const SessionSources(
          slpRightFile: 'p3_R.slp',
          gpsFile: 'p3_track.fit',
        ),
      );
      await tester.runAsync(() async {
        await storage.saveFile('p3_R.slp', slpBytes);
        await storage.saveFile('p3_track.fit', fitBytes);
        await storage.saveSessions([session]);
      });

      final controller = SlopeController(
        bleTransport: _FakeBleTransport(
          _FakeDeviceHandle(id: 'DEV-R', name: 'SLOPE-R'),
        ),
        storage: storage,
        locationService: _FakeLocationService(),
        fileShareService: FileShareService(),
      );

      await tester.pumpWidget(SlopeApp(controller: controller));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 120)),
      );
      await tester.pumpAndSettle();

      // Open the persisted fused session -> runs Isolate analysis once.
      await tester.runAsync(() => controller.openSession(session));
      await tester.pumpAndSettle();

      // 1. Alpine Piste: Score Slope, Sub-scores & Diagnostic Piste visible.
      expect(find.text('Score Slope'), findsOneWidget);
      expect(find.text('Sous-scores Slope'), findsOneWidget);
      expect(find.text('Diagnostic Piste'), findsOneWidget);

      // Helper to switch discipline cleanly and check UI adaptation.
      Future<void> switchDiscipline(SkiDiscipline next) async {
        final cur = controller.activeSession!;
        await tester.runAsync(
          () => controller.updateSessionMetadata(
            cur,
            title: cur.title,
            discipline: next,
            gearId: cur.gearId,
          ),
        );
        await tester.pumpAndSettle();
      }

      // 2. Freeride: masks Alpine carving score/diagnostic, shows Snow & Control card.
      await switchDiscipline(SkiDiscipline.freeride);
      expect(find.text('Synthèse Freeride · Contrôle & Neige'), findsOneWidget);
      expect(find.text('Sous-scores Slope'), findsNothing);
      expect(find.text('Diagnostic Piste'), findsNothing);

      // 3. Freestyle: shows Airtime max + Freestyle Jumps summary card.
      await switchDiscipline(SkiDiscipline.freestyle);
      expect(
        find.text('Synthèse Freestyle · Sauts & Réceptions'),
        findsOneWidget,
      );
      expect(find.text('Airtime max · Freestyle'), findsOneWidget);

      // 4. Rando: shows D+ hero & Rando Ascent card.
      await switchDiscipline(SkiDiscipline.touring);
      expect(
          find.text('Synthèse Rando · Montée & Conversions'), findsOneWidget);
      expect(find.text('Dénivelé positif · Ski de rando'), findsOneWidget);

      // 5. Fond Classique: shows Allure hero & Classic card.
      await switchDiscipline(SkiDiscipline.crossCountryClassic);
      expect(find.text('Synthèse Fond · Classique'), findsOneWidget);
      expect(find.text('Allure moyenne · Fond Classique'), findsOneWidget);

      // 6. Fond Skating: shows Glisse à plat & Skating card.
      await switchDiscipline(SkiDiscipline.crossCountrySkate);
      expect(find.text('Synthèse Fond · Skating'), findsOneWidget);
      expect(find.text('Allure moyenne · Fond Skating'), findsOneWidget);

      controller.dispose();
    },
  );

  testWidgets(
    'SessionDetailScreen renders sport-specific analytics on .slp-only (no GPS) sessions across all 6 disciplines',
    (tester) async {
      tester.view.physicalSize = const Size(393 * 2, 852 * 2);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final storage = SessionStorageService(overrideDirectory: tempDir);
      final sim = simulateSkiRun(mode: 'mixed');
      final slpBytes = encodeSlpBlocks(sim.imu104);
      final session = SkiSession(
        id: 'sess_slp_only_adaptive',
        title: 'slope_R_only_test.slp',
        createdAtUtc: DateTime.utc(2026, 12, 11, 12),
        sources: const SessionSources(slpRightFile: 'slp_only_R.slp'),
      );
      await tester.runAsync(() async {
        await storage.saveFile('slp_only_R.slp', slpBytes);
        await storage.saveSessions([session]);
      });

      final controller = SlopeController(
        bleTransport: _FakeBleTransport(
          _FakeDeviceHandle(id: 'SL-SLP-ONLY', name: 'SLOPE-R'),
        ),
        storage: storage,
        locationService: _FakeLocationService(),
        fileShareService: FileShareService(),
      );

      await tester.pumpWidget(SlopeApp(controller: controller));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 120)),
      );
      await tester.pumpAndSettle();

      await tester.runAsync(() => controller.openSession(session));
      await tester.pumpAndSettle();

      final report = controller.currentReport;
      expect(report, isNotNull);
      expect(report!.kind, AnalysisKind.slp);
      expect(report.disciplineInsights, isNotNull);
      expect(report.disciplineInsights!.nordic!.hasGps, isFalse);
      expect(report.disciplineInsights!.rando!.hasGps, isFalse);

      Future<void> switchDiscipline(SkiDiscipline next) async {
        final cur = controller.activeSession!;
        await tester.runAsync(
          () => controller.updateSessionMetadata(
            cur,
            title: cur.title,
            discipline: next,
            gearId: cur.gearId,
          ),
        );
        await tester.pumpAndSettle();
      }

      // 1. Alpine (.slp-only): shows raw .slp duration & Zone Carving.
      expect(find.text('Durée enregistrée (.slp CRC-16 OK)'), findsOneWidget);
      expect(find.text('Zone Carving'), findsOneWidget);

      // 2. Fond Skating (.slp-only): shows Skating IMU-only Hero + card, NOT Zone Carving!
      await switchDiscipline(SkiDiscipline.crossCountrySkate);
      expect(find.text('Synthèse Fond · Skating'), findsOneWidget);
      expect(find.textContaining('Fond Skating (IMU seul)'), findsOneWidget);
      expect(find.text('Zone Carving'), findsNothing);

      // 3. Fond Classique (.slp-only): shows Classic IMU-only Hero + card.
      await switchDiscipline(SkiDiscipline.crossCountryClassic);
      expect(find.text('Synthèse Fond · Classique'), findsOneWidget);
      expect(
        find.text('Phase de glisse · Fond Classique (IMU seul)'),
        findsOneWidget,
      );

      // 4. Freeride (.slp-only): shows Snow proxy + Freeride card.
      await switchDiscipline(SkiDiscipline.freeride);
      expect(find.text('Synthèse Freeride · Contrôle & Neige'), findsOneWidget);
      expect(find.text('Neige estimée · Contrôle hors-piste'), findsOneWidget);

      // 5. Freestyle (.slp-only): shows Airtime + Freestyle card.
      await switchDiscipline(SkiDiscipline.freestyle);
      expect(
        find.text('Synthèse Freestyle · Sauts & Réceptions'),
        findsOneWidget,
      );
      expect(find.text('Airtime max · Freestyle'), findsOneWidget);

      // 6. Rando (.slp-only without baro): shows IMU-only Rando Hero + card.
      await switchDiscipline(SkiDiscipline.touring);
      expect(
        find.text('Synthèse Rando · Montée & Conversions'),
        findsOneWidget,
      );
      expect(find.textContaining('Ski de rando (IMU seul)'), findsOneWidget);

      controller.dispose();
    },
  );

  test(
    'decodeSlpBytes preserves BMP390 barometric pressure and computes D+ for Rando .slp-only sessions',
    () {
      final sim = simulateSkiRun();
      final n = sim.imu104.length;
      // Simulate a steady climb from 90000 Pa (~988 m) down to 89400 Pa (~1044 m, ~+56 m D+).
      final pressures = List<double>.generate(
        n,
        (i) => 90000.0 - 600.0 * (i / (n - 1)),
      );
      final streamWithBaro = ImuStream(
        tS: sim.imu104.tS,
        accelMps2: sim.imu104.accelMps2,
        gyroRads: sim.imu104.gyroRads,
        vibRmsMps2: sim.imu104.vibRmsMps2,
        pressurePa: pressures,
      );

      final slpBytes = encodeSlpBlocks(streamWithBaro);
      final decoded = decodeSlpBytes(slpBytes);
      expect(decoded.pressurePa, isNotNull);
      expect(decoded.pressurePa!.first, closeTo(90000.0, 0.2));

      final report = AnalysisEngine.buildSlpReport(slpBytes, 'rando_baro.slp');
      final rando = report.disciplineInsights?.rando;
      expect(rando, isNotNull);
      expect(rando!.hasBaro, isTrue);
      expect(rando.hasGps, isFalse);
      expect(rando.elevationGainM, greaterThan(40.0));
      expect(rando.meanVamMph, greaterThan(100.0));

      final pres = resolveDisciplinePresentation(SkiDiscipline.touring, report);
      expect(pres.heroLabel, 'D+ barométrique · Ski de rando');
      expect(
        report.gridItems.any((k) => k.label == 'Pression baro'),
        isTrue,
      );
      expect(
        report.extraSeries.any(
          (s) => s.title.contains('Altitude barométrique capteur'),
        ),
        isTrue,
      );
    },
  );

  test(
    'disabling phone GPS after a GPS session does not attach stale .fit track',
    () async {
      final fakeDev = _FakeDeviceHandle(id: 'AA:BB:CC:99', name: 'SLOPE-R');
      final loc = _FakeLocationService();
      final controller = SlopeController(
        bleTransport: _FakeBleTransport(fakeDev),
        storage: SessionStorageService(overrideDirectory: tempDir),
        locationService: loc,
        fileShareService: FileShareService(),
      );
      await controller.initialize();
      await controller.toggleSensorConnection(BootSide.right);

      // Session 1 with phone GPS ON -> populates location service fixes.
      await controller.setRecordPhoneGps(true);
      await controller.startRecordingSession();
      fakeDev.liveCtrl.add(_encodeTestLivePacket(seq: 1, t0Us: 100000));
      fakeDev.liveCtrl.add(_encodeTestLivePacket(seq: 2, t0Us: 200000));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await controller.stopRecordingSession();
      expect(controller.sessions.first.sources.hasGps, isTrue);

      // Session 2 with phone GPS OFF -> must NOT export stale GPS fixes.
      await controller.setRecordPhoneGps(false);
      await controller.updateSettings(
        controller.settings.copyWith(useIphoneBarometer: false),
      );
      await controller.startRecordingSession();
      expect(loc.isRecording, isFalse);
      fakeDev.liveCtrl.add(_encodeTestLivePacket(seq: 3, t0Us: 300000));
      fakeDev.liveCtrl.add(_encodeTestLivePacket(seq: 4, t0Us: 400000));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await controller.stopRecordingSession();

      expect(controller.sessions.first.sources.hasGps, isFalse);
      expect(controller.sessions.first.sources.hasAnySlp, isTrue);
      expect(controller.currentReport?.kind, AnalysisKind.slp);
      controller.dispose();
    },
  );

  test(
    'Humanized event timestamps, French pluralization, gear spelling, and unified carving tones',
    () {
      // 1. Elapsed & wall-clock formatting replaces raw t=5748.3 s.
      expect(formatElapsedHuman(5748.3), '1h 35m');
      expect(formatElapsedHuman(1257.7), '20m 58s');
      expect(formatElapsedHuman(354.7), '5m 55s');
      expect(formatElapsedHuman(42.2), '42s');
      expect(
        formatEventTimestamp(
          5748.3,
          recordingStartLocal: DateTime(2026, 12, 25, 11, 37),
        ),
        '13:12',
      );

      // 2. Unified carving color thresholds across Frise & Détail.
      expect(carvingToneForIndex(0.95), PillTone.green);
      expect(carvingToneForIndex(0.65), PillTone.green);
      expect(carvingToneForIndex(0.52), PillTone.amber);
      expect(carvingToneForIndex(0.40), PillTone.amber);
      expect(carvingToneForIndex(0.16), PillTone.red);
      expect(carvingToneForIndex(0.0), PillTone.red);

      // 3. Default ski gear spelling & migration of persisted typo.
      expect(const UserProfile().gear.first.name, 'Skis Alpins Principaux');
      expect(
        SkiGear.fromJson({'name': 'Skis Alpin Principaux'}).name,
        'Skis Alpins Principaux',
      );

      // 4. Dynamic pluralization in Coach Slope tips (1 vs 2 falls) & no raw t=.
      const fall1 = FallEvent(
        fallIndex: 1,
        tImpactS: 5748.3,
        impactG: 8.0,
        postStillS: 4.0,
        preVibMg: 120.0,
        causeHint: 'Impact brutal',
      );
      const fall2 = FallEvent(
        fallIndex: 2,
        tImpactS: 6100.0,
        impactG: 7.2,
        postStillS: 3.0,
        preVibMg: 90.0,
        causeHint: 'Faute de carre',
      );
      final tipsOne = generateCoachTips(
        SessionSummary.empty,
        falls: const [fall1],
        recordingStartLocal: DateTime(2026, 12, 25, 11, 37),
      );
      expect(tipsOne.single.title, '1 chute détectée');
      expect(tipsOne.single.detail, contains('13:12'));
      expect(tipsOne.single.detail, isNot(contains('t=')));

      final tipsTwo = generateCoachTips(
        SessionSummary.empty,
        falls: const [fall1, fall2],
      );
      expect(tipsTwo.single.title, '2 chutes détectées');
      expect(tipsTwo.single.detail, contains('1h 35m'));
      expect(tipsTwo.single.detail, isNot(contains('chute(s)')));
    },
  );

  testWidgets(
    'SessionDetailScreen renders aligned Frise, Coach Slope, Jumps/Falls, and filterable Turns without overflow',
    (tester) async {
      // Narrow iPhone SE width + Face-ID bottom inset to verify edge-to-edge scrolling & grid fit.
      tester.view.physicalSize = const Size(375 * 2, 812 * 2);
      tester.view.devicePixelRatio = 2.0;
      tester.view.viewPadding = const FakeViewPadding(
        top: 47 * 2,
        bottom: 34 * 2,
      );
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewPadding);

      final fakeDev = _FakeDeviceHandle(id: 'AA:BB:CC:55', name: 'SLOPE-R');
      final controller = SlopeController(
        bleTransport: _FakeBleTransport(fakeDev),
        storage: SessionStorageService(overrideDirectory: tempDir),
        locationService: _FakeLocationService(),
        fileShareService: FileShareService(),
      );

      await tester.pumpWidget(SlopeApp(controller: controller));
      await tester.pumpAndSettle();

      // Run mixed simulation so turns include both carved and skidded turns.
      await tester.runAsync(() => controller.runSimulation('mixed'));
      await tester.pumpAndSettle();

      // Switch to Technique tab to inspect Frise des Virages + Filterable Turn Table.
      await tester.tap(find.text('Technique'));
      await tester.pumpAndSettle();

      final scrollable = find
          .descendant(
            of: find.byType(ListView).last,
            matching: find.byType(Scrollable),
          )
          .first;

      // 1. Frise des Virages shows unified legend & visual chart header.
      final friseTitle = find.text('Frise des Virages');
      expect(friseTitle, findsOneWidget);
      expect(find.text('Pur ≥ 65%'), findsOneWidget);
      expect(find.text('Mixte 40–64%'), findsOneWidget);
      expect(find.text('Dérapé < 40%'), findsOneWidget);

      // 2. Unified turns table has explicit non-wrapping column headers and no "Taper = zoom".
      final detailHeader = find.text('CARVING');
      await tester.scrollUntilVisible(
        detailHeader,
        200,
        scrollable: scrollable,
      );
      await tester.pumpAndSettle();
      expect(find.text('VIRAGE'), findsOneWidget);
      expect(find.text('CARVING'), findsOneWidget);
      expect(find.text('CARRE'), findsOneWidget);
      expect(find.textContaining('Taper = zoom'), findsNothing);

      // 3. Interactive filter chip narrows the turn list cleanly.
      final totalTurns = controller.currentReport!.turns.length;
      final carveFilter = find.text('Carving ≥ 65%');
      await tester.ensureVisible(carveFilter);
      await tester.pumpAndSettle();
      await tester.tap(carveFilter);
      await tester.pumpAndSettle();
      expect(find.textContaining(' / $totalTurns'), findsOneWidget);

      // Reset to all turns cleanly.
      final allFilter = find.text('Tous');
      await tester.ensureVisible(allFilter);
      await tester.pumpAndSettle();
      await tester.tap(allFilter);
      await tester.pumpAndSettle();
      expect(find.textContaining(' / $totalTurns'), findsNothing);

      controller.dispose();
    },
  );

  test(
    'Lot 1: AnalysisEngine builds carving-colored geo/ENU tracks and projected turn pins',
    () {
      final report = AnalysisEngine.buildSimulationReport('mixed');
      final geo = report.geoMapData;
      final enu = report.mapData;
      expect(geo, isNotNull);
      expect(enu, isNotNull);
      expect(geo!.hasTechniqueOverlay, isTrue);
      expect(enu!.hasTechniqueOverlay, isTrue);
      expect(geo.runs, isNotEmpty);
      expect(geo.turnPins.length, report.turns.length);

      final firstRun = geo.runs.first;
      expect(firstRun.hasImuData, isTrue);
      expect(firstRun.carvingIndices.length, firstRun.points.length);
      expect(firstRun.edgeAnglesDeg.length, firstRun.points.length);
      expect(firstRun.speedsKmh.length, firstRun.points.length);
      expect(firstRun.turnsCount, greaterThan(0));
      expect(firstRun.slopeScore, isNotNull);
      expect(
        firstRun.carvedFrac + firstRun.mixedFrac + firstRun.skiddedFrac,
        closeTo(1.0, 1e-6),
      );
    },
  );

  testWidgets(
    'Lot 1: SessionDetailScreen 3-tab workflow, map color toggles, and beginner guides render cleanly',
    (tester) async {
      tester.view.physicalSize = const Size(375 * 2, 812 * 2);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final fakeDev = _FakeDeviceHandle(id: 'AA:BB:CC:77', name: 'SLOPE-R');
      final controller = SlopeController(
        bleTransport: _FakeBleTransport(fakeDev),
        storage: SessionStorageService(overrideDirectory: tempDir),
        locationService: _FakeLocationService(),
        fileShareService: FileShareService(),
      );

      await tester.pumpWidget(SlopeApp(controller: controller));
      await tester.pumpAndSettle();

      await tester.runAsync(() => controller.runSimulation('mixed'));
      await tester.pumpAndSettle();

      // 1. Synthèse tab: Segmented control + Carving map legend + embedded Sub-scores + Diagnostic Piste.
      expect(find.text('Synthèse'), findsOneWidget);
      expect(find.text('Technique'), findsOneWidget);
      expect(find.text('Carving'), findsWidgets);
      expect(find.text('Dérapé'), findsOneWidget);
      expect(find.text('Sous-scores Slope'), findsOneWidget);

      // Cycle map color mode from Carving -> Carre on embedded preview.
      await tester.tap(find.text('Carving').last);
      await tester.pumpAndSettle();
      expect(find.text('Carre'), findsOneWidget);

      // Open FullscreenMapScreen and verify color mode selector pills work.
      await tester.tap(find.text('Carte'));
      await tester.pumpAndSettle();
      expect(find.text('Carving'), findsWidgets);
      expect(find.text('Vitesse'), findsOneWidget);
      await tester.tap(find.text('Vitesse'));
      await tester.pumpAndSettle();
      expect(find.text('Vitesse :'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      // 2. Switch to Technique tab and verify beginner reading guides under charts.
      await tester.tap(find.text('Technique'));
      await tester.pumpAndSettle();
      final techScrollable = find
          .descendant(
            of: find.byType(ListView).last,
            matching: find.byType(Scrollable),
          )
          .first;
      final chartFinder = find.text('Angle de Carre 3D (°)');
      await tester.scrollUntilVisible(
        chartFinder,
        250,
        scrollable: techScrollable,
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('plus le pic est haut'),
        findsOneWidget,
      );

      controller.dispose();
    },
  );

  test(
    'Failed openSession clears stale previous report instead of displaying old .fit data',
    () async {
      final fakeDev = _FakeDeviceHandle(id: 'AA:BB:CC:66', name: 'SLOPE-R');
      final storage = SessionStorageService(overrideDirectory: tempDir);
      final controller = SlopeController(
        bleTransport: _FakeBleTransport(fakeDev),
        storage: storage,
        locationService: _FakeLocationService(),
        fileShareService: FileShareService(),
      );
      await controller.initialize();

      // 1. Load a valid report first.
      await controller.runSimulation('carving');
      expect(controller.currentReport, isNotNull);

      // 2. Open a broken session whose .slp file is missing/corrupt.
      final broken = SkiSession(
        id: 'sess_broken_oom',
        title: 'Session Corrompue',
        createdAtUtc: DateTime.utc(2026, 12, 25, 12),
        sources: const SessionSources(
          slpRightFile: 'missing.slp',
          gpsFile: 'missing.fit',
        ),
      );
      final res = await controller.openSession(broken);
      expect(res, isNull);
      expect(controller.currentReport, isNull);
      expect(controller.errorBanner, contains('Analyse :'));

      controller.dispose();
    },
  );

  test(
    'Chart nice Y-axis ticks and humanized X-axis timestamps avoid raw math divisions and seconds',
    () {
      // 1. Symmetric edge-angle axis produces clean 40° intervals.
      final (eMin, eMax, eTicks) =
          computeNiceYAxis(-80.0, 80.0, fixedMin: -80.0, fixedMax: 80.0);
      expect(eMin, -80.0);
      expect(eMax, 80.0);
      expect(eTicks, [80.0, 40.0, 0.0, -40.0, -80.0]);

      // 2. Vibration axis 0..4925 rounds cleanly to 5000 / 2500 / 0.
      final (vMin, vMax, vTicks) = computeNiceYAxis(0.0, 4925.0, fixedMin: 0.0);
      expect(vMin, 0.0);
      expect(vMax, 5000.0);
      expect(vTicks, [5000.0, 2500.0, 0.0]);

      // 3. Long sessions format X axis as human duration or wall-clock HH:mm.
      expect(
        formatChartXLabel(0.0, xUnit: 's', visibleSpan: 9381.0),
        '0h',
      );
      expect(
        formatChartXLabel(4690.0, xUnit: 's', visibleSpan: 9381.0),
        '1h18',
      );
      expect(
        formatChartXLabel(9381.0, xUnit: 's', visibleSpan: 9381.0),
        '2h36',
      );
      expect(
        formatChartXLabel(
          4690.0,
          xUnit: 's',
          visibleSpan: 9381.0,
          xOriginLocal: DateTime(2026, 12, 25, 9, 20),
        ),
        '10:38',
      );
    },
  );

  test(
    'Lot 2: AnalysisEngine generates carving-colored Edge Angle, L/R means, Vibration bands, and HD series',
    () {
      final report = AnalysisEngine.buildSimulationReport('mixed');
      final edge = report.chart1;
      final vib = report.chart2;

      // Short simulated run preserves HD resolution (> 400 points instead of 320).
      expect(edge.xs.length, greaterThan(400));
      expect(edge.pointCarvingIndices, isNotNull);
      expect(edge.pointCarvingIndices!.length, edge.xs.length);
      expect(edge.refPositiveMean, isNotNull);
      expect(edge.refPositiveMean!, greaterThan(10.0));
      expect(edge.refNegativeMean, isNotNull);
      expect(edge.refNegativeMean!, lessThan(-10.0));
      expect(edge.refPositiveLabel, contains('D +'));
      expect(edge.refNegativeLabel, contains('G -'));

      // Vibration chart exposes 3 Carving/Mixte/Dérapage threshold bands & robust P95 cap.
      expect(vib.thresholdBands.length, 3);
      expect(vib.thresholdBands[0].label, 'Carving');
      expect(vib.thresholdBands[0].maxY, 100.0);
      expect(vib.thresholdBands[1].label, 'Mixte');
      expect(vib.thresholdBands[1].maxY, 250.0);
      expect(vib.thresholdBands[2].label, 'Dérapage');
      expect(vib.yMax, isNotNull);
      expect(vib.yMax!, greaterThanOrEqualTo(400.0));
    },
  );

  testWidgets(
    'Lot 2: RunDetailScreen renders dedicated HD descent view & opens HD turn zoom without overflow',
    (tester) async {
      tester.view.physicalSize = const Size(375 * 2, 812 * 2);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final report = AnalysisEngine.buildSimulationReport('mixed');
      final fakeRun = report.runs.isNotEmpty
          ? report.runs.first
          : SkiRunSegment(
              runIndex: 1,
              iStart: 0,
              iEnd: 10,
              tStartS: report.timeOriginS,
              durationS: 30.0,
              altStartM: 2100.0,
              altEndM: 1950.0,
              verticalDropM: 150.0,
              distanceM: 520.0,
              avgSpeedKmh: 42.0,
              maxSpeedKmh: 58.0,
              meanSlopeDeg: 22.0,
              p90SlopeDeg: 25.0,
              avgHrBpm: 0.0,
              maxHrBpm: 0.0,
            );
      final geoRun = report.geoMapData?.runs.firstOrNull;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCorosTheme(),
          home: RunDetailScreen(
            run: fakeRun,
            report: report,
            sessionTitle: 'Test Descente HD',
            useOpenSkiMap: false,
            geoRun: geoRun,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Descente #${fakeRun.runIndex}'), findsWidgets);
      expect(find.text('Distance'), findsOneWidget);
      expect(find.text('Dénivelé D-'), findsOneWidget);

      // Scroll to turns list and tap first turn -> opens FullscreenChartScreen cleanly.
      final listScroll = find.byType(Scrollable).first;
      final turnTitle = find.textContaining('Virages de la descente');
      await tester.scrollUntilVisible(turnTitle, 250, scrollable: listScroll);
      await tester.pumpAndSettle();
      expect(turnTitle, findsOneWidget);

      final firstTurn = find.text('#1');
      await tester.scrollUntilVisible(firstTurn, 150, scrollable: listScroll);
      await tester.pumpAndSettle();
      await tester.tap(firstTurn);
      await tester.pumpAndSettle();
      expect(
        find.text('Superposer une 2ᵉ donnée pour comparer :'),
        findsOneWidget,
      );
    },
  );

  test(
    'Lot 3: AverageTurnProfile computes normalized 25-bin L/R curves & track positionAtTime interpolates smoothly',
    () {
      final report = AnalysisEngine.buildSimulationReport('mixed');
      final profile = report.averageTurnProfile;
      expect(profile, isNotNull);
      expect(profile!.hasData, isTrue);
      expect(profile.leftEdgeDeg.length, 25);
      expect(profile.rightEdgeDeg.length, 25);
      expect(profile.leftCount, greaterThan(0));
      expect(profile.rightCount, greaterThan(0));
      expect(profile.leftPeakDeg, greaterThan(15.0));
      expect(profile.rightPeakDeg, greaterThan(15.0));
      expect(profile.entryCarving, inInclusiveRange(0.0, 1.0));
      expect(profile.apexCarving, inInclusiveRange(0.0, 1.0));
      expect(profile.exitCarving, inInclusiveRange(0.0, 1.0));
      expect(profile.insightSummary, isNotEmpty);
      expect(report.turnProfileForRun(null), same(profile));

      // Verify exact midpoint & clamped endpoint interpolation on both tracks.
      const geoTrack = GeoRunTrack(
        index: 1,
        startLat: 45.0,
        startLon: 6.0,
        points: [(45.0, 6.0), (45.01, 6.02)],
        speedsKmh: [30.0, 50.0],
        timesS: [10.0, 20.0],
      );
      final geoMid = geoTrack.positionAtTime(15.0);
      expect(geoMid, isNotNull);
      expect(geoMid!.lat, closeTo(45.005, 1e-6));
      expect(geoMid.lon, closeTo(6.01, 1e-6));
      expect(geoMid.speedKmh, closeTo(40.0, 1e-6));
      expect(geoTrack.positionAtTime(0.0)!.lat, closeTo(45.0, 1e-6));
      expect(geoTrack.positionAtTime(99.0)!.lat, closeTo(45.01, 1e-6));

      const enuTrack = MapRunTrack(
        index: 1,
        start: (0.0, 0.0),
        points: [(0.0, 0.0), (100.0, -200.0)],
        timesS: [10.0, 20.0],
      );
      final enuMid = enuTrack.positionAtTime(12.5);
      expect(enuMid, isNotNull);
      expect(enuMid!.$1, closeTo(25.0, 1e-6));
      expect(enuMid.$2, closeTo(-50.0, 1e-6));
    },
  );

  testWidgets(
    'Lot 3: RunDetailScreen renders Replay controls, live telemetry HUD, and AverageTurnProfileCard without overflow',
    (tester) async {
      tester.view.physicalSize = const Size(375 * 2, 812 * 2);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final sim = AnalysisEngine.buildSimulationReport('mixed');
      const fakeRun = SkiRunSegment(
        runIndex: 1,
        iStart: 0,
        iEnd: 10,
        tStartS: 0.0,
        durationS: 30.0,
        altStartM: 2100.0,
        altEndM: 1950.0,
        verticalDropM: 150.0,
        distanceM: 520.0,
        avgSpeedKmh: 42.0,
        maxSpeedKmh: 58.0,
        meanSlopeDeg: 22.0,
        p90SlopeDeg: 25.0,
        avgHrBpm: 0.0,
        maxHrBpm: 0.0,
      );
      final enuMap = EnuMapData(
        titlePill: 'Test ENU',
        altPill: '2100 m',
        background: const [(0.0, 0.0), (60.0, -140.0)],
        runs: [
          MapRunTrack(
            index: 1,
            start: (0.0, 0.0),
            points: const [(0.0, 0.0), (30.0, -70.0), (60.0, -140.0)],
            carvingIndices: const [0.8, 0.55, 0.3],
            timesS: [0.0, sim.chart1.xs.last * 0.5, sim.chart1.xs.last],
          ),
        ],
      );
      final geoRun = GeoRunTrack(
        index: 1,
        startLat: 45.29,
        startLon: 6.58,
        points: const [(45.29, 6.58), (45.285, 6.582)],
        speedsKmh: const [38.0, 52.0],
        timesS: [0.0, sim.chart1.xs.last],
        turnsCount: sim.turns.length,
        slopeScore: 76.5,
        meanCarvingPct: 68.0,
        meanEdgeDeg: 41.2,
        carvedFrac: 0.60,
        mixedFrac: 0.25,
        skiddedFrac: 0.15,
      );
      final report = AnalysisReport(
        kind: sim.kind,
        title: sim.title,
        subtitle: sim.subtitle,
        heroValue: sim.heroValue,
        heroUnit: sim.heroUnit,
        heroLabel: sim.heroLabel,
        gridItems: sim.gridItems,
        chart1: sim.chart1,
        chart2: sim.chart2,
        extraSeries: sim.extraSeries,
        runSeriesByRunIndex: {1: sim.allSeries},
        averageTurnProfile: sim.averageTurnProfile,
        turns: sim.turns,
        runs: const [fakeRun],
        mapData: enuMap,
        pisteDiagnostic: sim.pisteDiagnostic,
        disciplineInsights: sim.disciplineInsights,
        timeOriginS: sim.timeOriginS,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCorosTheme(),
          home: RunDetailScreen(
            run: fakeRun,
            report: report,
            sessionTitle: 'Test Replay HD',
            useOpenSkiMap: false,
            geoRun: geoRun,
            initialReplayFrac: 0.5,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Replay bar + live telemetry HUD visible at 0.50.
      expect(find.byType(Slider), findsOneWidget);
      expect(find.text('1x'), findsOneWidget);
      expect(find.text('Carre '), findsOneWidget);
      expect(find.text('Vitesse '), findsOneWidget);

      // Toggle playback speed 1x -> 2x.
      await tester.tap(find.text('1x'));
      await tester.pumpAndSettle();
      expect(find.text('2x'), findsOneWidget);

      // Scroll to AverageTurnProfileCard and verify phases.
      final listScroll = find.byType(Scrollable).first;
      final profileTitle = find.text('Profil du Virage Moyen');
      await tester.scrollUntilVisible(
        profileTitle,
        280,
        scrollable: listScroll,
      );
      await tester.pumpAndSettle();
      expect(profileTitle, findsOneWidget);
      expect(find.text('Entrée'), findsOneWidget);
      expect(find.text('Apex'), findsOneWidget);
      expect(find.text('Sortie'), findsOneWidget);
    },
  );

  testWidgets(
    'Lot 3: SessionDetailScreen Technique tab renders AverageTurnProfileCard cleanly on narrow screen',
    (tester) async {
      tester.view.physicalSize = const Size(375 * 2, 812 * 2);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final fakeDev = _FakeDeviceHandle(id: 'AA:BB:CC:09', name: 'SLOPE-R');
      final controller = SlopeController(
        bleTransport: _FakeBleTransport(fakeDev),
        storage: SessionStorageService(overrideDirectory: tempDir),
        locationService: _FakeLocationService(),
        fileShareService: FileShareService(),
      );
      await tester.runAsync(() async {
        await controller.initialize();
        await controller.runSimulation('mixed');
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: buildCorosTheme(),
          home: SessionDetailScreen(controller: controller),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Technique'));
      await tester.pumpAndSettle();

      expect(find.text('Profil du Virage Moyen'), findsOneWidget);
      expect(find.text('Entrée'), findsOneWidget);
      expect(find.text('Apex'), findsOneWidget);
      expect(find.text('Sortie'), findsOneWidget);

      controller.dispose();
    },
  );
}

Uint8List _encodeTestLivePacket({
  required int seq,
  required int t0Us,
  int dtUs = 9615,
  int count = 10,
  int flags = SlopeProtocol.flagBootRight | SlopeProtocol.flagFlashActive,
  double axG = 0.0,
  double ayG = 0.0,
  double azG = 1.0,
  double gxDps = 0.0,
  double gyDps = 0.0,
  double gzDps = 0.0,
  int vibMg = 60,
}) {
  final out = Uint8List(
    SlopeProtocol.liveHeaderSize + count * SlopeProtocol.sampleSize,
  );
  final bd = ByteData.sublistView(out);
  bd.setUint16(0, seq, Endian.little);
  bd.setUint32(2, t0Us, Endian.little);
  bd.setUint16(6, dtUs, Endian.little);
  bd.setUint8(8, count);
  bd.setUint8(9, flags);

  int toRawAcc(double g) =>
      (g / SlopeProtocol.accelFullScaleG * SlopeProtocol.int16MaxScale)
          .round()
          .clamp(-32768, 32767);
  int toRawGyr(double dps) =>
      (dps / SlopeProtocol.gyroFullScaleDps * SlopeProtocol.int16MaxScale)
          .round()
          .clamp(-32768, 32767);

  for (var k = 0; k < count; k++) {
    final off = SlopeProtocol.liveHeaderSize + k * SlopeProtocol.sampleSize;
    bd.setInt16(off + 0, toRawAcc(axG), Endian.little);
    bd.setInt16(off + 2, toRawAcc(ayG), Endian.little);
    bd.setInt16(off + 4, toRawAcc(azG), Endian.little);
    bd.setInt16(off + 6, toRawGyr(gxDps), Endian.little);
    bd.setInt16(off + 8, toRawGyr(gyDps), Endian.little);
    bd.setInt16(off + 10, toRawGyr(gzDps), Endian.little);
    bd.setUint16(off + 12, vibMg, Endian.little);
  }
  return out;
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
