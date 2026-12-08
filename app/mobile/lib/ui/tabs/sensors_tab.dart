import 'package:material_ui/material_ui.dart';
import 'package:slope_mobile/core/protocol/slope_protocol.dart';
import 'package:slope_mobile/services/slope_controller.dart';
import 'package:slope_mobile/theme/coros_theme.dart';
import 'package:slope_mobile/ui/widgets/coros_charts.dart';

/// Tab 1: Dual-sensor BLE connection (`SLOPE-R` / `SLOPE-L`), recording controls,
/// FlashDump, live 50-190 Hz vibration & centrifugal load telemetry, and BLE log.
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
    final totalBlocks = controller.totalFlashBlocks;

    final (recLabel, recTone) = !anyConnected && !controller.isPhoneRecording
        ? ('Hors ligne', PillTone.muted)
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
                      onPressed: controller.isScanning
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
                      onPressed: controller.isScanning
                          ? null
                          : () => controller.toggleSensorConnection(
                                BootSide.left,
                              ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _SensorRow(side: BootSide.right, snapshot: sensorR),
              const Divider(height: 1, color: CorosColors.grid),
              _SensorRow(side: BootSide.left, snapshot: sensorL),
            ],
          ),
        ),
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
                                  isDumping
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
                      onPressed: !anyRec || isDumping
                          ? null
                          : controller.stopRecordingSession,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _ActionButton(
                      label: 'Effacer',
                      onPressed: !anyConnected || anyRec || isDumping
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
                onPressed: !anyConnected || isDumping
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
}

class _SensorRow extends StatelessWidget {
  const _SensorRow({required this.side, required this.snapshot});

  final BootSide side;
  final SensorConnectionSnapshot? snapshot;

  @override
  Widget build(BuildContext context) {
    final st = snapshot?.status;
    final (pillText, pillTone) = snapshot == null
        ? ('Déconnecté', PillTone.muted)
        : (st != null && st.isRecording && st.isAutoPaused)
            ? ('⏸ Pause auto', PillTone.amber)
            : (st != null && st.isRecording)
                ? ('● REC', PillTone.red)
                : ('Connecté', PillTone.green);

    final meta = snapshot == null
        ? (side == BootSide.left
            ? 'Optionnel (mode bi-capteur)'
            : 'En attente de connexion BLE...')
        : st != null
            ? 'FW ${st.fwVersion} · ${st.isSimulated ? 'SIM' : 'LSM6DS3'} · '
                '${st.tempC.toStringAsFixed(1)}°C · Flash: ${st.flashBlocksUsed} blocs'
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
