import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:slope_mobile/core/protocol/slope_protocol.dart';
import 'package:slope_mobile/services/ble_transport.dart';

/// Lifecycle phase of a BLE-only firmware OTA update.
enum OtaStage {
  preparing,
  transferring,
  verifying,
  rebooting,
  completed,
  aborted,
  failed,
}

/// Immutable progress snapshot emitted during a BLE-only OTA update.
class OtaProgress {
  const OtaProgress({
    required this.side,
    required this.fileName,
    required this.stage,
    required this.bytesSent,
    required this.totalBytes,
    required this.statusMessage,
    this.bytesPerSecond = 0.0,
    this.retries = 0,
    this.errorMessage,
  });

  final BootSide side;
  final String fileName;
  final OtaStage stage;
  final int bytesSent;
  final int totalBytes;
  final String statusMessage;
  final double bytesPerSecond;
  final int retries;
  final String? errorMessage;

  double get fraction =>
      totalBytes > 0 ? (bytesSent / totalBytes).clamp(0.0, 1.0) : 0.0;

  int? get etaSeconds {
    if (stage != OtaStage.transferring || bytesPerSecond <= 1.0) {
      return null;
    }
    final remaining = math.max(0, totalBytes - bytesSent);
    return (remaining / bytesPerSecond).ceil();
  }

  bool get isRunning =>
      stage == OtaStage.preparing ||
      stage == OtaStage.transferring ||
      stage == OtaStage.verifying ||
      stage == OtaStage.rebooting;

  bool get isSuccess =>
      stage == OtaStage.rebooting || stage == OtaStage.completed;
}

/// BLE-only firmware updater for Seeed XIAO ESP32-C3 (v0.5.0+).
///
/// Streams a raw PlatformIO `firmware.bin` image over `OtaControl` (`0007`) and
/// `OtaData` (`0008`) using 4 KB windowed WriteWithoutResponse + automatic
/// packet-loss resynchronization and full SHA-256 verification before reboot.
class BleOtaService {
  BleOtaService({
    this.windowBytes = SlopeProtocol.otaDefaultWindowBytes,
    this.chunkDelay = const Duration(milliseconds: 2),
    this.windowAckTimeout = const Duration(milliseconds: 2500),
    this.commitTimeout = const Duration(seconds: 6),
    this.maxWindowRetries = 6,
  });

  /// ESP-IDF application binary magic byte (`ESP_IMAGE_HEADER_MAGIC`).
  static const int esp32ImageMagic = 0xE9;

  final int windowBytes;
  final Duration chunkDelay;
  final Duration windowAckTimeout;
  final Duration commitTimeout;
  final int maxWindowRetries;

  bool _cancelRequested = false;

  void requestCancel() {
    _cancelRequested = true;
  }

