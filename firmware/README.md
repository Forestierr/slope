# Firmware Slope — XIAO ESP32C3 & XIAO nRF52840 Sense

Ce dossier contient le firmware embarqué C++17 sous **PlatformIO**, conçu avec une couche d'abstraction matérielle (`hal_*`) permettant de compiler **exactement le même pipeline DSP et protocole BLE** sur :
1. **Seeed Studio XIAO ESP32C3** + module **GY-LSM6DS3** externe (cible par défaut pour prototyper immédiatement).
2. **Seeed Studio XIAO nRF52840 Sense** (cible ultra-basse consommation V0/V1 avec LSM6DS3 intégré).

> **Mode test sans IMU soudé :** si tu flashes ton **XIAO ESP32C3 nu** avant d'avoir reçu les modules `GY-LSM6DS3`, le firmware le détecte automatiquement sur le bus I²C et active un **générateur de skieur synthétique à $416\text{ Hz}$** (virages $\pm 45^\circ$ alternant $10\text{ s}$ de carving et $10\text{ s}$ de dérapage). Tu peux ainsi tester le BLE et Python dès maintenant !

---

## Câblage `GY-LSM6DS3` $\leftrightarrow$ `Seeed XIAO ESP32C3` (Mode I²C $400\text{ kHz}$)

| Broche `GY-LSM6DS3` | Broche `XIAO ESP32C3` | Rôle / Attention |
| :--- | :--- | :--- |
| `VCC` / `VIN` | **`3V3`** | Alimentation $3,3\text{ V}$ (**jamais sur `5V`**) |
| `GND` | **`GND`** | Masse commune |
| `SDA` | **`D4` (`GPIO6`)** | Données I²C natif |
| `SCL` | **`D5` (`GPIO7`)** | Horloge I²C natif ($400\text{ kHz}$) |
| `CS` | **`3V3`** *(souvent tiré par défaut sur le PCB GY)* | Force le mode I²C du LSM6DS3 |
| `SDO` / `SA0` | **`GND`** (adresse `0x6A`) ou **`3V3`** (`0x6B`) | Le firmware scanne automatiquement `0x6A` et `0x6B` |
| `INT1` *(requis pour deep sleep)* | **`D1` (`GPIO3`)** | Interruption matérielle FIFO / Wake-on-Motion (auto-détectée au boot : si absente, le deep sleep est bloqué) |

*Conseil montage ski :* soude des broches rigides (header $2,54\text{ mm}$ ou fils courts soudés + colle chaude/gaine thermo) — évite les câbles Dupont femelles qui vibrent.

---

## Compilation & Flash (PlatformIO)

```bash
# 1. Compiler et flasher sur ton Seeed XIAO ESP32C3 (environnement par défaut)
pio run -d firmware -e xiao_esp32c3 -t upload

# 2. Ouvrir le moniteur série interactif
pio device monitor -d firmware
# Touches interactives dans le moniteur :
#   [i] Afficher statut (côté L/R, cause réveil, IMU, FIFO, INT1, BLE, Rec, Sleep, Flash, batterie, temp)
#   [s] Démarrer l'enregistrement Flash (auto-pause activée par défaut)
#   [p] Arrêter l'enregistrement
#   [a] Activer / désactiver l'auto-pause Flash (30 s d'immobilité / télésiège)
#   [w] Activer / désactiver la mise en veille profonde automatique (utile au banc)
#   [z] Forcer la mise en veille profonde immédiate (test Wake-on-Motion)
#   [v] Vérifier l'intégrité CRC-16 de tous les blocs enregistrés
#   [e] Effacer la Flash

# 3. Compiler pour le Seeed XIAO nRF52840 Sense (QSPI 2 Mo + BLE complet + InternalFS L/R)
pio run -d firmware -e xiao_ble_sense
```

