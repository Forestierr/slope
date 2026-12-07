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
| `INT1` *(optionnel)* | **`D1` (`GPIO3`)** | Interruption matérielle FIFO / Wake-on-Motion |

*Conseil montage ski :* soude des broches rigides (header $2,54\text{ mm}$ ou fils courts soudés + colle chaude/gaine thermo) — évite les câbles Dupont femelles qui vibrent.

---

## Compilation & Flash (PlatformIO)

```bash
# 1. Compiler et flasher sur ton Seeed XIAO ESP32C3 (environnement par défaut)
pio run -d firmware -e xiao_esp32c3 -t upload

# 2. Ouvrir le moniteur série interactif
pio device monitor -d firmware
# Touches interactives dans le moniteur :
#   [i] Afficher statut (IMU réel/simulé, FIFO, overruns, BLE, Flash, batterie, température)
#   [s] Démarrer l'enregistrement Flash (auto-pause activée par défaut)
#   [p] Arrêter l'enregistrement
#   [a] Activer / désactiver l'auto-pause Flash (immobilité / télésiège)
#   [v] Vérifier l'intégrité CRC-16 de tous les blocs enregistrés
#   [e] Effacer la Flash

# 3. Compiler pour le Seeed XIAO nRF52840 Sense (QSPI 2 Mo + BLE complet)
pio run -d firmware -e xiao_ble_sense
```

### Codes LED d'état (`LED_BUILTIN`)
- **Clignotement rapide ($4\text{ Hz}$)** : enregistrement Flash actif en cours de descente.
- **Allumée fixe** : connecté BLE (hors enregistrement actif).
- **Flash court toutes les $2\text{ s}$** : prêt / advertising BLE / auto-pause (télésiège ou arrêt).
