# Firmware Slope — Prototype Phase 1 (Seeed XIAO nRF52840 Sense)

Ce dossier contient le firmware embarqué C++17 développé sous **PlatformIO** (core *Adafruit nRF52*) pour la carte **Seeed Studio XIAO nRF52840 Sense**.

## Fonctionnalités cibles (P1)

1. **Acquisition IMU interne à $416\text{ Hz}$** (LSM6DS3TR-C intégré, $\pm 16\,g$, $\pm 2000\,^\circ/\text{s}$).
2. **Traitement embarqué temps réel** :
   - Filtre passe-bas anti-repliement ($30\text{ Hz}$) et décimation par $4 \to \mathbf{104\text{ Hz}}$.
   - Extraction de l'énergie vibratoire RMS haute fréquence ($50\text{–}200\text{ Hz}$) pour qualifier le carving vs dérapage.
3. **Stockage local anti-coupure** sur la mémoire **QSPI NOR Flash 2 Mo** intégrée (`P25Q16H`), par pages de $256\text{ octets}$ protégées par CRC-16.
4. **Streaming BLE 5.0** via le service GATT Slope (`LiveData`, `Config`, `Sync`, `FlashDump`, `Status`) défini dans [`../docs/protocol-ble.md`](../docs/protocol-ble.md).
5. **Gestion d'énergie** : mesure tension batterie LiPo (pont diviseur interne `PIN_VBAT`) et mise en veille *System OFF / Wake-on-Motion* après 3 minutes d'immobilité.

## Commandes utiles

```bash
# Compiler le projet
pio run

# Compiler et téléverser sur la carte XIAO en USB-C
pio run -t upload

# Ouvrir le moniteur série (115200 bauds)
pio device monitor
```

## Câblage Batterie (XIAO nRF52840 Sense)

- Souder la batterie **LiPo $350\text{–}500\text{ mAh}$ (avec PCM intégré)** sur les pads `BAT+` et `BAT-` au dos du XIAO, en insérant un micro-interrupteur glissière sur le fil `BAT+` pour le prototype P1.
- Courant de charge configurable via `P0.13` (`LOW` = $100\text{ mA}$ haute vitesse, `HIGH` = $50\text{ mA}$ doux recommandé pour petites LiPo). **Ne jamais recharger à température négative ($< 0\,^\circ\text{C}$).**
