import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:slope_mobile/core/protocol/slope_protocol.dart';
import 'package:slope_mobile/services/ble_ota_service.dart';

/// Metadata describing a published ESP32-C3 OTA firmware release on GitHub.
class FirmwareReleaseInfo {
  const FirmwareReleaseInfo({
    required this.tagName,
    required this.version,
    required this.major,
    required this.minor,
    required this.patch,
    required this.fileName,
    required this.downloadUrl,
    required this.sizeBytes,
    this.expectedSha256,
    this.publishedAt,
    this.releaseNotes = '',
    this.isPrerelease = false,
  });

  final String tagName;
  final String version;
  final int major;
  final int minor;
  final int patch;
  final String fileName;
  final String downloadUrl;
  final int sizeBytes;
  final String? expectedSha256;
  final DateTime? publishedAt;
  final String releaseNotes;
  final bool isPrerelease;

  String get displayVersion => 'v$version';

  /// Compares `(major, minor)` against a connected sensor's `Status` payload.
  /// Note: `SlopeStatus` carries `(fwMajor, fwMinor)`.
  bool isNewerThan(SlopeStatus? status) {
    if (status == null) {
      return false;
    }
    if (major != status.fwMajor) {
      return major > status.fwMajor;
    }
    return minor > status.fwMinor;
  }

  /// Parses `(major, minor, patch)` from tags like `fw-v0.5.0` or `v0.5.1`.
  static (int, int, int)? parseSemver(String raw) {
    final match = RegExp(r'(\d+)\.(\d+)(?:\.(\d+))?').firstMatch(raw);
    if (match == null) {
      return null;
    }
    return (
      int.parse(match.group(1)!),
      int.parse(match.group(2)!),
      match.group(3) != null ? int.parse(match.group(3)!) : 0,
    );
  }

  /// Selects the latest non-draft GitHub release containing an ESP32-C3 `.bin`
  /// asset, optionally enriched with `firmware-manifest.json`.
  static ({FirmwareReleaseInfo release, String? manifestUrl})?
      selectFromGitHubReleases(
    List<dynamic> releasesJson, {
    Map<String, dynamic>? manifestOverride,
  }) {
    for (final raw in releasesJson) {
      if (raw is! Map<String, dynamic>) {
        continue;
      }
      if (raw['draft'] == true) {
        continue;
      }
      final assets = raw['assets'];
      if (assets is! List) {
        continue;
      }

      Map<String, dynamic>? binAsset;
      Map<String, dynamic>? manifestAsset;
      for (final a in assets) {
        if (a is! Map<String, dynamic>) {
          continue;
        }
        final name = (a['name'] as String? ?? '').toLowerCase();
        if (binAsset == null &&
            name.endsWith('.bin') &&
            (name.contains('esp32c3') || name == 'firmware.bin')) {
          binAsset = a;
        } else if (name == 'firmware-manifest.json') {
          manifestAsset = a;
        }
      }

      if (binAsset == null) {
        continue;
      }

      final tagName = raw['tag_name'] as String? ?? '';
      final fileName = binAsset['name'] as String? ?? 'firmware.bin';
      final downloadUrl = binAsset['browser_download_url'] as String? ?? '';
      if (downloadUrl.isEmpty) {
        continue;
      }

      final parsedVer =
          parseSemver(tagName) ?? parseSemver(fileName) ?? (0, 0, 0);
      final manifest = manifestOverride;
      final major = (manifest?['major'] as num?)?.toInt() ?? parsedVer.$1;
      final minor = (manifest?['minor'] as num?)?.toInt() ?? parsedVer.$2;
      final patch = (manifest?['patch'] as num?)?.toInt() ?? parsedVer.$3;
      final version =
          (manifest?['version'] as String?) ?? '$major.$minor.$patch';
      final sizeBytes = (manifest?['size_bytes'] as num?)?.toInt() ??
          (binAsset['size'] as num?)?.toInt() ??
          0;
      final expectedSha =
          (manifest?['sha256'] as String?)?.trim().toLowerCase();
      final manifestNotes = (manifest?['notes'] as String? ?? '').trim();
      final bodyNotes = (raw['body'] as String? ?? '').trim();
      final publishedRaw = raw['published_at'] as String?;

      final info = FirmwareReleaseInfo(
        tagName: tagName,
        version: version,
        major: major,
        minor: minor,
        patch: patch,
        fileName: fileName,
        downloadUrl: downloadUrl,
        sizeBytes: sizeBytes,
        expectedSha256: expectedSha != null && expectedSha.length == 64
            ? expectedSha
            : null,
        publishedAt:
            publishedRaw != null ? DateTime.tryParse(publishedRaw) : null,
        releaseNotes: manifestNotes.isNotEmpty ? manifestNotes : bodyNotes,
        isPrerelease: raw['prerelease'] == true,
      );

      final manifestUrl = manifestAsset?['browser_download_url'] as String?;
      return (release: info, manifestUrl: manifestUrl);
    }
    return null;
  }

  FirmwareReleaseInfo withManifest(Map<String, dynamic> manifest) {
    final mMajor = (manifest['major'] as num?)?.toInt() ?? major;
    final mMinor = (manifest['minor'] as num?)?.toInt() ?? minor;
    final mPatch = (manifest['patch'] as num?)?.toInt() ?? patch;
    final mVersion =
        (manifest['version'] as String?) ?? '$mMajor.$mMinor.$mPatch';
    final mSha = (manifest['sha256'] as String?)?.trim().toLowerCase();
    final mNotes = (manifest['notes'] as String? ?? '').trim();
    return FirmwareReleaseInfo(
      tagName: tagName,
      version: mVersion,
      major: mMajor,
      minor: mMinor,
      patch: mPatch,
      fileName: fileName,
      downloadUrl: downloadUrl,
      sizeBytes: (manifest['size_bytes'] as num?)?.toInt() ?? sizeBytes,
      expectedSha256: mSha != null && mSha.length == 64 ? mSha : expectedSha256,
      publishedAt: publishedAt,
      releaseNotes: mNotes.isNotEmpty ? mNotes : releaseNotes,
      isPrerelease: isPrerelease,
    );
  }
}

