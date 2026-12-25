import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:slope_mobile/core/math/vec3.dart';

/// Physical and binary protocol constants strictly synchronized with
/// `firmware/include/slope_config.h` and `docs/protocol-ble.md`.
abstract final class SlopeProtocol {
  static const double gravityMps2 = 9.80665;
  static const int imuInternalOdrHz = 416;
  static const int decimationFactor = 4;
  static const int streamOdrHz = imuInternalOdrHz ~/ decimationFactor; // 104 Hz
  static const int streamPeriodUs = 9615;

  static const double accelFullScaleG = 16.0;
  static const double gyroFullScaleDps = 2000.0;
  static const double int16MaxScale = 32767.0;

  static const int liveHeaderSize = 10;
  static const int sampleSize = 14;
  static const int liveBatchSamples = 10;
  static const int livePacketSize =
      liveHeaderSize + liveBatchSamples * sampleSize; // 150 bytes

  static const int statusPayloadSize = 16;
  static const int syncFrameSize = 16;

  static const int flashMagic = 0x504C5331; // "1SLP" in little-endian
  static const int flashHeaderSize = 22;
  static const int flashFooterSize = 10;
  static const int flashBlockSamples = 16;
  static const int flashBlockSize = 256;

  static const int dumpEofBlockIdx = 0xFFFFFFFF;
  static const int dumpChunkCount = 2;
  static const int dumpChunkPayloadBytes = 128;
  static const int dumpChunkHeaderBytes = 6;
  static const int dumpChunkSize =
      dumpChunkHeaderBytes + dumpChunkPayloadBytes; // 134 bytes

  // BLE-only OTA constants (v0.5.0+, synced with firmware/include/slope_config.h)
  static const int otaMaxPayloadBytes = 240;
  static const int otaWindowBufferBytes = 4096;
  static const int otaDefaultWindowBytes = 3840; // 16 * 240 bytes
  static const int otaStartReqSize = 39;
  static const int otaAckSize = 8;

  // GATT UUIDs (128-bit Slope Base UUID)
  static const String uuidService = '534c0001-4500-4000-8000-00805f9b34fb';
  static const String uuidCharConfig = '534c0002-4500-4000-8000-00805f9b34fb';
  static const String uuidCharLiveData = '534c0003-4500-4000-8000-00805f9b34fb';
  static const String uuidCharSync = '534c0004-4500-4000-8000-00805f9b34fb';
  static const String uuidCharFlashDump =
      '534c0005-4500-4000-8000-00805f9b34fb';
  static const String uuidCharStatus = '534c0006-4500-4000-8000-00805f9b34fb';
  static const String uuidCharOtaCtrl = '534c0007-4500-4000-8000-00805f9b34fb';
  static const String uuidCharOtaData = '534c0008-4500-4000-8000-00805f9b34fb';

  // Bit masks for `flags` / `state_flags` / `mode_flags`
  static const int flagBootRight = 1 << 0;
  static const int flagFlashActive = 1 << 1;
  static const int flagImuSaturated = 1 << 2;
  static const int flagImuSimulated = 1 << 3;
  static const int flagAutoPaused = 1 << 4;
  static const int flagBaroPresent = 1 << 5;
  static const int flagOtaActive = 1 << 6;
}

/// Boot side assignment matching `BootSide` in `slope_config.h`.
enum BootSide {
  left(0, 'L', 'SLOPE-L'),
  right(1, 'R', 'SLOPE-R'),
  unconfigured(2, 'U', 'SLOPE-U');

  const BootSide(this.wireValue, this.code, this.bleName);

  final int wireValue;
  final String code;
  final String bleName;

  static BootSide fromWire(int value) {
    switch (value) {
      case 0:
        return BootSide.left;
      case 1:
        return BootSide.right;
      default:
        return BootSide.unconfigured;
    }
  }
}

/// Control opcodes written to `Config` characteristic (`534c0002-...`).
enum ConfigOpcode {
  stopRecording(0x00, 'Stop Recording'),
  startRecording(0x01, 'Start Recording'),
  eraseFlash(0x02, 'Erase Flash'),
  setBootLeft(0x10, 'Set Boot Left'),
  setBootRight(0x11, 'Set Boot Right'),
  setAutoPauseOff(0x20, 'Auto-pause OFF'),
  setAutoPauseOn(0x21, 'Auto-pause ON'),
  enterSleep(0x30, 'Enter Sleep');

