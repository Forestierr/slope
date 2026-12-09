# Slope Python — Analyse, Calibration, Géométrie 3D & Coaching

Ce sous-projet contient le moteur scientifique complet (Phases P1 & P2), testable sans aucune dépendance lourde hors **NumPy** (`bleak` est requis uniquement pour les scripts BLE temps réel).

---

## Organisation du package `slope`

- `slope.io` : Codecs binaires `.slp` ($256\text{ o}$ + CRC-16/CCITT-FALSE), décodeur BLE `LiveData` ($150\text{ o}$), parseurs natifs sans dépendance **`.fit`** (COROS / Garmin) et **`.gpx`**.
- `slope.calibration` :
  - `calibrate_sensor_to_boot` : auto-alignement $R_{B \leftarrow S}$ (gravité statique + PCA roulis + invariant cinématique $180^\circ$).
  - `ClockSynchronizer` : régression linéaire NTP BLE ($< 5\text{ ms}$ entre `SLOPE-L` et `SLOPE-R`).
  - `detect_sync_impacts` : détection des 3 chocs bâton/chaussures ($> 5\,g$).
  - `align_imu_to_gps_by_activity` : recalage temporel automatique `.slp` $\leftrightarrow$ `.fit` par corrélation de Pearson locale glissante.
- `slope.filters` : Biquads Butterworth exacts $416 \to 104\text{ Hz}$ + RMS $50\text{–}190\text{ Hz}$ (identiques au firmware C++) et filtre d'attitude 6 axes `estimate_attitude_mahony` à rejet dynamique de l'accélération centripète.
- `slope.geometry` : `estimate_slope_normals_from_gps` (régression plane glissante régularisée sur vraie trace $1\text{ Hz}$) et `compute_edge_angle` (angle de carre 3D exact $\theta_{\text{carre}}$).
- `slope.metrics` :
  - `classify_activity` & `segment_turns_and_score` (virages avec hystérésis, Indice de Carving, symétrie G/D, Score Slope).
  - `slope.metrics.jumps` : détection de sauts robuste aux rotations (micro-gravité ou effondrement `E_vib` + saturation `>= 16 g`) et figures 3D (`180`, `360`, `Backflip`, `Cork`...).
  - `slope.metrics.falls` : détection télémétrique de chutes (impact $> 6\,g$ + arrêt prolongé post-choc).
  - `slope.metrics.dual` : alignement temporel et métriques bi-capteurs (`SLOPE-L` + `SLOPE-R`, parité Carv 2).
  - `slope.metrics.coach` : conseils techniques chiffrés (**Coach Slope**) et résumé formaté **Strava**.
- `slope.disciplines` : modules séparés par discipline (`piste` avec moteur de diagnostic + baseline JSON, `freeride`, `freestyle`, `rando`, `nordic`) et détection automatique `suggest_discipline`.
- `slope.simulator` : jumeau numérique 3D (`simulate_ski_run` avec défauts simulés, `simulate_dual_a_frame_run`) et orchestrateur `run_offline_pipeline`.

---

## Scripts CLI (`python/scripts/`)

| Script | Rôle | Exemple |
| :--- | :--- | :--- |
| `demo_simulation.py` | Simule une descente 3D, encode/décode `.slp` et affiche le tableau des virages | `PYTHONPATH=python/src python3 python/scripts/demo_simulation.py` |
| `analyze_watch.py` | Découpe une journée montre `.fit`/`.gpx` en descentes, remontées et pentes 3D | `PYTHONPATH=python/src python3 python/scripts/analyze_watch.py data/raw/test_1.fit` |
| `plot_run.py` | Génère un rapport visuel HTML/SVG autonome (`--sim`, `--watch`, ou `--slp + --watch`) | `PYTHONPATH=python/src python3 python/scripts/plot_run.py --watch data/raw/test_1.fit --out data/processed/report.html` |
| `ble_monitor.py` | Écoute le flux BLE `LiveData` $104\text{ Hz}$ + ping-pong `Sync` | `python/.venv/bin/python python/scripts/ble_monitor.py --name SLOPE-R` |
| `dump_flash.py` | Télécharge la Flash `.slp` en BLE (`FlashDump` 134 o) et vérifie les CRC-16 | `python/.venv/bin/python python/scripts/dump_flash.py --name SLOPE-R --out data/raw/dump.slp` |

---

## Installation & Tests

```bash
# Tests unitaires complets (18 tests déterministes)
PYTHONPATH=python/src python3 -m unittest discover -s python/tests -v

# Environnement virtuel léger pour le BLE (Python 3.11+ / 3.14)
python3 -m venv python/.venv
python/.venv/bin/pip install numpy bleak
python/.venv/bin/pip install --no-deps -e python
```
