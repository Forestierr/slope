import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:slope_mobile/core/models/ski_session.dart';
import 'package:slope_mobile/core/protocol/slope_protocol.dart';
import 'package:slope_mobile/services/slope_controller.dart';
import 'package:slope_mobile/theme/coros_theme.dart';
import 'package:slope_mobile/ui/widgets/coros_charts.dart';

/// Tab 3: COROS-style Profile, swipeable BLE sensor carousel (`SLOPE-R`/`SLOPE-L`),
/// ski gear quiver, personal records, audio coaching & iPhone barometer settings,
/// sync integrations, and 3D Simulator / raw files lab.
class ProfileTab extends StatefulWidget {
  const ProfileTab({
    required this.controller,
    required this.onRunSimulation,
    super.key,
  });

  final SlopeController controller;
  final void Function(String mode) onRunSimulation;

  @override
  State<ProfileTab> createState() => _ProfileTabState();
}

class _ProfileTabState extends State<ProfileTab> {
  final PageController _carouselController = PageController(
    viewportFraction: 0.94,
  );
  int _carouselIndex = 0;

  @override
  void dispose() {
    _carouselController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final profile = c.userProfile;
    final settings = c.settings;
    final pr = c.personalRecords;
    final sensorR = c.sensorFor(BootSide.right);
    final sensorL = c.sensorFor(BootSide.left);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
      children: [
        // 1. User Profile Header Card
        CorosCard(
          elevated: true,
          child: Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: const LinearGradient(
                    colors: [Color(0xFF1F3B57), Color(0xFF132236)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  border: Border.all(
                    color: CorosColors.sky.withValues(alpha: 0.6),
                    width: 1.5,
                  ),
                ),
                alignment: Alignment.center,
                child: Text(
                  profile.initials,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: CorosColors.text,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      profile.displayName,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${profile.skiLevel} · ${profile.heightCm} cm · ${profile.weightKg} kg',
                      style: CorosText.subLabel,
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Icons.edit_outlined, size: 19),
                color: CorosColors.sky,
                tooltip: 'Modifier le profil',
                onPressed: () => _showEditProfileSheet(context, profile),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 2. COROS-style Swipeable Boot Sensor Carousel
        SizedBox(
          height: 146,
          child: PageView(
            controller: _carouselController,
            onPageChanged: (idx) => setState(() => _carouselIndex = idx),
            children: [
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: _SensorCarouselCard(
                  side: BootSide.right,
                  snapshot: sensorR,
                  isScanning: c.isScanning,
                  onToggle: () => c.toggleSensorConnection(BootSide.right),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(left: 4),
                child: _SensorCarouselCard(
                  side: BootSide.left,
                  snapshot: sensorL,
                  isScanning: c.isScanning,
                  onToggle: () => c.toggleSensorConnection(BootSide.left),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 0; i < 2; i++)
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 4),
                width: _carouselIndex == i ? 16 : 6,
                height: 6,
                decoration: BoxDecoration(
                  color:
                      _carouselIndex == i ? CorosColors.sky : CorosColors.grid,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
          ],
        ),
        const SizedBox(height: 14),

        // 3. Group 1: Equipment & Records
        CorosCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              _SettingsMenuRow(
                icon: Icons.downhill_skiing,
                iconColor: CorosColors.cyan,
                title: 'Matériel (Skis & Chaussures)',
                subtitle: '${profile.gear.length} équipement(s)',
                onTap: () => _showGearSheet(context),
              ),
              const Divider(height: 1, indent: 48, color: CorosColors.grid),
              _SettingsMenuRow(
                icon: Icons.emoji_events_outlined,
                iconColor: CorosColors.amber,
                title: 'Records personnels',
                subtitle: pr.bestSlopeScore > 0
                    ? 'Score ${pr.bestSlopeScore.round()}/100 · ${pr.bestMaxEdgeDeg.toStringAsFixed(1)}°'
                    : '${pr.totalSessions} sortie(s)',
                onTap: () => _showPersonalRecordsSheet(context, pr),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 4. Group 2: Audio Coaching & Phone Sensors (Roadmap P4 Ready)
        CorosCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              _SettingsMenuRow(
                icon: Icons.headphones,
                iconColor: CorosColors.neonGreen,
                title: 'Coaching Audio',
                subtitle:
                    '${settings.audioCoachMode.label} · ${settings.audioCoachFocus.label}',
                onTap: () => _showAudioCoachSheet(context),
              ),
              const Divider(height: 1, indent: 48, color: CorosColors.grid),
              _SettingsMenuRow(
                icon: Icons.sensors,
                iconColor: CorosColors.sky,
                title: 'GPS, Baromètre iPhone & Auto-pause',
                subtitle: '${settings.recordPhoneGps ? 'GPS ON' : 'GPS OFF'} · '
                    '${settings.useIphoneBarometer ? 'Baro ON' : 'Baro OFF'}',
                onTap: () => _showSensorsSettingsSheet(context),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 5. Group 3: Accounts, Sync & Developer Lab
        CorosCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              _SettingsMenuRow(
                icon: Icons.sync,
                iconColor: CorosColors.gpsFluo,
                title: 'Comptes & Sync (COROS / Strava)',
                subtitle: 'Import .fit natif actif · Export Strava',
                onTap: () => _showSyncSheet(context),
              ),
              const Divider(height: 1, indent: 48, color: CorosColors.grid),
              _SettingsMenuRow(
                icon: Icons.science_outlined,
                iconColor: CorosColors.magenta,
                title: 'Labo · Simulateur 3D & Fichiers bruts',
                subtitle: '${c.storedFiles.length} fichier(s) brut(s)',
                onTap: () => _showLabSheet(context),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _showEditProfileSheet(
    BuildContext context,
    UserProfile profile,
  ) async {
    final nameCtrl = TextEditingController(text: profile.displayName);
    final heightCtrl = TextEditingController(text: '${profile.heightCm}');
    final weightCtrl = TextEditingController(text: '${profile.weightKg}');
    var level = profile.skiLevel;
    const levels = ['Débutant', 'Intermédiaire', 'Confirmé', 'Expert'];

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: CorosColors.cardElev,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => Padding(
          padding: EdgeInsets.fromLTRB(
            16,
            16,
            16,
            MediaQuery.of(ctx).viewInsets.bottom + 20,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Mon profil skieur', style: CorosText.cardTitle),
              const SizedBox(height: 12),
              TextField(
                controller: nameCtrl,
                decoration: InputDecoration(
                  labelText: 'Nom / Pseudo',
                  filled: true,
                  fillColor: CorosColors.bg,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: heightCtrl,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: 'Taille (cm)',
                        filled: true,
                        fillColor: CorosColors.bg,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: weightCtrl,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: 'Poids (kg)',
                        filled: true,
                        fillColor: CorosColors.bg,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              const Text('Niveau technique', style: CorosText.subLabel),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final lv in levels)
                    ChoiceChip(
                      label: Text(lv),
                      selected: level == lv,
                      selectedColor: const Color(0xFF143044),
                      onSelected: (_) => setModalState(() => level = lv),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: () {
                  final nextName = nameCtrl.text.trim();
                  final h =
                      int.tryParse(heightCtrl.text.trim()) ?? profile.heightCm;
                  final w =
                      int.tryParse(weightCtrl.text.trim()) ?? profile.weightKg;
                  Navigator.of(ctx).pop();
                  unawaited(
                    widget.controller.updateUserProfile(
                      profile.copyWith(
                        displayName:
                            nextName.isEmpty ? profile.displayName : nextName,
                        skiLevel: level,
                        heightCm: h.clamp(100, 230),
                        weightKg: w.clamp(30, 160),
                      ),
                    ),
                  );
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: CorosColors.corosRed,
                  foregroundColor: CorosColors.text,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                child: const Text('Enregistrer'),
              ),
            ],
          ),
        ),
      ),
    );
    nameCtrl.dispose();
    heightCtrl.dispose();
    weightCtrl.dispose();
  }

  Future<void> _showGearSheet(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: CorosColors.cardElev,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => ListenableBuilder(
        listenable: widget.controller,
        builder: (ctx, _) {
          final profile = widget.controller.userProfile;
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Matériel (Skis & Chaussures)',
                        style: CorosText.cardTitle,
                      ),
                      TextButton.icon(
                        onPressed: () => _showAddGearDialog(ctx),
                        icon: const Icon(Icons.add, size: 16),
                        label: const Text('Ajouter'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  for (final g in profile.gear) ...[
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        profile.defaultGearId == g.id
                            ? Icons.check_circle
                            : Icons.radio_button_unchecked,
                        color: profile.defaultGearId == g.id
                            ? CorosColors.neonGreen
                            : CorosColors.muted,
                      ),
                      title: Text(
                        g.name,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        '${g.category} · ${g.lengthCm} cm · R${g.radiusM.toStringAsFixed(1)}m'
                        '${g.bootModel.isNotEmpty ? ' · ${g.bootModel}' : ''}',
                        style: CorosText.subLabel,
                      ),
                      trailing: profile.gear.length > 1
                          ? IconButton(
                              icon: const Icon(
                                Icons.delete_outline,
                                size: 18,
                                color: CorosColors.pillRedText,
                              ),
                              onPressed: () =>
                                  widget.controller.removeSkiGear(g.id),
                            )
                          : null,
                      onTap: () => widget.controller.updateUserProfile(
                        profile.copyWith(defaultGearId: g.id),
                      ),
                    ),
                    const Divider(height: 1, color: CorosColors.grid),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _showAddGearDialog(BuildContext context) async {
    final nameCtrl = TextEditingController();
    final lenCtrl = TextEditingController(text: '175');
    final radCtrl = TextEditingController(text: '15.0');
    final bootCtrl = TextEditingController();
    var category = 'Piste / Carving';

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          backgroundColor: CorosColors.cardElev,
          title: const Text('Ajouter une paire de skis'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Modèle (ex. Head Supershape)',
                  ),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: category,
                  dropdownColor: CorosColors.card,
                  decoration: const InputDecoration(labelText: 'Catégorie'),
                  items: const [
                    DropdownMenuItem(
                      value: 'Piste / Carving',
                      child: Text('Piste / Carving'),
                    ),
                    DropdownMenuItem(
                      value: 'All-Mountain',
                      child: Text('All-Mountain'),
                    ),
                    DropdownMenuItem(
                        value: 'Freeride', child: Text('Freeride')),
                    DropdownMenuItem(value: 'Rando', child: Text('Rando')),
                  ],
                  onChanged: (v) {
                    if (v != null) {
                      setDlgState(() => category = v);
                    }
                  },
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: lenCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Taille (cm)',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: radCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Rayon (m)',
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: bootCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Chaussures (optionnel)',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Annuler'),
            ),
            TextButton(
              onPressed: () {
                final name = nameCtrl.text.trim();
                if (name.isEmpty) {
                  return;
                }
                final gear = SkiGear(
                  id: 'gear_${DateTime.now().millisecondsSinceEpoch}',
                  name: name,
                  category: category,
                  lengthCm: int.tryParse(lenCtrl.text.trim()) ?? 175,
                  radiusM: double.tryParse(
                          radCtrl.text.trim().replaceAll(',', '.')) ??
                      15.0,
                  bootModel: bootCtrl.text.trim(),
                );
                Navigator.of(ctx).pop();
                unawaited(widget.controller.addSkiGear(gear));
              },
              child: const Text(
                'Ajouter',
                style: TextStyle(color: CorosColors.sky),
              ),
            ),
          ],
        ),
      ),
    );
    nameCtrl.dispose();
    lenCtrl.dispose();
    radCtrl.dispose();
    bootCtrl.dispose();
  }

  Future<void> _showPersonalRecordsSheet(
    BuildContext context,
    PersonalRecords pr,
  ) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: CorosColors.cardElev,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Records personnels', style: CorosText.cardTitle),
              const SizedBox(height: 12),
              _RecordRow(
                label: 'Meilleur Score Slope',
                value: pr.bestSlopeScore > 0
                    ? '${pr.bestSlopeScore.toStringAsFixed(1)} / 100'
                    : '--',
              ),
              _RecordRow(
                label: 'Meilleur angle de carre moyen',
                value: pr.bestMaxEdgeDeg > 0
                    ? '${pr.bestMaxEdgeDeg.toStringAsFixed(1)}°'
                    : '--',
              ),
              _RecordRow(
                label: 'Vitesse maximale',
                value: pr.maxSpeedKmh > 0
                    ? '${pr.maxSpeedKmh.toStringAsFixed(1)} km/h'
                    : '--',
              ),
              _RecordRow(
                label: 'Dénivelé négatif cumulé',
                value: '${pr.totalDropM.round()} m',
              ),
              _RecordRow(
                label: 'Distance totale skiée',
                value: '${pr.totalDistKm.toStringAsFixed(1)} km',
              ),
              _RecordRow(
                label: 'Virages analysés',
                value: '${pr.totalTurns}',
              ),
              _RecordRow(
                label: 'Sauts détectés',
                value: '${pr.totalJumps}',
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showAudioCoachSheet(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: CorosColors.cardElev,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => ListenableBuilder(
        listenable: widget.controller,
        builder: (ctx, _) {
          final s = widget.controller.settings;
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('Coaching Audio', style: CorosText.cardTitle),
                  const SizedBox(height: 4),
                  const Text(
                    'Annonces vocales dans les écouteurs (stats en fin de piste '
                    'ou coaching par virage).',
                    style: CorosText.subLabel,
                  ),
                  const SizedBox(height: 12),
                  const Text('Mode de déclenchement',
                      style: CorosText.subLabel),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final mode in AudioCoachMode.values)
                        ChoiceChip(
                          label: Text(mode.label),
                          selected: s.audioCoachMode == mode,
                          selectedColor: const Color(0xFF143044),
                          onSelected: (_) => widget.controller.updateSettings(
                            s.copyWith(audioCoachMode: mode),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Text('Objectif prioritaire', style: CorosText.subLabel),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final focus in AudioCoachFocus.values)
                        ChoiceChip(
                          label: Text(focus.label),
                          selected: s.audioCoachFocus == focus,
                          selectedColor: const Color(0xFF1A3F2B),
                          onSelected: (_) => widget.controller.updateSettings(
                            s.copyWith(audioCoachFocus: focus),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      'Baisser la musique pendant les annonces',
                      style: TextStyle(fontSize: 13.5),
                    ),
                    subtitle: const Text(
                      'Audio ducking iOS / Android par-dessus Spotify & Apple Music',
                      style: CorosText.subLabel,
                    ),
                    value: s.audioDuckMusic,
                    activeTrackColor: CorosColors.corosRed,
                    onChanged: (v) => widget.controller.updateSettings(
                      s.copyWith(audioDuckMusic: v),
                    ),
                  ),
                  const SizedBox(height: 8),
                  ElevatedButton.icon(
                    onPressed: s.audioCoachMode == AudioCoachMode.off
                        ? null
                        : widget.controller.testAudioCoachCue,
                    icon: const Icon(Icons.volume_up, size: 17),
                    label: const Text('Tester l\'annonce (valeurs)'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF143044),
                      foregroundColor: CorosColors.sky,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _showSensorsSettingsSheet(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: CorosColors.cardElev,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => ListenableBuilder(
        listenable: widget.controller,
        builder: (ctx, _) {
          final s = widget.controller.settings;
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'GPS, Baromètre iPhone & Capteurs',
                    style: CorosText.cardTitle,
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      'GPS téléphone en arrière-plan',
                      style: TextStyle(fontSize: 13.5),
                    ),
                    subtitle: const Text(
                      'Mode autonome sans montre de sport (vitesse & pente 3D)',
                      style: CorosText.subLabel,
                    ),
                    value: s.recordPhoneGps,
                    activeTrackColor: CorosColors.corosRed,
                    onChanged: widget.controller.setRecordPhoneGps,
                  ),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      'Baromètre iPhone haute précision',
                      style: TextStyle(fontSize: 13.5),
                    ),
                    subtitle: const Text(
                      'CMAltimeter (précision ±0.1 m pour pente & télésièges)',
                      style: CorosText.subLabel,
                    ),
                    value: s.useIphoneBarometer,
                    activeTrackColor: CorosColors.corosRed,
                    onChanged: (v) => widget.controller.updateSettings(
                      s.copyWith(useIphoneBarometer: v),
                    ),
                  ),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      'Auto-pause télésiège (capteurs BLE)',
                      style: TextStyle(fontSize: 13.5),
                    ),
                    subtitle: const Text(
                      'Met en pause la Flash dès que tu es immobile',
                      style: CorosText.subLabel,
                    ),
                    value: s.autoPauseSensors,
                    activeTrackColor: CorosColors.corosRed,
                    onChanged: widget.controller.setAutoPauseOnSensors,
                  ),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      'Carte des pistes (OpenSnowMap)',
                      style: TextStyle(fontSize: 13.5),
                    ),
                    subtitle: const Text(
                      'Pistes vertes/bleues/rouges/noires & remontées mécaniques',
                      style: CorosText.subLabel,
                    ),
                    value: s.useOpenSkiMap,
                    activeTrackColor: CorosColors.corosRed,
                    onChanged: (v) => widget.controller.updateSettings(
                      s.copyWith(useOpenSkiMap: v),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _showSyncSheet(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: CorosColors.cardElev,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => const SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Comptes & Synchronisation',
                style: CorosText.cardTitle,
              ),
              SizedBox(height: 12),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.watch, color: CorosColors.neonGreen),
                title: Text('COROS (.fit direct)'),
                subtitle: Text(
                  'Dans COROS : Sortie → Exporter .fit → Partager vers Slope. '
                  'Slope propose automatiquement la fusion avec tes capteurs.',
                  style: CorosText.subLabel,
                ),
                trailing: CorosPill(label: 'Actif', tone: PillTone.green),
              ),
              Divider(color: CorosColors.grid),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.share, color: CorosColors.orange),
                title: Text('Strava'),
                subtitle: Text(
                  'Partage .fit + résumé technique Slope disponible sur chaque '
                  'sortie. Sync OAuth2 directe prévue en Phase P5.',
                  style: CorosText.subLabel,
                ),
                trailing: CorosPill(label: 'Export', tone: PillTone.amber),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showLabSheet(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: CorosColors.cardElev,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => ListenableBuilder(
        listenable: widget.controller,
        builder: (ctx, _) {
          final files = widget.controller.storedFiles;
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Labo · Simulateur 3D & Fichiers bruts',
                    style: CorosText.cardTitle,
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'Simulateur physique 3D (6-DoF)',
                    style: CorosText.subLabel,
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: _SimBtn(
                          label: 'Carving',
                          color: CorosColors.neonGreen,
                          bg: const Color(0xFF1A3F2B),
                          onTap: () {
                            Navigator.of(ctx).pop();
                            widget.onRunSimulation('carving');
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _SimBtn(
                          label: 'Mixte',
                          color: CorosColors.amber,
                          bg: CorosColors.pillAmberBg,
                          onTap: () {
                            Navigator.of(ctx).pop();
                            widget.onRunSimulation('mixed');
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _SimBtn(
                          label: 'Dérapé',
                          color: CorosColors.pillRedText,
                          bg: CorosColors.pillRedBg,
                          onTap: () {
                            Navigator.of(ctx).pop();
                            widget.onRunSimulation('skidding');
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Fichiers locaux bruts (${files.length})',
                    style: CorosText.subLabel,
                  ),
                  const SizedBox(height: 6),
                  if (files.isEmpty)
                    const Text(
                      'Aucun fichier .slp / .fit / .gpx stocké.',
                      style: CorosText.subLabel,
                    )
                  else
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 240),
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: files.length,
                        separatorBuilder: (_, index) =>
                            const Divider(height: 1, color: CorosColors.grid),
                        itemBuilder: (_, idx) {
                          final f = files[idx];
                          return ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              f.name,
                              style: const TextStyle(fontSize: 12.5),
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              '${(f.sizeBytes / 1024.0).toStringAsFixed(1)} Ko',
                              style: CorosText.subLabel,
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Builder(
                                  builder: (btnCtx) => IconButton(
                                    icon: const Icon(
                                      Icons.ios_share,
                                      size: 17,
                                      color: CorosColors.sky,
                                    ),
                                    onPressed: () {
                                      final box = btnCtx.findRenderObject()
                                          as RenderBox?;
                                      final rect = box != null &&
                                              box.hasSize &&
                                              !box.size.isEmpty
                                          ? box.localToGlobal(Offset.zero) &
                                              box.size
                                          : null;
                                      unawaited(
                                        widget.controller.shareStoredFile(
                                          f,
                                          sharePositionOrigin: rect,
                                        ),
                                      );
                                    },
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(
                                    Icons.delete_outline,
                                    size: 17,
                                    color: CorosColors.pillRedText,
                                  ),
                                  onPressed: () =>
                                      widget.controller.deleteStoredFile(f),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _SensorCarouselCard extends StatelessWidget {
  const _SensorCarouselCard({
    required this.side,
    required this.snapshot,
    required this.isScanning,
    required this.onToggle,
  });

  final BootSide side;
  final SensorConnectionSnapshot? snapshot;
  final bool isScanning;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final isConnected = snapshot != null;
    final st = snapshot?.status;
    final sideTitle =
        side == BootSide.right ? 'Chaussure Droite' : 'Chaussure Gauche';

    return CorosCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: isConnected
                      ? const Color(0xFF163832)
                      : CorosColors.buttonBg,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  isConnected
                      ? Icons.bluetooth_connected
                      : Icons.bluetooth_disabled,
                  size: 19,
                  color:
                      isConnected ? CorosColors.neonGreen : CorosColors.muted,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      side.bleName,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(sideTitle, style: CorosText.subLabel),
                  ],
                ),
              ),
              CorosPill(
                label: isConnected ? 'Connecté' : 'Hors ligne',
                tone: isConnected ? PillTone.green : PillTone.muted,
              ),
            ],
          ),
          Row(
            children: [
              Expanded(
                child: Text(
                  st != null
                      ? 'Batt ${(st.battMv / 1000.0).toStringAsFixed(2)} V · Flash ${st.flashBlocksUsed} bl. · v${st.fwMajor}.${st.fwMinor}'
                      : 'Appuie pour appairer en BLE 5',
                  style: CorosText.subLabel,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                height: 32,
                child: ElevatedButton(
                  onPressed: isScanning ? null : onToggle,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: isConnected
                        ? CorosColors.pillRedBg
                        : const Color(0xFF143044),
                    foregroundColor: isConnected
                        ? CorosColors.pillRedText
                        : CorosColors.cyan,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  child: Text(
                    isConnected ? 'Déconnecter' : 'Connecter',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SettingsMenuRow extends StatelessWidget {
  const _SettingsMenuRow({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          child: Row(
            children: [
              Icon(icon, size: 20, color: iconColor),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: CorosText.subLabel,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right,
                  size: 19, color: CorosColors.muted),
            ],
          ),
        ),
      );
}

class _RecordRow extends StatelessWidget {
  const _RecordRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: CorosText.subLabel),
            Text(
              value,
              style: const TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w700,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      );
}

class _SimBtn extends StatelessWidget {
  const _SimBtn({
    required this.label,
    required this.color,
    required this.bg,
    required this.onTap,
  });

  final String label;
  final Color color;
  final Color bg;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ElevatedButton(
        onPressed: onTap,
        style: ElevatedButton.styleFrom(
          backgroundColor: bg,
          foregroundColor: color,
          elevation: 0,
          padding: const EdgeInsets.symmetric(vertical: 10),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
        child: Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
      );
}
