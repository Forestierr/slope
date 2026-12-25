# Protocole de Validation Terrain — Phases P1 & P2

Ce document décrit la procédure rigoureuse à suivre sur neige pour collecter des jeux de données propres et valider quantitativement les algorithmes de [`docs/model.md`](model.md).

---

## 1. Préparation avant départ

1. **Vérification matérielle** :
   - Batterie chargée à $100\,\%$ à température ambiante ($> 15\,^\circ\text{C}$).
   - Mémoire Flash QSPI effacée et testée (LED verte fixe au démarrage).
   - Capteur fixé rigidement sur la boucle supérieure ou le collier plastique de la chaussure droite (en P1 mono-capteur) ou des deux chaussures (P3), avec patin TPU comprimé (**aucun jeu mécanique** à la main).
2. **Enregistrement GPS/Baro de référence** :
   - Lancer l'enregistrement sur montre GPS (Garmin / Apple Watch *WorkOutDoors*) à $1\text{ Hz}$ + smartphone dans la poche avant de la veste.

---

## 2. Séquence rituelle de début et fin de chaque descente (Run)

Pour synchroniser au milliseconde près l'IMU, la trace GPS et la caméra (GoPro / iPhone d'un observateur à $60\text{ fps}$) sans électronique complexe :

1. **Phase statique de calibration ($5\text{ secondes}$)** :
   - Skis à plat sur zone la plus horizontale possible, immobile pendant $5\text{ s}$ complètes.
   - *Utilité* : calibration du biais gyroscopique $\hat{\vec{b}}_g$ et du vecteur vertical $\vec{Z}_B$.
2. **Clap mécanique de synchronisation ($3\text{ chocs}$)** :
   - **En mono-capteur (P1)** : taper 3 fois franchement la chaussure équipée avec le bâton (visible et audible à la vidéo).
   - **En bi-capteur (P3)** : taper 3 fois les deux chaussures l'une contre l'autre (ou claquer les talons au sol simultanément).
   - *Utilité* : pic impulsionnel franc $> 8\,g$ dans l'accéléromètre permettant de recaler la vidéo et les deux capteurs à $< 5\text{ ms}$.
3. **Descente selon le scénario prévu** (voir § 3).
4. **Arrêt final ($5\text{ secondes}$ immobiles)** :
   - Permet de mesurer la dérive de biais gyroscopique accumulée pendant le run.

---

## 3. Runs étalons à enregistrer en priorité (Phase 1)

| ID Scénario | Technique demandée | Piste cible | Objectif algorithmique |
| :--- | :--- | :--- | :--- |
| **RUN-01 (Fixation)** | 2 capteurs sur la **même chaussure** : un sur collier rigide, un sur sangle Velcro | Bleue / Rouge damée | Quantifier l'atténuation/parasitage de la bande $50\text{–}190\text{ Hz}$ par le Velcro |
| **RUN-02 (Dérapage)** | Virages larges volontairement dérapés (*skidded turns*) | Bleue / Rouge damée | Établir la distribution haute de $E_{\text{vib}}$ ($50\text{–}190\text{ Hz}$) |
| **RUN-03 (Carving pur)** | Grands virages coupés sur la carre (traces fines dans la neige, zéro dérapage) | Bleue / Rouge large | Valider la faible vibration transversale malgré $\|\vec{a}\| > 1,5\,g$ et vérifier $\theta_{\text{carre}}$ |
| **RUN-04 (Mixte alterné)** | 4 virages coupés $\to$ 4 virages dérapés $\to$ 4 virages coupés | Rouge damée | Tester le pouvoir discriminant de l'Indice de Carving $I_{\text{carve}}$ au sein d'un même run |
| **RUN-05 (Effet pente)** | Traversée oblique à ski plat, puis trace directe, puis godille | Rouge soutenue ($> 20^\circ$) | Vérifier que $\theta_{\text{carre}} \approx 0^\circ$ en traversée à plat sur la pente (test du piège géométrique) |

---

## 4. Organisation et nommage des fichiers dans `data/raw/`

Chaque session de test est rangée dans un sous-dossier horodaté :

```text
data/raw/YYYY-MM-DD_<station>/
├── metadata.json               # Conditions neige, chaussures, emplacement capteur, notes par run
├── run01_slope_R.slp           # Dump binaire Flash du capteur droit
├── run01_slope_L.slp           # Dump binaire Flash du capteur gauche (si présent)
├── run01_watch.fit             # Trace GPS + baro + FC issue de la montre / téléphone
└── run01_video_labels.csv      # Timestamps vidéo des transitions de carre et type de virage
```

