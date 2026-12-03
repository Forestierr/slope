# Application Mobile Slope — Architecture iOS & Écosystème Montres (Phases P3 & P4)

Ce dossier accueillera l'application mobile compagnon destinée prioritairement à **iOS (iPhone)** et interfacée avec **Garmin, COROS et Apple Watch**.

## Écosystème cible retenu

1. **Smartphone principal : iPhone (iOS)**
   - **Choix technique privilégié (P3)** : **Swift / SwiftUI natif** (ou Flutter avec pont natif CoreBluetooth/HealthKit) pour bénéficier d'une fiabilité maximale en arrière-plan par grand froid :
     - `UIBackgroundModes` : `bluetooth-central`, `location`, `audio`.
     - Restauration d'état `CBCentralManagerOptionRestoreIdentifierKey` (survit si iOS suspend l'app en poche).
     - Altimètre barométrique natif de l'iPhone (`CMAltimeter`) combiné à `CoreLocation` pour affiner la pente locale $\vec{n}_{\text{piste}}$.
   - *Note P1/P2 (Tests rapides sans compiler d'app Xcode)* : sur iPhone, Safari bloque Web Bluetooth, mais l'application gratuite **Bluefy** (ou **nRF Connect**) sur l'App Store permet de tester immédiatement le capteur **XIAO ESP32C3** en BLE !

2. **Compatibilité Montres : Garmin, COROS & Apple Watch**
   - **Garmin & COROS** : import/fusion universel de leurs fichiers **`.fit`** standards ($1\text{ Hz}$ GPS + altitude barométrique + fréquence cardiaque) directement pris en charge par [`slope.io.load_gps_file`](../python/src/slope/io/__init__.py) (ou via export automatique Garmin Connect / COROS vers Apple Santé / fichier `.fit`).
   - **Apple Watch** : lecture directe via **HealthKit** (`HKWorkout` + `HKWorkoutRoute`) à la fin de la session de ski.
   - **Strava** : génération d'un fichier `.fit` enrichi (*Developer Fields* : Score Slope, Angle de carre max, % Carving, Symétrie G/D) envoyé sur `POST /api/v3/uploads`.
