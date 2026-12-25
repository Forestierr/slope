/// Core domain models for unified Slope sessions, user profile, ski gear,
/// app settings, and personal records (JSON-serializable, pure Dart).
library;

/// Supported snow sports disciplines (aligned with `docs/roadmap.md` § 9).
enum SkiDiscipline {
  alpine('alpine', 'Ski Piste', 'Piste'),
  freeride('freeride', 'Freeride', 'Freeride'),
  freestyle('freestyle', 'Freestyle', 'Freestyle'),
  touring('touring', 'Ski de rando', 'Rando'),
  crossCountryClassic('cross_country_classic', 'Fond Classique', 'Classique'),
  crossCountrySkate('cross_country_skate', 'Fond Skating', 'Skating');

  const SkiDiscipline(this.id, this.label, this.shortLabel);

  final String id;
  final String label;
  final String shortLabel;

  /// Piste, Freeride & Freestyle benefit from lift + stillness auto-pause;
  /// Touring (peaux de phoque) & Cross-Country record climbs continuously.
  bool get prefersAutoPause =>
      this == SkiDiscipline.alpine ||
      this == SkiDiscipline.freeride ||
      this == SkiDiscipline.freestyle;

  static SkiDiscipline fromId(String? raw) {
    if (raw == 'cross_country') {
      return SkiDiscipline.crossCountryClassic;
    }
    return SkiDiscipline.values.firstWhere(
      (d) => d.id == raw,
      orElse: () => SkiDiscipline.alpine,
    );
  }
}

/// Audio coaching trigger mode (Phase P4).
enum AudioCoachMode {
  off('off', 'Désactivé'),
  endOfRun('end_of_run', 'Stats en fin de piste'),
  realtime('realtime', 'Temps réel (virages)');

  const AudioCoachMode(this.id, this.label);

  final String id;
  final String label;

  static AudioCoachMode fromId(String? raw) => AudioCoachMode.values.firstWhere(
        (m) => m.id == raw,
        orElse: () => AudioCoachMode.endOfRun,
      );
}

/// Primary biomechanical coaching focus.
enum AudioCoachFocus {
  edgeAngle('edge_angle', 'Angle de carre'),
  carving('carving', 'Pureté Carving'),
  symmetry('symmetry', 'Symétrie G/D');

  const AudioCoachFocus(this.id, this.label);

  final String id;
  final String label;

  static AudioCoachFocus fromId(String? raw) =>
      AudioCoachFocus.values.firstWhere(
        (f) => f.id == raw,
        orElse: () => AudioCoachFocus.carving,
      );
}

/// A pair of skis + boots tracked in the user's gear quiver.
class SkiGear {
  const SkiGear({
    required this.id,
    required this.name,
    required this.category,
    this.lengthCm = 175,
    this.radiusM = 15.0,
    this.bootModel = '',
  });

  factory SkiGear.fromJson(Map<String, Object?> json) {
    final rawName = (json['name'] as String?) ?? 'Skis Piste';
    final normalizedName = rawName == 'Skis Alpin Principaux'
        ? 'Skis Alpins Principaux'
        : rawName;
    return SkiGear(
      id: (json['id'] as String?) ?? 'gear_default',
      name: normalizedName,
      category: (json['category'] as String?) ?? 'Piste / Carving',
      lengthCm: (json['lengthCm'] as num?)?.toInt() ?? 175,
      radiusM: (json['radiusM'] as num?)?.toDouble() ?? 15.0,
      bootModel: (json['bootModel'] as String?) ?? '',
    );
  }

  final String id;
  final String name;
  final String category;
  final int lengthCm;
  final double radiusM;
  final String bootModel;

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'category': category,
        'lengthCm': lengthCm,
        'radiusM': radiusM,
        'bootModel': bootModel,
      };
}

/// Skier profile persisted locally on device.
class UserProfile {
  const UserProfile({
    this.displayName = 'Skieur Alpin',
    this.skiLevel = 'Confirmé',
    this.heightCm = 178,
    this.weightKg = 74,
    this.gear = const [
      SkiGear(
        id: 'gear_default',
        name: 'Skis Alpins Principaux',
        category: 'Piste / Carving',
        radiusM: 15.5,
      ),
    ],
    this.defaultGearId = 'gear_default',
  });

