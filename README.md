<p align="center">
  <img alt="Slope — Capteur de ski open source" src="docs/assets/logo/slope-lockup-dark-bg.svg" width="320">
</p>

# Slope — Capteur de ski open source

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
![Hardware](https://img.shields.io/badge/MCU-ESP32C3%20%7C%20nRF52840-00A9CE)
![Sampling](https://img.shields.io/badge/IMU-416%20Hz-success)
![Status](https://img.shields.io/badge/Phase-P1%2FP2%20Actif-brightgreen)

**Slope** est un capteur de mouvement open source qui se clipse sur le collier de la chaussure de ski pour analyser la qualité technique du ski (angle de carre 3D exact sur pente, pureté du carving vs dérapage, rythme, symétrie gauche/droite, sauts/figures, chutes et coaching technique), avec une **PWA mobile (style COROS Dark Telemetry)** et un résumé partageable sur **Strava**.

Inspiré de l'architecture *Carv 2*, Slope s'appuie uniquement sur **un IMU 6 axes par chaussure** (sans semelle de pression fragile), couplé à de la fusion de capteurs, une modélisation géométrique 3D rigoureuse et une analyse spectrale des vibrations de la neige.

<p align="center">
  <img alt="Capteur Slope monté sur le strap d'une chaussure de ski" src="docs/assets/branding/slope-hero-boot.jpg" width="840">
</p>

---

## Points clés techniques

- **Échantillonnage haute fréquence ($416\text{ Hz}$)** : capture sans repliement spectral (Nyquist) la bande vibratoire $50\text{–}190\text{ Hz}$ permettant de distinguer un virage coupé (*carving*) d'un virage dérapé (*skidding*), tout en décimant à $104\text{ Hz}$ pour le streaming BLE et la Flash.
- **Zéro magnétomètre (6-DoF pur)** : insensible aux boucles métalliques des chaussures, fixations et télésièges.
- **Auto-calibrage sans contrainte de pose** : alignement automatique capteur $\to$ chaussure par gravité (à l'arrêt), PCA sur $\vec{\omega}$ en virage et levée d'ambiguïté $180^\circ$ par invariant cinématique de virage incliné.
- **Angle de carre 3D exact** : projection dans le plan normal au ski par rapport à la normale locale de la piste ($\vec{n}_{\text{piste}}$) estimée depuis la trace montre **`.fit` / `.gpx`** (COROS, Garmin, Apple Watch).
- **Mémoire tampon anti-coupure + `FlashDump` BLE** : enregistrement continu par pages de $256\text{ octets}$ protégées par CRC-16, rapatriables sans perte en BLE par fragments de $134\text{ octets}$.
- **PWA mobile COROS Dark Telemetry** : utilisable dès aujourd'hui sur PC (Chrome/Edge) et **iPhone** (*Bluefy* pour Web Bluetooth, *Safari* pour l'analyse hors-ligne et la fusion `.slp` + `.fit`).

---

## Architecture du dépôt

```text
slope/
├── docs/                           # Documentation scientifique, protocole & identité visuelle
│   ├── assets/logo/                # Kit logo Slope (SVG/PNG couleur, monochrome, S seul, lockups)
│   ├── assets/branding/            # Visuels produit 3D (chaussure, vues avant/arrière, duo, alpin)
│   ├── roadmap.md                  # Feuille de route globale (MVP -> V1 -> V2 + sauts/rando/fond)
│   ├── model.md                    # Modèle physique 3D, auto-calibration PCA & Score Slope
│   ├── protocol-ble.md             # Contrat binaire GATT BLE, FlashDump 134 o & format .slp
│   └── validation-protocol.md      # Protocole de tests terrain et runs étalons P1/P2
├── firmware/                       # Code embarqué C++17 (PlatformIO multi-cibles, v0.5.0)
│   ├── platformio.ini              # Cibles [xiao_esp32c3] (défaut P1) et [xiao_ble_sense] (nRF52)
│   ├── partitions_slope_4mb.csv    # Table 4 Mo dual-OTA anti-brick (app0/app1 1,5 Mo) + LittleFS 960 Ko
│   ├── include/
│   │   ├── slope_config.h          # Constantes 416/104 Hz, UUIDs GATT, structs binaires packées
│   │   ├── slope_dsp.h             # Filtres Butterworth 30 Hz & 50-190 Hz RMS, CRC-16, blocs 256 o
│   │   ├── hal_imu.h               # Pilote I2C GY-LSM6DS3 @ 416 Hz + mode synthétique auto
│   │   ├── hal_baro.h              # Pilote I2C Bosch BMP390/BMP388 @ 25 Hz (auto-pause télésiège)
│   │   ├── hal_led.h               # LED RGB WS2812B (RMT D2) / RGB embarquée nRF52840
│   │   ├── hal_ota.h               # OTA firmware BLE-only dual-slot + SHA-256 + rollback matériel
│   │   ├── hal_power.h             # Deep Sleep + Wake-on-Motion matériel (LSM6DS3 INT1)
│   │   ├── hal_storage.h           # Stockage persistant .slp (LittleFS ESP32 / InternalFS nRF52)
│   │   └── hal_ble.h               # Serveur BLE 5.0 (Arduino-ESP32 4.0 <BLE.h> / Bluefruit)
│   └── src/main.cpp                # Boucle temps réel 416 Hz, auto-pause piste/rando, FlashDump, OTA, CLI
├── python/                         # Pipeline scientifique hors-ligne & CLI (tests unitaires)
│   ├── src/slope/
│   │   ├── io/                     # Codecs .slp (CRC-16 + pression BMP390), BLE LiveData, .fit / .gpx
│   │   ├── calibration/            # Auto-calibration PCA, synchro NTP, chocs & recalage IMU<->Montre
│   │   ├── filters/                # Biquads 416->104 Hz & filtre Mahony 6-DoF adaptatif centripète
│   │   ├── geometry/               # Normales piste 3D (GPS) & angle de carre exact θ_carre
│   │   ├── metrics/                # Virages & Score Slope, sauts/figures (jumps), chutes (falls), dual, coach
│   │   ├── disciplines/            # Analyses séparées par sport (piste, freeride, freestyle, rando, nordic)
│   │   └── simulator.py            # Jumeau numérique 3D d'un skieur sur piste inclinée (+ défauts simulés)
│   ├── scripts/                    # demo_simulation, analyze_watch, plot_run, ble_monitor, dump_flash
│   └── tests/                      # Suite de tests déterministes (unittest / pytest)
├── app/                            # Applications mobiles — Design System COROS
│   ├── mobile/                     # App native Flutter (iOS / Android / Linux, BLE 5, OTA GitHub, OpenSnowMap, TTS)
│   ├── server.py                   # Backend local Python zéro dépendance (API fusion + analyse PWA)
│   └── web/                        # PWA Dark Mode (Web Bluetooth, carte fluo, Coach)
├── .github/workflows/              # CI/CD mobile-build.yml (APK/TestFlight) & firmware-release.yml (ESP32 OTA)
├── hardware/                       # Schéma de câblage P1 (pcb/) & CAO 3D build123d + moule 3 parties (cad/)
├── data/                           # Sessions terrain (raw/ et processed/, ignorés par Git)
└── AGENTS.md                       # Invariants physiques et conventions pour les assistants IA
```

---

## Matériel & Conception 3D (P1 immédiat $\to$ V1 $\to$ V2)

<table>
  <tr>
    <td align="center" width="50%">
      <img alt="Capteur Slope — Vues 3/4 avant silicone et arrière PA12" src="docs/assets/branding/slope-front-rear.jpg" width="420"><br>
      <sub><b>Coque PA12 + surmoulage silicone RTV-2</b> : logo « S » en creux, tunnel strap 50 mm monobloc, 4 vis M2.5 &amp; évent ePTFE rétro-éclairé</sub>
    </td>
    <td align="center" width="50%">
      <img alt="Paire de capteurs Slope gauche et droite" src="docs/assets/branding/slope-duo-front.jpg" width="420"><br>
      <sub><b>Paire dual-sensor (<code>SLOPE-L</code> &amp; <code>SLOPE-R</code>)</b> : synchro BLE &lt; 5 ms, clapet USB-C étanche à rétention &amp; languette grip</sub>
    </td>
  </tr>
</table>

| Composant | Prototype P1 immédiat | Cible V1 (Autonomie 4 j) | Cible V2 (PCB Custom) |
| :--- | :--- | :--- | :--- |
| **MCU + BLE** | Seeed XIAO ESP32C3 (+ antenne U.FL) | Seeed XIAO nRF52840 Sense | Nordic nRF52840 / nRF52833 |
| **IMU 6 axes** | Module externe `GY-LSM6DS3` (I²C $3,3\text{ V}$) | LSM6DS3TR-C intégré XIAO | TDK ICM-42688-P ou BMI270 |
| **Baromètre** | Module externe `BMP390` (+ évent ePTFE) | `BMP390` / `CMAltimeter` iPhone | `BMP390` / `DPS310` intégré |
| **Mémoire locale** | Flash interne 4 Mo (LittleFS) | Flash QSPI 2 Mo intégrée | Flash SPI NOR 16 Mo |
| **Alimentation** | LiPo `502535` (400–500 mAh) + PCM | LiPo `502535` + PCM | LiPo + PCM + NTC ($0\,^\circ\text{C}$ cutoff) |
| **Boîtier 3D** | PA12 MJF / PETG + silicone RTV-2 (moule 3 parties, [`hardware/cad/`](hardware/cad/README.md)) | PA12 MJF + silicone RTV-2 + joint torique | PC/ABS IP67 + évent Gore + Pogo |

---

## Démarrage rapide

### 1. App native Flutter (iOS / Android / Linux Desktop)

```bash
# Prérequis Fedora (Linux Desktop) : sudo dnf install -y clang gtk3-devel
cd app/mobile
flutter pub get
dart format --output=none --set-exit-if-changed lib test
flutter analyze --fatal-infos
flutter test --reporter expanded
flutter run -d linux
```

> **Build iOS (sans Mac au quotidien) & Android :** déclencher manuellement le workflow GitHub Actions **Actions $\to$ Build Slope Mobile (Manual)** (`.github/workflows/mobile-build.yml`) pour compiler `ios-unsigned`, `ios-testflight` ou `android-apk`. Voir [`app/mobile/README.md`](app/mobile/README.md).

### 2. Lancer la PWA mobile (Interface style COROS + Web Bluetooth)

```bash
PYTHONPATH=python/src python3 app/server.py --host 0.0.0.0 --port 8080
# PC (Chrome/Edge)  : http://localhost:8080
# iPhone (Wi-Fi)    : http://<IP-DE-TON-PC>:8080 (Bluefy pour BLE, Safari pour analyse)
```

### 3. Compiler & flasher le XIAO ESP32C3 (PlatformIO)

```bash
pio run -d firmware -e xiao_esp32c3 -t upload
pio device monitor -d firmware
# Touches : [i] info  [s] start rec  [p] stop rec  [v] verify CRC-16  [e] erase
```

### 4. Tests unitaires & outils CLI Python

```bash
# Suite complète des tests unitaires (pipeline + géométrie 3D + dual-boot)
PYTHONPATH=python/src python3 -m unittest discover -s python/tests -v

# Analyser une trace montre COROS / Garmin (.fit ou .gpx)
PYTHONPATH=python/src python3 python/scripts/analyze_watch.py data/raw/test_1.fit

# Générer un rapport visuel HTML autonome
PYTHONPATH=python/src python3 python/scripts/plot_run.py --watch data/raw/test_1.fit --out data/processed/report.html

# Télécharger la Flash du capteur en BLE (.slp)
python/.venv/bin/python python/scripts/dump_flash.py --name SLOPE-R --out data/raw/esp32_dump.slp
```

---

## Documentation de référence

1. **[Feuille de route (`docs/roadmap.md`)](docs/roadmap.md)** : jalons P1 à P6, sauts/freestyle, chutes, ski de randonnée & ski de fond.
2. **[Modèle physique & algorithmique (`docs/model.md`)](docs/model.md)** : repères 3D, auto-calibration PCA, filtre Mahony centripète, angle de carre exact et Score Slope.
3. **[Protocole BLE & Flash (`docs/protocol-ble.md`)](docs/protocol-ble.md)** : trames binaires, `FlashDump` 134 o et synchronisation NTP $< 5\text{ ms}$.
4. **[Protocole terrain (`docs/validation-protocol.md`)](docs/validation-protocol.md)** : séquence de calibration, 3 chocs de synchro et runs étalons.
5. **[Spécification mécanique, fabrication & CAO 3D (`hardware/cad/README.md`)](hardware/cad/README.md)** : boîtier PA12 MJF + surcouche silicone RTV-2 (moule 3 parties), BOM Phase 1 (`ESP32-C3` / `GY-LSM6DS3` / `BMP390` / `WS2812B`), scripts `build123d` et exports STEP/STL.
6. **[Schéma de câblage Phase 1 (`hardware/pcb/README.md`)](hardware/pcb/README.md)** : diagramme vectoriel complet (`slope_p1_esp32c3_wiring.svg`), pinout XIAO ESP32-C3, bus I²C partagé, charge USB-C 2 fils et checklist soudure.

---

## Licence

Distribué sous licence **MIT**. Voir [`LICENSE`](LICENSE).