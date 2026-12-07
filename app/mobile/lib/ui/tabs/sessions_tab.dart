import 'package:material_ui/material_ui.dart';
import 'package:slope_mobile/services/session_storage.dart';
import 'package:slope_mobile/services/slope_controller.dart';
import 'package:slope_mobile/theme/coros_theme.dart';
import 'package:slope_mobile/ui/widgets/coros_charts.dart';

/// Tab 3: Local sessions library, 1-click `.slp` + `.fit/.gpx` fusion,
/// external file import (iOS Files / Android), 3D digital twin simulator, and sharing.
class SessionsTab extends StatefulWidget {
  const SessionsTab({required this.controller, super.key});

  final SlopeController controller;

  @override
  State<SessionsTab> createState() => _SessionsTabState();
}

class _SessionsTabState extends State<SessionsTab> {
  String? _selectedSlp;
  String? _selectedWatch;

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final slpFiles = controller.slpFiles;
    final watchFiles = controller.watchFiles;
    final allFiles = controller.storedFiles;

    if (_selectedSlp != null && !slpFiles.any((f) => f.name == _selectedSlp)) {
      _selectedSlp = null;
    }
    _selectedSlp ??= slpFiles.isNotEmpty ? slpFiles.first.name : null;

    if (_selectedWatch != null &&
        !watchFiles.any((f) => f.name == _selectedWatch)) {
      _selectedWatch = null;
    }
    _selectedWatch ??= watchFiles.isNotEmpty ? watchFiles.first.name : null;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
      children: [
        // 1. Sensor + Watch Fusion Card
        CorosCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Fusionner Capteur (.slp) + Montre (.fit/.gpx)',
                style: CorosText.cardTitle,
              ),
              const SizedBox(height: 6),
              const Text(
                'Recalage automatique des horloges + calcul Angle de carre 3D, '
                'Carving, Sauts, Chutes & Coach.',
                style: CorosText.subLabel,
              ),
              const SizedBox(height: 12),
              _DarkDropdown(
                hint: '-- Choisir un fichier .slp --',
                value: _selectedSlp,
                items: [
                  for (final f in slpFiles)
                    DropdownMenuItem(
                      value: f.name,
                      child: Text(
                        '${f.name} (${f.sizeKb.toStringAsFixed(1)} Ko)',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (v) => setState(() => _selectedSlp = v),
              ),
              const SizedBox(height: 8),
              _DarkDropdown(
                hint: '-- Choisir une trace montre .fit / .gpx --',
                value: _selectedWatch,
                items: [
                  for (final f in watchFiles)
                    DropdownMenuItem(
                      value: f.name,
                      child: Text(
                        '${f.name} (${f.sizeKb.toStringAsFixed(1)} Ko)',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (v) => setState(() => _selectedWatch = v),
              ),
              const SizedBox(height: 12),
              ElevatedButton(
                onPressed: (_selectedSlp != null && _selectedWatch != null)
                    ? () => controller.fuseStoredFiles(
                          _selectedSlp!,
                          _selectedWatch!,
                        )
                    : null,
                style: ElevatedButton.styleFrom(
                  backgroundColor: CorosColors.corosRed,
                  foregroundColor: CorosColors.text,
                  disabledBackgroundColor: CorosColors.corosRed.withValues(
                    alpha: 0.35,
                  ),
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                child: const Text(
                  'Fusionner & Analyser',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 2. Import External File (iOS Files / Android)
        CorosCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Importer depuis l\'appareil',
                style: CorosText.cardTitle,
              ),
              const SizedBox(height: 6),
              const Text(
                'Sélectionne un fichier .fit (COROS, Garmin), .gpx ou un dump '
                'capteur .slp depuis Fichiers iOS / Android.',
                style: CorosText.subLabel,
              ),
              const SizedBox(height: 12),
              ElevatedButton.icon(
                onPressed: controller.importExternalFile,
                icon: const Icon(Icons.file_upload_outlined, size: 18),
                label: const Text('+ Choisir un fichier (.fit / .gpx / .slp)'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: CorosColors.corosRed,
                  foregroundColor: CorosColors.text,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 3. 3D Digital Twin Simulation
        CorosCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Simulation 3D (Jumeau numérique)',
                style: CorosText.cardTitle,
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _SimButton(
                      label: 'Carving',
                      bgColor: const Color(0xFF1A3F2B),
                      fgColor: CorosColors.neonGreen,
                      onPressed: () => controller.runSimulation('carving'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _SimButton(
                      label: 'Mixte',
                      bgColor: const Color(0xFF143044),
                      fgColor: CorosColors.sky,
                      onPressed: () => controller.runSimulation('mixed'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _SimButton(
                      label: 'Dérapage',
                      onPressed: () => controller.runSimulation('skidding'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 4. Local Saved Sessions List
        CorosCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Fichiers locaux (${allFiles.length})',
                    style: CorosText.cardTitle,
                  ),
                  IconButton(
                    icon: const Icon(Icons.refresh, size: 18),
                    color: CorosColors.muted,
                    tooltip: 'Actualiser',
                    onPressed: controller.refreshLocalFiles,
                  ),
                ],
              ),
              if (allFiles.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    'Aucun fichier enregistré sur l\'appareil. Connecte un capteur '
                    'ou importe un fichier .fit / .gpx / .slp.',
                    style: CorosText.subLabel,
                  ),
                )
              else
                for (var i = 0; i < allFiles.length; i++) ...[
                  if (i > 0) const Divider(height: 12, color: CorosColors.grid),
                  _StoredFileRow(
                    file: allFiles[i],
                    onOpen: () => controller.openStoredFile(allFiles[i]),
                    onShare: (origin) => controller.shareStoredFile(
                      allFiles[i],
                      sharePositionOrigin: origin,
                    ),
                    onDelete: () => _confirmDelete(context, allFiles[i]),
                  ),
                ],
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _confirmDelete(
    BuildContext context,
    StoredSessionFile file,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: CorosColors.cardElev,
        title: const Text('Supprimer ce fichier ?'),
        content: Text('Supprimer définitivement "${file.name}" ?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: TextButton.styleFrom(foregroundColor: CorosColors.corosRed),
            child: const Text('Supprimer'),
          ),
        ],
      ),
    );
    if (ok ?? false) {
      await widget.controller.deleteStoredFile(file);
    }
  }
}

class _DarkDropdown extends StatelessWidget {
  const _DarkDropdown({
    required this.hint,
    required this.value,
    required this.items,
    required this.onChanged,
  });

  final String hint;
  final String? value;
  final List<DropdownMenuItem<String>> items;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: CorosColors.bg,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: CorosColors.grid),
        ),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<String>(
            isExpanded: true,
            dropdownColor: CorosColors.cardElev,
            value: value,
            hint: Text(hint, style: CorosText.subLabel),
            style: const TextStyle(color: CorosColors.text, fontSize: 13),
            items: items,
            onChanged: onChanged,
          ),
        ),
      );
}

class _SimButton extends StatelessWidget {
  const _SimButton({
    required this.label,
    required this.onPressed,
    this.bgColor = CorosColors.buttonBg,
    this.fgColor = CorosColors.text,
  });

  final String label;
  final VoidCallback onPressed;
  final Color bgColor;
  final Color fgColor;

  @override
  Widget build(BuildContext context) => ElevatedButton(
        onPressed: onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: bgColor,
          foregroundColor: fgColor,
          elevation: 0,
          padding: const EdgeInsets.symmetric(vertical: 11),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
        child: Text(label),
      );
}

class _StoredFileRow extends StatelessWidget {
  const _StoredFileRow({
    required this.file,
    required this.onOpen,
    required this.onShare,
    required this.onDelete,
  });

  final StoredSessionFile file;
  final VoidCallback onOpen;
  final ValueChanged<Rect?> onShare;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onOpen,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      file.name,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${file.sizeKb.toStringAsFixed(1)} Ko · '
                      '${file.extension.toUpperCase()}',
                      style: CorosText.subLabel,
                    ),
                  ],
                ),
              ),
              Builder(
                builder: (btnCtx) => IconButton(
                  icon: const Icon(Icons.ios_share, size: 18),
                  color: CorosColors.sky,
                  tooltip: 'Partager',
                  onPressed: () {
                    final box = btnCtx.findRenderObject() as RenderBox?;
                    final origin =
                        (box != null && box.hasSize && !box.size.isEmpty)
                            ? (box.localToGlobal(Offset.zero) & box.size)
                            : null;
                    onShare(origin);
                  },
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close, size: 18),
                color: CorosColors.muted,
                tooltip: 'Supprimer',
                onPressed: onDelete,
              ),
            ],
          ),
        ),
      );
}