  factory UserProfile.fromJson(Map<String, Object?> json) {
    final rawGear = json['gear'];
    final hasExplicitGear = rawGear is List;
    final gearList = <SkiGear>[];
    if (rawGear is List) {
      for (final item in rawGear) {
        if (item is Map) {
          gearList.add(SkiGear.fromJson(item.cast<String, Object?>()));
        }
      }
    }
    final resolvedGear = hasExplicitGear ? gearList : const UserProfile().gear;
    final storedName = (json['displayName'] as String?) ?? 'Skieur Alpin';
    return UserProfile(
      displayName: storedName == 'Skieur Slope' ? 'Skieur Alpin' : storedName,
      skiLevel: (json['skiLevel'] as String?) ?? 'Confirmé',
      heightCm: (json['heightCm'] as num?)?.toInt() ?? 178,
      weightKg: (json['weightKg'] as num?)?.toInt() ?? 74,
      gear: resolvedGear,
      defaultGearId: resolvedGear.isEmpty
          ? null
          : (json['defaultGearId'] as String?) ?? resolvedGear.first.id,
    );
  }

  final String displayName;
  final String skiLevel;
  final int heightCm;
  final int weightKg;
  final List<SkiGear> gear;
  final String? defaultGearId;

  String get initials {
    final parts = displayName
        .trim()
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.isEmpty) {
      return 'SL';
    }
    final raw = parts.length == 1
        ? parts.first
            .substring(0, parts.first.length >= 2 ? 2 : 1)
            .toUpperCase()
        : '${parts.first[0]}${parts.last[0]}'.toUpperCase();
    // Avoid ambiguous/unwanted "SS" monogram in avatar badge.
    return raw == 'SS' ? 'SL' : raw;
  }

  UserProfile copyWith({
    String? displayName,
    String? skiLevel,
    int? heightCm,
    int? weightKg,
    List<SkiGear>? gear,
    String? defaultGearId,
    bool clearDefaultGearId = false,
  }) =>
      UserProfile(
        displayName: displayName ?? this.displayName,
        skiLevel: skiLevel ?? this.skiLevel,
        heightCm: heightCm ?? this.heightCm,
        weightKg: weightKg ?? this.weightKg,
        gear: gear ?? this.gear,
        defaultGearId:
            clearDefaultGearId ? null : (defaultGearId ?? this.defaultGearId),
      );

  Map<String, Object?> toJson() => {
        'displayName': displayName,
        'skiLevel': skiLevel,
        'heightCm': heightCm,
        'weightKg': weightKg,
        'gear': [for (final g in gear) g.toJson()],
        'defaultGearId': defaultGearId,
      };
}

