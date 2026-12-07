import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:slope_mobile/core/math/vec3.dart';
import 'package:xml/xml.dart';

/// FIT epoch: 1989-12-31 00:00:00 UTC in Unix seconds.
const int _fitEpochUnix = 631065600;
const double _earthRadiusM = 6378137.0;
const double _semicircleToDeg = 180.0 / 2147483648.0; // 180 / 2^31
const double _degToSemicircle = 2147483648.0 / 180.0;

/// Kinematic GPS track in local East-North-Up (ENU) coordinates.
class GpsTrack {
  const GpsTrack({
    required this.tS,
    required this.posEnuM,
    required this.velEnuMps,
    this.latDeg,
    this.lonDeg,
    this.altM,
    this.hrBpm,
    this.speedWatchMps,
    this.startUnixS = 0.0,
  });

  final List<double> tS;
  final List<Vec3> posEnuM;
  final List<Vec3> velEnuMps;
  final List<double>? latDeg;
  final List<double>? lonDeg;
  final List<double>? altM;
  final List<double>? hrBpm;
  final List<double>? speedWatchMps;
  final double startUnixS;

  int get length => tS.length;
}

/// Converts WGS84 geodetic coordinates to local metric East-North-Up (ENU).
List<Vec3> geodeticToLocalEnu(
  List<double> latDeg,
  List<double> lonDeg,
  List<double> altM,
) {
  if (latDeg.isEmpty) {
    return const [];
  }
  final lat0 = degToRad(latDeg.first);
  final lon0 = degToRad(lonDeg.first);
  final alt0 = altM.first;
  final cosLat0 = math.cos(lat0);

  return List<Vec3>.generate(latDeg.length, (i) {
    final east = (degToRad(lonDeg[i]) - lon0) * cosLat0 * _earthRadiusM;
    final north = (degToRad(latDeg[i]) - lat0) * _earthRadiusM;
    final up = altM[i] - alt0;
    return Vec3(east, north, up);
  });
}

/// Builds a [GpsTrack] from deduplicated raw geodetic samples.
GpsTrack buildGpsTrackFromGeodetic({
  required List<double> tUnixS,
  required List<double> latDeg,
  required List<double> lonDeg,
  required List<double> altM,
  List<double>? hrBpm,
  List<double>? speedMps,
}) {
  if (tUnixS.length < 2) {
    throw const FormatException('Pas assez de points GPS horodatés (< 2).');
  }

  final startUnix = tUnixS.first;
  final tClean = <double>[];
  final latClean = <double>[];
  final lonClean = <double>[];
  final altClean = <double>[];
  final hrClean = <double>[];
  final spdClean = <double>[];

  var hasHr = false;
  var hasSpd = false;

  for (var i = 0; i < tUnixS.length; i++) {
    final tRel = tUnixS[i] - startUnix;
    if (tClean.isNotEmpty && (tRel - tClean.last) <= 1e-3) {
      continue;
    }
    tClean.add(tRel);
    latClean.add(latDeg[i]);
    lonClean.add(lonDeg[i]);
    altClean.add(altM[i]);

    final hr = hrBpm != null ? hrBpm[i] : double.nan;
    if (hr.isFinite) {
      hasHr = true;
    }
    hrClean.add(hr);

    final spd = speedMps != null ? speedMps[i] : double.nan;
    if (spd.isFinite) {
      hasSpd = true;
    }
    spdClean.add(spd);
  }

  if (tClean.length < 2) {
    throw const FormatException('Pas assez de points GPS uniques (< 2).');
  }

  final posEnu = geodeticToLocalEnu(latClean, lonClean, altClean);
  final ve = numericalGradient([for (final p in posEnu) p.x], tClean);
  final vn = numericalGradient([for (final p in posEnu) p.y], tClean);
  final vu = numericalGradient([for (final p in posEnu) p.z], tClean);
  final velEnu = List<Vec3>.generate(
    tClean.length,
    (i) => Vec3(ve[i], vn[i], vu[i]),
  );

  return GpsTrack(
    tS: tClean,
    posEnuM: posEnu,
    velEnuMps: velEnu,
    latDeg: latClean,
    lonDeg: lonClean,
    altM: altClean,
    hrBpm: hasHr ? hrClean : null,
    speedWatchMps: hasSpd ? spdClean : null,
    startUnixS: startUnix,
  );
}

