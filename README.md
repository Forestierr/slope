# Slope — Capteur de ski open source

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
![Hardware](https://img.shields.io/badge/MCU-nRF52840-00A9CE)
![Sampling](https://img.shields.io/badge/IMU-416%20Hz-success)
![Status](https://img.shields.io/badge/Phase-P1%20Prototype-orange)

**Slope** est un capteur de mouvement open source qui se clipse sur le collier de la chaussure de ski pour analyser la qualité technique du ski (angle de carre réel sur pente, pureté du carving vs dérapage, rythme, symétrie gauche/droite), fournir un coaching audio en temps réel et exporter les sessions vers **Strava** et **Apple Santé**.

Inspiré de l'architecture *Carv 2*, Slope s'appuie uniquement sur **un IMU 6 axes par chaussure** (sans semelle de pression fragile), couplé à de la fusion de capteurs, une modélisation géométrique 3D rigoureuse et une analyse spectrale des vibrations de la neige.

---

## Points clés techniques

- **Échantillonnage haute fréquence ($416\text{ Hz}$)** : capture sans repliement spectral (Nyquist) la bande vibratoire $50\text{–}200\text{ Hz}$ permettant de distinguer un virage coupé (*carving*) d'un virage dérapé (*skidding*), tout en décimant à $104\text{ Hz}$ pour le streaming BLE.
- **Zéro magnétomètre** : insensible aux perturbations magnétiques des boucles métalliques, fixations et télésièges.
- **Auto-calibrage sans contrainte de pose** : alignement automatique du repère capteur vers le repère chaussure par gravité (à l'arrêt) et Analyse en Composantes Principales (PCA) sur la vitesse angulaire lors des premiers virages.
- **Angle de carre 3D exact** : prise en compte du vecteur normal à la piste ($\vec{n}_{\text{piste}}$) et du cap d'avancement pour corriger le piège géométrique classique mélangeant roulis et tangage dans la pente.
- **Mémoire tampon anti-coupure** : enregistrement continu sur Flash QSPI embarquée pour garantir zéro perte de données lorsque le corps absorbe le signal BLE $2,4\text{ GHz}$.
- **Conçu pour le froid** : électronique basse consommation Nordic nRF52 ($\approx 7\text{–}9\text{ mA}$ actifs, $> 22\text{ h}$ d'autonomie réelle à $-10\,^\circ\text{C}$ sur LiPo $350\text{ mAh}$).

---

## Architecture du dépôt

```text
slope/
├── docs/                       # Documentation technique et scientifique
│   ├── roadmap.md              # Feuille de route globale (MVP -> V1 -> V2)
│   ├── model.md                # Modèle physique, géométrique 3D et pipeline algorithmique
│   ├── protocol-ble.md         # Spécification GATT BLE, format binaire Flash & synchro NTP
│   └── validation-protocol.md  # Protocole de tests terrain et vérité terrain vidéo
├── firmware/                   # Code embarqué C++ (PlatformIO — Seeed XIAO nRF52840 Sense)
│   ├── include/slope_config.h  # Fréquences, UUIDs BLE, structures binaires partagées
│   └── src/main.cpp            # Acquisition IMU 416 Hz, énergie RMS, QSPI Flash & BLE
├── python/                     # Pipeline d'analyse hors-ligne, calibration et prototypage algo
│   ├── src/slope/              # Package Python modulaire (io, calibration, filters, geometry, metrics)
│   ├── scripts/                # Utilitaires CLI (dump BLE/USB, analyse de session)
│   ├── notebooks/              # Exploration de signaux et visualisation des virages
│   └── tests/                  # Tests unitaires sur trajectoires synthétiques et réelles
├── hardware/                   # Conception électronique et mécanique
│   ├── cad/                    # Boîtier imprimable 3D (PETG/PA12 + patin TPU sur collier)
│   └── pcb/                    # Schémas et routage KiCad (cible V2 IP67)
├── app/                        # Spécifications et future application mobile (iOS / Android)
├── data/                       # Sessions terrain (raw/ et processed/, ignorés par Git)
└── AGENTS.md                   # Contexte et invariants techniques pour les assistants IA
```

---

## Matériel (MVP — Phase 1)

| Composant | Choix MVP (V0/V1) | Cible V2 (PCB Custom) |
| :--- | :--- | :--- |
| **MCU + BLE** | Seeed XIAO nRF52840 Sense | Nordic nRF52840 / nRF52833 |
| **IMU 6 axes** | LSM6DS3 intégré ($\pm 16\,g$, $\pm 2000\,^\circ/\text{s}$) | TDK ICM-42688-P ou Bosch BMI270 |
| **Stockage local** | Flash QSPI 2 Mo intégrée (~26 min à 104 Hz) | Flash SPI NOR 16 Mo (> 3,5 h) |
| **Alimentation** | LiPo 350–500 mAh + PCM | LiPo 350–400 mAh + PCM + NTC ($0\,^\circ\text{C}$ cutoff) |
| **Fixation boot** | Impression 3D PETG + patin TPU sur boucle/collier | Boîtier PC/ABS IP67 + évent Gore + Pogo pins |

---

## Démarrage rapide

### 1. Analyse & Algorithmes Python (Phase 1 & 2)

Nécessite Python $\ge 3.11$ (recommandé avec [`uv`](https://docs.astral.sh/uv/) ou `venv`).

```bash
# Créer l'environnement et installer le package en mode éditable avec les outils de dev
uv venv python/.venv
uv pip install --python python/.venv -e "python[dev]"

# Lancer les tests unitaires
python/.venv/bin/pytest python/tests
```

### 2. Firmware Prototype (PlatformIO)

Nécessite [PlatformIO Core](https://platformio.org/install/cli) (ou l'extension VS Code).

```bash
# Compiler le firmware pour Seeed XIAO nRF52840 Sense
pio run -d firmware

# Flasher la carte connectée en USB-C
pio run -d firmware -t upload

# Moniteur série
pio device monitor -d firmware
```

---

## Documentation de référence

1. **[Feuille de route (`docs/roadmap.md`)](docs/roadmap.md)** : vision produit, jalons P1 à P6, intégration Strava / Apple Santé.
2. **[Modèle physique & algorithmique (`docs/model.md`)](docs/model.md)** : repères 3D, auto-calibration PCA, filtre d'attitude adaptatif, géométrie exacte de l'angle de carre et métriques de virage.
3. **[Protocole BLE & Flash (`docs/protocol-ble.md`)](docs/protocol-ble.md)** : trames binaires, service GATT et synchronisation d'horloge $< 5\text{ ms}$ entre chaussure gauche et droite.
4. **[Protocole de validation terrain (`docs/validation-protocol.md`)](docs/validation-protocol.md)** : méthodologie de test sur piste et synchronisation vidéo.

---

## Licence

Distribué sous licence **MIT**. Voir le fichier [`LICENSE`](LICENSE) pour plus d'informations.