/// Catalog of live telemetry metrics that can be placed in any Hero or Grid slot
/// of the customizable recording cockpit (`docs/model.md` § 7–9).
enum LiveMetricId {
  carvingQuality('carving_quality', 'Qualité Carving', 'Carving', '%'),
  maxEdgeAngle('max_edge_angle', 'Angle carre max', 'Carre max', '°'),
  lastEdgeAngle('last_edge_angle', 'Carre dernier virage', 'Carre', '°'),
  speed('speed', 'Vitesse', 'Vitesse', 'km/h'),
  maxSpeed('max_speed', 'Vitesse max', 'V. max', 'km/h'),
  pace('pace', 'Allure', 'Allure', 'min/km'),
  verticalDrop('vertical_drop', 'Dénivelé D-', 'D-', 'm'),
  elevationGain('elevation_gain', 'Dénivelé D+', 'D+', 'm'),
  altitude('altitude', 'Altitude', 'Altitude', 'm'),
  distance('distance', 'Distance', 'Distance', 'km'),
  runsCount('runs_count', 'Descentes', 'Descentes', ''),
  turnsCount('turns_count', 'Virages', 'Virages', ''),
  flatTransition('flat_transition', 'Transition à plat', 'Transition', 's'),
  loadG('load_g', 'Charge centrifuge', 'Charge', 'g'),
  vibrationMg('vibration_mg', 'Vibration neige', 'Vibration', 'mg'),
  rollRate('roll_rate', 'Vitesse roulis', 'Roulis', '°/s'),
  symmetryLR('symmetry_lr', 'Symétrie G/D', 'Symétrie', '%'),
  snowProxy('snow_proxy', 'Type de neige', 'Neige', ''),
  rhythmControl('rhythm_control', 'Contrôle rythme', 'Rythme', ''),
  pitchStability('pitch_stability', 'Stabilité Av/Ar', 'Stabilité', '°'),
  lastJumpAirtime('last_jump_airtime', 'Dernier saut', 'Airtime', 's'),
  lastJumpImpact('last_jump_impact', 'Impact réception', 'Impact', 'g'),
  jumpsCount('jumps_count', 'Sauts / Drops', 'Sauts', ''),
  maxAirtime('max_airtime', 'Airtime max', 'Air max', 's'),
  rotationCompletion(
    'rotation_completion',
    'Rotations complètes',
    'Rotations',
    '%',
  ),
  mogulContact('mogul_contact', 'Contact bosses', 'Contact', '%'),
  vam('vam', 'VAM (60 s)', 'VAM', 'm/h'),
  cadence('cadence', 'Cadence', 'Cadence', 'ppm'),
  kickTurns('kick_turns', 'Conversions', 'Convers.', ''),
  stopDuration('stop_duration', 'Temps d\'arrêt', 'Arrêts', ''),
  slopeGrade('slope_grade', 'Pente locale', 'Pente', '°'),
  glideRatio('glide_ratio', 'Phase de glisse', 'Glisse', '%'),
  flatGlide('flat_glide', 'Glisse à plat', 'À plat', '%'),
  cycleLength('cycle_length', 'Longueur cycle', 'Cycle', 'm'),
  pushEdgeAngle('push_edge_angle', 'Carre poussée', 'Carre p.', '°'),
  slipCount('slip_count', 'Patinages ZUPT', 'Patinage', ''),
  dualSyncMs('dual_sync_ms', 'Synchro L/R', 'Synchro', 'ms');

  const LiveMetricId(this.id, this.label, this.shortLabel, this.unit);

  final String id;
  final String label;
  final String shortLabel;
  final String unit;

  static LiveMetricId? tryFromId(String? raw) {
    if (raw == null) {
      return null;
    }
    for (final m in LiveMetricId.values) {
      if (m.id == raw) {
        return m;
      }
    }
    return null;
  }
}

/// Customizable live HUD layout for one [SkiDiscipline]:
/// 2 prominent Hero slots + 6 Grid slots (2×3).
class DisciplineHudLayout {
  const DisciplineHudLayout({
    required this.heroSlots,
    required this.gridSlots,
  });