  const ConfigOpcode(this.byte, this.label);

  final int byte;
  final String label;
}

/// Control opcodes written to `OtaControl` characteristic (`534c0007-...`).
enum OtaOpcode {
  start(0x01),
  commit(0x02),
  abort(0x03);

  const OtaOpcode(this.byte);

  final int byte;
}

/// Status codes notified by the sensor on `OtaControl` (`534c0007-...`).
enum OtaStatus {
  okReady(0x00, 'Capteur prêt pour OTA'),
  ackWindow(0x01, 'Fenêtre écrite en Flash'),
  commitOkRebooting(0x02, 'SHA-256 validé — redémarrage du capteur...'),
  aborted(0x03, 'Mise à jour annulée'),
  errUnsupported(0x10, 'OTA BLE non supporté par cette cible'),
  errLowBattery(0x11, 'Batterie trop faible (< 3,65 V) — recharge le capteur'),
  errRecording(0x12, 'Arrête l\'enregistrement Flash avant la mise à jour'),
  errTooLarge(0x13, 'Fichier firmware vide ou trop volumineux (> 1,5 Mo)'),
  errNotActive(0x14, 'Transfert OTA incomplet ou session inactive'),
  errFlashWrite(0x15, 'Erreur d\'écriture Flash sur le capteur'),
  errSha256Mismatch(0x16, 'Empreinte SHA-256 invalide (image rejetée)'),
  errInvalidImage(0x17, 'Image ESP32 invalide (en-tête rejeté)');

  const OtaStatus(this.code, this.message);

  final int code;
  final String message;

  bool get isError => code >= 0x10;

  static OtaStatus? fromCode(int value) {
    for (final s in OtaStatus.values) {
      if (s.code == value) {
        return s;
      }
    }
    return null;
  }
}

/// Decoded `OtaControl` notification frame (`SlopeOtaAck`, 8 bytes little-endian).
class SlopeOtaAck {
  const SlopeOtaAck({
    required this.status,
    required this.rawStatusCode,
    required this.maxChunk,
    required this.nextOffset,
  });

  final OtaStatus? status;
  final int rawStatusCode;
  final int maxChunk;
  final int nextOffset;
}

/// Raw decimated IMU sample at 104 Hz (14 bytes on wire).
class SlopeSample {
  const SlopeSample({
    required this.ax,
    required this.ay,
    required this.az,
    required this.gx,
    required this.gy,
    required this.gz,
    required this.vibRmsMg,
  });

  final int ax;
  final int ay;
  final int az;
  final int gx;
  final int gy;
  final int gz;
  final int vibRmsMg;

  Vec3 get accelG => Vec3(
        ax * SlopeProtocol.accelFullScaleG / SlopeProtocol.int16MaxScale,
        ay * SlopeProtocol.accelFullScaleG / SlopeProtocol.int16MaxScale,
        az * SlopeProtocol.accelFullScaleG / SlopeProtocol.int16MaxScale,
      );

  Vec3 get accelMps2 => accelG * SlopeProtocol.gravityMps2;

  Vec3 get gyroDps => Vec3(
        gx * SlopeProtocol.gyroFullScaleDps / SlopeProtocol.int16MaxScale,
        gy * SlopeProtocol.gyroFullScaleDps / SlopeProtocol.int16MaxScale,
        gz * SlopeProtocol.gyroFullScaleDps / SlopeProtocol.int16MaxScale,
      );

  Vec3 get gyroRads => Vec3(
        degToRad(gyroDps.x),
        degToRad(gyroDps.y),
        degToRad(gyroDps.z),
      );

  double get vibRmsMps2 => (vibRmsMg * 1e-3) * SlopeProtocol.gravityMps2;
}

/// Decoded BLE `LiveData` packet (150 bytes for 10 samples).
class SlopeLivePacket {
  const SlopeLivePacket({
    required this.seq,
    required this.t0Us,
    required this.dtUs,
    required this.flags,
    required this.samples,
  });

