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
import 'package:slope_mobile/services/ble_transport.dart';
import 'package:slope_mobile/services/file_share_service.dart';
import 'package:slope_mobile/services/location_service.dart';
import 'package:slope_mobile/services/session_storage.dart';
import 'package:slope_mobile/services/slope_controller.dart';

class _FakeDeviceHandle implements SlopeBleDeviceHandle {
  _FakeDeviceHandle({required this.id, required this.name});

  @override
  final String id;

  @override
  final String name;

  final connectionCtrl = StreamController<bool>.broadcast();
  final statusCtrl = StreamController<Uint8List>.broadcast();
  final liveCtrl = StreamController<Uint8List>.broadcast();
  final syncCtrl = StreamController<Uint8List>.broadcast();
  final dumpCtrl = StreamController<Uint8List>.broadcast();

  final List<int> writtenOpcodes = [];
  Uint8List flashBlocksToDump = Uint8List(0);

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
  Future<Uint8List> readStatus() async {
    final b = Uint8List(16);
    final bd = ByteData.sublistView(b);
    bd.setUint8(0, 0);
    bd.setUint8(1, 3);
    bd.setUint8(2, 1);
    bd.setUint8(3, SlopeProtocol.flagBootRight);
    bd.setUint16(4, 4050, Endian.little);
    bd.setInt16(6, -500, Endian.little);
    bd.setUint32(8, flashBlocksToDump.length ~/ 256, Endian.little);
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
  Future<void> disconnect() async {
    connectionCtrl.add(false);
    await connectionCtrl.close();
    await statusCtrl.close();
    await liveCtrl.close();
    await syncCtrl.close();
    await dumpCtrl.close();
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

  @override
  bool get isRecording => _recording;

  @override
  int get pointCount => _recording ? 12 : 0;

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
  }) async {
    _recording = true;
    _baroActive = useBarometer;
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
}