  factory DisciplineHudLayout.defaultFor(SkiDiscipline discipline) =>
      switch (discipline) {
        SkiDiscipline.alpine => const DisciplineHudLayout(
            heroSlots: [
              LiveMetricId.carvingQuality,
              LiveMetricId.maxEdgeAngle,
            ],
            gridSlots: [
              LiveMetricId.speed,
              LiveMetricId.verticalDrop,
              LiveMetricId.distance,
              LiveMetricId.turnsCount,
              LiveMetricId.flatTransition,
              LiveMetricId.loadG,
            ],
          ),
        SkiDiscipline.freeride => const DisciplineHudLayout(
            heroSlots: [
              LiveMetricId.snowProxy,
              LiveMetricId.rhythmControl,
            ],
            gridSlots: [
              LiveMetricId.verticalDrop,
              LiveMetricId.altitude,
              LiveMetricId.distance,
              LiveMetricId.speed,
              LiveMetricId.jumpsCount,
              LiveMetricId.pitchStability,
            ],
          ),
        SkiDiscipline.freestyle => const DisciplineHudLayout(
            heroSlots: [
              LiveMetricId.lastJumpAirtime,
              LiveMetricId.lastJumpImpact,
            ],
            gridSlots: [
              LiveMetricId.jumpsCount,
              LiveMetricId.maxAirtime,
              LiveMetricId.rotationCompletion,
              LiveMetricId.speed,
              LiveMetricId.verticalDrop,
              LiveMetricId.mogulContact,
            ],
          ),
        SkiDiscipline.touring => const DisciplineHudLayout(
            heroSlots: [
              LiveMetricId.vam,
              LiveMetricId.elevationGain,
            ],
            gridSlots: [
              LiveMetricId.altitude,
              LiveMetricId.cadence,
              LiveMetricId.distance,
              LiveMetricId.kickTurns,
              LiveMetricId.stopDuration,
              LiveMetricId.slopeGrade,
            ],
          ),
        SkiDiscipline.crossCountryClassic => const DisciplineHudLayout(
            heroSlots: [
              LiveMetricId.pace,
              LiveMetricId.glideRatio,
            ],
            gridSlots: [
              LiveMetricId.distance,
              LiveMetricId.elevationGain,
              LiveMetricId.cadence,
              LiveMetricId.cycleLength,
              LiveMetricId.slipCount,
              LiveMetricId.altitude,
            ],
          ),
        SkiDiscipline.crossCountrySkate => const DisciplineHudLayout(
            heroSlots: [
              LiveMetricId.pace,
              LiveMetricId.flatGlide,
            ],
            gridSlots: [
              LiveMetricId.distance,
              LiveMetricId.elevationGain,
              LiveMetricId.cadence,
              LiveMetricId.cycleLength,
              LiveMetricId.pushEdgeAngle,
              LiveMetricId.maxSpeed,
            ],
          ),
      };

  factory DisciplineHudLayout.fromJson(
    Map<String, Object?> json,
    SkiDiscipline fallbackDiscipline,
  ) {
    final fallback = DisciplineHudLayout.defaultFor(fallbackDiscipline);
    List<LiveMetricId> parseSlots(
      Object? raw,
      List<LiveMetricId> defaults,
    ) {
      if (raw is! List || raw.isEmpty) {
        return defaults;
      }
      final parsed = <LiveMetricId>[];
      for (final item in raw) {
        final metric = LiveMetricId.tryFromId(item as String?);
        if (metric != null) {
          parsed.add(metric);
        }
      }
      if (parsed.length != defaults.length) {
        return defaults;
      }
      return List<LiveMetricId>.unmodifiable(parsed);
    }

    return DisciplineHudLayout(
      heroSlots: parseSlots(json['heroSlots'], fallback.heroSlots),
      gridSlots: parseSlots(json['gridSlots'], fallback.gridSlots),
    );
  }

  static const int heroSlotCount = 2;
  static const int gridSlotCount = 6;

  final List<LiveMetricId> heroSlots;
  final List<LiveMetricId> gridSlots;

  DisciplineHudLayout copyWithHeroSlot(int index, LiveMetricId metric) {
    final next = List<LiveMetricId>.from(heroSlots);
    if (index >= 0 && index < next.length) {
      next[index] = metric;
    }
    return DisciplineHudLayout(
      heroSlots: List<LiveMetricId>.unmodifiable(next),
      gridSlots: gridSlots,
    );
  }

  DisciplineHudLayout copyWithGridSlot(int index, LiveMetricId metric) {
    final next = List<LiveMetricId>.from(gridSlots);
    if (index >= 0 && index < next.length) {
      next[index] = metric;
    }
    return DisciplineHudLayout(
      heroSlots: heroSlots,
      gridSlots: List<LiveMetricId>.unmodifiable(next),
    );
  }

  Map<String, Object?> toJson() => {
        'heroSlots': [for (final m in heroSlots) m.id],
        'gridSlots': [for (final m in gridSlots) m.id],
      };
}

/// Application preferences persisted locally on device.
class AppSettings {
  const AppSettings({
    this.defaultDiscipline = SkiDiscipline.alpine,
    this.recordPhoneGps = true,
    this.useIphoneBarometer = true,
    this.audioCoachMode = AudioCoachMode.endOfRun,
    this.audioCoachFocus = AudioCoachFocus.carving,
    this.audioDuckMusic = true,
    this.autoPauseSensors = true,
    this.useOpenSkiMap = true,
    this.customHudLayouts = const {},
  });

