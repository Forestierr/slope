import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:slope_mobile/core/models/ski_session.dart';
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

/// Manages local persistence of raw `.slp`/`.fit`/`.gpx` files, unified
/// [SkiSession] metadata, [UserProfile], and [AppSettings] on device.
class SessionStorageService {
  SessionStorageService({Directory? overrideDirectory})
      : _overrideDirectory = overrideDirectory;

  static const Set<String> supportedExtensions = {'.slp', '.fit', '.gpx'};
  static const String _sessionsIndexFile = 'sessions_index.json';
  static const String _profileFile = 'user_profile.json';
  static const String _settingsFile = 'app_settings.json';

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

  /// Generates a clean human-readable title for a newly created session.
  String formatSessionTitle([DateTime? at, String? prefix]) {
    final dt = at ?? DateTime.now();
    final stamp = DateFormat('dd/MM · HH:mm').format(dt);
    return prefix != null ? '$prefix · $stamp' : 'Sortie Ski · $stamp';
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

  /// Loads unified [SkiSession] entries and automatically wraps any orphan
  /// `.slp`/`.fit`/`.gpx` files already present on disk.
  Future<List<SkiSession>> loadSessions() async {
    final dir = await getRootDirectory();
    final files = await listFiles();
    final existingNames = {for (final f in files) f.name};

    final indexFile = File('${dir.path}/$_sessionsIndexFile');
    final sessions = <SkiSession>[];
    if (indexFile.existsSync()) {
      try {
        final decoded = jsonDecode(await indexFile.readAsString());
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map) {
              final s = SkiSession.fromJson(item.cast<String, Object?>());
              // Keep only sources that still exist on disk.
              final cleanedSources = SessionSources(
                slpRightFile: existingNames.contains(s.sources.slpRightFile)
                    ? s.sources.slpRightFile
                    : null,
                slpLeftFile: existingNames.contains(s.sources.slpLeftFile)
                    ? s.sources.slpLeftFile
                    : null,
                gpsFile: existingNames.contains(s.sources.gpsFile)
                    ? s.sources.gpsFile
                    : null,
              );
              if (cleanedSources.allFilenames.isNotEmpty) {
                sessions.add(s.copyWith(sources: cleanedSources));
              }
            }
          }
        }
      } catch (_) {}
    }

    // Wrap any unreferenced files on disk into sessions so nothing is ever lost.
    final referenced = <String>{
      for (final s in sessions) ...s.sources.allFilenames,
    };
    var migrated = false;
    for (final f in files) {
      if (referenced.contains(f.name)) {
        continue;
      }
      final sources = _sourcesForSingleFile(f.name, f.extension);
      sessions.add(
        SkiSession(
          id: 'sess_${f.modifiedAt.millisecondsSinceEpoch}_${f.name.hashCode.abs()}',
          title: _prettyTitleFromFilename(f.name, f.modifiedAt),
          createdAtUtc: f.modifiedAt.toUtc(),
          sources: sources,
        ),
      );
      migrated = true;
    }

    sessions.sort((a, b) => b.createdAtUtc.compareTo(a.createdAtUtc));
    if (migrated) {
      await saveSessions(sessions);
    }
    return sessions;
  }

  /// Persists the unified session index atomically.
  Future<void> saveSessions(List<SkiSession> sessions) async {
    final dir = await getRootDirectory();
    final indexFile = File('${dir.path}/$_sessionsIndexFile');
    final encoded = jsonEncode([for (final s in sessions) s.toJson()]);
    await indexFile.writeAsString(encoded, flush: true);
  }

  Future<UserProfile> loadUserProfile() async {
    final dir = await getRootDirectory();
    final file = File('${dir.path}/$_profileFile');
    if (!file.existsSync()) {
      return const UserProfile();
    }
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map) {
        return UserProfile.fromJson(decoded.cast<String, Object?>());
      }
    } catch (_) {}
    return const UserProfile();
  }

  Future<void> saveUserProfile(UserProfile profile) async {
    final dir = await getRootDirectory();
    final file = File('${dir.path}/$_profileFile');
    await file.writeAsString(jsonEncode(profile.toJson()), flush: true);
  }

  Future<AppSettings> loadAppSettings() async {
    final dir = await getRootDirectory();
    final file = File('${dir.path}/$_settingsFile');
    if (!file.existsSync()) {
      return const AppSettings();
    }
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map) {
        return AppSettings.fromJson(decoded.cast<String, Object?>());
      }
    } catch (_) {}
    return const AppSettings();
  }

  Future<void> saveAppSettings(AppSettings settings) async {
    final dir = await getRootDirectory();
    final file = File('${dir.path}/$_settingsFile');
    await file.writeAsString(jsonEncode(settings.toJson()), flush: true);
  }

  /// Writes a temporary export file (e.g. `.fit` or `.gpx`) ready for Share Sheet.
  Future<File> writeExportFile(String filename, Uint8List bytes) async {
    final dir = _overrideDirectory ?? await getTemporaryDirectory();
    final safeName = sanitizeFilename(filename);
    final file = File('${dir.path}/$safeName');
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  SessionSources _sourcesForSingleFile(String name, String ext) {
    if (ext == '.slp') {
      final upper = name.toUpperCase();
      final isLeft = upper.contains('_L_') || upper.contains('SLOPE-L');
      return isLeft
          ? SessionSources(slpLeftFile: name)
          : SessionSources(slpRightFile: name);
    }
    return SessionSources(gpsFile: name);
  }

  String _prettyTitleFromFilename(String name, DateTime fallbackDate) {
    final dot = name.lastIndexOf('.');
    final base = dot > 0 ? name.substring(0, dot) : name;
    if (base.startsWith('slope_R_') || base.startsWith('slope_L_')) {
      return formatSessionTitle(fallbackDate, 'Capteur BLE');
    }
    if (base.startsWith('slope_gps_')) {
      return formatSessionTitle(fallbackDate, 'Trace GPS');
    }
    return base.replaceAll('_', ' ');
  }

  String _extractExtension(String name) {
    final dot = name.lastIndexOf('.');
    if (dot < 0) {
      return '';
    }
    return name.substring(dot).toLowerCase();
  }
}