---

## 5. Critères d'acceptation Phase 1 / Phase 2

- **Détection des virages** : Précision $> 95\,\%$ et Rappel $> 95\,\%$ par rapport au pointage vidéo image par image.
- **Précision temporelle de l'inflexion ($\theta_{\text{carre}} = 0^\circ$)** : erreur médiane $< 80\text{ ms}$ face au passage à ski plat visible à la caméra.
- **Séparation Carving vs Dérapage** : AUC-ROC $> 0,90$ entre les virages étiquetés *coupés* et *dérapés* sur piste damée.
- **Tenue au froid** : aucune coupure ni corruption CRC-16 après $20\text{ h}$ cumulées à $-15\,^\circ\text{C}$ (test congélateur préalable).

---

## 6. Retours terrain enregistrés & correctifs associés

### Session #1 — Gryon (25 déc. 2026 · 08h47–11h36 CET, 27 descentes, 3 662 m D−)
- **Configuration** : mono-capteur `SLOPE-R` porté sur la chaussure **gauche**, flux BLE live sauvegardé en `.slp` (`63 712` blocs, `0` erreur CRC-16) + montre `.fit`.
- **Validations matérielles** :
  - Chaîne DSP $416 \to 104\text{ Hz}$ validée : plancher de bruit vibratoire `50–190 Hz` à **$8\text{ mg}$** au repos, **$16\text{ mg}$** en télésiège, **$181\text{ mg}$** en glisse lente, **$701\text{ mg}$** en glisse moyenne et **$1013\text{ mg}$** à haute vitesse ($> 12\text{ m/s}$).
  - Un seul échantillon saturé à $16{,}0\,g$ sur toute la matinée ; ODR réel mesuré à **$101{,}43\text{ Hz}$** (tolérance RC interne LSM6DS3).
  - Auto-calibrage $R_{B \leftarrow S}$ insensible au côté L/R en mono-capteur (corrélation positive vérifiée entre $\theta_{\text{carre}}$ et la courbure GPS $-\dot{\psi}_{\text{GPS}}$).
- **Bugs identifiés et corrigés** :
  1. **Wrap 32 bits (`4294,97 s`) + double souscription BLE sur reconnexion** (`slope_controller.dart`, `calibration.dart`, `io/__init__.py`) : provoquait `21 449` paquets dupliqués, des sauts de `±6801 s`, un échec d'alignement GPS (`Carre 67,5°` au lieu de `~41°`) et un faux saut `1438,60 s · Backflip 52380`.
  2. **Faux sauts en marchant (`vib_collapse`)** (`jumps.py`, `metrics.dart`, `live_telemetry.dart`) : 41 pas en chaussures de ski détectés comme sauts ; corrigé par filtrage `SKIING` / vitesse $\ge 3\text{ m/s}$, rupture sur trou temporel, plafond $4\text{ s}$ et rotation $\ge 120^\circ$ en mode `vib_collapse` (retrouve les **7 vrais sauts `Straight Air`**).
  3. **Fausses chutes à l'arrêt / déchaussage** (`falls.py`, `metrics.dart`) : 4 chocs de $7{,}8\text{–}10\,g$ en état `walk` ($< 4\text{ km/h}$) ; corrigé par exigence de glisse active dans les $1{,}5\text{ s}$ avant impact (**0 fausse chute**).
  4. **Calibration de l'Indice de Carving sur vraie neige** (`metrics/__init__.py`, `metrics.dart`) : $\gamma$ recalibré de `0,22` à `1,15` avec normalisation vitesse (`v / 10 m/s`), car les vraies vibrations neige sur collier rigide sont $3\times\text{ à }5\times$ supérieures aux hypothèses simulées initiales.
  5. **Calibration $Z_B$/PCA polluée par télésiège/marche & score de rythme** (`calibration`, `metrics`) : filtrage au sol pour $Z_B$, restriction `SKIING` pour la PCA (ratio `0,62 → 0,76`), plafond durée virage `8 s` et score de rythme robuste (IQR/médiane).
  6. **Ajout de la détection des pas de marche** (`steps.py`, `metrics.dart`) : détecte les foulées en chaussures de ski (balancement $\omega_Y \le -1{,}4\text{ rad/s}$ + choc talon $\ge 1{,}35\,g$ en rafales rythmiques ; `~160 pas` détectés à `80–102 pas/min` sur la sortie).