  factory AppSettings.fromJson(Map<String, Object?> json) {
    final parsedLayouts = <SkiDiscipline, DisciplineHudLayout>{};
    final rawLayouts = json['customHudLayouts'];
    if (rawLayouts is Map) {
      for (final entry in rawLayouts.entries) {
        final key = entry.key;
        final val = entry.value;
        if (key is String && val is Map) {
          final discipline = SkiDiscipline.fromId(key);
          parsedLayouts[discipline] = DisciplineHudLayout.fromJson(
            val.cast<String, Object?>(),
            discipline,
          );
        }
      }
    }
    return AppSettings(
      defaultDiscipline:
          SkiDiscipline.fromId(json['defaultDiscipline'] as String?),
      recordPhoneGps: (json['recordPhoneGps'] as bool?) ?? true,
      useIphoneBarometer: (json['useIphoneBarometer'] as bool?) ?? true,
      audioCoachMode: AudioCoachMode.fromId(json['audioCoachMode'] as String?),
      audioCoachFocus:
          AudioCoachFocus.fromId(json['audioCoachFocus'] as String?),
      audioDuckMusic: (json['audioDuckMusic'] as bool?) ?? true,
      autoPauseSensors: (json['autoPauseSensors'] as bool?) ?? true,
      useOpenSkiMap: (json['useOpenSkiMap'] as bool?) ?? true,
      customHudLayouts: Map<SkiDiscipline, DisciplineHudLayout>.unmodifiable(
        parsedLayouts,
      ),
    );
  }

  final SkiDiscipline defaultDiscipline;
  final bool recordPhoneGps;
  final bool useIphoneBarometer;
  final AudioCoachMode audioCoachMode;
  final AudioCoachFocus audioCoachFocus;
  final bool audioDuckMusic;
  final bool autoPauseSensors;
  final bool useOpenSkiMap;
  final Map<SkiDiscipline, DisciplineHudLayout> customHudLayouts;

  /// Returns the customized HUD layout for [discipline], or its sport default.
  DisciplineHudLayout hudLayoutFor(SkiDiscipline discipline) =>
      customHudLayouts[discipline] ??
      DisciplineHudLayout.defaultFor(discipline);

  bool hasCustomHudLayout(SkiDiscipline discipline) =>
      customHudLayouts.containsKey(discipline);

  AppSettings withHudLayout(
    SkiDiscipline discipline,
    DisciplineHudLayout layout,
  ) =>
      copyWith(
        customHudLayouts: Map<SkiDiscipline, DisciplineHudLayout>.unmodifiable({
          ...customHudLayouts,
          discipline: layout,
        }),
      );

  AppSettings resetHudLayout(SkiDiscipline discipline) {
    if (!customHudLayouts.containsKey(discipline)) {
      return this;
    }
    final next = Map<SkiDiscipline, DisciplineHudLayout>.from(customHudLayouts)
      ..remove(discipline);
    return copyWith(
      customHudLayouts:
          Map<SkiDiscipline, DisciplineHudLayout>.unmodifiable(next),
    );
  }

  AppSettings copyWith({
    SkiDiscipline? defaultDiscipline,
    bool? recordPhoneGps,
    bool? useIphoneBarometer,
    AudioCoachMode? audioCoachMode,
    AudioCoachFocus? audioCoachFocus,
    bool? audioDuckMusic,
    bool? autoPauseSensors,
    bool? useOpenSkiMap,
    Map<SkiDiscipline, DisciplineHudLayout>? customHudLayouts,
  }) =>
      AppSettings(
        defaultDiscipline: defaultDiscipline ?? this.defaultDiscipline,
        recordPhoneGps: recordPhoneGps ?? this.recordPhoneGps,
        useIphoneBarometer: useIphoneBarometer ?? this.useIphoneBarometer,
        audioCoachMode: audioCoachMode ?? this.audioCoachMode,
        audioCoachFocus: audioCoachFocus ?? this.audioCoachFocus,
        audioDuckMusic: audioDuckMusic ?? this.audioDuckMusic,
        autoPauseSensors: autoPauseSensors ?? this.autoPauseSensors,
        useOpenSkiMap: useOpenSkiMap ?? this.useOpenSkiMap,
        customHudLayouts: customHudLayouts ?? this.customHudLayouts,
      );