  final int seq;
  final int t0Us;
  final int dtUs;
  final int flags;
  final List<SlopeSample> samples;

  BootSide get bootSide => (flags & SlopeProtocol.flagBootRight) != 0
      ? BootSide.right
      : BootSide.left;

  bool get isFlashActive => (flags & SlopeProtocol.flagFlashActive) != 0;
  bool get isImuSaturated => (flags & SlopeProtocol.flagImuSaturated) != 0;
  bool get isSimulated => (flags & SlopeProtocol.flagImuSimulated) != 0;
  bool get isAutoPaused => (flags & SlopeProtocol.flagAutoPaused) != 0;
}

/// Decoded `Status` characteristic payload (16 bytes v0.3 or 20 bytes v0.4+ with BMP390).
class SlopeStatus {
  const SlopeStatus({
    required this.fwMajor,
    required this.fwMinor,
    required this.bootSide,
    required this.stateFlags,
    required this.battMv,
    required this.tempC,
    required this.flashBlocksUsed,
    required this.sampleCounter,
    this.pressurePa,
  });

  final int fwMajor;
  final int fwMinor;
  final BootSide bootSide;
  final int stateFlags;
  final int battMv;
  final double tempC;
  final int flashBlocksUsed;
  final int sampleCounter;
  final double? pressurePa;

  bool get isRecording => (stateFlags & SlopeProtocol.flagFlashActive) != 0;
  bool get isSimulated => (stateFlags & SlopeProtocol.flagImuSimulated) != 0;
  bool get isAutoPaused => (stateFlags & SlopeProtocol.flagAutoPaused) != 0;
  bool get hasBaro => (stateFlags & SlopeProtocol.flagBaroPresent) != 0;
  bool get isOtaActive => (stateFlags & SlopeProtocol.flagOtaActive) != 0;

  String get fwVersion => 'v$fwMajor.$fwMinor';
}

/// Decoded `Sync` NTP-like ping-pong frame (16 bytes).
class SlopeSyncFrame {
  const SlopeSyncFrame({required this.t1PhoneUs, required this.t2SensorUs});

  final int t1PhoneUs;
  final int t2SensorUs;
}

/// Decoded `FlashDump` notification chunk (6-byte EOF sentinel or 134-byte chunk).
class SlopeDumpChunk {
  const SlopeDumpChunk({
    required this.blockIdx,
    required this.chunkId,
    required this.totalChunks,
    required this.payload,
  });

  final int blockIdx;
  final int chunkId;
  final int totalChunks;
  final Uint8List payload;

  bool get isEof => blockIdx == SlopeProtocol.dumpEofBlockIdx;
}

/// Calibrated IMU time series in SI units (`s`, `m/s²`, `rad/s`, `m/s²` vib RMS).
class ImuStream {
  const ImuStream({
    required this.tS,
    required this.accelMps2,
    required this.gyroRads,
    required this.vibRmsMps2,
    this.pressurePa,
    this.bootSide = BootSide.right,
    this.isSimulated = false,
  });

  final List<double> tS;
  final List<Vec3> accelMps2;
  final List<Vec3> gyroRads;
  final List<double> vibRmsMps2;

  /// Optional BMP390 barometric pressure in Pa per sample (from `.slp` footer).
  final List<double>? pressurePa;
  final BootSide bootSide;
  final bool isSimulated;

  int get length => tS.length;

  ImuStream withTimeOffset(double offsetS) => ImuStream(
        tS: [for (final t in tS) t + offsetS],
        accelMps2: accelMps2,
        gyroRads: gyroRads,
        vibRmsMps2: vibRmsMps2,
        pressurePa: pressurePa,
        bootSide: bootSide,
        isSimulated: isSimulated,
      );
}

