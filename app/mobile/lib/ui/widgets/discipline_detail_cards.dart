import 'package:material_ui/material_ui.dart';
import 'package:slope_mobile/core/dsp/analysis_engine.dart';
import 'package:slope_mobile/core/dsp/discipline_insights.dart';
import 'package:slope_mobile/core/models/ski_session.dart';
import 'package:slope_mobile/theme/coros_theme.dart';
import 'package:slope_mobile/ui/widgets/coros_charts.dart';

/// Resolved Hero KPI + 3-column grid adapted to a session's [SkiDiscipline].
class DisciplineHeroPresentation {
  const DisciplineHeroPresentation({
    required this.heroValue,
    required this.heroUnit,
    required this.heroLabel,
    required this.gridItems,
  });

  final String heroValue;
  final String heroUnit;
  final String heroLabel;
  final List<KpiGridItem> gridItems;
}

/// Adapts the Hero KPI and 6-tile grid of [SessionDetailScreen] to [discipline]
/// while preserving the exact Alpine Piste layout for [SkiDiscipline.alpine].
DisciplineHeroPresentation resolveDisciplinePresentation(
  SkiDiscipline discipline,
  AnalysisReport report,
) {
  final ins = report.disciplineInsights;

  if (discipline == SkiDiscipline.alpine || ins == null) {
    return DisciplineHeroPresentation(
      heroValue: report.heroValue,
      heroUnit: report.heroUnit,
      heroLabel: report.heroLabel,
      gridItems: report.gridItems,
    );
  }

  switch (discipline) {
    case SkiDiscipline.alpine:
      return DisciplineHeroPresentation(
        heroValue: report.heroValue,
        heroUnit: report.heroUnit,
        heroLabel: report.heroLabel,
        gridItems: report.gridItems,
      );

    case SkiDiscipline.freeride:
      final fr = ins.freeride;
      if (fr == null) {
        return DisciplineHeroPresentation(
          heroValue: report.heroValue,
          heroUnit: report.heroUnit,
          heroLabel: report.heroLabel,
          gridItems: report.gridItems,
        );
      }
      return DisciplineHeroPresentation(
        heroValue: fr.snowProxyLabel,
        heroUnit: '',
        heroLabel: 'Neige estimée · Contrôle hors-piste',
        gridItems: [
          KpiGridItem(
            value: fr.rhythmLabel,
            label: 'Rythme',
            badgeText: fr.turnRhythmCv > 0
                ? 'CV ${fr.turnRhythmCv.toStringAsFixed(2)}'
                : null,
            badgeTone: fr.turnRhythmCv < 0.20 ? 'green' : 'amber',
          ),
          KpiGridItem(value: '${fr.dropsCount}', label: 'Drops'),
          KpiGridItem(value: '${fr.jumpTurnsCount}', label: 'Sauts-virages'),
          KpiGridItem(
            value: fr.straightLinePct.toStringAsFixed(0),
            unit: '%',
            label: 'Ligne droite',
          ),
          KpiGridItem(
            value: fr.pitchOscillationDeg.toStringAsFixed(1),
            unit: '°',
            label: 'Stabilité Av/Ar',
          ),
          KpiGridItem(value: '${fr.fallsCount}', label: 'Chutes'),
        ],
      );

    case SkiDiscipline.freestyle:
      final fs = ins.freestyle;
      if (fs == null) {
        return DisciplineHeroPresentation(
          heroValue: report.heroValue,
          heroUnit: report.heroUnit,
          heroLabel: report.heroLabel,
          gridItems: report.gridItems,
        );
      }
      return DisciplineHeroPresentation(
        heroValue:
            fs.maxAirtimeS > 0 ? fs.maxAirtimeS.toStringAsFixed(2) : '0.00',
        heroUnit: 's',
        heroLabel: 'Airtime max · Freestyle',
        gridItems: [
          KpiGridItem(value: '${fs.jumpsCount}', label: 'Sauts'),
          KpiGridItem(
            value: fs.estMaxHeightM > 0
                ? '~${fs.estMaxHeightM.toStringAsFixed(1)}'
                : '--',
            unit: 'm',
            label: 'Hauteur indic.',
          ),
          KpiGridItem(
            value: '${fs.completedRotationsPct.round()}',
            unit: '%',
            label: 'Rotations OK',
          ),
          KpiGridItem(
            value: '${fs.highImpactCount}',
            label: 'Impacts ≥ 6g',
            badgeText: fs.repeatedHighImpactWarning ? 'Attention' : null,
            badgeTone: 'red',
          ),
          KpiGridItem(
            value: '${fs.saturated16gCount}',
            label: 'Saturés ≥ 16g',
          ),
          KpiGridItem(
            value: fs.mogulContactPct != null
                ? '${fs.mogulContactPct!.round()}'
                : '--',
            unit: '%',
            label: 'Contact bosses',
          ),
        ],
      );

    case SkiDiscipline.touring:
      final ra = ins.rando;
      if (ra == null) {
        return DisciplineHeroPresentation(
          heroValue: report.heroValue,
          heroUnit: report.heroUnit,
          heroLabel: report.heroLabel,
          gridItems: report.gridItems,
        );
      }
      final hasElev = ra.hasGps || ra.hasBaro;
      if (!hasElev) {
        final hasCad = ra.cadenceSpm != null && ra.cadenceSpm! > 0;
        return DisciplineHeroPresentation(
          heroValue: hasCad
              ? '${ra.cadenceSpm!.round()}'
              : formatDurationCompact(ra.durationS),
          heroUnit: hasCad ? 'ppm' : '',
          heroLabel: hasCad
              ? 'Cadence tibia · Ski de rando (IMU seul)'
              : 'Durée enregistrée · Ski de rando (IMU seul)',
          gridItems: [
            KpiGridItem(value: '${ra.kickTurnsCount}', label: 'Conversions'),
            KpiGridItem(
              value: formatDurationCompact(ra.stopDurationS),
              label: 'Arrêts',
            ),
            KpiGridItem(
              value: formatDurationCompact(ra.durationS),
              label: 'Durée',
            ),
            const KpiGridItem(
              value: '--',
              unit: 'm',
              label: 'D+',
              badgeText: 'GPS/Baro',
              badgeTone: 'amber',
            ),
            const KpiGridItem(value: '--', unit: 'm/h', label: 'VAM moy'),
            const KpiGridItem(
              value: '--',
              unit: 'km',
              label: 'Distance',
              badgeText: 'GPS',
              badgeTone: 'amber',
            ),
          ],
        );
      }
      return DisciplineHeroPresentation(
        heroValue: '+${ra.elevationGainM.round()}',
        heroUnit: 'm',
        heroLabel: ra.hasGps
            ? 'Dénivelé positif · Ski de rando'
            : 'D+ barométrique · Ski de rando',
        gridItems: [
          KpiGridItem(
            value: ra.meanVamMph >= 10 ? '${ra.meanVamMph.round()}' : '--',
            unit: 'm/h',
            label: 'VAM moy',
          ),
          KpiGridItem(
            value: '-${ra.verticalDropM.round()}',
            unit: 'm',
            label: 'D-',
          ),
          KpiGridItem(
            value: ra.hasGps ? ra.distanceKm.toStringAsFixed(2) : '--',
            unit: 'km',
            label: 'Distance',
            badgeText: ra.hasGps ? null : 'GPS',
            badgeTone: ra.hasGps ? null : 'amber',
          ),
          KpiGridItem(
            value: ra.cadenceSpm != null ? '${ra.cadenceSpm!.round()}' : '--',
            unit: 'ppm',
            label: 'Cadence tibia',
          ),
          KpiGridItem(value: '${ra.kickTurnsCount}', label: 'Conversions'),
          KpiGridItem(
            value: formatDurationCompact(ra.stopDurationS),
            label: 'Arrêts',
          ),
        ],
      );

    case SkiDiscipline.crossCountryClassic:
      final nc = ins.nordic;
      if (nc == null) {
        return DisciplineHeroPresentation(
          heroValue: report.heroValue,
          heroUnit: report.heroUnit,
          heroLabel: report.heroLabel,
          gridItems: report.gridItems,
        );
      }
      if (!nc.hasGps) {
        return DisciplineHeroPresentation(
          heroValue:
              nc.glideRatioPct != null ? '${nc.glideRatioPct!.round()}' : '--',
          heroUnit: '%',
          heroLabel: 'Phase de glisse · Fond Classique (IMU seul)',
          gridItems: [
            KpiGridItem(
              value:
                  nc.kickZuptPct != null ? '${nc.kickZuptPct!.round()}' : '--',
              unit: '%',
              label: 'Appui ZUPT',
            ),
            KpiGridItem(
              value: nc.cadenceCpm != null ? '${nc.cadenceCpm!.round()}' : '--',
              unit: 'cpm',
              label: 'Cadence',
            ),
            KpiGridItem(value: '${nc.slipCount}', label: 'Patinages'),
            KpiGridItem(
              value: formatDurationCompact(nc.durationS),
              label: 'Durée',
            ),
            const KpiGridItem(
              value: '--',
              unit: 'km',
              label: 'Distance',
              badgeText: 'GPS',
              badgeTone: 'amber',
            ),
            const KpiGridItem(
              value: '--:--',
              unit: 'min/km',
              label: 'Allure',
              badgeText: 'GPS',
              badgeTone: 'amber',
            ),
          ],
        );
      }
      return DisciplineHeroPresentation(
        heroValue: nc.formattedPace,
        heroUnit: 'min/km',
        heroLabel: 'Allure moyenne · Fond Classique',
        gridItems: [
          KpiGridItem(
            value: nc.distanceKm.toStringAsFixed(2),
            unit: 'km',
            label: 'Distance',
          ),
          KpiGridItem(
            value: '+${nc.elevationGainM.round()}',
            unit: 'm',
            label: 'D+',
          ),
          KpiGridItem(
            value: nc.glideRatioPct != null
                ? '${nc.glideRatioPct!.round()}'
                : '--',
            unit: '%',
            label: 'Phase glisse',
          ),
          KpiGridItem(
            value: nc.cadenceCpm != null ? '${nc.cadenceCpm!.round()}' : '--',
            unit: 'cpm',
            label: 'Cadence',
          ),
          KpiGridItem(
            value: nc.cycleLengthM != null
                ? nc.cycleLengthM!.toStringAsFixed(1)
                : '--',
            unit: 'm',
            label: 'Long. cycle',
          ),
          KpiGridItem(value: '${nc.slipCount}', label: 'Patinages'),
        ],
      );

    case SkiDiscipline.crossCountrySkate:
      final ns = ins.nordic;
      if (ns == null) {
        return DisciplineHeroPresentation(
          heroValue: report.heroValue,
          heroUnit: report.heroUnit,
          heroLabel: report.heroLabel,
          gridItems: report.gridItems,
        );
      }
      if (!ns.hasGps) {
        final hasFlat = ns.flatGlidePct != null;
        return DisciplineHeroPresentation(
          heroValue: hasFlat
              ? '${ns.flatGlidePct!.round()}'
              : (ns.glideRatioPct != null
                  ? '${ns.glideRatioPct!.round()}'
                  : '--'),
          heroUnit: '%',
          heroLabel: hasFlat
              ? 'Glisse à plat · Fond Skating (IMU seul)'
              : 'Phase de glisse · Fond Skating (IMU seul)',
          gridItems: [
            KpiGridItem(
              value: ns.meanPushEdgeDeg != null
                  ? ns.meanPushEdgeDeg!.toStringAsFixed(1)
                  : '--',
              unit: '°',
              label: 'Carre poussée',
            ),
            KpiGridItem(
              value: ns.cadenceCpm != null ? '${ns.cadenceCpm!.round()}' : '--',
              unit: 'cpm',
              label: 'Cadence',
            ),
            KpiGridItem(
              value: ns.glideRatioPct != null
                  ? '${ns.glideRatioPct!.round()}'
                  : '--',
              unit: '%',
              label: 'Phase glisse',
            ),
            KpiGridItem(
              value: formatDurationCompact(ns.durationS),
              label: 'Durée',
            ),
            const KpiGridItem(
              value: '--',
              unit: 'km',
              label: 'Distance',
              badgeText: 'GPS',
              badgeTone: 'amber',
            ),
            const KpiGridItem(
              value: '--:--',
              unit: 'min/km',
              label: 'Allure',
              badgeText: 'GPS',
              badgeTone: 'amber',
            ),
          ],
        );
      }
      return DisciplineHeroPresentation(
        heroValue: ns.formattedPace,
        heroUnit: 'min/km',
        heroLabel: 'Allure moyenne · Fond Skating',
        gridItems: [
          KpiGridItem(
            value: ns.distanceKm.toStringAsFixed(2),
            unit: 'km',
            label: 'Distance',
          ),
          KpiGridItem(
            value: '+${ns.elevationGainM.round()}',
            unit: 'm',
            label: 'D+',
          ),
          KpiGridItem(
            value:
                ns.flatGlidePct != null ? '${ns.flatGlidePct!.round()}' : '--',
            unit: '%',
            label: 'Glisse à plat',
          ),
          KpiGridItem(
            value: ns.meanPushEdgeDeg != null
                ? ns.meanPushEdgeDeg!.toStringAsFixed(1)
                : '--',
            unit: '°',
            label: 'Carre poussée',
          ),
          KpiGridItem(
            value: ns.cadenceCpm != null ? '${ns.cadenceCpm!.round()}' : '--',
            unit: 'cpm',
            label: 'Cadence',
          ),
          KpiGridItem(
            value: ns.cycleLengthM != null
                ? ns.cycleLengthM!.toStringAsFixed(1)
                : '--',
            unit: 'm',
            label: 'Long. cycle',
          ),
        ],
      );
  }
}