/// Parses a GPX 1.1 document into a [GpsTrack].
GpsTrack parseGpxString(String xmlContent) {
  final doc = XmlDocument.parse(xmlContent);

  final tUnix = <double>[];
  final latList = <double>[];
  final lonList = <double>[];
  final altList = <double>[];
  final hrList = <double>[];
  final spdList = <double>[];

  for (final elem in doc.descendants.whereType<XmlElement>()) {
    if (elem.name.local != 'trkpt') {
      continue;
    }
    final latStr = elem.getAttribute('lat');
    final lonStr = elem.getAttribute('lon');
    if (latStr == null || lonStr == null) {
      continue;
    }
    final lat = double.tryParse(latStr);
    final lon = double.tryParse(lonStr);
    if (lat == null || lon == null) {
      continue;
    }

    double? tVal;
    double? eleVal;
    var hrVal = double.nan;
    var spdVal = double.nan;

    for (final child in elem.childElements) {
      final tag = child.name.local;
      if (tag == 'time') {
        final dt = DateTime.tryParse(child.innerText.trim());
        if (dt != null) {
          tVal = dt.toUtc().millisecondsSinceEpoch / 1000.0;
        }
      } else if (tag == 'ele') {
        eleVal = double.tryParse(child.innerText.trim());
      } else if (tag == 'extensions') {
        for (final ext in child.descendants.whereType<XmlElement>()) {
          if (ext.name.local == 'hr') {
            hrVal = double.tryParse(ext.innerText.trim()) ?? double.nan;
          } else if (ext.name.local == 'speed') {
            spdVal = double.tryParse(ext.innerText.trim()) ?? double.nan;
          }
        }
      }
    }

    if (tVal != null && eleVal != null) {
      tUnix.add(tVal);
      latList.add(lat);
      lonList.add(lon);
      altList.add(eleVal);
      hrList.add(hrVal);
      spdList.add(spdVal);
    }
  }

  return buildGpsTrackFromGeodetic(
    tUnixS: tUnix,
    latDeg: latList,
    lonDeg: lonList,
    altM: altList,
    hrBpm: hrList,
    speedMps: spdList,
  );
}

/// Serializes a [GpsTrack] with geodetic coordinates to GPX 1.1 XML.
String exportGpxString(GpsTrack track, {String name = 'Slope Ski Session'}) {
  final lat = track.latDeg;
  final lon = track.lonDeg;
  final alt = track.altM;
  if (lat == null || lon == null || alt == null) {
    throw StateError('Impossible d\'exporter en GPX sans coordonnées WGS84.');
  }

  final buf = StringBuffer()
    ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
    ..writeln(
      '<gpx version="1.1" creator="Slope Mobile" '
      'xmlns="http://www.topografix.com/GPX/1/1">',
    )
    ..writeln('  <trk>')
    ..writeln('    <name>${_escapeXml(name)}</name>')
    ..writeln('    <trkseg>');

  for (var i = 0; i < track.length; i++) {
    final unixMs = ((track.startUnixS + track.tS[i]) * 1000.0).round();
    final iso = DateTime.fromMillisecondsSinceEpoch(
      unixMs,
      isUtc: true,
    ).toIso8601String();
    buf.writeln(
      '      <trkpt lat="${lat[i].toStringAsFixed(7)}" '
      'lon="${lon[i].toStringAsFixed(7)}">',
    );
    buf.writeln('        <ele>${alt[i].toStringAsFixed(2)}</ele>');
    buf.writeln('        <time>$iso</time>');
    final spd = track.speedWatchMps?[i];
    final hr = track.hrBpm?[i];
    if ((spd != null && spd.isFinite) || (hr != null && hr.isFinite)) {
      buf.writeln('        <extensions>');
      if (spd != null && spd.isFinite) {
        buf.writeln('          <speed>${spd.toStringAsFixed(3)}</speed>');
      }
      if (hr != null && hr.isFinite) {
        buf.writeln('          <hr>${hr.round()}</hr>');
      }
      buf.writeln('        </extensions>');
    }
    buf.writeln('      </trkpt>');
  }

  buf
    ..writeln('    </trkseg>')
    ..writeln('  </trk>')
    ..writeln('</gpx>');
  return buf.toString();
}

String _escapeXml(String raw) => raw
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;');

/// Internal FIT field definition.
class _FitFieldDef {
  const _FitFieldDef(this.num, this.size, this.baseType);

  final int num;
  final int size;
  final int baseType;
}

class _FitLocalDef {
  const _FitLocalDef(
    this.globalMsgNum,
    this.endian,
    this.fields,
    this.devBytes,
  );