/// Computes CRC-16/CCITT-FALSE (poly=0x1021, init=0xFFFF) matching C++ and Python.
int crc16CcittFalse(Uint8List data, [int start = 0, int? end]) {
  final stop = end ?? data.length;
  var crc = 0xFFFF;
  for (var i = start; i < stop; i++) {
    crc ^= data[i] << 8;
    for (var bit = 0; bit < 8; bit++) {
      if ((crc & 0x8000) != 0) {
        crc = ((crc << 1) ^ 0x1021) & 0xFFFF;
      } else {
        crc = (crc << 1) & 0xFFFF;
      }
    }
  }
  return crc;
}

/// Parses a single `SlopeSample` at [offset] in [bd] (Little-Endian).
SlopeSample _readSample(ByteData bd, int offset) => SlopeSample(
      ax: bd.getInt16(offset + 0, Endian.little),
      ay: bd.getInt16(offset + 2, Endian.little),
      az: bd.getInt16(offset + 4, Endian.little),
      gx: bd.getInt16(offset + 6, Endian.little),
      gy: bd.getInt16(offset + 8, Endian.little),
      gz: bd.getInt16(offset + 10, Endian.little),
      vibRmsMg: bd.getUint16(offset + 12, Endian.little),
    );

/// Parses a BLE `LiveData` notification payload.
SlopeLivePacket parseLivePacket(Uint8List payload) {
  if (payload.length < SlopeProtocol.liveHeaderSize) {
    throw const FormatException('Paquet BLE LiveData trop court.');
  }
  final bd = ByteData.sublistView(payload);
  final seq = bd.getUint16(0, Endian.little);
  final t0Us = bd.getUint32(2, Endian.little);
  final dtUs = bd.getUint16(6, Endian.little);
  final count = bd.getUint8(8);
  final flags = bd.getUint8(9);

  final samples = <SlopeSample>[];
  for (var k = 0; k < count; k++) {
    final off = SlopeProtocol.liveHeaderSize + k * SlopeProtocol.sampleSize;
    if (off + SlopeProtocol.sampleSize > payload.length) {
      break;
    }
    samples.add(_readSample(bd, off));
  }

  return SlopeLivePacket(
    seq: seq,
    t0Us: t0Us,
    dtUs: dtUs,
    flags: flags,
    samples: samples,
  );
}

/// Parses a BLE `Status` characteristic payload (16 bytes v0.3 or 20 bytes v0.4+).
SlopeStatus parseStatusPayload(Uint8List payload) {
  if (payload.length < SlopeProtocol.statusPayloadSize) {
    throw const FormatException('Paquet BLE Status trop court (< 16 octets).');
  }
  final bd = ByteData.sublistView(payload);
  double? pressurePa;
  if (payload.length >= 20) {
    final pressDpa = bd.getUint32(16, Endian.little);
    if (pressDpa > 0) {
      pressurePa = pressDpa * 0.1;
    }
  }
  return SlopeStatus(
    fwMajor: bd.getUint8(0),
    fwMinor: bd.getUint8(1),
    bootSide: BootSide.fromWire(bd.getUint8(2)),
    stateFlags: bd.getUint8(3),
    battMv: bd.getUint16(4, Endian.little),
    tempC: bd.getInt16(6, Endian.little) / 100.0,
    flashBlocksUsed: bd.getUint32(8, Endian.little),
    sampleCounter: bd.getUint32(12, Endian.little),
    pressurePa: pressurePa,
  );
}

/// Encodes an 8-byte `Sync` ping request containing `t1_phone_us` (`uint64`).
Uint8List encodeSyncRequest(int t1PhoneUs) {
  final bytes = Uint8List(8);
  ByteData.sublistView(bytes).setUint64(0, t1PhoneUs, Endian.little);
  return bytes;
}

/// Parses a 16-byte `Sync` notification `[t1_phone_us, t2_sensor_us]`.
SlopeSyncFrame parseSyncFrame(Uint8List payload) {
  if (payload.length < SlopeProtocol.syncFrameSize) {
    throw const FormatException('Trame BLE Sync trop courte (< 16 octets).');
  }
  final bd = ByteData.sublistView(payload);
  return SlopeSyncFrame(
    t1PhoneUs: bd.getUint64(0, Endian.little),
    t2SensorUs: bd.getUint64(8, Endian.little),
  );
}