  /// Executes a complete BLE-only OTA update on [handle].
  Future<OtaProgress> performUpdate({
    required BootSide side,
    required SlopeBleDeviceHandle handle,
    required Uint8List firmwareBytes,
    required String fileName,
    required void Function(OtaProgress progress) onProgress,
    void Function(String log)? onLog,
    bool verifyEsp32Header = true,
  }) async {
    _cancelRequested = false;

    OtaProgress emit({
      required OtaStage stage,
      required int bytesSent,
      required String statusMessage,
      double bytesPerSecond = 0.0,
      int retries = 0,
      String? errorMessage,
    }) {
      final p = OtaProgress(
        side: side,
        fileName: fileName,
        stage: stage,
        bytesSent: bytesSent,
        totalBytes: firmwareBytes.length,
        statusMessage: statusMessage,
        bytesPerSecond: bytesPerSecond,
        retries: retries,
        errorMessage: errorMessage,
      );
      onProgress(p);
      return p;
    }

    if (!handle.supportsBleOta) {
      return emit(
        stage: OtaStage.failed,
        bytesSent: 0,
        statusMessage: 'OTA BLE non supporté',
        errorMessage:
            'Ce capteur ne dispose pas du service OTA BLE (firmware >= v0.5 requis).',
      );
    }

    if (firmwareBytes.isEmpty) {
      return emit(
        stage: OtaStage.failed,
        bytesSent: 0,
        statusMessage: 'Fichier vide',
        errorMessage: 'Le fichier firmware sélectionné est vide.',
      );
    }

    if (verifyEsp32Header && firmwareBytes.first != esp32ImageMagic) {
      return emit(
        stage: OtaStage.failed,
        bytesSent: 0,
        statusMessage: 'Image invalide',
        errorMessage:
            'Fichier non reconnu comme binaire ESP32-C3 (magic 0x${firmwareBytes.first.toRadixString(16).toUpperCase()} != 0xE9).',
      );
    }

    emit(
      stage: OtaStage.preparing,
      bytesSent: 0,
      statusMessage: 'Calcul SHA-256 & préparation capteur...',
    );

    final digest = computeSha256(firmwareBytes);
    final shaPreview =
        digest.take(4).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    onLog?.call(
      'OTA ${side.bleName}: $fileName (${firmwareBytes.length} o, sha256=$shaPreview...)',
    );

    final ackQueue = <SlopeOtaAck>[];
    Completer<SlopeOtaAck>? ackWaiter;
    var disconnected = false;

    final ackSub = handle.otaControlNotifications.listen((bytes) {
      try {
        final ack = parseOtaAck(bytes);
        if (ackWaiter != null && !ackWaiter!.isCompleted) {
          ackWaiter!.complete(ack);
          ackWaiter = null;
        } else {
          ackQueue.add(ack);
        }
      } catch (_) {}
    });

    final connSub = handle.connectionStream.listen((connected) {
      if (!connected) {
        disconnected = true;
        if (ackWaiter != null && !ackWaiter!.isCompleted) {
          ackWaiter!.completeError(
            StateError('Connexion BLE perdue pendant la mise à jour OTA.'),
          );
          ackWaiter = null;
        }
      }
    });

    Future<SlopeOtaAck> waitNextAck(Duration timeout) async {
      if (ackQueue.isNotEmpty) {
        return ackQueue.removeAt(0);
      }
      if (disconnected) {
        throw StateError('Connexion BLE perdue pendant la mise à jour OTA.');
      }
      final completer = Completer<SlopeOtaAck>();
      ackWaiter = completer;
      try {
        return await completer.future.timeout(timeout);
      } finally {
        if (identical(ackWaiter, completer)) {
          ackWaiter = null;
        }
      }
    }

    final transferWatch = Stopwatch();
    var offset = 0;
    var retries = 0;

    try {
      // 1. Send START command (39 bytes)
      ackQueue.clear();
      await handle.writeOtaControl(
        encodeOtaStart(
          totalSize: firmwareBytes.length,
          sha256Digest: digest,
          windowBytes: windowBytes,
        ),
      );

      final startAck = await waitNextAck(const Duration(seconds: 4));
      if (startAck.status != OtaStatus.okReady) {
        final msg = startAck.status?.message ??
            'Refus START (code 0x${startAck.rawStatusCode.toRadixString(16)})';
        return emit(
          stage: OtaStage.failed,
          bytesSent: 0,
          statusMessage: 'Démarrage refusé',
          errorMessage: msg,
        );
      }

      final maxChunk = math.min(
        math.max(20, startAck.maxChunk),
        SlopeProtocol.otaMaxPayloadBytes,
      );
      offset = startAck.nextOffset;
      transferWatch.start();

      emit(
        stage: OtaStage.transferring,
        bytesSent: offset,
        statusMessage: 'Transfert BLE en cours...',
      );

      // 2. Windowed WriteWithoutResponse streaming with automatic resync
      var consecutiveTimeouts = 0;
      while (offset < firmwareBytes.length) {
        if (_cancelRequested) {
          try {
            await handle.writeOtaControl(encodeOtaControl(OtaOpcode.abort));
          } catch (_) {}
          onLog?.call('OTA ${side.bleName}: annulée par l\'utilisateur.');
          return emit(
            stage: OtaStage.aborted,
            bytesSent: offset,
            statusMessage: 'Mise à jour annulée',
            retries: retries,
          );
        }

        ackQueue.clear();
        final windowEnd = math.min(offset + windowBytes, firmwareBytes.length);
        var cursor = offset;
        while (cursor < windowEnd) {
          if (_cancelRequested || disconnected) {
            break;
          }
          final chunkEnd = math.min(cursor + maxChunk, windowEnd);
          final payload = Uint8List.sublistView(
            firmwareBytes,
            cursor,
            chunkEnd,
          );
          await handle.writeOtaData(
            encodeOtaDataChunk(offset: cursor, payload: payload),
          );
          cursor = chunkEnd;
          if (chunkDelay > Duration.zero && cursor < windowEnd) {
            await Future<void>.delayed(chunkDelay);
          }
        }

        if (_cancelRequested) {
          continue;
        }

        try {
          final ack = await waitNextAck(windowAckTimeout);
          if (ack.status == OtaStatus.ackWindow) {
            consecutiveTimeouts = 0;
            if (ack.nextOffset < windowEnd) {
              // Sensor detected a dropped packet and requested resync at exact offset
              retries++;
              onLog?.call(
                'OTA ${side.bleName}: resync automatique @ ${ack.nextOffset} o '
                '(fenêtre attendue $windowEnd o)',
              );
            }
            offset = ack.nextOffset;
            final elapsedS =
                math.max(0.05, transferWatch.elapsedMilliseconds / 1000.0);
            final speedBps = offset / elapsedS;
            emit(
              stage: OtaStage.transferring,
              bytesSent: offset,
              bytesPerSecond: speedBps,
              retries: retries,
              statusMessage: 'Flashage ${(offset / 1024).toStringAsFixed(0)} / '
                  '${(firmwareBytes.length / 1024).toStringAsFixed(0)} Ko '
                  '(${(speedBps / 1024).toStringAsFixed(1)} Ko/s)',
            );
          } else if (ack.status == OtaStatus.aborted) {
            return emit(
              stage: OtaStage.aborted,
              bytesSent: offset,
              statusMessage: 'Mise à jour annulée par le capteur',
              retries: retries,
            );
          } else {
            final msg = ack.status?.message ??
                'Erreur OTA (code 0x${ack.rawStatusCode.toRadixString(16)})';
            return emit(
              stage: OtaStage.failed,
              bytesSent: offset,
              statusMessage: 'Échec transfert',
              retries: retries,
              errorMessage: msg,
            );
          }
        } on TimeoutException {
          consecutiveTimeouts++;
          retries++;
          onLog?.call(
            'OTA ${side.bleName}: timeout ACK fenêtre @ $offset o '
            '(tentative $consecutiveTimeouts/$maxWindowRetries)',
          );
          if (consecutiveTimeouts > maxWindowRetries) {
            try {
              await handle.writeOtaControl(encodeOtaControl(OtaOpcode.abort));
            } catch (_) {}
            return emit(
              stage: OtaStage.failed,
              bytesSent: offset,
              statusMessage: 'Timeout Bluetooth',
              retries: retries,
              errorMessage:
                  'Le capteur ne répond plus sur OtaControl après $maxWindowRetries tentatives.',
            );
          }
        }
      }

      // 3. Finalize & verify SHA-256 on sensor (COMMIT)
      emit(
        stage: OtaStage.verifying,
        bytesSent: firmwareBytes.length,
        bytesPerSecond:
            offset / math.max(0.05, transferWatch.elapsedMilliseconds / 1000.0),
        retries: retries,
        statusMessage: 'Vérification SHA-256 & validation image...',
      );

      ackQueue.clear();
      await handle.writeOtaControl(encodeOtaControl(OtaOpcode.commit));
      final commitAck = await waitNextAck(commitTimeout);

      if (commitAck.status != OtaStatus.commitOkRebooting) {
        final msg = commitAck.status?.message ??
            'Échec COMMIT (code 0x${commitAck.rawStatusCode.toRadixString(16)})';
        return emit(
          stage: OtaStage.failed,
          bytesSent: firmwareBytes.length,
          statusMessage: 'Validation échouée',
          retries: retries,
          errorMessage: msg,
        );
      }

      final elapsedS =
          math.max(0.1, transferWatch.elapsedMilliseconds / 1000.0);
      final avgKbps = (firmwareBytes.length / 1024.0) / elapsedS;
      onLog?.call(
        'OTA ${side.bleName}: SHA-256 OK en ${elapsedS.toStringAsFixed(1)} s '
        '(${avgKbps.toStringAsFixed(1)} Ko/s) — redémarrage capteur !',
      );

      return emit(
        stage: OtaStage.rebooting,
        bytesSent: firmwareBytes.length,
        bytesPerSecond: firmwareBytes.length / elapsedS,
        retries: retries,
        statusMessage:
            'Mise à jour réussie ! Redémarrage du capteur (${elapsedS.toStringAsFixed(1)} s)...',
      );
    } catch (err) {
      return emit(
        stage: OtaStage.failed,
        bytesSent: offset,
        statusMessage: 'Erreur OTA',
        retries: retries,
        errorMessage: '$err',
      );
    } finally {
      await ackSub.cancel();
      await connSub.cancel();
    }
  }
}