  final int globalMsgNum;
  final Endian endian;
  final List<_FitFieldDef> fields;
  final int devBytes;
}

/// Native Garmin / COROS FIT binary parser (global message 20 = `record`),
/// ported directly from `python/src/slope/io/__init__.py`.
GpsTrack parseFitBytes(Uint8List data) {
  if (data.length < 14 ||
      data[8] != 0x2E ||
      data[9] != 0x46 ||
      data[10] != 0x49 ||
      data[11] != 0x54) {
    throw const FormatException(
        'En-tête FIT invalide (signature .FIT absente).');
  }

  final bd = ByteData.sublistView(data);
  final headerSize = data[0];
  final dataSize = bd.getUint32(4, Endian.little);
  var pos = headerSize;
  final end = math.min(data.length, headerSize + dataSize);

  final localDefs = <int, _FitLocalDef>{};
  var lastTimestamp = 0;

  final tUnix = <double>[];
  final latList = <double>[];
  final lonList = <double>[];
  final altList = <double>[];
  final hrList = <double>[];
  final spdList = <double>[];

  while (pos < end) {
    final recHdr = data[pos];
    pos += 1;

    final bool isDef;
    final bool hasDev;
    final int localMsgType;

    if ((recHdr & 0x80) != 0) {
      localMsgType = (recHdr >> 5) & 0x03;
      final timeOffset = recHdr & 0x1F;
      if (timeOffset >= (lastTimestamp & 0x1F)) {
        lastTimestamp = (lastTimestamp & ~0x1F) + timeOffset;
      } else {
        lastTimestamp = (lastTimestamp & ~0x1F) + 0x20 + timeOffset;
      }
      isDef = false;
      hasDev = false;
    } else {
      isDef = (recHdr & 0x40) != 0;
      hasDev = (recHdr & 0x20) != 0;
      localMsgType = recHdr & 0x0F;
    }

    if (isDef) {
      if (pos + 5 > end) {
        break;
      }
      final arch = data[pos + 1];
      final endian = arch == 1 ? Endian.big : Endian.little;
      final globalMsgNum = bd.getUint16(pos + 2, endian);
      final numFields = data[pos + 4];
      pos += 5;

      final fields = <_FitFieldDef>[];
      for (var i = 0; i < numFields && pos + 3 <= end; i++) {
        fields.add(_FitFieldDef(data[pos], data[pos + 1], data[pos + 2]));
        pos += 3;
      }

      var devBytes = 0;
      if (hasDev && pos < end) {
        final numDevFields = data[pos];
        pos += 1;
        for (var i = 0; i < numDevFields && pos + 3 <= end; i++) {
          devBytes += data[pos + 1];
          pos += 3;
        }
      }

      localDefs[localMsgType] = _FitLocalDef(
        globalMsgNum,
        endian,
        fields,
        devBytes,
      );
    } else {
      final defn = localDefs[localMsgType];
      if (defn == null) {
        break;
      }

      if (defn.globalMsgNum != 20) {
        var skip = defn.devBytes;
        for (final f in defn.fields) {
          skip += f.size;
        }
        pos += skip;
        continue;
      }

      int? tsVal;
      int? latRaw;
      int? lonRaw;
      int? altRaw;
      int? enhAltRaw;
      int? hrRaw;
      int? spdRaw;
      int? enhSpdRaw;

      for (final f in defn.fields) {
        if (pos + f.size > end) {
          break;
        }
        final val = _readFitScalar(bd, pos, f.size, f.baseType, defn.endian);
        if (val != null) {
          if (f.num == 253 && val != 0xFFFFFFFF) {
            tsVal = val;
            lastTimestamp = tsVal;
          } else if (f.num == 0 && val != 0x7FFFFFFF) {
            latRaw = val;
          } else if (f.num == 1 && val != 0x7FFFFFFF) {
            lonRaw = val;
          } else if (f.num == 2 && val != 0xFFFF) {
            altRaw = val;
          } else if (f.num == 78 && val != 0xFFFFFFFF) {
            enhAltRaw = val;
          } else if (f.num == 3 && val != 0xFF) {
            hrRaw = val;
          } else if (f.num == 6 && val != 0xFFFF) {
            spdRaw = val;
          } else if (f.num == 73 && val != 0xFFFFFFFF) {
            enhSpdRaw = val;
          }
        }
        pos += f.size;
      }
      pos += defn.devBytes;

      if (tsVal == null && (recHdr & 0x80) != 0) {
        tsVal = lastTimestamp;
      }

      if (tsVal != null && latRaw != null && lonRaw != null) {
        final double altM;
        if (enhAltRaw != null) {
          altM = enhAltRaw / 5.0 - 500.0;
        } else if (altRaw != null) {
          altM = altRaw / 5.0 - 500.0;
        } else {
          altM = double.nan;
        }

        final double spdMps;
        if (enhSpdRaw != null) {
          spdMps = enhSpdRaw / 1000.0;
        } else if (spdRaw != null) {
          spdMps = spdRaw / 1000.0;
        } else {
          spdMps = double.nan;
        }

        if (altM.isFinite) {
          tUnix.add((tsVal + _fitEpochUnix).toDouble());
          latList.add(latRaw * _semicircleToDeg);
          lonList.add(lonRaw * _semicircleToDeg);
          altList.add(altM);
          hrList.add(hrRaw != null ? hrRaw.toDouble() : double.nan);
          spdList.add(spdMps);
        }
      }
    }
  }

  return buildGpsTrackFromGeodetic(
    tUnixS: tUnix,
    latDeg: latList,
    lonDeg: lonList,
    altM: altList,
    hrBpm: hrList,
    speedMps: spdList,
  );
}