/// Control-oriented descriptive summary card for Freeride (`model.md` § 9.1).
class FreerideSummaryCard extends StatelessWidget {
  const FreerideSummaryCard({required this.insights, super.key});

  final FreerideInsights insights;

  @override
  Widget build(BuildContext context) => CorosCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text(
                  'Synthèse Freeride · Contrôle & Neige',
                  style: CorosText.cardTitle,
                ),
                CorosPill(
                  label: insights.snowProxyLabel,
                  tone: PillTone.green,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Rythme ${insights.rhythmLabel.toLowerCase()} '
              '(CV ${insights.turnRhythmCv.toStringAsFixed(2)}), '
              '${insights.dropsCount} ${insights.dropsCount > 1 ? 'drops' : 'drop'}, '
              '${insights.jumpTurnsCount} ${insights.jumpTurnsCount > 1 ? 'sauts-virages' : 'saut-virage'} et '
              '${insights.straightLinePct.toStringAsFixed(0)} % en ligne droite.',
              style: const TextStyle(
                fontSize: 12.5,
                color: CorosColors.text,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'En hors-piste, l\'indice de carving est masqué et le dérapage/pivot '
              'n\'est jamais pénalisé. La télémétrie ne remplace ni le DVA ni '
              'l\'évaluation nivologique.',
              style: CorosText.subLabel,
            ),
          ],
        ),
      );
}

