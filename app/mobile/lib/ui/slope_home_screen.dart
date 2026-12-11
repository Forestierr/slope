import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:slope_mobile/core/models/ski_session.dart';
import 'package:slope_mobile/services/slope_controller.dart';
import 'package:slope_mobile/theme/coros_theme.dart';
import 'package:slope_mobile/ui/screens/session_detail_screen.dart';
import 'package:slope_mobile/ui/tabs/profile_tab.dart';
import 'package:slope_mobile/ui/tabs/progress_tab.dart';
import 'package:slope_mobile/ui/tabs/sensors_tab.dart';
import 'package:slope_mobile/ui/tabs/sessions_tab.dart';
import 'package:slope_mobile/ui/widgets/coros_charts.dart';

/// Root COROS-inspired scaffold hosting the 4 bottom tabs (`Progression`,
/// `Activités`, `Skier`, `Profil`), top BLE status shortcut, smart merge
/// suggestion sheet, and navigation into [SessionDetailScreen].
class SlopeHomeScreen extends StatefulWidget {
  const SlopeHomeScreen({required this.controller, super.key});

  final SlopeController controller;

  @override
  State<SlopeHomeScreen> createState() => _SlopeHomeScreenState();
}

class _SlopeHomeScreenState extends State<SlopeHomeScreen>
    with WidgetsBindingObserver {
  int _lastHandledRevision = 0;
  bool _detailRouteOpen = false;
  bool _mergeSheetOpen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lastHandledRevision = widget.controller.reportRevision;
    widget.controller.addListener(_onStateChanged);
    unawaited(widget.controller.initialize());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_onStateChanged);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(widget.controller.checkPendingImports());
    }
  }

  void _onStateChanged() {
    if (!mounted) {
      return;
    }
    final c = widget.controller;
    setState(() {});

    // 1. Trigger Smart Merge bottom sheet when a complementary file is imported.
    if (c.pendingMergeSuggestion != null && !_mergeSheetOpen) {
      _mergeSheetOpen = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) {
          return;
        }
        unawaited(_showSmartMergeSheet(c.pendingMergeSuggestion!));
      });
    }

    // 2. Automatically present SessionDetailScreen when a fresh analysis finishes
    //    (e.g. FlashDump, Stop Rec, iOS COROS Open-In, or merged session).
    if (c.reportRevision > _lastHandledRevision && c.currentReport != null) {
      _lastHandledRevision = c.reportRevision;
      if (!_detailRouteOpen) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) {
            return;
          }
          _pushDetailScreen();
        });
      }
    }
  }

  void _pushDetailScreen() {
    if (_detailRouteOpen) {
      return;
    }
    _detailRouteOpen = true;
    unawaited(
      Navigator.of(context)
          .push(
        MaterialPageRoute<void>(
          builder: (_) => SessionDetailScreen(controller: widget.controller),
        ),
      )
          .whenComplete(() {
        _detailRouteOpen = false;
      }),
    );
  }

  void _openSession(SkiSession session) {
    _pushDetailScreen();
    unawaited(widget.controller.openSession(session));
  }

  void _runSimulation(String mode) {
    _pushDetailScreen();
    unawaited(widget.controller.runSimulation(mode));
  }

  Future<void> _showSmartMergeSheet(PendingMergeSuggestion sug) async {
    var handled = false;
    await showCorosBottomSheet<void>(
      context: context,
      padding: const EdgeInsets.fromLTRB(18, 4, 18, 24),
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Row(
            children: [
              Icon(Icons.auto_fix_high, size: 19, color: CorosColors.sky),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Fusion intelligente détectée',
                  style: CorosText.cardTitle,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Le fichier « ${sug.importedFileName} » correspond à la sortie '
            '« ${sug.candidateSession.title} » enregistrée aujourd\'hui.\n\n'
            'Veux-tu les fusionner pour obtenir l\'angle de carre 3D exact '
            'et la carte GPS sur la même fiche ?',
            style: const TextStyle(
              fontSize: 13,
              color: CorosColors.muted,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 16),
          ElevatedButton.icon(
            onPressed: () {
              handled = true;
              Navigator.of(ctx).pop();
              unawaited(widget.controller.confirmMergeSuggestion());
            },
            icon: const Icon(Icons.hub, size: 17),
            label: const Text('Fusionner dans cette sortie'),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF1A3F2B),
              foregroundColor: CorosColors.neonGreen,
              elevation: 0,
              padding: const EdgeInsets.symmetric(vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
          ),
          const SizedBox(height: 8),
          ElevatedButton(
            onPressed: () {
              handled = true;
              Navigator.of(ctx).pop();
              unawaited(widget.controller.declineMergeAndOpenStandalone());
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: CorosColors.buttonBg,
              foregroundColor: CorosColors.text,
              elevation: 0,
              padding: const EdgeInsets.symmetric(vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            child: const Text('Créer une sortie séparée'),
          ),
        ],
      ),
    );
    _mergeSheetOpen = false;
    if (!handled && widget.controller.pendingMergeSuggestion != null) {
      widget.controller.dismissMergeSuggestion();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final tabIdx = c.selectedTabIndex.clamp(0, 3);
    final bleDotColor = c.anyRecording
        ? CorosColors.corosRed
        : c.anyConnected
            ? CorosColors.neonGreen
            : CorosColors.muted;

    return PopScope(
      canPop: !c.anyRecording,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && c.anyRecording) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Enregistrement actif — utilise le bouton Maintenir dans Skier pour arrêter.',
              ),
              duration: Duration(seconds: 2),
            ),
          );
        }
      },
      child: Scaffold(
        appBar: AppBar(
          centerTitle: false,
          titleSpacing: 12,
          title: Row(
            children: [
              InkWell(
                onTap: () => c.selectTab(2),
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  decoration: BoxDecoration(
                    color: CorosColors.card,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: c.anyConnected
                          ? bleDotColor.withValues(alpha: 0.6)
                          : CorosColors.grid,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        c.anyConnected
                            ? Icons.bluetooth_connected
                            : Icons.bluetooth,
                        size: 16,
                        color: c.anyConnected
                            ? CorosColors.cyan
                            : CorosColors.muted,
                      ),
                      const SizedBox(width: 4),
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: bleDotColor,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 10),
              const SlopeHexLogo(size: 20),
              const SizedBox(width: 7),
              const Flexible(
                child: Text(
                  'SLOPE',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 15.5,
                    letterSpacing: 2.2,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          actions: [
            Center(
              child: Padding(
                padding: const EdgeInsets.only(right: 14),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 145),
                  child: Text(
                    c.topbarStatus,
                    style: CorosText.subLabel,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ),
          ],
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                children: [
                  if (c.errorBanner != null)
                    Container(
                      margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: CorosColors.pillRedBg,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              c.errorBanner!,
                              style: const TextStyle(
                                fontSize: 12,
                                color: CorosColors.pillRedText,
                              ),
                            ),
                          ),
                          IconButton(
                            icon: const Icon(
                              Icons.close,
                              size: 16,
                              color: CorosColors.pillRedText,
                            ),
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(),
                            onPressed: c.clearError,
                          ),
                        ],
                      ),
                    ),
                  Expanded(
                    child: IndexedStack(
                      index: tabIdx,
                      children: [
                        ProgressTab(
                          controller: c,
                          onOpenSession: _openSession,
                          onRunSimulation: _runSimulation,
                        ),
                        SessionsTab(
                          controller: c,
                          onOpenSession: _openSession,
                          onRunSimulation: _runSimulation,
                        ),
                        SensorsTab(controller: c),
                        ProfileTab(
                          controller: c,
                          onRunSimulation: _runSimulation,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        bottomNavigationBar: Container(
          decoration: const BoxDecoration(
            color: CorosColors.bg,
            border:
                Border(top: BorderSide(color: CorosColors.grid, width: 0.6)),
          ),
          child: BottomNavigationBar(
            type: BottomNavigationBarType.fixed,
            currentIndex: tabIdx,
            onTap: c.selectTab,
            backgroundColor: Colors.transparent,
            elevation: 0,
            selectedItemColor: CorosColors.text,
            unselectedItemColor: CorosColors.muted,
            selectedFontSize: 11,
            unselectedFontSize: 11,
            items: const [
              BottomNavigationBarItem(
                icon: Icon(Icons.show_chart),
                label: 'Progression',
              ),
              BottomNavigationBarItem(
                icon: Icon(Icons.view_list),
                label: 'Activités',
              ),
              BottomNavigationBarItem(
                icon: Icon(Icons.downhill_skiing),
                label: 'Skier',
              ),
              BottomNavigationBarItem(
                icon: Icon(Icons.person_outline),
                label: 'Profil',
              ),
            ],
          ),
        ),
      ),
    );
  }
}
