import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slope_mobile/core/protocol/slope_protocol.dart';
import 'package:slope_mobile/services/ble_ota_service.dart';
import 'package:slope_mobile/services/slope_controller.dart';
import 'package:slope_mobile/theme/coros_theme.dart';
import 'package:slope_mobile/ui/widgets/coros_charts.dart';

/// Tab 1: Dual-sensor BLE connection (`SLOPE-R` / `SLOPE-L`), recording controls,
/// FlashDump, BLE-only OTA firmware update, live 50-190 Hz telemetry, and BLE log.
class SensorsTab extends StatelessWidget {
  const SensorsTab({required this.controller, super.key});

  final SlopeController controller;

  @override
  Widget build(BuildContext context) {
    final sensorR = controller.sensorFor(BootSide.right);
    final sensorL = controller.sensorFor(BootSide.left);
    final anyConnected = controller.anyConnected;
    final anyRec = controller.anyRecording;
    final allAutoPaused = controller.allAutoPaused;
    final isDumping = controller.isDumping;
    final isOta = controller.isOtaUpdating;
    final otaProgress = controller.otaProgress;
    final totalBlocks = controller.totalFlashBlocks;

    final (recLabel, recTone) = !anyConnected && !controller.isPhoneRecording
        ? ('Hors ligne', PillTone.muted)
        : isOta
            ? ('↑ OTA BLE...', PillTone.amber)
            : isDumping
                ? ('↓ Transfert...', PillTone.amber)
                : anyRec && allAutoPaused
                    ? ('⏸ Auto-pause', PillTone.amber)
                    : anyRec
                        ? ('● REC actif', PillTone.red)
                        : ('À l\'arrêt', PillTone.green);

    final vibMg = controller.liveVibMg;
    final (styleLabel, styleTone) = vibMg == null
        ? ('En attente', PillTone.muted)
        : vibMg < 100
            ? ('Carving propre', PillTone.green)
            : vibMg > 250
                ? ('Dérapage', PillTone.red)
                : ('Mixte', PillTone.amber);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
      children: [
        // 1. BLE Sensors Card
        CorosCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Row(
                      children: [
                        Icon(
                          Icons.bluetooth,
                          size: 17,
                          color: CorosColors.cyan,
                        ),
                        SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Capteurs Chaussures (BLE)',
                            style: CorosText.cardTitle,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  CorosPill(
                    label: controller.isBleSupported
                        ? 'BLE 5 Natif'
                        : 'Mode Hors-ligne',
                    tone: controller.isBleSupported
                        ? PillTone.green
                        : PillTone.amber,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _SensorConnectButton(
                      sideLabel: 'SLOPE-R',
                      isConnected: sensorR != null,
                      isScanning: controller.isScanning,
                      onPressed: controller.isScanning || isOta
                          ? null
                          : () => controller.toggleSensorConnection(
                                BootSide.right,
                              ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _SensorConnectButton(
                      sideLabel: 'SLOPE-L',
                      isConnected: sensorL != null,
                      isScanning: controller.isScanning,
                      onPressed: controller.isScanning || isOta
                          ? null
                          : () => controller.toggleSensorConnection(
                                BootSide.left,
                              ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _SensorRow(
                side: BootSide.right,
                snapshot: sensorR,
                onOtaPressed: sensorR != null &&
                        sensorR.supportsBleOta &&
                        !anyRec &&
                        !isDumping &&
                        !isOta &&
                        !controller.isDownloadingFirmware
                    ? () => _showOtaSheet(context, BootSide.right)
                    : null,
              ),
              const Divider(height: 1, color: CorosColors.grid),
              _SensorRow(
                side: BootSide.left,
                snapshot: sensorL,
                onOtaPressed: sensorL != null &&
                        sensorL.supportsBleOta &&
                        !anyRec &&
                        !isDumping &&
                        !isOta &&
                        !controller.isDownloadingFirmware
                    ? () => _showOtaSheet(context, BootSide.left)
                    : null,
              ),
            ],
          ),
        ),
        if (otaProgress != null) ...[
          const SizedBox(height: 12),
          _OtaProgressCard(
            progress: otaProgress,
            onAbort: controller.abortFirmwareOta,
            onDismiss: controller.clearOtaStatus,
          ),
        ],
        const SizedBox(height: 12),

        // 2. Recording & FlashDump Card
        CorosCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Row(
                      children: [
                        const Flexible(
                          child: Text(
                            'Enregistrement & Flash',
                            style: CorosText.cardTitle,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        CorosPill(label: recLabel, tone: recTone),
                      ],
                    ),
                  ),
                  Text(
                    controller.lastSyncRttMs != null
                        ? 'RTT: ${controller.lastSyncRttMs!.toStringAsFixed(1)} ms'
                        : 'RTT: -- ms',
                    style: CorosText.subLabel,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      controller.isPhoneRecording && controller.recordPhoneGps
                          ? 'GPS téléphone actif (${controller.recordedGpsPoints} pts)'
                          : 'Enregistrer la trace GPS téléphone',
                      style: CorosText.subLabel,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Switch.adaptive(
                    value: controller.recordPhoneGps,
                    activeTrackColor: CorosColors.corosRed,
                    onChanged: anyRec ? null : controller.setRecordPhoneGps,
                  ),
                ],
              ),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      controller.settings.autoPauseSensors
                          ? 'Auto-pause Piste (arrêt + télésiège BMP390)'
                          : 'Mode Rando / Fond (montées enregistrées)',
                      style: CorosText.subLabel,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Switch.adaptive(
                    value: controller.settings.autoPauseSensors,
                    activeTrackColor: CorosColors.neonGreen,
                    onChanged: isOta ? null : controller.setAutoPauseOnSensors,
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  CorosPill(
                    label: controller.isBarometerActive &&
                            controller.liveBaroPressureHpa != null
                        ? 'Baro ${controller.liveBaroPressureHpa!.round()} hPa'
                            ' (${controller.liveBaroAltDeltaM?.toStringAsFixed(1) ?? '0.0'} m)'
                        : controller.settings.useIphoneBarometer
                            ? 'Baro iPhone ON'
                            : 'Baro OFF',
                    tone: controller.settings.useIphoneBarometer
                        ? PillTone.green
                        : PillTone.muted,
                  ),
                  CorosPill(
                    label: 'Audio: ${controller.settings.audioCoachMode.label}',
                    tone: controller.settings.audioCoachMode.id == 'off'
                        ? PillTone.muted
                        : PillTone.amber,
                  ),
                  if (controller.settings.autoPauseSensors)
                    const CorosPill(label: 'Auto-pause', tone: PillTone.green),
                  if (controller.lastAudioCue != null)
                    CorosPill(
                      label: '🔊 ${controller.lastAudioCue!}',
                      tone: PillTone.green,
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: _ActionButton(
                      label: anyRec
                          ? (allAutoPaused ? '⏸ Auto-pause' : '● En cours...')
                          : '● Start Rec',
                      bgColor: anyRec
                          ? CorosColors.pillRedBg
                          : const Color(0xFF1A3F2B),
                      fgColor: anyRec
                          ? CorosColors.pillRedText
                          : CorosColors.neonGreen,
                      onPressed:
                          (!anyConnected && !controller.recordPhoneGps) ||
                                  anyRec ||
                                  isDumping ||
                                  isOta
                              ? null
                              : controller.startRecordingSession,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _ActionButton(
                      label: '■ Stop',
                      bgColor:
                          anyRec ? CorosColors.corosRed : CorosColors.buttonBg,
                      onPressed: !anyRec || isDumping || isOta
                          ? null
                          : controller.stopRecordingSession,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _ActionButton(
                      label: 'Effacer',
                      onPressed: !anyConnected || anyRec || isDumping || isOta
                          ? null
                          : () => _confirmErase(context),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              _ActionButton(
                label: controller.dumpProgressLabel ??
                    (totalBlocks > 0
                        ? '↓ Télécharger & Analyser Flash ($totalBlocks blocs)'
                        : '↓ Télécharger & Analyser Flash (.slp)'),
                bgColor: const Color(0xFF143044),
                fgColor: CorosColors.sky,
                onPressed: !anyConnected || isDumping || isOta
                    ? null
                    : controller.runFlashDumpBle,
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 3. Live Snow Vibration Card (50-190 Hz)
        CorosCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Row(
                      children: [
                        Icon(Icons.bolt, size: 17, color: CorosColors.orange),
                        SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Vibration Neige (50–190 Hz)',
                            style: CorosText.cardTitle,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  CorosPill(label: styleLabel, tone: styleTone),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  SizedBox(
                    width: 118,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            Text(
                              vibMg != null ? '$vibMg' : '--',
                              style: CorosText.medNum,
                            ),
                            const SizedBox(width: 4),
                            const Text('mg', style: CorosText.unit),
                          ],
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'RMS Haute Fréquence',
                          style: CorosText.subLabel,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: VibrationSpectrumChart(
                      values: controller.vibHistory,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              CorosRangeGauge(valueMg: (vibMg ?? 0).toDouble()),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 4. Centrifugal Load & Roll Rate Card
        CorosCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Row(
                children: [
                  Icon(Icons.show_chart, size: 17, color: CorosColors.magenta),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Charge & Vitesse de Roulis (104 Hz)',
                      style: CorosText.cardTitle,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  SizedBox(
                    width: 118,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            Text(
                              controller.liveLoadG != null
                                  ? controller.liveLoadG!.toStringAsFixed(2)
                                  : '--',
                              style: CorosText.medNum,
                            ),
                            const SizedBox(width: 4),
                            const Text('g', style: CorosText.unit),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Roll : ${controller.liveRollDps?.round() ?? '--'} °/s',
                          style: CorosText.subLabel,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: LoadSparkline(values: controller.loadHistory),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 5. Compact BLE Diagnostic Log
        CorosCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Journal BLE', style: CorosText.cardTitle),
              const SizedBox(height: 8),
              Container(
                constraints: const BoxConstraints(maxHeight: 130),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: CorosColors.bg,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: SingleChildScrollView(
                  child: Text(
                    controller.bleLogs.join('\n'),
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11,
                      color: CorosColors.muted,
                      height: 1.4,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _confirmErase(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: CorosColors.cardElev,
        title: const Text('Effacer la mémoire Flash ?'),
        content: const Text(
          'Toutes les données enregistrées dans la Flash des capteurs connectés '
          'seront définitivement supprimées.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: TextButton.styleFrom(foregroundColor: CorosColors.corosRed),
            child: const Text('Effacer'),
          ),
        ],
      ),
    );
    if (confirmed ?? false) {
      await controller.eraseSensorsFlash();
    }
  }

  Future<void> _showOtaSheet(BuildContext context, BootSide side) async {
    if (controller.latestFirmwareRelease == null &&
        !controller.isCheckingFirmwareRelease) {
      // Trigger async GitHub check as the sheet opens.
      controller.checkLatestFirmwareRelease().ignore();
    }

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: CorosColors.cardElev,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (sheetCtx) => ListenableBuilder(
        listenable: controller,
        builder: (ctx, _) {
          final snap = controller.sensorFor(side);
          final st = snap?.status;
          final rel = controller.latestFirmwareRelease;
          final checking = controller.isCheckingFirmwareRelease;
          final downloading = controller.isDownloadingFirmware;
          final err = controller.firmwareReleaseError;
          final hasNewer = rel != null && rel.isNewerThan(st);

          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.system_update_alt,
                        size: 20,
                        color: CorosColors.cyan,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Mise à jour BLE · ${side.bleName}',
                          style: CorosText.cardTitle,
                        ),
                      ),
                      if (st != null)
                        CorosPill(label: 'Actuel ${st.fwVersion}'),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: CorosColors.card,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: CorosColors.grid),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            const Icon(
                              Icons.cloud_download_outlined,
                              size: 16,
                              color: CorosColors.sky,
                            ),
                            const SizedBox(width: 6),
                            const Expanded(
                              child: Text(
                                'GitHub Releases (ESP32-C3)',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            IconButton(
                              onPressed: checking
                                  ? null
                                  : controller.checkLatestFirmwareRelease,
                              tooltip: 'Vérifier les mises à jour',
                              icon: checking
                                  ? const SizedBox(
                                      width: 14,
                                      height: 14,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: CorosColors.cyan,
                                      ),
                                    )
                                  : const Icon(Icons.refresh, size: 17),
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(
                                minWidth: 28,
                                minHeight: 28,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        if (checking && rel == null)
                          const Text(
                            'Recherche de la dernière version sur GitHub...',
                            style: CorosText.subLabel,
                          )
                        else if (rel != null) ...[
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            children: [
                              CorosPill(
                                label: hasNewer
                                    ? 'Nouvelle ${rel.displayVersion}'
                                    : '${rel.displayVersion} (à jour)',
                                tone:
                                    hasNewer ? PillTone.green : PillTone.muted,
                              ),
                              CorosPill(
                                label:
                                    '${(rel.sizeBytes / 1024).toStringAsFixed(0)} Ko',
                              ),
                              if (rel.expectedSha256 != null)
                                const CorosPill(
                                  label: 'SHA-256 vérifié',
                                  tone: PillTone.green,
                                ),
                            ],
                          ),
                          if (rel.releaseNotes.isNotEmpty) ...[
                            const SizedBox(height: 6),
                            Text(
                              rel.releaseNotes,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: CorosText.subLabel,
                            ),
                          ],
                          const SizedBox(height: 10),
                          _ActionButton(
                            label: downloading
                                ? 'Téléchargement GitHub...'
                                : hasNewer
                                    ? '↓ Télécharger ${rel.displayVersion} & Flasher (BLE)'
                                    : '↓ Réinstaller ${rel.displayVersion} (BLE)',
                            bgColor: const Color(0xFF123247),
                            fgColor: CorosColors.cyan,
                            onPressed: downloading || controller.isOtaUpdating
                                ? null
                                : () {
                                    Navigator.of(sheetCtx).pop();
                                    controller
                                        .downloadAndInstallReleaseOta(
                                          side: side,
                                          release: rel,
                                        )
                                        .ignore();
                                  },
                          ),
                        ] else if (err != null)
                          Text(
                            err,
                            style: const TextStyle(
                              fontSize: 12,
                              color: CorosColors.coral,
                            ),
                          )
                        else
                          const Text(
                            'Aucune release firmware trouvée.',
                            style: CorosText.subLabel,
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  _ActionButton(
                    label: 'Importer un fichier .bin local (PlatformIO)',
                    onPressed: downloading || controller.isOtaUpdating
                        ? null
                        : () {
                            Navigator.of(sheetCtx).pop();
                            _pickAndStartOta(context, side).ignore();
                          },
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    '100 % Bluetooth (~25-40 s) · LED violet/cyan · Rollback matériel anti-brick',
                    textAlign: TextAlign.center,
                    style: CorosText.subLabel,
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _pickAndStartOta(BuildContext context, BootSide side) async {
    final picked = await FilePicker.platform.pickFiles(
      dialogTitle: 'Sélectionner firmware.bin (${side.bleName})',
      type: FileType.custom,
      allowedExtensions: const ['bin'],
      withData: true,
    );
    if (picked == null || picked.files.isEmpty) {
      return;
    }
    final file = picked.files.first;
    var bytes = file.bytes;
    if (bytes == null && file.path != null) {
      bytes = await File(file.path!).readAsBytes();
    }
    if (bytes == null || bytes.isEmpty) {
      return;
    }

    if (!context.mounted) {
      return;
    }
    final sizeKb = (bytes.length / 1024.0).toStringAsFixed(1);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: CorosColors.cardElev,
        title: Text('Mettre à jour ${side.bleName} ?'),
        content: Text(
          'Fichier : ${file.name} ($sizeKb Ko)\n\n'
          'Le transfert se fait uniquement en Bluetooth (~30-45 s). '
          'La LED du capteur clignotera en violet/cyan. '
          'En cas d\'erreur, le rollback matériel conserve automatiquement '
          'l\'ancienne version.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: TextButton.styleFrom(foregroundColor: CorosColors.cyan),
            child: const Text('Flasher (BLE)'),
          ),
        ],
      ),
    );
    if (confirmed ?? false) {
      await controller.startFirmwareOta(
        side: side,
        firmwareBytes: bytes,
        fileName: file.name,
      );
    }
  }
}

class _SensorRow extends StatelessWidget {
  const _SensorRow({
    required this.side,
    required this.snapshot,
    this.onOtaPressed,
  });

  final BootSide side;
  final SensorConnectionSnapshot? snapshot;
  final VoidCallback? onOtaPressed;

  @override
  Widget build(BuildContext context) {
    final st = snapshot?.status;
    final (pillText, pillTone) = snapshot == null
        ? ('Déconnecté', PillTone.muted)
        : (st != null && st.isOtaActive)
            ? ('↑ OTA', PillTone.amber)
            : (st != null && st.isRecording && st.isAutoPaused)
                ? ('⏸ Pause auto', PillTone.amber)
                : (st != null && st.isRecording)
                    ? ('● REC', PillTone.red)
                    : ('Connecté', PillTone.green);

    final baroText = st != null && st.hasBaro && st.pressurePa != null
        ? ' · ${(st.pressurePa! / 100.0).toStringAsFixed(1)} hPa'
        : '';

    final meta = snapshot == null
        ? (side == BootSide.left
            ? 'Optionnel (mode bi-capteur)'
            : 'En attente de connexion BLE...')
        : st != null
            ? 'FW ${st.fwVersion} · ${st.isSimulated ? 'SIM' : 'LSM6DS3'} · '
                '${st.tempC.toStringAsFixed(1)}°C$baroText · '
                'Flash: ${st.flashBlocksUsed} blocs'
            : '${snapshot!.deviceName} · Lecture statut...';

    final batt = st == null
        ? '-- V'
        : st.battMv > 0
            ? '${(st.battMv / 1000.0).toStringAsFixed(2)} V'
            : 'USB';

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      side.bleName,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 8),
                    CorosPill(label: pillText, tone: pillTone),
                  ],
                ),
                const SizedBox(height: 3),
                Text(meta, style: CorosText.subLabel),
              ],
            ),
          ),
          if (snapshot != null && snapshot!.supportsBleOta) ...[
            const SizedBox(width: 6),
            IconButton(
              onPressed: onOtaPressed,
              tooltip: 'Mise à jour firmware BLE (.bin)',
              icon: const Icon(Icons.system_update_alt, size: 18),
              color: CorosColors.cyan,
              style: IconButton.styleFrom(
                backgroundColor: const Color(0xFF123247),
                disabledBackgroundColor: CorosColors.buttonBg,
                padding: const EdgeInsets.all(6),
                minimumSize: const Size(32, 32),
              ),
            ),
          ],
          const SizedBox(width: 8),
          Text(
            batt,
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: CorosColors.unit,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _OtaProgressCard extends StatelessWidget {
  const _OtaProgressCard({
    required this.progress,
    required this.onAbort,
    required this.onDismiss,
  });

  final OtaProgress progress;
  final VoidCallback onAbort;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final pct = (progress.fraction * 100.0).round();
    final isErr = progress.stage == OtaStage.failed;
    final isDone = progress.stage == OtaStage.completed ||
        progress.stage == OtaStage.rebooting;
    final accent = isErr
        ? CorosColors.corosRed
        : isDone
            ? CorosColors.neonGreen
            : CorosColors.cyan;
    final eta = progress.etaSeconds;
    final etaStr = eta != null ? ' · ~${eta}s restantes' : '';

    return CorosCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.system_update_alt, size: 17, color: accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Mise à jour BLE ${progress.side.bleName} · $pct%',
                  style: CorosText.cardTitle,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (progress.isRunning)
                TextButton(
                  onPressed: onAbort,
                  style: TextButton.styleFrom(
                    foregroundColor: CorosColors.coral,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 28),
                  ),
                  child: const Text('Annuler'),
                )
              else
                TextButton(
                  onPressed: onDismiss,
                  style: TextButton.styleFrom(
                    foregroundColor: CorosColors.muted,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 28),
                  ),
                  child: const Text('Fermer'),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '${progress.fileName}$etaStr',
            style: CorosText.subLabel,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: progress.stage == OtaStage.preparing ||
                      progress.stage == OtaStage.verifying
                  ? null
                  : progress.fraction,
              minHeight: 7,
              backgroundColor: CorosColors.buttonBg,
              color: accent,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            progress.errorMessage ?? progress.statusMessage,
            style: TextStyle(
              fontSize: 12,
              color: isErr ? CorosColors.coral : CorosColors.text,
            ),
          ),
        ],
      ),
    );
  }
}

class _SensorConnectButton extends StatelessWidget {
  const _SensorConnectButton({
    required this.sideLabel,
    required this.isConnected,
    required this.isScanning,
    required this.onPressed,
  });

  final String sideLabel;
  final bool isConnected;
  final bool isScanning;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final bgColor =
        isConnected ? CorosColors.pillRedBg : const Color(0xFF123247);
    final fgColor = isConnected ? CorosColors.pillRedText : CorosColors.cyan;
    final borderColor = isConnected
        ? CorosColors.coral.withValues(alpha: 0.55)
        : CorosColors.cyan.withValues(alpha: 0.5);

    return ElevatedButton(
      onPressed: onPressed,
      style: ElevatedButton.styleFrom(
        backgroundColor: bgColor,
        foregroundColor: fgColor,
        disabledBackgroundColor: bgColor.withValues(alpha: 0.45),
        disabledForegroundColor: fgColor.withValues(alpha: 0.55),
        elevation: 0,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: borderColor),
        ),
        textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (isScanning && !isConnected)
            SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: fgColor,
              ),
            )
          else
            Icon(
              isConnected
                  ? Icons.bluetooth_disabled
                  : Icons.bluetooth_searching,
              size: 16,
            ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              isConnected ? 'Déconnecter $sideLabel' : 'Connecter $sideLabel',
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.label,
    required this.onPressed,
    this.bgColor = CorosColors.buttonBg,
    this.fgColor = CorosColors.text,
  });

  final String label;
  final VoidCallback? onPressed;
  final Color bgColor;
  final Color fgColor;

  @override
  Widget build(BuildContext context) => ElevatedButton(
        onPressed: onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: bgColor,
          foregroundColor: fgColor,
          disabledBackgroundColor: bgColor.withValues(alpha: 0.4),
          disabledForegroundColor: fgColor.withValues(alpha: 0.45),
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          textStyle:
              const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
        ),
        child: Text(label, textAlign: TextAlign.center, maxLines: 2),
      );
}