  Map<String, Object?> toJson() => {
        'defaultDiscipline': defaultDiscipline.id,
        'recordPhoneGps': recordPhoneGps,
        'useIphoneBarometer': useIphoneBarometer,
        'audioCoachMode': audioCoachMode.id,
        'audioCoachFocus': audioCoachFocus.id,
        'audioDuckMusic': audioDuckMusic,
        'autoPauseSensors': autoPauseSensors,
        'useOpenSkiMap': useOpenSkiMap,
        if (customHudLayouts.isNotEmpty)
          'customHudLayouts': {
            for (final e in customHudLayouts.entries)
              e.key.id: e.value.toJson(),
          },
      };
}

/// References to raw files attached to a single [SkiSession].
class SessionSources {
  const SessionSources({this.slpRightFile, this.slpLeftFile, this.gpsFile});

  factory SessionSources.fromJson(Map<String, Object?> json) => SessionSources(
        slpRightFile: json['slpRightFile'] as String?,
        slpLeftFile: json['slpLeftFile'] as String?,
        gpsFile: json['gpsFile'] as String?,
      );

  final String? slpRightFile;
  final String? slpLeftFile;
  final String? gpsFile;

  bool get hasRightSlp => slpRightFile != null && slpRightFile!.isNotEmpty;
  bool get hasLeftSlp => slpLeftFile != null && slpLeftFile!.isNotEmpty;
  bool get hasAnySlp => hasRightSlp || hasLeftSlp;
  bool get hasGps => gpsFile != null && gpsFile!.isNotEmpty;
  bool get isDualBoot => hasRightSlp && hasLeftSlp;
  bool get isFused => hasAnySlp && hasGps;

  String? get primarySlpFile => hasRightSlp ? slpRightFile : slpLeftFile;

  List<String> get allFilenames => [
        if (hasRightSlp) slpRightFile!,
        if (hasLeftSlp) slpLeftFile!,
        if (hasGps) gpsFile!,
      ];

  SessionSources copyWith({
    String? slpRightFile,
    String? slpLeftFile,
    String? gpsFile,
  }) =>
      SessionSources(
        slpRightFile: slpRightFile ?? this.slpRightFile,
        slpLeftFile: slpLeftFile ?? this.slpLeftFile,
        gpsFile: gpsFile ?? this.gpsFile,
      );

  Map<String, Object?> toJson() => {
        if (hasRightSlp) 'slpRightFile': slpRightFile,
        if (hasLeftSlp) 'slpLeftFile': slpLeftFile,
        if (hasGps) 'gpsFile': gpsFile,
      };
}

/// Cached lightweight KPIs for fast rendering in Progression & Activities tabs.
class SessionSummaryCache {
  const SessionSummaryCache({
    required this.kind,
    this.slopeScore,
    this.meanMaxEdgeDeg,
    this.carvingPct,
    this.symmetryPct,
    this.turnsCount = 0,
    this.runsCount = 0,
    this.dropM = 0,
    this.distKm = 0,
    this.maxSpeedKmh = 0,
    this.jumpsCount = 0,
    this.fallsCount = 0,
    this.durationS = 0,
  });

