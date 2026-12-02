# Application Mobile Slope (Placeholder — Phases P3 & P4)

Ce dossier accueillera l'application mobile compagnon (cible P3/P4 après validation terrain des algorithmes en Python lors des phases P1 et P2).

## Exigences architecturales à respecter lors de l'initialisation (P3)

1. **Connexion BLE double capteur en arrière-plan** (`SLOPE-L` + `SLOPE-R`) :
   - Sur iOS : clés `UIBackgroundModes` obligatoires (`bluetooth-central`, `location`, `audio`) et restauration d'état CoreBluetooth (`CBCentralManagerOptionRestoreIdentifierKey`).
   - Synchronisation d'horloge continue toutes les $10\text{ s}$ via la caractéristique `Sync` (voir [`../docs/protocol-ble.md`](../docs/protocol-ble.md)) et rattrapage automatique des blocs manqués via `FlashDump`.
2. **Coaching audio temps réel** :
   - Synthèse / bips vocaux basse latence en fin de virage ou en bas de piste sans couper la musique en cours (*audio ducking*).
3. **Écosystème Montres & Export** :
   - Fusion post-session avec les entraînements enregistrés sur montre via **Apple HealthKit** (`HKWorkout` + `HKWorkoutRoute`) ou import `.fit`/`.gpx`.
   - Génération de fichiers binaires **`.fit`** enrichis (*Developer Fields* : angle de carre max, indice de carving, Score Slope) et upload vers l'API **Strava** (`POST /api/v3/uploads`).
