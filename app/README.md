# Application Mobile Slope — PWA Dark Telemetry (Style COROS)

Ce dossier contient l'interface mobile **PWA** (`app/web/`) et son serveur Python local zéro dépendance (`app/server.py`), utilisables dès aujourd'hui depuis **Fedora / Windows** et **iPhone (iOS)** sans Mac ni Xcode.

---

## Architecture actuelle (Phase 1 & 2 — Opérationnelle)

- **`app/server.py`** : serveur HTTP multi-thread Python (stdlib) connecté directement au package `slope`. Expose :
  - `GET /api/files` : liste les fichiers `.fit`, `.gpx` et `.slp` présents dans `data/raw/`.
  - `GET /api/analyze/local?file=...` : analyse une sortie montre (`.fit`/`.gpx`) ou un log capteur brut (`.slp`).
  - `GET /api/analyze/fuse?slp=...&watch=...` : recale automatiquement les horloges et fusionne un `.slp` capteur avec une trace montre `.fit`/`.gpx` (angle de carre 3D, carving, sauts/figures, chutes, Coach Slope, résumé Strava).
  - `GET /api/analyze/sim?mode=carving|mixed|skidding` : exécute le jumeau numérique 3D.
  - `POST /api/analyze/upload?name=...&save=1` : reçoit les dumps BLE `.slp` ou les fichiers importés depuis l'iPhone.
- **`app/web/`** (`index.html`, `styles.css`, `app.js`, `manifest.json`, `sw.js`) :
  - **Design System COROS** : fond `#0D111A`, cartes `#161B26`, chiffres condensés tabulaires blancs + unités grises alignées, jauges à curseur triangulaire blanc `▲`, histogramme vibration haute densité, courbes fines avec moyenne pointillée rouge, carte ENU à tracé jaune-vert fluo `#D4FF00`.
  - **Onglet `Capteurs`** : connexion **Web Bluetooth** à 1 ou 2 capteurs (`SLOPE-R` / `SLOPE-L`), contrôle `Start / Stop / Erase`, synchro NTP (`RTT`), live $104\text{ Hz}$ et bouton **`FlashDump`** ($134\text{ o}$).
  - **Onglet `Analyse`** : carte fluo, Hero KPI, grille 3 colonnes, **Coach Slope**, **Sauts / Figures / Chutes**, graphiques et bouton **« Copier résumé pour Strava »**.
  - **Onglet `Sessions`** : fusion 1 clic `.slp` + `.fit/.gpx`, import de fichiers iPhone/PC et simulations 3D.

---

## Utilisation sur PC et iPhone

```bash
# Depuis la racine du projet
PYTHONPATH=python/src python3 app/server.py --host 0.0.0.0 --port 8080
```

- **PC (Fedora / Windows)** : ouvrir `http://localhost:8080` dans **Chrome** ou **Edge** (Web Bluetooth actif).
- **iPhone (même Wi-Fi)** : ouvrir `http://<IP-DU-PC>:8080` :
  - dans **Bluefy** (app gratuite sur l'App Store) pour le **Web Bluetooth** avec les XIAO ESP32C3,
  - dans **Safari** pour l'analyse `.fit`/`.slp` et l'installation sur l'écran d'accueil (*Partager $\to$ Sur l'écran d'accueil*).

---

## Évolution prévue (Phases P3 & P4)

- **Export Strava direct** : génération de vignette PNG partageable + OAuth2 `PUT /api/v3/activities/{id}` pour enrichir automatiquement la description des sorties synchronisées par la COROS Pace 4 / Garmin / Apple Watch.
- **App native arrière-plan (Flutter + build Cloud iOS)** : connexion BLE persistante écran verrouillé (`UIBackgroundModes: bluetooth-central, location, audio`), coaching vocal en direct dans les écouteurs et import **Apple HealthKit** (`HKWorkoutRoute`).
