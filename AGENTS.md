# AGENTS.md — Guide pour les assistants IA sur le projet Slope

Ce document fournit le contexte architectural, les invariants physiques non négociables et les conventions de développement du projet **Slope** (capteur de chaussure de ski open source type Carv 2). Toute modification de code (firmware, Python, mobile, mécanique) doit respecter ces principes.

---

## 1. Vision et architecture du système

Slope mesure la qualité technique du ski à l'aide d'**un IMU 6 axes (accéléromètre + gyroscope) fixé rigidement sur le collier de chaque chaussure de ski** (`SLOPE-L` et `SLOPE-R`), couplé aux données GPS/barométriques d'un smartphone ou d'une montre connectée.

### Phases actuelles prioritaires
- **Phase 1 (Prototype & Acquisition)** : Firmware PlatformIO multi-cibles (`hal_*`) sur **Seeed XIAO ESP32C3** (+ module externe `GY-LSM6DS3`) pour prototyper immédiatement, avec parité complète sur **Seeed XIAO nRF52840 Sense** (LSM6DS3TR-C intégré + QSPI Flash 2 Mo + BLE 5, cible officielle V1 basse consommation).
- **Phase 2 (Algorithmes hors-ligne)** : Package Python (`python/src/slope/`) pour ingérer les logs IMU + traces `.fit`/`.gpx`, calibrer automatiquement le repère chaussure, calculer l'angle de carre 3D exact et qualifier le carving.
- **Phases ultérieures (P3–P6)** : Dual-sensor synchronisé $< 5\text{ ms}$ + métriques bi-pieds (parité Carv 2), app mobile native arrière-plan avec coaching audio (`app/`), export `.fit` Strava / HealthKit, puis PCB custom KiCad + boîtier IP67 (`hardware/`).

---

## 2. Invariants physiques et techniques (NON NÉGOCIABLES)

1. **Pas de magnétomètre (6-DoF uniquement)** :
   - Ne jamais utiliser de magnétomètre (9-DoF) pour le cap : les boucles métalliques des chaussures, les fixations et les télésièges faussent complètement le champ magnétique local.
2. **Fréquence d'échantillonnage IMU interne à $416\text{ Hz}$ et bande passante analogique/LPF1 $\ge 200\text{ Hz}$** :
   - La distinction *carving vs dérapage* repose sur l'énergie vibratoire dans la bande **$50\text{–}190\text{ Hz}$**. Par le théorème de Nyquist ($f_N = 208\text{ Hz}$), l'IMU **doit** échantillonner à au moins $416\text{ Hz}$ ($\pm 16\,g$, $\pm 2000\,^\circ/\text{s}$) **sans atténuer cette bande** : configurer `CTRL1_XL` selon le `WHO_AM_I` (`0x65` + `CTRL4_C=0x80` sur LSM6DS3 `0x69` pour $BW = 200\text{ Hz}$, et `0x64` sur LSM6DS3TR-C `0x6A` pour $LPF1 = \text{ODR}/2 = 208\text{ Hz}$).
   - Le flux d'orientation transmis en BLE ou stocké au fil de l'eau est décimé à **$104\text{ Hz}$** après filtrage anti-repliement ($30\text{ Hz}$), accompagné de l'énergie vibratoire RMS ($50\text{–}190\text{ Hz}$) pré-calculée sur des fenêtres glissantes de $\approx 96\text{ ms}$ ($40$ échantillons à $416\text{ Hz}$).
3. **Calcul géométrique 3D exact de l'angle de carre ($\theta_{\text{carre}}$)** :
   - **Interdit** : assimiler l'angle de carre au simple angle de roulis (*roll*) par rapport à l'horizontale ou soustraire naïvement l'angle de la pente au roulis. En trace directe, la pente est du tangage (*pitch*) ; en traversée, la pente s'ajoute au roulis.
   - **Obligatoire** : projeter l'axe vertical de la chaussure $\vec{Z}_{\text{boot}}$ et la normale locale à la piste $\vec{n}_{\text{piste}}$ dans le plan normal au vecteur vitesse d'avancement $\vec{v}$ (voir `docs/model.md`).
4. **Gestion de l'accélération centripète dans le filtre d'attitude** :
   - En virage engagé, $\|\vec{a}\| > 1\,g$ (souvent $1,5\text{ à }2,5\,g$). Un filtre Madgwick/Mahony standard confondrait la force centrifuge avec la gravité. Le gain de rappel accélérométrique doit être pondéré dynamiquement selon $\left|\|\vec{a}\| - g\right|$.