  factory SessionSummaryCache.fromJson(Map<String, Object?> json) =>
      SessionSummaryCache(
        kind: (json['kind'] as String?) ?? 'slp',
        slopeScore: (json['slopeScore'] as num?)?.toDouble(),
        meanMaxEdgeDeg: (json['meanMaxEdgeDeg'] as num?)?.toDouble(),
        carvingPct: (json['carvingPct'] as num?)?.toDouble(),
        symmetryPct: (json['symmetryPct'] as num?)?.toDouble(),
        turnsCount: (json['turnsCount'] as num?)?.toInt() ?? 0,
        runsCount: (json['runsCount'] as num?)?.toInt() ?? 0,
        dropM: (json['dropM'] as num?)?.toDouble() ?? 0,
        distKm: (json['distKm'] as num?)?.toDouble() ?? 0,
        maxSpeedKmh: (json['maxSpeedKmh'] as num?)?.toDouble() ?? 0,
        jumpsCount: (json['jumpsCount'] as num?)?.toInt() ?? 0,
        fallsCount: (json['fallsCount'] as num?)?.toInt() ?? 0,
        durationS: (json['durationS'] as num?)?.toDouble() ?? 0,
      );

  final String kind; // 'watch' | 'imu' | 'slp'
  final double? slopeScore;
  final double? meanMaxEdgeDeg;
  final double? carvingPct;
  final double? symmetryPct;
  final int turnsCount;
  final int runsCount;
  final double dropM;
  final double distKm;
  final double maxSpeedKmh;
  final int jumpsCount;
  final int fallsCount;
  final double durationS;

  Map<String, Object?> toJson() => {
        'kind': kind,
        if (slopeScore != null) 'slopeScore': slopeScore,
        if (meanMaxEdgeDeg != null) 'meanMaxEdgeDeg': meanMaxEdgeDeg,
        if (carvingPct != null) 'carvingPct': carvingPct,
        if (symmetryPct != null) 'symmetryPct': symmetryPct,
        'turnsCount': turnsCount,
        'runsCount': runsCount,
        'dropM': dropM,
        'distKm': distKm,
        'maxSpeedKmh': maxSpeedKmh,
        'jumpsCount': jumpsCount,
        'fallsCount': fallsCount,
        'durationS': durationS,
      };
}

/// Unified ski outing uniting 1-2 IMU `.slp` logs and/or a `.fit`/`.gpx` track.
class SkiSession {
  const SkiSession({
    required this.id,
    required this.title,
    required this.createdAtUtc,
    required this.sources,
    this.discipline = SkiDiscipline.alpine,
    this.gearId,
    this.summaryCache,
  });

  factory SkiSession.fromJson(Map<String, Object?> json) {
    final rawSources = json['sources'];
    final rawSummary = json['summaryCache'];
    return SkiSession(
      id: (json['id'] as String?) ?? 'session_unknown',
      title: (json['title'] as String?) ?? 'Sortie Ski',
      createdAtUtc:
          DateTime.tryParse((json['createdAtUtc'] as String?) ?? '')?.toUtc() ??
              DateTime.now().toUtc(),
      discipline: SkiDiscipline.fromId(json['discipline'] as String?),
      gearId: json['gearId'] as String?,
      sources: rawSources is Map
          ? SessionSources.fromJson(rawSources.cast<String, Object?>())
          : const SessionSources(),
      summaryCache: rawSummary is Map
          ? SessionSummaryCache.fromJson(rawSummary.cast<String, Object?>())
          : null,
    );
  }

  final String id;
  final String title;
  final DateTime createdAtUtc;
  final SkiDiscipline discipline;
  final String? gearId;
  final SessionSources sources;
  final SessionSummaryCache? summaryCache;

  SkiSession copyWith({
    String? title,
    DateTime? createdAtUtc,
    SkiDiscipline? discipline,
    String? gearId,
    SessionSources? sources,
    SessionSummaryCache? summaryCache,
  }) =>
      SkiSession(
        id: id,
        title: title ?? this.title,
        createdAtUtc: createdAtUtc ?? this.createdAtUtc,
        discipline: discipline ?? this.discipline,
        gearId: gearId ?? this.gearId,
        sources: sources ?? this.sources,
        summaryCache: summaryCache ?? this.summaryCache,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'title': title,
        'createdAtUtc': createdAtUtc.toIso8601String(),
        'discipline': discipline.id,
        if (gearId != null) 'gearId': gearId,
        'sources': sources.toJson(),
        if (summaryCache != null) 'summaryCache': summaryCache!.toJson(),
      };
}

