import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slope_mobile/core/models/ski_session.dart';
import 'package:slope_mobile/core/protocol/slope_protocol.dart';
import 'package:slope_mobile/services/ble_ota_service.dart';
import 'package:slope_mobile/services/slope_controller.dart';
import 'package:slope_mobile/theme/coros_theme.dart';
import 'package:slope_mobile/ui/widgets/coros_charts.dart';
import 'package:slope_mobile/ui/widgets/live_hud_widgets.dart';
import 'package:slope_mobile/ui/widgets/ski_discipline_icon.dart';

/// Tab 2: Live session cockpit (Preparation view before start, dedicated
/// high-contrast [LiveRecordingCockpit] with customizable sport HUD and
/// disconnect/stop protections during recording).
class SensorsTab extends StatelessWidget {
  const SensorsTab({required this.controller, super.key});

  final SlopeController controller;

  @override
  Widget build(BuildContext context) {
    final anyRec = controller.anyRecording;
    if (anyRec) {
      return LiveRecordingCockpit(controller: controller);
    }

    final sensorR = controller.sensorFor(BootSide.right);
    final sensorL = controller.sensorFor(BootSide.left);
    final anyConnected = controller.anyConnected;
    final isDumping = controller.isDumping;
    final isOta = controller.isOtaUpdating;
    final otaProgress = controller.otaProgress;
    final totalBlocks = controller.totalFlashBlocks;
    final discipline = controller.selectedDiscipline;
    final settings = controller.settings;
    final dualSyncMs = controller.dualSyncResidualMs;

    final (recLabel, recTone) = isOta
        ? ('↑ OTA BLE', PillTone.amber)
        : isDumping
            ? ('↓ Transfert', PillTone.amber)
            : !anyConnected && !controller.recordPhoneGps
                ? ('Hors ligne', PillTone.muted)
                : ('Prêt', PillTone.muted);

    final activeGear = controller.userProfile.gear
        .where((g) => g.id == controller.userProfile.defaultGearId)
        .firstOrNull;
    final summaryParts = <String>[
      if (settings.recordPhoneGps) 'GPS',
      if (settings.useIphoneBarometer) 'Baro',
      if (settings.audioCoachMode != AudioCoachMode.off)
        'Audio ${settings.audioCoachMode == AudioCoachMode.realtime ? 'live' : 'fin piste'}',
      if (settings.autoPauseSensors) 'Auto-pause',
      if (activeGear != null) activeGear.name,
    ];
    final summaryLine = summaryParts.isEmpty
        ? 'Aucun capteur téléphone actif'
        : summaryParts.join(' · ');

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
        // 0. Post-disconnect Flash recovery suggestion (when drops occurred)
        if (controller.needsFlashRecovery && anyConnected && !isDumping) ...[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: CorosColors.pillAmberBg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: CorosColors.amber.withValues(alpha: 0.5),
              ),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.sd_storage_outlined,
                  size: 18,
                  color: CorosColors.pillAmberText,
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'Des coupures BLE ont eu lieu pendant la dernière sortie. '
                    'Importe la Flash pour récupérer 100 % des blocs sans trou.',
                    style: TextStyle(
                      fontSize: 12,
                      color: CorosColors.pillAmberText,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: controller.runFlashDumpBle,
                  style: TextButton.styleFrom(
                    foregroundColor: CorosColors.pillAmberText,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 30),
                  ),
                  child: const Text('Importer'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],

        // 1. Clean Session Control, Sport Selector & HUD Customizer Card
        CorosCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 6,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('Session', style: CorosText.cardTitle),
                      const SizedBox(width: 8),
                      CorosPill(label: recLabel, tone: recTone),
                    ],
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      InkWell(
                        onTap: isOta
                            ? null
                            : () => showHudCustomizerSheet(context, controller),
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: CorosColors.buttonBg,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.dashboard_customize_outlined,
                                size: 14,
                                color: settings.hasCustomHudLayout(discipline)
                                    ? CorosColors.sky
                                    : CorosColors.muted,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                'HUD',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: settings.hasCustomHudLayout(discipline)
                                      ? CorosColors.sky
                                      : CorosColors.text,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      InkWell(
                        onTap: isOta
                            ? null
                            : () => _showSessionSettingsSheet(context),
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: CorosColors.buttonBg,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.tune,
                                size: 14,
                                color: CorosColors.muted,
                              ),
                              SizedBox(width: 4),
                              Text(
                                'Réglages',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: CorosColors.text,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SkiDisciplineSelectorGrid(
                selected: discipline,
                enabled: !isOta,
                onSelected: controller.setSelectedDiscipline,
              ),
              const SizedBox(height: 10),
              Text(
                summaryLine,
                style: CorosText.subLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 12),
              _ActionButton(
                label: '● Démarrer · ${discipline.label}',
                bgColor: const Color(0xFF1A3F2B),
                fgColor: CorosColors.neonGreen,
                onPressed: (!anyConnected && !controller.recordPhoneGps) ||
                        isDumping ||
                        isOta
                    ? null
                    : controller.startRecordingSession,
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: _ActionButton(
                      label: controller.dumpProgressLabel ??
                          (totalBlocks > 0
                              ? '↓ Importer Flash ($totalBlocks blocs)'
                              : '↓ Importer Flash (.slp)'),
                      onPressed: !anyConnected || isDumping || isOta
                          ? null
                          : controller.runFlashDumpBle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  _ActionButton(
                    label: 'Effacer',
                    fgColor: CorosColors.muted,
                    onPressed: !anyConnected || isDumping || isOta
                        ? null
                        : () => _confirmErase(context),
                  ),
                ],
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

        // 2. BLE Dual-Sensor Card + Sync < 5 ms verification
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
              if (controller.dualSensorsConnected) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: CorosColors.bg,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: CorosColors.grid),
                  ),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      CorosPill(
                        label: dualSyncMs != null
                            ? '⇄ Synchro ${dualSyncMs.toStringAsFixed(1)} ms'
                            : '⇄ Synchro...',
                        tone: switch (controller.dualSyncQuality) {
                          DualSyncQuality.good => PillTone.green,
                          DualSyncQuality.warn => PillTone.amber,
                          DualSyncQuality.poor => PillTone.red,
                          DualSyncQuality.unknown => PillTone.muted,
                        },
                      ),
                      TextButton.icon(
                        onPressed: () =>
                            showShockSyncSheet(context, controller),
                        icon: const Icon(Icons.bolt, size: 15),
                        label: const Text('Test 3 chocs'),
                        style: TextButton.styleFrom(
                          foregroundColor: CorosColors.cyan,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          minimumSize: const Size(0, 28),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 12),
              _SensorRow(
                side: BootSide.right,
                snapshot: sensorR,
                onOtaPressed: sensorR != null &&
                        sensorR.supportsBleOta &&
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
                        !isDumping &&
                        !isOta &&
                        !controller.isDownloadingFirmware
                    ? () => _showOtaSheet(context, BootSide.left)
                    : null,
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 3. Collapsible Raw Signal & BLE Diagnostics (clean pre-run screen)
        CorosCard(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Material(
            type: MaterialType.transparency,
            child: Theme(
              data:
                  Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                tilePadding: const EdgeInsets.symmetric(horizontal: 2),
                childrenPadding: const EdgeInsets.only(bottom: 10),
                iconColor: CorosColors.muted,
                collapsedIconColor: CorosColors.muted,
                title: Row(
                  children: [
                    const Icon(Icons.sensors,
                        size: 16, color: CorosColors.orange),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Signaux bruts & Journal BLE',
                        style: CorosText.cardTitle,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    CorosPill(label: styleLabel, tone: styleTone),
                  ],
                ),
                children: [
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      SizedBox(
                        width: 110,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.baseline,
                              textBaseline: TextBaseline.alphabetic,
                              children: [
                                Text(
                                  vibMg != null ? '$vibMg' : '--',
                                  style: CorosText.smNum,
                                ),
                                const SizedBox(width: 4),
                                const Text('mg', style: CorosText.unit),
                              ],
                            ),
                            const SizedBox(height: 3),
                            const Text(
                              'Vibration 50–190 Hz',
                              style: CorosText.subLabel,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: VibrationSpectrumChart(
                          values: controller.vibHistory,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  CorosRangeGauge(valueMg: (vibMg ?? 0).toDouble()),
                  const Divider(height: 20, color: CorosColors.grid),
                  Row(
                    children: [
                      SizedBox(
                        width: 110,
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
                                  style: CorosText.smNum,
                                ),
                                const SizedBox(width: 4),
                                const Text('g', style: CorosText.unit),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Text(
                              'Roll : ${controller.liveRollDps?.round() ?? '--'} °/s',
                              style: CorosText.subLabel,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: LoadSparkline(values: controller.loadHistory),
                      ),
                    ],
                  ),
                  const Divider(height: 20, color: CorosColors.grid),
                  Builder(
                    builder: (_) {
                      final baroHist = controller.baroAltHistory;
                      final pHpa = controller.liveSensorPressureHpa;
                      final altM = controller.liveSensorBaroAltM;
                      final tempC = controller.liveSensorTempC;
                      var minAlt = 0.0;
                      var maxAlt = 10.0;
                      if (baroHist.isNotEmpty) {
                        minAlt = baroHist.first;
                        maxAlt = baroHist.first;
                        for (final a in baroHist) {
                          if (a < minAlt) {
                            minAlt = a;
                          }
                          if (a > maxAlt) {
                            maxAlt = a;
                          }
                        }
                        if ((maxAlt - minAlt) < 2.0) {
                          final mid = 0.5 * (minAlt + maxAlt);
                          minAlt = mid - 1.0;
                          maxAlt = mid + 1.0;
                        } else {
                          minAlt -= 0.5;
                          maxAlt += 0.5;
                        }
                      }
                      final subLine = altM != null
                          ? 'Alt. ${altM.round()} m'
                              '${tempC != null ? ' · ${tempC.toStringAsFixed(1)}°C' : ''}'
                          : 'Baro BMP390/388';
                      return Row(
                        children: [
                          SizedBox(
                            width: 110,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.baseline,
                                  textBaseline: TextBaseline.alphabetic,
                                  children: [
                                    Text(
                                      pHpa != null
                                          ? pHpa.toStringAsFixed(1)
                                          : '--',
                                      style: CorosText.smNum,
                                    ),
                                    const SizedBox(width: 4),
                                    const Text('hPa', style: CorosText.unit),
                                  ],
                                ),
                                const SizedBox(height: 3),
                                Text(subLine, style: CorosText.subLabel),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: LoadSparkline(
                              values: baroHist,
                              color: CorosColors.gpsFluo,
                              minV: minAlt,
                              maxV: maxAlt,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                  const Divider(height: 20, color: CorosColors.grid),
                  Container(
                    constraints: const BoxConstraints(maxHeight: 120),
                    width: double.infinity,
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
          ),
        ),
      ],
    );
  }

  Future<void> _showSessionSettingsSheet(BuildContext context) async {
    await showCorosBottomSheet<void>(
      context: context,
      padding: const EdgeInsets.fromLTRB(18, 4, 18, 24),
      builder: (sheetCtx) => ListenableBuilder(
        listenable: controller,
        builder: (ctx, _) {
          final s = controller.settings;
          final profile = controller.userProfile;
          final anyRec = controller.anyRecording;

          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(Icons.tune, size: 19, color: CorosColors.sky),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Réglages de la session',
                      style: CorosText.cardTitle,
                    ),
                  ),
                  TextButton(
                    onPressed: () => Navigator.of(sheetCtx).pop(),
                    child: const Text('OK'),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // 1. Sport / Discipline
              const Text('Type de session', style: CorosText.subLabel),
              const SizedBox(height: 6),
              SkiDisciplineSelectorGrid(
                selected: s.defaultDiscipline,
                enabled: !anyRec,
                onSelected: controller.setSelectedDiscipline,
              ),
              const SizedBox(height: 14),

              // 2. Equipment selector
              if (profile.gear.isNotEmpty) ...[
                const Text('Équipement utilisé', style: CorosText.subLabel),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final g in profile.gear)
                      ChoiceChip(
                        label: Text(g.name),
                        selected: profile.defaultGearId == g.id,
                        selectedColor: const Color(0xFF1A3248),
                        backgroundColor: CorosColors.card,
                        labelStyle: TextStyle(
                          fontSize: 12,
                          color: profile.defaultGearId == g.id
                              ? CorosColors.sky
                              : CorosColors.muted,
                          fontWeight: FontWeight.w600,
                        ),
                        side: BorderSide(
                          color: profile.defaultGearId == g.id
                              ? CorosColors.sky.withValues(alpha: 0.6)
                              : CorosColors.grid,
                        ),
                        onSelected: anyRec
                            ? null
                            : (_) => controller.updateUserProfile(
                                  profile.copyWith(defaultGearId: g.id),
                                ),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
              ],

              // 3. Audio coaching
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Son & Coaching vocal',
                      style: CorosText.subLabel,
                    ),
                  ),
                  TextButton.icon(
                    onPressed: s.audioCoachMode == AudioCoachMode.off
                        ? null
                        : controller.testAudioCoachCue,
                    icon: const Icon(Icons.volume_up_outlined, size: 15),
                    label: const Text('Tester'),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 28),
                    ),
                  ),
                ],
              ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final mode in AudioCoachMode.values)
                    ChoiceChip(
                      label: Text(mode.label),
                      selected: s.audioCoachMode == mode,
                      selectedColor: const Color(0xFF1A3248),
                      backgroundColor: CorosColors.card,
                      labelStyle: TextStyle(
                        fontSize: 12,
                        color: s.audioCoachMode == mode
                            ? CorosColors.sky
                            : CorosColors.muted,
                        fontWeight: FontWeight.w600,
                      ),
                      side: BorderSide(
                        color: s.audioCoachMode == mode
                            ? CorosColors.sky.withValues(alpha: 0.6)
                            : CorosColors.grid,
                      ),
                      onSelected: (_) => controller.updateSettings(
                        s.copyWith(audioCoachMode: mode),
                      ),
                    ),
                ],
              ),
              if (s.audioCoachMode != AudioCoachMode.off) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final focus in AudioCoachFocus.values)
                      ChoiceChip(
                        label: Text(focus.label),
                        selected: s.audioCoachFocus == focus,
                        selectedColor: const Color(0xFF1A3248),
                        backgroundColor: CorosColors.card,
                        labelStyle: TextStyle(
                          fontSize: 11.5,
                          color: s.audioCoachFocus == focus
                              ? CorosColors.sky
                              : CorosColors.muted,
                        ),
                        side: BorderSide(
                          color: s.audioCoachFocus == focus
                              ? CorosColors.sky.withValues(alpha: 0.6)
                              : CorosColors.grid,
                        ),
                        onSelected: (_) => controller.updateSettings(
                          s.copyWith(audioCoachFocus: focus),
                        ),
                      ),
                  ],
                ),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  activeTrackColor: CorosColors.sky,
                  title: const Text(
                    'Baisser la musique pendant les annonces',
                    style: TextStyle(fontSize: 13),
                  ),
                  value: s.audioDuckMusic,
                  onChanged: (v) => controller.updateSettings(
                    s.copyWith(audioDuckMusic: v),
                  ),
                ),
              ],
              const Divider(height: 18, color: CorosColors.grid),
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                leading: const Icon(
                  Icons.dashboard_customize_outlined,
                  size: 18,
                  color: CorosColors.sky,
                ),
                title: Text(
                  'Personnaliser l\'écran live (${s.defaultDiscipline.shortLabel})',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: Text(
                  s.hasCustomHudLayout(s.defaultDiscipline)
                      ? 'Disposition personnalisée active'
                      : 'Disposition par défaut du sport',
                  style: CorosText.subLabel,
                ),
                trailing: const Icon(
                  Icons.chevron_right,
                  size: 18,
                  color: CorosColors.muted,
                ),
                onTap: () {
                  Navigator.of(sheetCtx).pop();
                  showHudCustomizerSheet(context, controller).ignore();
                },
              ),
              const Divider(height: 18, color: CorosColors.grid),

