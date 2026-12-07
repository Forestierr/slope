import 'dart:io';
import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:slope_mobile/core/protocol/slope_protocol.dart';

/// Metadata for a stored local telemetry file (`.slp`, `.fit`, `.gpx`).
class StoredSessionFile {
  const StoredSessionFile({
    required this.name,
    required this.extension,
    required this.path,
    required this.sizeBytes,
    required this.modifiedAt,
  });

  final String name;
  final String extension; // '.slp' | '.fit' | '.gpx'
  final String path;
  final int sizeBytes;
  final DateTime modifiedAt;

  double get sizeKb => sizeBytes / 1024.0;
}

/// Manages local persistence of raw `.slp`, `.fit`, and `.gpx` files on device.
class SessionStorageService {
  SessionStorageService({Directory? overrideDirectory})
      : _overrideDirectory = overrideDirectory;

  static const Set<String> supportedExtensions = {'.slp', '.fit', '.gpx'};

  final Directory? _overrideDirectory;

  Future<Directory> getRootDirectory() async {
    final base = _overrideDirectory ?? await getApplicationDocumentsDirectory();
    final dir = Directory('${base.path}/slope_sessions');
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Sanitizes a filename to prevent directory traversal.
  String sanitizeFilename(String rawName) {
    final base = rawName.split('/').last.split(r'\').last.trim();
    final cleaned = base.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    return cleaned.isEmpty ? 'session.slp' : cleaned;
  }

  /// Generates a timestamped filename matching the PWA convention (`slope_R_YYYY-MM-DD_HHhMMmSS.slp`).
  String formatSlpFilename(BootSide side, [DateTime? at]) {
    final dt = at ?? DateTime.now();
    final stamp = DateFormat("yyyy-MM-dd_HH'h'mm'm'ss").format(dt);
    return 'slope_${side.code}_$stamp.slp';
  }

  String formatTrackFilename(String ext, [DateTime? at]) {
    final dt = at ?? DateTime.now();
    final stamp = DateFormat("yyyy-MM-dd_HH'h'mm'm'ss").format(dt);
    final normExt = ext.startsWith('.') ? ext : '.$ext';
    return 'slope_gps_$stamp$normExt';
  }

  /// Saves raw bytes into the local sessions folder and returns the saved file descriptor.
  Future<StoredSessionFile> saveFile(String filename, Uint8List bytes) async {
    final dir = await getRootDirectory();
    final safeName = sanitizeFilename(filename);
    final file = File('${dir.path}/$safeName');
    await file.writeAsBytes(bytes, flush: true);
    final stat = await file.stat();
    return StoredSessionFile(
      name: safeName,
      extension: _extractExtension(safeName),
      path: file.path,
      sizeBytes: stat.size,
      modifiedAt: stat.modified,
    );
  }

  /// Lists all `.slp`, `.fit`, and `.gpx` files sorted newest-first.
  Future<List<StoredSessionFile>> listFiles() async {
    final dir = await getRootDirectory();
    final entries = <StoredSessionFile>[];
    await for (final entity in dir.list()) {
      if (entity is! File) {
        continue;
      }
      final name = entity.uri.pathSegments.last;
      final ext = _extractExtension(name);
      if (!supportedExtensions.contains(ext)) {
        continue;
      }
      final stat = await entity.stat();
      entries.add(
        StoredSessionFile(
          name: name,
          extension: ext,
          path: entity.path,
          sizeBytes: stat.size,
          modifiedAt: stat.modified,
        ),
      );
    }
    entries.sort((a, b) => b.modifiedAt.compareTo(a.modifiedAt));
    return entries;
  }

  /// Reads raw bytes of a stored file by filename.
  Future<Uint8List> readFileBytes(String filename) async {
    final dir = await getRootDirectory();
    final safeName = sanitizeFilename(filename);
    final file = File('${dir.path}/$safeName');
    if (!file.existsSync()) {
      throw FileSystemException('Fichier introuvable', file.path);
    }
    return file.readAsBytes();
  }

  /// Deletes a stored file permanently.
  Future<void> deleteFile(String filename) async {
    final dir = await getRootDirectory();
    final safeName = sanitizeFilename(filename);
    final file = File('${dir.path}/$safeName');
    if (file.existsSync()) {
      await file.delete();
    }
  }

  /// Consumes a pending filename imported via iOS Share Sheet ("Open in Slope").
  Future<String?> consumePendingImport() async {
    final dir = await getRootDirectory();
    final marker = File('${dir.path}/.pending_import');
    if (!marker.existsSync()) {
      return null;
    }
    try {
      final raw = (await marker.readAsString()).trim();
      await marker.delete();
      if (raw.isEmpty) {
        return null;
      }
      final safe = sanitizeFilename(raw);
      final target = File('${dir.path}/$safe');
      return target.existsSync() ? safe : null;
    } catch (_) {
      return null;
    }
  }

  /// Writes a temporary export file (e.g. `.fit` or `.gpx`) ready for Share Sheet.
  Future<File> writeExportFile(String filename, Uint8List bytes) async {
    final dir = _overrideDirectory ?? await getTemporaryDirectory();
    final safeName = sanitizeFilename(filename);
    final file = File('${dir.path}/$safeName');
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  String _extractExtension(String name) {
    final dot = name.lastIndexOf('.');
    if (dot < 0) {
      return '';
    }
    return name.substring(dot).toLowerCase();
  }
}