5. **Auto-calibrage du repère capteur $\to$ chaussure ($\mathcal{R}_{\text{sensor}} \to \mathcal{R}_{\text{boot}}$)** :
   - L'utilisateur clipse le capteur sans alignement millimétrique. $\vec{Z}_{\text{boot}}$ est trouvé par la gravité à l'arrêt, $\vec{X}_{\text{boot}}$ (axe de roulis avant/arrière) par PCA sur $\vec{\omega}$ en virage, et l'ambiguïté de signe ($180^\circ$) est levée via le *forward lean* naturel de la tige ($12^\circ\text{–}17^\circ$) et la dynamique longitudinale.
6. **Synchronisation temporelle et mémoire tampon** :
   - Les horloges des deux capteurs dérivent différemment au froid ($-10\,^\circ\text{C}$). Ne jamais supposer que deux timestamps locaux `SLOPE-L` et `SLOPE-R` partagent la même dérive sans recalage (`Sync` ping-pong).
   - Les structures binaires échangées en BLE ou écrites en Flash doivent être **strictement packées (`__attribute__((packed))`, little-endian)** et synchronisées entre `firmware/include/slope_config.h`, `docs/protocol-ble.md` et `python/src/slope/io/`.
7. **Sécurité thermique batterie** :
   - Toute logique de gestion de charge (notamment en V2 avec NTC) doit interdire strictement la charge LiPo sous $0\,^\circ\text{C}$ et au-dessus de $45\,^\circ\text{C}$.

---

## 3. Conventions de code par sous-projet

### `firmware/` (C++17 / PlatformIO / nRF52840)
- **Zéro allocation dynamique (`new` / `malloc` / `String`) dans la boucle d'acquisition temps réel ou les ISR** : utiliser des buffers circulaires statiques (`ring buffer`).
- L'acquisition IMU à $416\text{ Hz}$ utilise le FIFO matériel du LSM6DS3 (ou interruption `INT1` Data Ready) pour éviter le jitter temporel lié au SoftDevice BLE.
- Horodater chaque bloc d'échantillons en microsecondes (`uint32_t` ou `uint64_t` monotone) dès la lecture FIFO.
- Documenter toute modification de registre IMU ou de layout binaire dans `docs/protocol-ble.md`.

### `python/` (Python $\ge 3.11$)
- Structure *src-layout* dans `python/src/slope/`.
- **Conventions d'unités dans tout le code scientifique** (sauf mention explicite dans le nom de variable, ex. `_deg` ou `_us`) :
  - Temps : secondes (`float`, `s`)
  - Accélération : $\text{m/s}^2$ (avec $g_0 = 9.80665\text{ m/s}^2$)
  - Vitesse angulaire : $\text{rad/s}$
  - Angles internes : radians (`rad`) ; affichage/métriques utilisateur explicites : degrés (`_deg`)
  - Quaternions : convention scalaire en premier $q = [q_w, q_x, q_y, q_z]$ normalisé, représentant la rotation du repère local vers le repère monde ($\vec{v}_{\text{world}} = q \otimes \vec{v}_{\text{local}} \otimes q^*$).
- Typage statique (`typing`, `numpy.typing.NDArray[np.float64]`), vectorisation NumPy/SciPy privilégiée aux boucles Python sur les séries temporelles à $104/416\text{ Hz}$.
- Chaque brique mathématique (`calibration`, `filters`, `geometry`, `metrics`) doit posséder des tests unitaires déterministes sur signaux synthétiques dans `python/tests/` (ex. skieur virtuel sur plan incliné d'angle $\alpha$ avec virage sinusoïdal).

### `data/` (Données terrain)
- Ne jamais commiter de fichiers binaires lourds (`.bin`, `.fit`, `.gpx`, `.mp4`, `.mov`, `.csv` volumineux) dans Git, à l'exception de courts extraits anonymisés de quelques Ko dans `python/tests/fixtures/` pour les tests unitaires.

---

## 4. Références internes à consulter avant implémentation

- Modèle mathématique complet et repères : [`docs/model.md`](docs/model.md)
- Trames binaires BLE et Flash : [`docs/protocol-ble.md`](docs/protocol-ble.md)
- Feuille de route et choix composants : [`docs/roadmap.md`](docs/roadmap.md)
- Protocole de test sur neige : [`docs/validation-protocol.md`](docs/validation-protocol.md)