              // 4. Phone & Sensor Recording Toggles
              const Text('Capteurs & Carte', style: CorosText.subLabel),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                dense: true,
                activeTrackColor: CorosColors.sky,
                title: const Text(
                  'GPS téléphone (carte temps réel & trace)',
                  style: TextStyle(fontSize: 13),
                ),
                value: s.recordPhoneGps,
                onChanged: anyRec ? null : controller.setRecordPhoneGps,
              ),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                dense: true,
                activeTrackColor: CorosColors.sky,
                title: const Text(
                  'Baromètre iPhone (altitude ±0,1 m)',
                  style: TextStyle(fontSize: 13),
                ),
                value: s.useIphoneBarometer,
                onChanged: anyRec
                    ? null
                    : (v) => controller.updateSettings(
                          s.copyWith(useIphoneBarometer: v),
                        ),
              ),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                dense: true,
                activeTrackColor: CorosColors.sky,
                title: const Text(
                  'Auto-pause capteur (arrêt + télésiège)',
                  style: TextStyle(fontSize: 13),
                ),
                subtitle: Text(
                  s.autoPauseSensors
                      ? 'Activée (idéal ski de piste)'
                      : 'Désactivée (enregistre aussi les montées)',
                  style: CorosText.subLabel,
                ),
                value: s.autoPauseSensors,
                onChanged: controller.setAutoPauseOnSensors,
              ),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                dense: true,
                activeTrackColor: CorosColors.sky,
                title: const Text(
                  'Calque pistes & remontées OpenSnowMap',
                  style: TextStyle(fontSize: 13),
                ),
                value: s.useOpenSkiMap,
                onChanged: (v) => controller.updateSettings(
                  s.copyWith(useOpenSkiMap: v),
                ),
              ),
            ],
          );
        },
      ),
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

    await showCorosBottomSheet<void>(
      context: context,
      padding: const EdgeInsets.fromLTRB(18, 4, 18, 24),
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

          return Column(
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
                  if (st != null) CorosPill(label: 'Actuel ${st.fwVersion}'),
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
                            tone: hasNewer ? PillTone.green : PillTone.muted,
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
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      side.bleName,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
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