int? _readFitScalar(
  ByteData bd,
  int pos,
  int size,
  int baseType,
  Endian endian,
) {
  switch (baseType) {
    case 0x00: // enum
    case 0x02: // uint8
    case 0x0A: // uint8z
    case 0x0D: // byte
      return size == 1 ? bd.getUint8(pos) : null;
    case 0x01: // sint8
      return size == 1 ? bd.getInt8(pos) : null;
    case 0x83: // sint16
      return size == 2 ? bd.getInt16(pos, endian) : null;
    case 0x84: // uint16
    case 0x8B: // uint16z
      return size == 2 ? bd.getUint16(pos, endian) : null;
    case 0x85: // sint32
      return size == 4 ? bd.getInt32(pos, endian) : null;
    case 0x86: // uint32
    case 0x8C: // uint32z
      return size == 4 ? bd.getUint32(pos, endian) : null;
    default:
      return null;
  }
}

/// Computes the official FIT CRC-16 checksum (nibble lookup table).
int fitCrc16(Uint8List bytes, [int start = 0, int? end]) {
  const crcTable = <int>[
    0x0000,
    0xCC01,
    0xD801,
    0x1400,
    0xF001,
    0x3C00,
    0x2800,
    0xE401,
    0xA001,
    0x6C00,
    0x7800,
    0xB401,
    0x5000,
    0x9C01,
    0x8801,
    0x4400,
  ];
  final stop = end ?? bytes.length;
  var crc = 0;
  for (var i = start; i < stop; i++) {
    final byte = bytes[i];
    var tmp = crcTable[crc & 0xF];
    crc = (crc >> 4) & 0x0FFF;
    crc = crc ^ tmp ^ crcTable[byte & 0xF];
    tmp = crcTable[crc & 0xF];
    crc = (crc >> 4) & 0x0FFF;
    crc = crc ^ tmp ^ crcTable[(byte >> 4) & 0xF];
  }
  return crc & 0xFFFF;
}

