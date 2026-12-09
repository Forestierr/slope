# Électronique & Câblage — Slope Phase 1 (Seeed XIAO ESP32-C3)

Ce dossier regroupe le schéma de câblage électrique complet du prototype **Phase 1 (XIAO ESP32-C3)** et accueillera ultérieurement le routage KiCad du PCB custom **V2 (`nRF52840` + `ICM-42688-P` + NTC + Pogo pins)**.

<p align="center">
  <img alt="Schéma de câblage Slope P1 — Seeed XIAO ESP32-C3" src="slope_p1_esp32c3_wiring.svg" width="100%">
</p>

> **Fichiers :** [`slope_p1_esp32c3_wiring.svg`](slope_p1_esp32c3_wiring.svg) (vectoriel), [`slope_p1_esp32c3_wiring.png`](slope_p1_esp32c3_wiring.png) (220 DPI), générés par [`generate_wiring_diagram.py`](generate_wiring_diagram.py).

---

## Table de câblage broche à broche (Fils souples AWG 30 silicone)

| Broche `XIAO ESP32-C3` | GPIO | Couleur AWG 30 | Destination(s) | Notes & précautions |
| :--- | :--- | :--- | :--- | :--- |
| **`5V`** (`VBUS`) | — | Orange | `J1` USB-C panneau **`VBUS`** (fil rouge) | Charge LiPo via le chargeur interne du XIAO. **Ne jamais relier aux capteurs 3,3 V.** Ne pas brancher `J1` et l'USB interne simultanément. |
| **`3V3`** | — | Rouge | `U2` (`GY-LSM6DS3` **`VCC` + `CS`**) · `U3` (`BMP390` **`VCC` + `CS` + `SDO`**) | Rail $3,3\text{ V}$ régulé. Tirer `CS` à `3V3` force le mode I²C sur les deux capteurs ; `SDO` à `3V3` fixe le `BMP390` à **`0x77`**. |
| **`GND`** | — | Noir | `J1` **`GND`** · `U2` (**`GND` + `SA0`**) · `U3` **`GND`** · `LED1` **`GND`** · pied `R2` | Masse commune. Tirer `SA0`/`SDO` du `GY-LSM6DS3` à `GND` fixe son adresse I²C à **`0x6A`** (zéro conflit avec `0x77`). |
| **`BAT+`** *(pad arrière)* | — | Rose / Rouge | `BT1` LiPo `502535` **`+`** *(via `SW1` optionnel)* · `LED1` **`VCC`** · haut `R1` | Coupure physique recommandée via `SW1` (`SS-12D00G3`). **PR-06 : recharge stricte entre $0\,^\circ\text{C}$ et $+45\,^\circ\text{C}$.** |
| **`BAT−`** *(pad arrière)* | — | Noir | `BT1` LiPo `502535` **`−`** | Masse batterie. |
| **`D4`** | `GPIO6` | Bleu | `U2` **`SDA`** · `U3` **`SDA`** | Bus I²C $400\text{ kHz}$ partagé (pull-ups $10\text{ k}\Omega$ « `103` » déjà présents sur les PCB). |
| **`D5`** | `GPIO7` | Jaune | `U2` **`SCL`** · `U3` **`SCL`** | Horloge I²C $400\text{ kHz}$ partagée. |
| **`D1`** | `GPIO3` *(RTC)* | Violet | `U2` (`GY-LSM6DS3`) **`INT1`** | **Requis pour Deep Sleep / Wake-on-Motion** (`firmware/include/hal_power.h`). |
| **`D2`** | `GPIO4` | Vert | `LED1` (WS2812B ronde) **`DIN`** via **`R3 = 330 Ω`** | Alimentée sur `BAT+` ($3,6\text{–}4,2\text{ V}$) : compatible logique $3,3\text{ V}$ sans level shifter ($0,7 \times 4,2\text{ V} = 2,94\text{ V} < 3,3\text{ V}$). |
| **`D0`** *(optionnel)* | `GPIO2` *(ADC)* | Cyan | Point milieu pont diviseur **`R1 = 200 kΩ` / `R2 = 200 kΩ`** (+ `C1 = 100 nF` opt.) | Mesure tension batterie (`main.cpp`) en ajoutant `-DSLOPE_PIN_VBAT=D0` dans `firmware/platformio.ini`. |
| **`U.FL`** *(dessus)* | RF $2,4\text{ GHz}$ | Coaxial | `ANT1` Antenne BLE FPC autocollante | Coller en zone haute du boîtier, loin de la LiPo (boîtier sans fibre de carbone). |

---

## Points d'attention pratiques au montage

1. **Connecteur USB-C panneau 2 fils (`J1`)** : ces connecteurs n'intègrent généralement pas les résistances `CC1/CC2 = 5,1 kΩ` requises par les chargeurs USB-C Power Delivery. Utiliser un câble **USB-A $\to$ USB-C** pour la charge, et effectuer les mises à jour firmware en **OTA** une fois le boîtier fermé.
2. **Soudure directe & tropicalisation** : ne pas souder les barrettes mâles $2,54\text{ mm}$ fournies avec les modules `GY-LSM6DS3` / `BMP390` (souder directement les fils AWG 30 sur les pastilles pour respecter l'encombrement du boîtier 3D). Avant d'appliquer le vernis de tropicalisation, **masquer impérativement au Kapton** le connecteur `U.FL`, l'USB-C, `SW1` et le petit trou métallique du capteur `BMP390`.
3. **Broches strapping ESP32-C3** : laisser `D8` (`GPIO8`) et `D9` (`GPIO9 / BOOT`) libres afin de ne pas perturber le démarrage du MCU.