/// Encodes an 8-byte `FlashDump` request `[start_block, block_count]`.
Uint8List encodeDumpRequest({int startBlock = 0, int blockCount = 0}) {
  final bytes = Uint8List(8);
  final bd = ByteData.sublistView(bytes);
  bd.setUint32(0, startBlock, Endian.little);
  bd.setUint32(4, blockCount, Endian.little);
  return bytes;
}

/// Parses a `FlashDump` notification (6-byte EOF sentinel or 134-byte fragment).
SlopeDumpChunk parseDumpChunk(Uint8List payload) {
  if (payload.length < SlopeProtocol.dumpChunkHeaderBytes) {
    throw const FormatException('Fragment FlashDump trop court (< 6 octets).');
  }
  final bd = ByteData.sublistView(payload);
  final blockIdx = bd.getUint32(0, Endian.little);
  final chunkId = bd.getUint8(4);
  final totalChunks = bd.getUint8(5);

  if (blockIdx == SlopeProtocol.dumpEofBlockIdx) {
    return SlopeDumpChunk(
      blockIdx: blockIdx,
      chunkId: chunkId,
      totalChunks: totalChunks,
      payload: Uint8List(0),
    );
  }
  if (payload.length < SlopeProtocol.dumpChunkSize) {
    throw const FormatException(
      'Fragment FlashDump incomplet (< 134 octets).',
    );
  }
  return SlopeDumpChunk(
    blockIdx: blockIdx,
    chunkId: chunkId,
    totalChunks: totalChunks,
    payload: Uint8List.fromList(
      payload.sublist(
        SlopeProtocol.dumpChunkHeaderBytes,
        SlopeProtocol.dumpChunkSize,
      ),
    ),
  );
}

/// Encodes an [ImuStream] into packed 256-byte `.slp` pages with CRC-16.
Uint8List encodeSlpBlocks(
  ImuStream stream, {
  int sessionId = 1,
  int battMv = 3950,
  int tempCx100 = -200,
}) {
  final numBlocks = stream.length ~/ SlopeProtocol.flashBlockSamples;
  final out = Uint8List(numBlocks * SlopeProtocol.flashBlockSize);

  const accelScale = SlopeProtocol.int16MaxScale /
      (SlopeProtocol.accelFullScaleG * SlopeProtocol.gravityMps2);
  final gyroScale =
      SlopeProtocol.int16MaxScale / degToRad(SlopeProtocol.gyroFullScaleDps);

  var modeFlags = SlopeProtocol.flagFlashActive;
  if (stream.bootSide == BootSide.right) {
    modeFlags |= SlopeProtocol.flagBootRight;
  }
  if (stream.isSimulated) {
    modeFlags |= SlopeProtocol.flagImuSimulated;
  }

  for (var blkIdx = 0; blkIdx < numBlocks; blkIdx++) {
    final pageOff = blkIdx * SlopeProtocol.flashBlockSize;
    final bd = ByteData.sublistView(
      out,
      pageOff,
      pageOff + SlopeProtocol.flashBlockSize,
    );
    final i0 = blkIdx * SlopeProtocol.flashBlockSamples;
    final t0Us = math.max(0, (stream.tS[i0] * 1e6).round());

    bd.setUint32(0, SlopeProtocol.flashMagic, Endian.little);
    bd.setUint16(4, sessionId & 0xFFFF, Endian.little);
    bd.setUint32(6, blkIdx, Endian.little);
    bd.setUint64(10, t0Us, Endian.little);
    bd.setUint16(18, SlopeProtocol.streamPeriodUs, Endian.little);
    bd.setUint8(20, modeFlags);
    bd.setUint8(21, SlopeProtocol.flashBlockSamples);

    for (var k = 0; k < SlopeProtocol.flashBlockSamples; k++) {
      final idx = i0 + k;
      final a = stream.accelMps2[idx];
      final g = stream.gyroRads[idx];
      final vibMg = (stream.vibRmsMps2[idx] / SlopeProtocol.gravityMps2 * 1000)
          .round()
          .clamp(0, 65535);

      final sOff = SlopeProtocol.flashHeaderSize + k * SlopeProtocol.sampleSize;
      bd.setInt16(
        sOff + 0,
        (a.x * accelScale).round().clamp(-32768, 32767),
        Endian.little,
      );
      bd.setInt16(
        sOff + 2,
        (a.y * accelScale).round().clamp(-32768, 32767),
        Endian.little,
      );
      bd.setInt16(
        sOff + 4,
        (a.z * accelScale).round().clamp(-32768, 32767),
        Endian.little,
      );
      bd.setInt16(
        sOff + 6,
        (g.x * gyroScale).round().clamp(-32768, 32767),
        Endian.little,
      );
      bd.setInt16(
        sOff + 8,
        (g.y * gyroScale).round().clamp(-32768, 32767),
        Endian.little,
      );
      bd.setInt16(
        sOff + 10,
        (g.z * gyroScale).round().clamp(-32768, 32767),
        Endian.little,
      );
      bd.setUint16(sOff + 12, vibMg, Endian.little);
    }

    bd.setUint16(246, battMv.clamp(0, 65535), Endian.little);
    bd.setInt16(248, tempCx100.clamp(-32768, 32767), Endian.little);
    final blockP = (stream.pressurePa != null &&
            i0 < stream.pressurePa!.length &&
            stream.pressurePa![i0].isFinite &&
            stream.pressurePa![i0] > 0)
        ? (stream.pressurePa![i0] * 10.0).round().clamp(0, 0xFFFFFFFF)
        : 0;
    bd.setUint32(250, blockP, Endian.little);

    final crc = crc16CcittFalse(
      out,
      pageOff,
      pageOff + SlopeProtocol.flashBlockSize - 2,
    );
    bd.setUint16(254, crc, Endian.little);
  }

  return out;
}

