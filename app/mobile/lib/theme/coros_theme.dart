import 'package:material_ui/material_ui.dart';

/// COROS-inspired Dark Telemetry palette matching `app/web/styles.css`.
abstract final class CorosColors {
  static const Color bg = Color(0xFF0D111A);
  static const Color card = Color(0xFF161B26);
  static const Color cardElev = Color(0xFF1B202C);
  static const Color grid = Color(0xFF2A3140);
  static const Color text = Color(0xFFFFFFFF);
  static const Color titleText = Color(0xFFE5E9F0);
  static const Color muted = Color(0xFF8A93A2);
  static const Color unit = Color(0xFF9BA3B0);
  static const Color buttonBg = Color(0xFF232B3A);

  static const Color corosRed = Color(0xFFE62E2D);
  static const Color magenta = Color(0xFFE93B77);
  static const Color neonGreen = Color(0xFF4CE14C);
  static const Color gpsFluo = Color(0xFFD4FF00);
  static const Color sky = Color(0xFF38BDF8);
  static const Color cyan = Color(0xFF22D3EE);
  static const Color orange = Color(0xFFFF9500);
  static const Color amber = Color(0xFFF59E0B);
  static const Color coral = Color(0xFFEF4444);
  static const Color mint = Color(0xFF34D399);

  static const Color pillGreenBg = Color(0xFF163832);
  static const Color pillRedBg = Color(0xFF361922);
  static const Color pillRedText = Color(0xFFF87171);
  static const Color pillAmberBg = Color(0xFF362916);
  static const Color pillAmberText = Color(0xFFFBBF24);
  static const Color pillMutedBg = Color(0xFF232A38);
}

/// Text style helpers enforcing tabular numerals (`FontFeature.tabularFigures`).
abstract final class CorosText {
  static const TextStyle heroNum = TextStyle(
    fontSize: 44,
    fontWeight: FontWeight.w700,
    color: CorosColors.text,
    height: 1.0,
    letterSpacing: -0.8,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  static const TextStyle medNum = TextStyle(
    fontSize: 30,
    fontWeight: FontWeight.w700,
    color: CorosColors.text,
    height: 1.0,
    letterSpacing: -0.5,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  static const TextStyle smNum = TextStyle(
    fontSize: 24,
    fontWeight: FontWeight.w700,
    color: CorosColors.text,
    height: 1.0,
    letterSpacing: -0.3,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  static const TextStyle unit = TextStyle(
    fontSize: 13,
    fontWeight: FontWeight.w500,
    color: CorosColors.unit,
  );

  static const TextStyle subLabel = TextStyle(
    fontSize: 12,
    color: CorosColors.muted,
  );

  static const TextStyle cardTitle = TextStyle(
    fontSize: 15,
    fontWeight: FontWeight.w600,
    color: CorosColors.titleText,
  );
}

ThemeData buildCorosTheme() => ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: CorosColors.bg,
      colorScheme: const ColorScheme.dark(
        primary: CorosColors.corosRed,
        secondary: CorosColors.sky,
        surface: CorosColors.card,
        error: CorosColors.coral,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: CorosColors.bg,
        foregroundColor: CorosColors.text,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      dividerColor: CorosColors.grid,
      snackBarTheme: const SnackBarThemeData(
        backgroundColor: CorosColors.cardElev,
        contentTextStyle: TextStyle(color: CorosColors.text, fontSize: 13),
        behavior: SnackBarBehavior.floating,
      ),
    );

/// Displays a COROS-styled modal bottom sheet that never gets clipped at 50%
/// height on iPhone: always uses `isScrollControlled: true`, `useSafeArea: true`,
/// a drag handle, keyboard-aware bottom padding, and vertical scrolling so the
/// bottom-most button is always reachable.
Future<T?> showCorosBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  EdgeInsetsGeometry padding = const EdgeInsets.fromLTRB(16, 4, 16, 24),
}) =>
    showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: CorosColors.cardElev,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(ctx).height * 0.88,
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: padding.add(
              EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
            ),
            child: builder(ctx),
          ),
        ),
      ),
    );
