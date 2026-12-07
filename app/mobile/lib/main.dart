import 'package:material_ui/material_ui.dart';
import 'package:slope_mobile/services/ble_transport.dart';
import 'package:slope_mobile/services/file_share_service.dart';
import 'package:slope_mobile/services/location_service.dart';
import 'package:slope_mobile/services/session_storage.dart';
import 'package:slope_mobile/services/slope_controller.dart';
import 'package:slope_mobile/theme/coros_theme.dart';
import 'package:slope_mobile/ui/slope_home_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final controller = SlopeController(
    bleTransport: FlutterBluePlusTransport(),
    storage: SessionStorageService(),
    locationService: GeolocatorLocationService(),
    fileShareService: FileShareService(),
  );
  runApp(SlopeApp(controller: controller));
}

/// Top-level Slope Flutter application widget.
class SlopeApp extends StatelessWidget {
  const SlopeApp({required this.controller, super.key});

  final SlopeController controller;

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'SLOPE — Télémétrie Ski',
        debugShowCheckedModeBanner: false,
        theme: buildCorosTheme(),
        home: SlopeHomeScreen(controller: controller),
      );
}
