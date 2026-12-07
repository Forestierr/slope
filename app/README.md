# Applications Mobiles Slope — Flutter Native & PWA Dark Telemetry (Style COROS)

Ce dossier regroupe deux interfaces partageant le même **Design System COROS Dark Telemetry** et le même protocole binaire BLE/Flash :

1. **`app/mobile/` (App native Flutter — iOS prioritaire, Android & Linux Desktop)** :
   - Connexion BLE 5 native (`flutter_blue_plus`) à 1 ou 2 capteurs (`SLOPE-R` / `SLOPE-L`), synchro NTP `< 5 ms`, `FlashDump` (`134 o` $\to$ `.slp` + CRC-16) et enregistrement GPS arrière-plan (`UIBackgroundModes: bluetooth-central, location, audio`).
   - Moteur biomécanique 3D **100 % hors-ligne** exécuté en `Isolate` Dart (auto-calib PCA, Mahony 6-DoF centripète, angle de carre 3D exact, sauts/figures, chutes, Coach Slope, métriques bi-pieds Carv 2).
   - Import/export natif **`.fit`**, **`.gpx`**, **`.slp`** (Share Sheet & *Fichiers* iOS/Android) et workflow CI manuel [`.github/workflows/mobile-build.yml`](../.github/workflows/mobile-build.yml).
   - Documentation dédiée : [`app/mobile/README.md`](mobile/README.md).
2. **`app/web/` + `app/server.py` (PWA locale zéro dépendance)** :
   - Utilisable sur PC (Chrome/Edge) et iPhone (Bluefy / Safari) via le backend Python local.

---

## PWA locale (`app/web/` + `app/server.py`)

- **`app/server.py`** : serveur HTTP multi-thread Python (stdlib) connecté directement au package `slope`. Expose :
  - `GET /api/files` : liste les fichiers `.fit`, `.gpx` et `.slp` présents dans `data/raw/`.
  - `GET /api/analyze/local?file=...` : analyse une sortie montre (`.fit`/`.gpx`) ou un log capteur brut (`.slp`).
  - `GET /api/analyze/fuse?slp=...&watch=...` : recale automatiquement les horloges et fusionne un `.slp` capteur avec une trace montre `.fit`/`.gpx`.
  - `GET /api/analyze/dual?r=...&l=...` : analyse bi-capteur (`SLOPE-R` + `SLOPE-L`).
  - `GET /api/analyze/sim?mode=carving|mixed|skidding` : exécute le jumeau numérique 3D.
  - `POST /api/analyze/upload?name=...&save=1` : reçoit les dumps BLE `.slp` ou les fichiers importés depuis l'iPhone.
- **`app/web/`** (`index.html`, `styles.css`, `app.js`, `manifest.json`, `sw.js`) :
  - **Design System COROS** : fond `#0D111A`, cartes `#161B26`, chiffres condensés tabulaires blancs, jauges à curseur triangulaire blanc `▲`, histogramme vibration haute densité, courbes fines avec moyenne pointillée rouge, carte ENU fluo `#D4FF00`.

```bash
# Lancer la PWA locale depuis la racine du projet
PYTHONPATH=python/src python3 app/server.py --host 0.0.0.0 --port 8080
```

---

## Évolutions prévues (Phase P4)

- **Coaching vocal temps réel** dans les écouteurs (`flutter_tts` + `AVAudioSession` audio ducking).
- **Apple HealthKit** (`HKWorkout` + `HKWorkoutRoute`) & **Health Connect** Android.
- **Export Strava direct** : OAuth2 `POST /api/v3/uploads` (`.fit`) et `PUT /api/v3/activities/{id}`.