/// Descriptive park & jumps summary card for Freestyle (`model.md` § 9.2).
class FreestyleSummaryCard extends StatelessWidget {
  const FreestyleSummaryCard({required this.insights, super.key});

  final FreestyleInsights insights;

  @override
  Widget build(BuildContext context) => CorosCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text(
                  'Synthèse Freestyle · Sauts & Réceptions',
                  style: CorosText.cardTitle,
                ),
                CorosPill(
                  label:
                      '${insights.jumpsCount} ${insights.jumpsCount > 1 ? 'sauts' : 'saut'}',
                ),
                if (insights.saturated16gCount > 0)
                  CorosPill(
                    label: '${insights.saturated16gCount} × ≥ 16 g',
                    tone: PillTone.red,
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Airtime max ${insights.maxAirtimeS.toStringAsFixed(2)} s '
              '(hauteur balistique indicative ~${insights.estMaxHeightM.toStringAsFixed(1)} m) · '
              '${insights.completedRotationsPct.round()} % de rotations complètes.',
              style: const TextStyle(
                fontSize: 12.5,
                color: CorosColors.text,
                height: 1.4,
              ),
            ),
            if (insights.repeatedHighImpactWarning) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: CorosColors.pillRedBg,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: CorosColors.coral.withValues(alpha: 0.5),
                  ),
                ),
                child: Text(
                  '⚠ Impacts répétés à forte charge détectés '
                  '(${insights.highImpactCount} ${insights.highImpactCount > 1 ? 'réceptions' : 'réception'} ≥ 6 g'
                  '${insights.saturated16gCount > 0 ? ', dont ${insights.saturated16gCount} ${insights.saturated16gCount > 1 ? 'saturées' : 'saturée'} ≥ 16 g' : ''}).',
                  style: const TextStyle(
                    fontSize: 12,
                    color: CorosColors.pillRedText,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 8),
            const Text(
              'Détection résistante aux rotations 3D (vib_collapse). '
              'Les grabs ne sont pas exposés (non fiables sur boot).',
              style: CorosText.subLabel,
            ),
          ],
        ),
      );
}

