import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:slope_mobile/services/slope_controller.dart';
import 'package:slope_mobile/theme/coros_theme.dart';
import 'package:slope_mobile/ui/tabs/analysis_tab.dart';
import 'package:slope_mobile/ui/tabs/sensors_tab.dart';
import 'package:slope_mobile/ui/tabs/sessions_tab.dart';
import 'package:slope_mobile/ui/widgets/coros_charts.dart';

/// Root scaffold hosting the COROS top header, error banner, 3 tabs, and iOS-style bottom bar.
class SlopeHomeScreen extends StatefulWidget {
  const SlopeHomeScreen({required this.controller, super.key});

  final SlopeController controller;

  @override
  State<SlopeHomeScreen> createState() => _SlopeHomeScreenState();
}

class _SlopeHomeScreenState extends State<SlopeHomeScreen>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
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
    if (mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: const Row(
          children: [
            SlopeHexLogo(size: 22),
            SizedBox(width: 8),
            Text(
              'SLOPE',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 16,
                letterSpacing: 2.2,
              ),
            ),
          ],
        ),
        actions: [
          Center(
            child: Padding(
              padding: const EdgeInsets.only(right: 16),
              child: Text(c.topbarStatus, style: CorosText.subLabel),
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
                    index: c.selectedTabIndex,
                    children: [
                      SensorsTab(controller: c),
                      AnalysisTab(controller: c),
                      SessionsTab(controller: c),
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
          border: Border(top: BorderSide(color: CorosColors.grid, width: 0.6)),
        ),
        child: BottomNavigationBar(
          currentIndex: c.selectedTabIndex,
          onTap: c.selectTab,
          backgroundColor: Colors.transparent,
          elevation: 0,
          selectedItemColor: CorosColors.text,
          unselectedItemColor: CorosColors.muted,
          selectedFontSize: 11.5,
          unselectedFontSize: 11.5,
          items: const [
            BottomNavigationBarItem(
              icon: Icon(Icons.bluetooth),
              label: 'Capteurs',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.show_chart),
              label: 'Analyse',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.folder_outlined),
              label: 'Sessions',
            ),
          ],
        ),
      ),
    );
  }
}