/// Exports a [GpsTrack] into a valid binary `.fit` file (Alpine Skiing sport=13)
/// compatible with Strava, Garmin Connect, and Slope's own parser.
Uint8List exportFitBytes(GpsTrack track) {
  final lat = track.latDeg;
  final lon = track.lonDeg;
  final alt = track.altM;
  if (lat == null || lon == null || alt == null || track.length < 2) {
    throw StateError('Impossible d\'exporter en .fit sans trace GPS WGS84.');
  }

  final body = BytesBuilder();

  void writeUint16Le(int v) {
    final b = Uint8List(2);
    ByteData.sublistView(b).setUint16(0, v & 0xFFFF, Endian.little);
    body.add(b);
  }

  void writeUint32Le(int v) {
    final b = Uint8List(4);
    ByteData.sublistView(b).setUint32(0, v & 0xFFFFFFFF, Endian.little);
    body.add(b);
  }

  void writeInt32Le(int v) {
    final b = Uint8List(4);
    ByteData.sublistView(b).setInt32(0, v, Endian.little);
    body.add(b);
  }

  final startFitTs = math.max(0, track.startUnixS.round() - _fitEpochUnix);

  // 1. Definition local 0 -> FileId (global msg 0)
  body.add(<int>[
    0x40, // definition local 0
    0x00, // reserved
    0x00, // architecture little-endian
    0x00, 0x00, // global msg 0 (file_id)
    0x04, // 4 fields
    0x00, 0x01, 0x00, // type (enum, 1B)
    0x01, 0x02, 0x84, // manufacturer (uint16, 2B)
    0x02, 0x02, 0x84, // product (uint16, 2B)
    0x04, 0x04, 0x86, // time_created (uint32, 4B)
  ]);
  // Data local 0
  body.addByte(0x00);
  body.addByte(4); // activity file
  writeUint16Le(255); // development manufacturer
  writeUint16Le(1); // Slope v1
  writeUint32Le(startFitTs);

  // 2. Definition local 1 -> Record (global msg 20)
  body.add(<int>[
    0x41, // definition local 1
    0x00, // reserved
    0x00, // little-endian
    20, 0x00, // global msg 20 (record)
    0x06, // 6 fields
    253, 0x04, 0x86, // timestamp (uint32)
    0, 0x04, 0x85, // position_lat (sint32 semicircles)
    1, 0x04, 0x85, // position_long (sint32 semicircles)
    78, 0x04, 0x86, // enhanced_altitude (uint32, scale 5, offset 500)
    73, 0x04, 0x86, // enhanced_speed (uint32, scale 1000)
    3, 0x01, 0x02, // heart_rate (uint8)
  ]);

  for (var i = 0; i < track.length; i++) {
    final ts = math.max(
      0,
      (track.startUnixS + track.tS[i]).round() - _fitEpochUnix,
    );
    final latSemi = (lat[i] * _degToSemicircle).round();
    final lonSemi = (lon[i] * _degToSemicircle).round();
    final enhAlt = ((alt[i] + 500.0) * 5.0).round().clamp(0, 0xFFFFFFFE);
    final spdRaw =
        track.speedWatchMps != null && track.speedWatchMps![i].isFinite
            ? track.speedWatchMps![i]
            : math.sqrt(
                track.velEnuMps[i].x * track.velEnuMps[i].x +
                    track.velEnuMps[i].y * track.velEnuMps[i].y,
              );
    final enhSpd = (spdRaw.clamp(0.0, 120.0) * 1000.0).round();
    final hr = track.hrBpm != null && track.hrBpm![i].isFinite
        ? track.hrBpm![i].round().clamp(30, 240)
        : 0xFF;

    body.addByte(0x01); // data local 1
    writeUint32Le(ts);
    writeInt32Le(latSemi);
    writeInt32Le(lonSemi);
    writeUint32Le(enhAlt);
    writeUint32Le(enhSpd);
    body.addByte(hr);
  }

  // 3. Definition local 2 -> Session (global msg 18, sport=alpine_skiing=13)
  final totalElapsedMs =
      ((track.tS.last - track.tS.first) * 1000.0).round().clamp(0, 0xFFFFFFFE);
  final endFitTs = startFitTs + (totalElapsedMs ~/ 1000);
  body.add(<int>[
    0x42, // definition local 2
    0x00,
    0x00,
    18, 0x00, // global msg 18 (session)
    0x04,
    253, 0x04, 0x86, // timestamp
    2, 0x04, 0x86, // start_time
    7, 0x04, 0x86, // total_elapsed_time (ms)
    5, 0x01, 0x00, // sport (enum: 13 = alpine_skiing)
  ]);
  body.addByte(0x02);
  writeUint32Le(endFitTs);
  writeUint32Le(startFitTs);
  writeUint32Le(totalElapsedMs);
  body.addByte(13); // alpine_skiing

  final bodyBytes = body.takeBytes();

  // 14-byte FIT header + CRC
  final header = Uint8List(14);
  final hbd = ByteData.sublistView(header);
  header[0] = 14; // header size
  header[1] = 0x20; // protocol version 2.0
  hbd.setUint16(2, 2140, Endian.little); // profile version
  hbd.setUint32(4, bodyBytes.length, Endian.little);
  header.setRange(8, 12, ascii.encode('.FIT'));
  hbd.setUint16(12, fitCrc16(header, 0, 12), Endian.little);

  final fileCrc = Uint8List(2);
  ByteData.sublistView(
    fileCrc,
  ).setUint16(0, fitCrc16(bodyBytes), Endian.little);

  final full = BytesBuilder()
    ..add(header)
    ..add(bodyBytes)
    ..add(fileCrc);
  return full.takeBytes();
}