/// Ascent/descent summary card for Ski Touring (`model.md` § 9.3).
class RandoSummaryCard extends StatelessWidget {
  const RandoSummaryCard({required this.insights, super.key});

  final RandoInsights insights;

  @override
  Widget build(BuildContext context) {
    final hasElev = insights.hasGps || insights.hasBaro;
    return CorosCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text(
                'Synthèse Rando · Montée & Conversions',
                style: CorosText.cardTitle,
              ),
              CorosPill(
                label: hasElev
                    ? '+${insights.elevationGainM.round()} m D+'
                    : 'IMU seul · ${insights.kickTurnsCount} conv.',
                tone: hasElev ? PillTone.green : PillTone.amber,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            hasElev
                ? 'VAM moyenne ${insights.meanVamMph.round()} m/h · '
                    'D- ${insights.verticalDropM.round()} m · '
                    '${insights.kickTurnsCount} ${insights.kickTurnsCount > 1 ? 'conversions' : 'conversion'} · '
                    'Arrêts ${formatDurationCompact(insights.stopDurationS)}'
                    '${insights.cadenceSpm != null ? ' · Cadence ${insights.cadenceSpm!.round()} pas/min' : ''}.'
                : '${insights.kickTurnsCount} ${insights.kickTurnsCount > 1 ? 'conversions' : 'conversion'} · '
                    'Arrêts ${formatDurationCompact(insights.stopDurationS)}'
                    '${insights.cadenceSpm != null ? ' · Cadence ${insights.cadenceSpm!.round()} pas/min' : ''}.',
            style: const TextStyle(
              fontSize: 12.5,
              color: CorosColors.text,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            hasElev
                ? 'En montée (collier déverrouillé), l\'IMU mesure la cadence et '
                    'les conversions au tibia ; le baromètre pilote la VAM.'
                : 'Associe une trace .fit/.gpx (ou un baromètre BMP390) pour '
                    'ajouter le D+, le D-, la distance et la VAM.',
            style: CorosText.subLabel,
          ),
        ],
      ),
    );
  }
}

