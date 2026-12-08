import 'dart:async';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slope_mobile/core/models/ski_session.dart';
import 'package:slope_mobile/services/slope_controller.dart';
import 'package:slope_mobile/theme/coros_theme.dart';
import 'package:slope_mobile/ui/widgets/coros_charts.dart';

/// Tab 1: Unified Ski Activities feed (`SkiSession` cards with R/L/GPS badges,
/// cached KPIs, smart merge between outings, and `.fit`/`.gpx`/`.slp` import).
class SessionsTab extends StatelessWidget {
  const SessionsTab({
    required this.controller,
    required this.onOpenSession,
    required this.onRunSimulation,
    super.key,
  });

  final SlopeController controller;
  final void Function(SkiSession session) onOpenSession;
  final void Function(String mode) onRunSimulation;

  @override
  Widget build(BuildContext context) {
    final sessions = controller.sessions;
    final canMergeAny = sessions.length >= 2;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
      children: [
        // 1. Header & Import Bar
        CorosCard(
          elevated: true,
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Mes Sorties (${sessions.length})',
                      style: CorosText.cardTitle,
                    ),
                    const SizedBox(height: 2),
                    const Text(
                      'IMU (.slp) & Montre (.fit / .gpx) unifiés',
                      style: CorosText.subLabel,
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Icons.refresh, size: 19),
                color: CorosColors.muted,
                tooltip: 'Rafraîchir',
                onPressed: controller.refreshLocalFiles,
              ),
              ElevatedButton.icon(
                onPressed: controller.importExternalFile,
                icon: const Icon(Icons.add, size: 16),
                label: const Text('Importer'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF143044),
                  foregroundColor: CorosColors.sky,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 2. Sessions Feed or Empty State
        if (sessions.isEmpty)
          CorosCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Icon(
                  Icons.downhill_skiing,
                  size: 36,
                  color: CorosColors.muted,
                ),
                const SizedBox(height: 10),
                const Text(
                  'Aucune sortie enregistrée',
                  textAlign: TextAlign.center,
                  style: CorosText.cardTitle,
                ),
                const SizedBox(height: 6),
                const Text(
                  'Importe un fichier .fit depuis COROS (Partager → Slope), '
                  'enregistre dans l\'onglet Skier, ou teste le simulateur 3D.',
                  textAlign: TextAlign.center,
                  style: CorosText.subLabel,
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton(
                        onPressed: controller.importExternalFile,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF143044),
                          foregroundColor: CorosColors.sky,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        child: const Text('Importer .fit / .slp'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: ElevatedButton(
                        onPressed: () => onRunSimulation('carving'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF1A3F2B),
                          foregroundColor: CorosColors.neonGreen,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        child: const Text('Démo 3D'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          )
        else
          for (var i = 0; i < sessions.length; i++) ...[
            if (i > 0) const SizedBox(height: 10),
            _SessionCard(
              session: sessions[i],
              canMerge: canMergeAny,
              onOpen: () => onOpenSession(sessions[i]),
              onMerge: () => _showMergeSheet(context, sessions[i], sessions),
              onDelete: () => _confirmDelete(context, sessions[i]),
            ),
          ],
      ],
    );
  }

  Future<void> _showMergeSheet(
    BuildContext context,
    SkiSession target,
    List<SkiSession> all,
  ) async {
    final others = all.where((s) => s.id != target.id).toList();
    if (others.isEmpty) {
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: CorosColors.cardElev,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Fusionner dans « ${target.title} »',
                  style: CorosText.cardTitle),
              const SizedBox(height: 6),
              const Text(
                'Sélectionne la sortie complémentaire (ex. trace GPS .fit ou '
                '2ᵉ chaussure .slp) à regrouper avec celle-ci.',
                style: CorosText.subLabel,
              ),
              const SizedBox(height: 12),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 260),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: others.length,
                  separatorBuilder: (_, index) =>
                      const Divider(height: 1, color: CorosColors.grid),
                  itemBuilder: (_, idx) {
                    final src = others[idx];
                    return ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        src.title,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        _sourceSummaryLabel(src.sources),
                        style: CorosText.subLabel,
                      ),
                      trailing: const Icon(
                        Icons.merge_type,
                        color: CorosColors.sky,
                      ),
                      onTap: () {
                        Navigator.of(ctx).pop();
                        unawaited(controller.mergeSessions(target, src));
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _confirmDelete(BuildContext context, SkiSession session) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: CorosColors.cardElev,
        title: const Text('Supprimer cette sortie ?'),
        content: Text(
          '« ${session.title} » et ses fichiers locaux associés seront supprimés.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text(
              'Supprimer',
              style: TextStyle(color: CorosColors.corosRed),
            ),
          ),
        ],
      ),
    );
    if (ok ?? false) {
      await controller.deleteSession(session);
    }
  }

  String _sourceSummaryLabel(SessionSources s) {
    final parts = <String>[
      if (s.hasRightSlp) 'SLOPE-R',
      if (s.hasLeftSlp) 'SLOPE-L',
      if (s.hasGps) 'GPS / .fit',
    ];
    return parts.isEmpty ? 'Vide' : parts.join(' + ');
  }
}