### Gestion d'énergie (Wake-on-Motion, Baromètre BMP390 & Deep Sleep)
- **Sécurité anti-blocage** : au démarrage, le firmware vérifie la présence d'un IMU physique **et** sonde électriquement la broche `INT1`. En l'absence de capteur physique ou si `INT1` n'est pas câblée, le deep sleep est **strictement désactivé**.
- **Réveil sur gros mouvement uniquement** : avant de dormir, le `BMP390` passe en mode *Sleep* ($< 2\,\mu\text{A}$) et le `LSM6DS3` / `LSM6DS3TR-C` passe en mode Low-Power ($26\text{ Hz}$, $\pm 4\,g$, gyro et FIFO coupés) avec le filtre *slope* calibré à `3 LSB` ($187{,}5\text{ mg}$ de pente $\iff |\Delta a| > 0{,}375\,g$ sur $38{,}5\text{ ms}$, `WAKE_DUR = 0`) pour ignorer les micro-chocs tout en se réveillant franchement à la prise en main.
- **Auto-pause intelligente débrayable (`[a]` / BLE `Config 0x20`/`0x21`)** :
  - **Activée (défaut — ski de piste)** : pause automatique de l'écriture Flash après **$30\text{ s}$ d'immobilité** *ou* après **$6\text{ s}$ de montée fluide en télésiège/télécabine** ($v_z > +0{,}35\text{ m/s}$ mesurée par le `BMP390`, faible vibration neige) ; reprise instantanée dès la descente ($v_z < -0{,}35\text{ m/s}$) ou vibration de glisse.
  - **Désactivée (`SetAutoPauseOff` — ski de rando / ski de fond)** : coupe à la fois la pause immobilité **et** la pause télésiège afin d'enregistrer intégralement les montées et plats.
- **Timeouts Deep Sleep adaptatifs** : **1 min** sans gros mouvement si non connecté BLE hors REC · **3 min** si connecté BLE ou en REC (maintenu éveillé durant une montée télécabine/télésiège en mode REC).
- **Persistance L/R et auto-pause** : sauvegardées en NVS (`Preferences`) sur ESP32-C3 et sur `InternalFS` (Flash interne indépendante de la QSPI `.slp`) sur nRF52840.

### Codes LED RGB d'état (`hal_led.h` — WS2812B sur `D2`/`GPIO4` ESP32-C3 · RGB interne nRF52840)
- **Rouge clignotant ($4\text{ Hz}$)** : enregistrement Flash actif en cours de descente.
- **Ambre / Jaune (flash lent / $2\text{ s}$)** : auto-pause active (arrêt ou télésiège).
- **Bleu doux fixe** : connecté BLE (hors enregistrement actif).
- **Vert (flash court / $2\text{ s}$)** : prêt / advertising BLE.
- **Orange (double-flash prioritaire / $2\text{ s}$)** : batterie faible ($< 3{,}55\text{ V}$).
- **Violet / Cyan (alternance rapide)** : mise à jour firmware OTA BLE en cours (`hal_ota.h`).
- **Éteinte** : veille profonde (*Deep Sleep* / *System OFF*).

### Mise à jour Firmware sans fil BLE-only (v0.5.0+ — ESP32-C3)
- Le connecteur USB-C panneau du boîtier P1 étant câblé en **charge seule**, le firmware ESP32-C3 utilise la table de partitions dual-OTA [`partitions_slope_4mb.csv`](partitions_slope_4mb.csv) (`app0 = 1,5 Mo`, `app1 = 1,5 Mo`, `littlefs = 960 Ko`).
- Après le premier flash USB initial (`pio run -d firmware -e xiao_esp32c3 -t upload`), les mises à jour suivantes peuvent être :
  1. **Publiées automatiquement par CI** ([`.github/workflows/firmware-release.yml`](../.github/workflows/firmware-release.yml)) via un tag `git tag fw-v0.5.0 && git push origin fw-v0.5.0` (ou déclenchement manuel *Actions → Build & Publish Slope Firmware*) : compile `slope-esp32c3-vX.Y.Z.bin` + `firmware-manifest.json` + `.sha256` dans une GitHub Release, **téléchargeable en 1 clic depuis l'app mobile** (avec cache hors-ligne et double vérification SHA-256).
  2. **Ou compilées en local** (`pio run -d firmware -e xiao_esp32c3`) puis importées directement dans l'app (`.pio/build/xiao_esp32c3/firmware.bin`).
- Sécurités anti-brick : vérification **SHA-256** complète avant bascule de partition, refus si batterie $< 3{,}65\text{ V}$ ou enregistrement actif, et **rollback automatique** si le nouveau firmware n'atteint pas $3\text{ s}$ de fonctionnement sain avec BLE initialisé.