/// Classic & Skating Nordic summary card (`model.md` § 9.4–9.5).
class NordicSummaryCard extends StatelessWidget {
  const NordicSummaryCard({
    required this.insights,
    required this.isSkating,
    super.key,
  });

  final NordicInsights insights;
  final bool isSkating;

  @override
  Widget build(BuildContext context) {
    final pillLabel = insights.hasGps
        ? '${insights.formattedPace} min/km'
        : (isSkating && insights.flatGlidePct != null
            ? 'IMU · ${insights.flatGlidePct!.round()} % à plat'
            : (!isSkating && insights.glideRatioPct != null
                ? 'IMU · ${insights.glideRatioPct!.round()} % glisse'
                : 'IMU seul'));
    return CorosCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                isSkating
                    ? 'Synthèse Fond · Skating'
                    : 'Synthèse Fond · Classique',
                style: CorosText.cardTitle,
              ),
              CorosPill(
                label: pillLabel,
                tone: insights.hasGps ? PillTone.green : PillTone.amber,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            isSkating
                ? 'Glisse à plat (|θ| < 5°) : '
                    '${insights.flatGlidePct != null ? '${insights.flatGlidePct!.round()} %' : '--'} · '
                    'Carre poussée : '
                    '${insights.meanPushEdgeDeg != null ? '${insights.meanPushEdgeDeg!.toStringAsFixed(1)}°' : '--'} · '
                    'Cadence : ${insights.cadenceCpm != null ? '${insights.cadenceCpm!.round()} cpm' : '--'}'
                    '${insights.cycleLengthM != null ? ' · Cycle : ${insights.cycleLengthM!.toStringAsFixed(1)} m' : ''}.'
                : 'Phase de glisse : '
                    '${insights.glideRatioPct != null ? '${insights.glideRatioPct!.round()} %' : '--'} · '
                    'Appui ZUPT : '
                    '${insights.kickZuptPct != null ? '${insights.kickZuptPct!.round()} %' : '--'} · '
                    'Patinages détectés : ${insights.slipCount}.',
            style: const TextStyle(
              fontSize: 12.5,
              color: CorosColors.text,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            !insights.hasGps
                ? 'Associe une trace .fit/.gpx (Montre) pour calculer l\'allure, '
                    'la distance, le D+ et la longueur de cycle.'
                : (isSkating
                    ? 'Maintenir le ski porteur à plat durant la glisse maximise le rendement.'
                    : 'Talon libre & bâtons non mesurés : suivi de progression par rapport à ta baseline personnelle.'),
            style: CorosText.subLabel,
          ),
        ],
      ),
    );
  }
}
