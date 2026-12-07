import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:slope_mobile/core/dsp/simulator.dart';
import 'package:slope_mobile/core/formats/gps_formats.dart';
import 'package:slope_mobile/core/protocol/slope_protocol.dart';
import 'package:slope_mobile/main.dart';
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

  @override
  bool get isRecording => _recording;

  @override
  int get pointCount => _recording ? 12 : 0;

  @override
  Future<bool> startRecording() async {
    _recording = true;
    return true;
  }

  @override
  Future<GpsTrack?> stopRecording() async {
    _recording = false;
    return simulateSkiRun(durationSkiS: 6.0, staticStartS: 1.0).gps1Hz;
  }

  @override
  Future<void> dispose() async {}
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
      'SlopeController handles BLE connect, live telemetry, Start/Stop, and FlashDump',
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

    // Start & Stop session (saves phone GPS .fit automatically).
    await controller.startRecordingSession();
    expect(fakeDev.writtenOpcodes, contains(ConfigOpcode.startRecording.byte));
    await controller.stopRecordingSession();
    expect(fakeDev.writtenOpcodes, contains(ConfigOpcode.stopRecording.byte));
    expect(controller.watchFiles, isNotEmpty);

    // FlashDump saves .slp and triggers offline analysis report.
    await controller.runFlashDumpBle();
    expect(controller.slpFiles, isNotEmpty);
    expect(controller.currentReport, isNotNull);
    expect(controller.selectedTabIndex, 1);

    controller.dispose();
  });

  testWidgets('SlopeApp renders COROS 3-tab shell and runs 3D simulation',
      (tester) async {
    final fakeDev = _FakeDeviceHandle(id: 'AA:BB:CC:02', name: 'SLOPE-R');
    final controller = SlopeController(
      bleTransport: _FakeBleTransport(fakeDev),
      storage: SessionStorageService(overrideDirectory: tempDir),
      locationService: _FakeLocationService(),
      fileShareService: FileShareService(),
    );

    await tester.pumpWidget(SlopeApp(controller: controller));
    await tester.pumpAndSettle();

    expect(find.text('SLOPE'), findsOneWidget);
    expect(find.text('Capteurs'), findsOneWidget);
    expect(find.text('Analyse'), findsOneWidget);
    expect(find.text('Sessions'), findsOneWidget);
    expect(find.text('Connecter SLOPE-R'), findsOneWidget);

    // Switch to Sessions tab and verify Fusion + Simulation cards.
    await tester.tap(find.text('Sessions'));
    await tester.pumpAndSettle();
    expect(
      find.text('Fusionner Capteur (.slp) + Montre (.fit/.gpx)'),
      findsOneWidget,
    );

    await tester.runAsync(() => controller.runSimulation('carving'));
    await tester.pumpAndSettle();

    expect(controller.selectedTabIndex, 1);
    expect(find.text('Score Slope'), findsOneWidget);
    expect(find.text('Coach Slope · Conseils Techniques'), findsOneWidget);

    controller.dispose();
  });

  test(
      'SlopeController auto-opens pending .fit file imported via iOS Share Sheet',
      () async {
    final storage = SessionStorageService(overrideDirectory: tempDir);
    final sim = simulateSkiRun(durationSkiS: 6.0, staticStartS: 1.0);
    final fitBytes = exportFitBytes(sim.gps1Hz);
    await storage.saveFile('coros_run.fit', fitBytes);
    final rootDir = await storage.getRootDirectory();
    await File('${rootDir.path}/.pending_import')
        .writeAsString('coros_run.fit');

    final fakeDev = _FakeDeviceHandle(id: 'AA:BB:CC:03', name: 'SLOPE-R');
    final controller = SlopeController(
      bleTransport: _FakeBleTransport(fakeDev),
      storage: storage,
      locationService: _FakeLocationService(),
      fileShareService: FileShareService(),
    );

    await controller.initialize();
    expect(controller.currentReport, isNotNull);
    expect(controller.currentReport!.title, 'coros_run.fit');
    expect(controller.selectedTabIndex, 1);

    controller.dispose();
  });
}
