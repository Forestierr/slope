# Slope Mobile (Flutter — iOS & Android)

Application mobile native **Slope** (Design System COROS Dark Telemetry) construite avec **Flutter**, compatible **iOS (prioritaire)**, **Android** et **Linux Desktop** (pour le développement et les tests BLE locaux sans Mac).

## Fonctionnalités

- **Onglet `Capteurs`** :
  - Connexion BLE 5 simultanée à **1 ou 2 capteurs** (`SLOPE-R` et `SLOPE-L`) via `flutter_blue_plus`.
  - Contrôle `Start Rec / Stop / Effacer` + enregistrement GPS téléphone en arrière-plan (`UIBackgroundModes: bluetooth-central, location, audio`).
  - Synchronisation NTP-like (`Sync` 16 octets toutes les 10 s, alignement $< 5\text{ ms}$).
  - Téléchargement `FlashDump` (fragments `134 o` réassemblés en `.slp` de `256 o` vérifiés par CRC-16).
  - Télémétrie temps réel : **Vibration Neige 50–190 Hz** (histogramme + jauge triangulaire COROS) et **Charge $g$ / Roulis**.
- **Onglet `Analyse`** :
  - Moteur biomécanique 3D **100 % hors-ligne** exécuté dans un `Isolate` Dart : auto-calibration PCA + levée d'ambiguïté $180^\circ$, filtre **Mahony 6-DoF centripète** (sans magnétomètre), **angle de carre 3D exact** sur pente, segmentation des virages, **sauts & figures freestyle**, **chutes**, **Coach Slope** et métriques bi-pieds (parité Carv 2).
  - Carte ENU topographique sombre à tracé fluo `#D4FF00`, graphiques COROS à moyenne pointillée rouge.
  - Copie du résumé **Strava** + partage natif **`.fit`**, **`.gpx`** et **`.slp`** via Share Sheet iOS/Android.
- **Onglet `Sessions`** :
  - Stockage local sur l'appareil (`slope_sessions/`), fusion 1 clic `.slp` + `.fit/.gpx`, import depuis *Fichiers* iOS / Android, et simulateur 3D (Carving / Mixte / Dérapage).

## Commandes qualité & exécution locale (Linux Fedora)

```bash
# Prérequis compilation Linux Desktop (Fedora)
sudo dnf install -y clang gtk3-devel

cd app/mobile
flutter pub get
dart format --output=none --set-exit-if-changed lib test
flutter analyze --fatal-infos
flutter test --reporter expanded
flutter run -d linux
```

> **Note BlueZ (Linux Desktop) :** l'app gère à la fois les capteurs non appairés (scan BLE ouvert), les capteurs déjà connectés au système (`systemDevices`) et les capteurs en cache BlueZ déconnectés (rafraîchissement de découverte de 2 s avant connexion GATT).

## Build iOS & Android via GitHub Actions (manuel)

Le workflow [`.github/workflows/mobile-build.yml`](../../.github/workflows/mobile-build.yml) se déclenche **manuellement** (`Actions → Build Slope Mobile (Manual) → Run workflow`) :

- `ios-unsigned` : génère un vrai **`slope-ios-unsigned.ipa`** (`Payload/Runner.app`) sur `macos-latest` sans compte Apple payant — prêt à glisser-déposer dans **Sideloadly** (Windows 10), **SideStore** ou **AltStore** avec un Apple ID gratuit (7 jours, Mode Développeur iOS requis).
- `ios-testflight` : compile, signe l'`.ipa` et l'envoie automatiquement sur **TestFlight** (nécessite les secrets Apple configurés une seule fois depuis le MacBook : `APPLE_CERT_P12_BASE64`, `APPLE_CERT_PASSWORD`, `APPLE_PROVISION_PROFILE_BASE64`, `APPLE_KEYCHAIN_PASSWORD`, `APPLE_TEAM_ID`, `APPLE_PROFILE_NAME`, `APP_STORE_CONNECT_KEY_ID`, `APP_STORE_CONNECT_ISSUER_ID`, `APP_STORE_CONNECT_KEY_P8_BASE64`).
- `android-apk` : génère un `.apk` release téléchargeable en artifact.