/// Decodes a `.slp` binary file (256-byte pages) into an SI [ImuStream].
ImuStream decodeSlpBytes(Uint8List raw, {bool verifyCrc = true}) {
  if (raw.isEmpty || raw.length % SlopeProtocol.flashBlockSize != 0) {
    throw FormatException(
      'Taille .slp invalide (${raw.length} o), doit être un multiple non nul '
      'de ${SlopeProtocol.flashBlockSize}.',
    );
  }

  final numBlocks = raw.length ~/ SlopeProtocol.flashBlockSize;
  var totalSamples = 0;
  var hasBaro = false;
  for (var b = 0; b < numBlocks; b++) {
    final pageOff = b * SlopeProtocol.flashBlockSize;
    final bd = ByteData.sublistView(
      raw,
      pageOff,
      pageOff + SlopeProtocol.flashBlockSize,
    );
    final magic = bd.getUint32(0, Endian.little);
    if (magic != SlopeProtocol.flashMagic) {
      throw FormatException(
        'Magic invalide au bloc $b: 0x${magic.toRadixString(16).toUpperCase()}',
      );
    }
    if (verifyCrc) {
      final stored = bd.getUint16(254, Endian.little);
      final computed = crc16CcittFalse(
        raw,
        pageOff,
        pageOff + SlopeProtocol.flashBlockSize - 2,
      );
      if (computed != stored) {
        throw FormatException(
          'CRC-16 invalide au bloc $b: attendu 0x${stored.toRadixString(16)}, '
          'calculé 0x${computed.toRadixString(16)}',
        );
      }
    }
    totalSamples += math.min(bd.getUint8(21), SlopeProtocol.flashBlockSamples);
    if (!hasBaro && bd.getUint32(250, Endian.little) > 0) {
      hasBaro = true;
    }
  }

  final tList = Float64List(totalSamples);
  final accList = List<Vec3>.filled(totalSamples, Vec3.zero);
  final gyrList = List<Vec3>.filled(totalSamples, Vec3.zero);
  final vibList = Float64List(totalSamples);
  final pressureList = hasBaro ? Float64List(totalSamples) : null;
  var bootSide = BootSide.left;
  var isSimulated = false;
  var outIdx = 0;

  for (var b = 0; b < numBlocks; b++) {
    final pageOff = b * SlopeProtocol.flashBlockSize;
    final bd = ByteData.sublistView(
      raw,
      pageOff,
      pageOff + SlopeProtocol.flashBlockSize,
    );
    final t0Us = bd.getUint64(10, Endian.little);
    final dtUs = bd.getUint16(18, Endian.little);
    final flags = bd.getUint8(20);
    final count = math.min(bd.getUint8(21), SlopeProtocol.flashBlockSamples);
    final pressureDpa = bd.getUint32(250, Endian.little);
    final pressurePa = pressureDpa > 0 ? pressureDpa * 0.1 : double.nan;

    bootSide = (flags & SlopeProtocol.flagBootRight) != 0
        ? BootSide.right
        : BootSide.left;
    isSimulated = (flags & SlopeProtocol.flagImuSimulated) != 0;

    for (var k = 0; k < count; k++) {
      final sOff = SlopeProtocol.flashHeaderSize + k * SlopeProtocol.sampleSize;
      final sample = _readSample(bd, sOff);
      tList[outIdx] = (t0Us + k * dtUs) * 1e-6;
      accList[outIdx] = sample.accelMps2;
      gyrList[outIdx] = sample.gyroRads;
      vibList[outIdx] = sample.vibRmsMps2;
      if (pressureList != null) {
        pressureList[outIdx] = pressurePa;
      }
      outIdx++;
    }
  }

  return ImuStream(
    tS: tList,
    accelMps2: accList,
    gyroRads: gyrList,
    vibRmsMps2: vibList,
    pressurePa: pressureList,
    bootSide: bootSide,
    isSimulated: isSimulated,
  );
}