/// Aggregated season statistics and personal records computed across sessions.
class PersonalRecords {
  const PersonalRecords({
    this.totalSessions = 0,
    this.meanSlopeScore = 0,
    this.bestSlopeScore = 0,
    this.meanMaxEdgeDeg = 0,
    this.bestMaxEdgeDeg = 0,
    this.meanCarvingPct = 0,
    this.meanSymmetryPct = 0,
    this.totalDropM = 0,
    this.totalDistKm = 0,
    this.maxSpeedKmh = 0,
    this.totalTurns = 0,
    this.totalJumps = 0,
    this.recentCarvingPcts = const [],
  });

  factory PersonalRecords.fromSessions(List<SkiSession> sessions) {
    if (sessions.isEmpty) {
      return const PersonalRecords();
    }
    var scoreSum = 0.0;
    var scoreCount = 0;
    var bestScore = 0.0;

    var edgeSum = 0.0;
    var edgeCount = 0;
    var bestEdge = 0.0;

    var carveSum = 0.0;
    var carveCount = 0;
    var symSum = 0.0;
    var symCount = 0;

    var totalDrop = 0.0;
    var totalDist = 0.0;
    var maxSpeed = 0.0;
    var totalTurns = 0;
    var totalJumps = 0;
    final recentCarving = <double>[];

    for (final s in sessions) {
      final c = s.summaryCache;
      if (c == null) {
        continue;
      }
      if (c.slopeScore != null && c.slopeScore! > 0) {
        scoreSum += c.slopeScore!;
        scoreCount++;
        if (c.slopeScore! > bestScore) {
          bestScore = c.slopeScore!;
        }
      }
      if (c.meanMaxEdgeDeg != null && c.meanMaxEdgeDeg! > 0) {
        edgeSum += c.meanMaxEdgeDeg!;
        edgeCount++;
        if (c.meanMaxEdgeDeg! > bestEdge) {
          bestEdge = c.meanMaxEdgeDeg!;
        }
      }
      if (c.carvingPct != null) {
        carveSum += c.carvingPct!;
        carveCount++;
        if (recentCarving.length < 7) {
          recentCarving.add(c.carvingPct!);
        }
      }
      if (c.symmetryPct != null && c.symmetryPct! > 0) {
        symSum += c.symmetryPct!;
        symCount++;
      }
      totalDrop += c.dropM;
      totalDist += c.distKm;
      if (c.maxSpeedKmh > maxSpeed) {
        maxSpeed = c.maxSpeedKmh;
      }
      totalTurns += c.turnsCount;
      totalJumps += c.jumpsCount;
    }

    return PersonalRecords(
      totalSessions: sessions.length,
      meanSlopeScore: scoreCount > 0 ? scoreSum / scoreCount : 0.0,
      bestSlopeScore: bestScore,
      meanMaxEdgeDeg: edgeCount > 0 ? edgeSum / edgeCount : 0.0,
      bestMaxEdgeDeg: bestEdge,
      meanCarvingPct: carveCount > 0 ? carveSum / carveCount : 0.0,
      meanSymmetryPct: symCount > 0 ? symSum / symCount : 0.0,
      totalDropM: totalDrop,
      totalDistKm: totalDist,
      maxSpeedKmh: maxSpeed,
      totalTurns: totalTurns,
      totalJumps: totalJumps,
      recentCarvingPcts: recentCarving.reversed.toList(),
    );
  }

  final int totalSessions;
  final double meanSlopeScore;
  final double bestSlopeScore;
  final double meanMaxEdgeDeg;
  final double bestMaxEdgeDeg;
  final double meanCarvingPct;
  final double meanSymmetryPct;
  final double totalDropM;
  final double totalDistKm;
  final double maxSpeedKmh;
  final int totalTurns;
  final int totalJumps;
  final List<double> recentCarvingPcts;
}

/// Smart merge proposal triggered when importing a `.fit`/`.gpx` or `.slp` file
/// that matches an existing same-day session.
class PendingMergeSuggestion {
  const PendingMergeSuggestion({
    required this.importedFileName,
    required this.importedExtension,
    required this.candidateSession,
  });

  final String importedFileName;
  final String importedExtension;
  final SkiSession candidateSession;
}
