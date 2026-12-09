import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:slope_mobile/core/dsp/simulator.dart';
import 'package:slope_mobile/core/formats/gps_formats.dart';
import 'package:slope_mobile/core/protocol/slope_protocol.dart';

void main() {
  group('Slope BLE & .slp binary protocol', () {
    test(
        'SLP 256-byte roundtrip preserves IMU values and rejects CRC corruption',
        () {
      final sim = simulateSkiRun(durationSkiS: 4.0, staticStartS: 1.0);
      final raw = encodeSlpBlocks(sim.imu104, sessionId: 7);
      expect(raw.length % SlopeProtocol.flashBlockSize, 0);

      final decoded = decodeSlpBytes(raw);
      expect(decoded.length, greaterThan(400));
      expect(decoded.bootSide, BootSide.right);
      expect(decoded.isSimulated, isTrue);

      for (var i = 0; i < decoded.length; i += 25) {
        expect(
          (decoded.accelMps2[i] - sim.imu104.accelMps2[i]).norm,
          lessThan(0.05),
        );
        expect(
          (decoded.gyroRads[i] - sim.imu104.gyroRads[i]).norm,
          lessThan(0.006),
        );
      }

      final corrupted = Uint8List.fromList(raw);
      corrupted[42] ^= 0x04;
      expect(() => decodeSlpBytes(corrupted), throwsFormatException);
    });

    test('LiveData 150-byte packet decodes header, flags, and 10 samples', () {
      final buf = Uint8List(SlopeProtocol.livePacketSize);
      final bd = ByteData.sublistView(buf);
      bd.setUint16(0, 42, Endian.little);
      bd.setUint32(2, 1000000, Endian.little);
      bd.setUint16(6, 9615, Endian.little);
      bd.setUint8(8, 10);
      bd.setUint8(
        9,
        SlopeProtocol.flagBootRight | SlopeProtocol.flagFlashActive,
      );

      // Write sample #9 (last) with az = +1g, gx = +100 dps, vib = 145 mg.
      const off = SlopeProtocol.liveHeaderSize + 9 * SlopeProtocol.sampleSize;
      bd.setInt16(off + 4, (32767 / 16.0).round(), Endian.little);
      bd.setInt16(off + 6, (32767 * 100.0 / 2000.0).round(), Endian.little);
      bd.setUint16(off + 12, 145, Endian.little);

      final pkt = parseLivePacket(buf);
      expect(pkt.seq, 42);
      expect(pkt.t0Us, 1000000);
      expect(pkt.dtUs, 9615);
      expect(pkt.bootSide, BootSide.right);
      expect(pkt.isFlashActive, isTrue);
      expect(pkt.samples.length, 10);
      expect(pkt.samples.last.accelG.z, closeTo(1.0, 0.01));
      expect(pkt.samples.last.gyroDps.x, closeTo(100.0, 0.2));
      expect(pkt.samples.last.vibRmsMg, 145);
    });

    test('Status, Sync, and FlashDump codecs match wire layout', () {
      final stBytes = Uint8List(16);
      final stBd = ByteData.sublistView(stBytes);
      stBd.setUint8(0, 0);
      stBd.setUint8(1, 3);
      stBd.setUint8(2, 1);
      stBd.setUint8(
        3,
        SlopeProtocol.flagBootRight |
            SlopeProtocol.flagFlashActive |
            SlopeProtocol.flagAutoPaused,
      );
      stBd.setUint16(4, 4120, Endian.little);
      stBd.setInt16(6, -850, Endian.little);
      stBd.setUint32(8, 320, Endian.little);
      stBd.setUint32(12, 5120, Endian.little);

      final st = parseStatusPayload(stBytes);
      expect(st.fwVersion, 'v0.3');
      expect(st.bootSide, BootSide.right);
      expect(st.isRecording, isTrue);
      expect(st.isAutoPaused, isTrue);
      expect(st.battMv, 4120);
      expect(st.tempC, closeTo(-8.5, 1e-6));
      expect(st.flashBlocksUsed, 320);

      final syncReq = encodeSyncRequest(123456789);
      expect(syncReq.length, 8);
      final syncResp = Uint8List(16);
      ByteData.sublistView(syncResp).setUint64(0, 123456789, Endian.little);
      ByteData.sublistView(syncResp).setUint64(8, 987654321, Endian.little);
      final frame = parseSyncFrame(syncResp);
      expect(frame.t1PhoneUs, 123456789);
      expect(frame.t2SensorUs, 987654321);

      final dumpReq = encodeDumpRequest(startBlock: 5, blockCount: 20);
      expect(ByteData.sublistView(dumpReq).getUint32(0, Endian.little), 5);
      expect(ByteData.sublistView(dumpReq).getUint32(4, Endian.little), 20);

      final eof = Uint8List(6);
      ByteData.sublistView(
        eof,
      ).setUint32(0, SlopeProtocol.dumpEofBlockIdx, Endian.little);
      eof[4] = 0xFF;
      eof[5] = 0x00;
      expect(parseDumpChunk(eof).isEof, isTrue);
    });

    test('BLE-only OTA frames and SHA-256 match firmware contract', () {
      // Standard NIST SHA-256 vector for "abc"
      final digest = computeSha256(Uint8List.fromList('abc'.codeUnits));
      final hex = digest.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
      expect(
        hex,
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );

      final startFrame = encodeOtaStart(
        totalSize: 987654,
        sha256Digest: digest,
      );
      expect(startFrame.length, SlopeProtocol.otaStartReqSize);
      final sbd = ByteData.sublistView(startFrame);
      expect(sbd.getUint8(0), OtaOpcode.start.byte);
      expect(sbd.getUint32(1, Endian.little), 987654);
      expect(startFrame.sublist(5, 37), digest);
      expect(sbd.getUint16(37, Endian.little), 3840);

      final chunk = encodeOtaDataChunk(
        offset: 480,
        payload: Uint8List.fromList([0xE9, 0x01, 0x02, 0x03]),
      );
      expect(chunk.length, 8);
      expect(ByteData.sublistView(chunk).getUint32(0, Endian.little), 480);
      expect(chunk.sublist(4), [0xE9, 0x01, 0x02, 0x03]);

      final rawAck = Uint8List(8);
      final abd = ByteData.sublistView(rawAck);
      abd.setUint8(0, OtaStatus.ackWindow.code);
      abd.setUint16(2, 240, Endian.little);
      abd.setUint32(4, 3840, Endian.little);
      final ack = parseOtaAck(rawAck);
      expect(ack.status, OtaStatus.ackWindow);
      expect(ack.maxChunk, 240);
      expect(ack.nextOffset, 3840);
    });
  });

  group('GPX 1.1 & binary FIT codecs', () {
    test('GPX and FIT export/parse roundtrip preserve track geometry', () {
      final sim = simulateSkiRun(durationSkiS: 8.0, staticStartS: 2.0);
      final gpxXml = exportGpxString(sim.gps1Hz, name: 'Test Zermatt');
      final parsedGpx = parseGpxString(gpxXml);
      expect(parsedGpx.length, sim.gps1Hz.length);
      expect(
        parsedGpx.altM!.first,
        closeTo(sim.gps1Hz.altM!.first, 0.05),
      );

      final fitBytes = exportFitBytes(sim.gps1Hz);
      final parsedFit = parseFitBytes(fitBytes);
      expect(parsedFit.length, sim.gps1Hz.length);
      expect(
        parsedFit.altM!.first,
        closeTo(sim.gps1Hz.altM!.first, 0.5),
      );
      expect(
        parsedFit.latDeg!.last,
        closeTo(sim.gps1Hz.latDeg!.last, 1e-4),
      );
    });
  });
}