/// Computes the 32-byte SHA-256 digest of [bytes] (matches ESP32 mbedTLS SHA-256).
Uint8List computeSha256(Uint8List bytes) =>
    Uint8List.fromList(crypto.sha256.convert(bytes).bytes);

/// Encodes `SlopeOtaStartReq` (39 bytes little-endian) written to `OtaControl`.
Uint8List encodeOtaStart({
  required int totalSize,
  required Uint8List sha256Digest,
  int windowBytes = SlopeProtocol.otaDefaultWindowBytes,
}) {
  if (sha256Digest.length != 32) {
    throw ArgumentError('SHA-256 doit faire exactement 32 octets.');
  }
  final out = Uint8List(SlopeProtocol.otaStartReqSize);
  final bd = ByteData.sublistView(out);
  bd.setUint8(0, OtaOpcode.start.byte);
  bd.setUint32(1, totalSize, Endian.little);
  out.setRange(5, 37, sha256Digest);
  bd.setUint16(37, windowBytes, Endian.little);
  return out;
}

/// Encodes a 1-byte `COMMIT` or `ABORT` command for `OtaControl`.
Uint8List encodeOtaControl(OtaOpcode opcode) =>
    Uint8List.fromList([opcode.byte]);

/// Encodes an `OtaData` packet (`[uint32 offset LE, payload[1..240]]`).
Uint8List encodeOtaDataChunk({
  required int offset,
  required Uint8List payload,
}) {
  if (payload.isEmpty || payload.length > SlopeProtocol.otaMaxPayloadBytes) {
    throw ArgumentError(
      'Payload OTA invalide (${payload.length} o, max ${SlopeProtocol.otaMaxPayloadBytes}).',
    );
  }
  final out = Uint8List(4 + payload.length);
  ByteData.sublistView(out).setUint32(0, offset, Endian.little);
  out.setRange(4, 4 + payload.length, payload);
  return out;
}

/// Parses an 8-byte `SlopeOtaAck` notification from `OtaControl`.
SlopeOtaAck parseOtaAck(Uint8List bytes) {
  if (bytes.length < SlopeProtocol.otaAckSize) {
    throw FormatException(
      'Notification OtaControl trop courte (${bytes.length} o < ${SlopeProtocol.otaAckSize} o).',
    );
  }
  final bd = ByteData.sublistView(bytes);
  final rawStatus = bd.getUint8(0);
  return SlopeOtaAck(
    status: OtaStatus.fromCode(rawStatus),
    rawStatusCode: rawStatus,
    maxChunk: bd.getUint16(2, Endian.little),
    nextOffset: bd.getUint32(4, Endian.little),
  );
}