class _SessionCard extends StatelessWidget {
  const _SessionCard({
    required this.session,
    required this.canMerge,
    required this.onOpen,
    required this.onMerge,
    required this.onDelete,
  });

  final SkiSession session;
  final bool canMerge;
  final VoidCallback onOpen;
  final VoidCallback onMerge;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final cache = session.summaryCache;
    final src = session.sources;
    final dateStr = DateFormat('dd/MM/yyyy · HH:mm').format(
      session.createdAtUtc.toLocal(),
    );

    return InkWell(
      onTap: onOpen,
      borderRadius: BorderRadius.circular(14),
      child: CorosCard(
        padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: src.isFused
                        ? const Color(0xFF163832)
                        : src.hasAnySlp
                            ? const Color(0xFF143044)
                            : const Color(0xFF362916),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    src.isFused
                        ? Icons.hub
                        : src.hasAnySlp
                            ? Icons.memory
                            : Icons.route,
                    size: 19,
                    color: src.isFused
                        ? CorosColors.neonGreen
                        : src.hasAnySlp
                            ? CorosColors.cyan
                            : CorosColors.gpsFluo,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        session.title,
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '$dateStr · ${session.discipline.label}',
                        style: CorosText.subLabel,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  color: CorosColors.cardElev,
                  icon: const Icon(
                    Icons.more_vert,
                    size: 18,
                    color: CorosColors.muted,
                  ),
                  onSelected: (choice) {
                    switch (choice) {
                      case 'open':
                        onOpen();
                      case 'merge':
                        onMerge();
                      case 'delete':
                        onDelete();
                    }
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(
                      value: 'open',
                      child: Text('Inspecter'),
                    ),
                    if (canMerge)
                      const PopupMenuItem(
                        value: 'merge',
                        child: Text('Fusionner avec une sortie...'),
                      ),
                    const PopupMenuItem(
                      value: 'delete',
                      child: Text(
                        'Supprimer',
                        style: TextStyle(color: CorosColors.pillRedText),
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      if (src.hasRightSlp)
                        const CorosPill(label: 'SLOPE-R', tone: PillTone.green),
                      if (src.hasLeftSlp)
                        const CorosPill(label: 'SLOPE-L', tone: PillTone.green),
                      if (src.hasGps)
                        const CorosPill(label: 'GPS', tone: PillTone.amber),
                      if (src.isFused)
                        const CorosPill(
                            label: '3D Fusionné', tone: PillTone.green),
                    ],
                  ),
                ),
                if (cache != null) _SessionKpiSummary(cache: cache),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SessionKpiSummary extends StatelessWidget {
  const _SessionKpiSummary({required this.cache});

  final SessionSummaryCache cache;

  @override
  Widget build(BuildContext context) {
    if (cache.slopeScore != null && cache.slopeScore! > 0) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Text(
            cache.slopeScore!.toStringAsFixed(0),
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: CorosColors.sky,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          const Text('/100', style: CorosText.subLabel),
        ],
      );
    }
    if (cache.dropM > 0) {
      return Text(
        'D- ${cache.dropM.round()} m',
        style: const TextStyle(
          fontSize: 13.5,
          fontWeight: FontWeight.w700,
          color: CorosColors.gpsFluo,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
      );
    }
    if (cache.durationS > 0) {
      return Text(
        '${cache.durationS.toStringAsFixed(0)} s',
        style: const TextStyle(
          fontSize: 13.5,
          fontWeight: FontWeight.w600,
          color: CorosColors.titleText,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
      );
    }
    return const SizedBox.shrink();
  }
}
