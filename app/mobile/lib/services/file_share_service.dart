import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:share_plus/share_plus.dart';

/// Result of a user picking a local `.slp`, `.fit`, or `.gpx` file.
class PickedTelemetryFile {
  const PickedTelemetryFile({required this.name, required this.bytes});

  final String name;
  final Uint8List bytes;
}

/// Handles native file picking (iOS Files / Android / Linux) and Share Sheet exports.
class FileShareService {
  /// Opens the native file picker filtered to `.slp`, `.fit`, and `.gpx`.
  Future<PickedTelemetryFile?> pickTelemetryFile() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['slp', 'fit', 'gpx'],
      withData: true,
    );
    if (result == null || result.files.isEmpty) {
      return null;
    }
    final picked = result.files.first;
    Uint8List? bytes = picked.bytes;
    if (bytes == null && picked.path != null) {
      bytes = await File(picked.path!).readAsBytes();
    }
    if (bytes == null) {
      return null;
    }
    return PickedTelemetryFile(name: picked.name, bytes: bytes);
  }

  /// Shares one or more exported files via the native OS Share Sheet.
  Future<void> shareFiles(
    List<String> paths, {
    String? subject,
    String? text,
  }) async {
    await Share.shareXFiles(
      [for (final p in paths) XFile(p)],
      subject: subject,
      text: text,
    );
  }

  /// Shares plain text (e.g. formatted Strava summary).
  Future<void> shareText(String text, {String? subject}) async {
    await Share.share(text, subject: subject);
  }
}