/// Abstract client for discovering and downloading OTA firmware releases.
abstract class FirmwareReleaseClient {
  static const String defaultRepoSlug = 'Forestierr/slope';

  Future<FirmwareReleaseInfo?> fetchLatestEsp32Release({
    String repoSlug = defaultRepoSlug,
  });

  Future<Uint8List> downloadFirmware(FirmwareReleaseInfo release);
}

/// Production GitHub Releases client using `dart:io` [HttpClient] (zero extra deps),
/// with SHA-256 verification and offline local caching for mountain use.
class GitHubFirmwareReleaseClient implements FirmwareReleaseClient {
  GitHubFirmwareReleaseClient({Directory? cacheDirectory})
      : _overrideCacheDir = cacheDirectory;

  final Directory? _overrideCacheDir;

  Future<Directory?> _resolveCacheDir() async {
    try {
      final base =
          _overrideCacheDir ?? await getApplicationDocumentsDirectory();
      final dir = Directory('${base.path}/firmware_cache');
      if (!dir.existsSync()) {
        await dir.create(recursive: true);
      }
      return dir;
    } catch (_) {
      return null;
    }
  }

  static String _hexDigest(Uint8List bytes) => computeSha256(bytes)
      .map((b) => b.toRadixString(16).padLeft(2, '0'))
      .join();

  static void _validateBinary(Uint8List bytes, FirmwareReleaseInfo release) {
    if (bytes.isEmpty) {
      throw const FormatException('Binaire firmware téléchargé vide.');
    }
    if (bytes.first != BleOtaService.esp32ImageMagic) {
      throw FormatException(
        'En-tête binaire ESP32 invalide (0x${bytes.first.toRadixString(16).toUpperCase()} != 0xE9).',
      );
    }
    final expected = release.expectedSha256;
    if (expected != null && expected.isNotEmpty) {
      final actual = _hexDigest(bytes);
      if (actual != expected.toLowerCase()) {
        throw FormatException(
          'SHA-256 invalide après téléchargement '
          '(attendu ${expected.substring(0, 8)}..., reçu ${actual.substring(0, 8)}...).',
        );
      }
    }
  }

  Future<Uint8List> _httpGetBytes(
    Uri uri, {
    String accept = 'application/octet-stream',
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12)
      ..userAgent = 'SlopeMobile/0.5.0';
    try {
      final req = await client.getUrl(uri);
      req.headers.set(HttpHeaders.acceptHeader, accept);
      req.followRedirects = true;
      req.maxRedirects = 6;
      final resp = await req.close().timeout(const Duration(seconds: 30));
      if (resp.statusCode != HttpStatus.ok) {
        throw HttpException(
          'GitHub HTTP ${resp.statusCode} pour ${uri.path}',
          uri: uri,
        );
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in resp) {
        builder.add(chunk);
      }
      return builder.takeBytes();
    } finally {
      client.close();
    }
  }

  @override
  Future<FirmwareReleaseInfo?> fetchLatestEsp32Release({
    String repoSlug = FirmwareReleaseClient.defaultRepoSlug,
  }) async {
    final uri = Uri.parse(
      'https://api.github.com/repos/$repoSlug/releases?per_page=15',
    );
    final rawBytes = await _httpGetBytes(
      uri,
      accept: 'application/vnd.github+json',
    );
    final decoded = jsonDecode(utf8.decode(rawBytes));
    if (decoded is! List) {
      return null;
    }

    final selected = FirmwareReleaseInfo.selectFromGitHubReleases(decoded);
    if (selected == null) {
      return null;
    }

    var info = selected.release;
    final manifestUrl = selected.manifestUrl;
    if (manifestUrl != null && manifestUrl.isNotEmpty) {
      try {
        final mBytes = await _httpGetBytes(
          Uri.parse(manifestUrl),
          accept: 'application/json',
        );
        final mDecoded = jsonDecode(utf8.decode(mBytes));
        if (mDecoded is Map<String, dynamic>) {
          info = info.withManifest(mDecoded);
        }
      } catch (_) {
        // Fallback smoothly to GitHub Release metadata if manifest fetch fails.
      }
    }
    return info;
  }

  @override
  Future<Uint8List> downloadFirmware(FirmwareReleaseInfo release) async {
    // 1. Check offline local cache first (verified against expected SHA-256)
    final cacheDir = await _resolveCacheDir();
    final safeName =
        release.fileName.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final cacheFile =
        cacheDir != null ? File('${cacheDir.path}/$safeName') : null;
    if (cacheFile != null && cacheFile.existsSync()) {
      try {
        final cached = await cacheFile.readAsBytes();
        _validateBinary(cached, release);
        return cached;
      } catch (_) {
        // Corrupted or stale cache -> re-download cleanly.
      }
    }

    // 2. Download from GitHub Releases over HTTPS & verify magic + SHA-256
    final bytes = await _httpGetBytes(Uri.parse(release.downloadUrl));
    _validateBinary(bytes, release);

    // 3. Persist in local cache for offline mountain flashing
    if (cacheFile != null) {
      try {
        await cacheFile.writeAsBytes(bytes, flush: true);
      } catch (_) {}
    }
    return bytes;
  }
}
