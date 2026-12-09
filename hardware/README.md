# Hardware Slope — Électronique (PCB) & Mécanique (CAO 3D)

Ce dossier regroupe les fichiers de conception matérielle du capteur Slope.

## Structure

- `cad/` : Modèles 3D paramétriques **`build123d`** (`sources/`), exports prêts pour fabrication MJF (`exports/step/`) et impression FDM (`exports/stl/` : `P1`, `P2` silicone + logo « S » + clapet oblong, `P3` tunnel strap 50 mm + évent ePTFE/LED, et **moule RTV-2 en 3 parties A/B/Insert C**) — **voir [`cad/README.md`](cad/README.md)**.
- `pcb/` : Schéma de câblage électrique vectoriel Phase 1 (**[`pcb/slope_p1_esp32c3_wiring.svg`](pcb/slope_p1_esp32c3_wiring.svg)** et **[`pcb/README.md`](pcb/README.md)**) et futur routage KiCad custom **V2**.

## BOM Prototype Phase 1 (par capteur)

| Réf. | Composant | Spécification | Notes |
| :--- | :--- | :--- | :--- |
| `U1` | **Seeed XIAO ESP32-C3** *(P1)* / **XIAO nRF52840 Sense** *(cible V1)* | MCU BLE 5 + chargeur LiPo USB-C intégré | Antenne externe U.FL autocollante collée en zone haute (loin de la LiPo). En V1, le nRF52840 Sense intègre l'IMU et la Flash QSPI 2 Mo. |
| `U2` | Module **`GY-LSM6DS3`** *(P1 ESP32-C3)* | IMU 6 axes I²C `0x6A`, $3,3\text{ V}$ @ $416\text{ Hz}$ + `INT1` (`D1`/`GPIO3`) | Monté à plat sur `Pièce 3` ($< 0,5^\circ$, colonnettes nylon, zéro flexion). |
| `U3` | Module **`BMP390`** | Baromètre I²C `0x77`, $3,3\text{ V}$ @ $25\text{ Hz}$ (auto-pause télésiège & dénivelé) | Placé à proximité de l'évent $\varnothing\,2,4\text{ mm}$ + pastille **ePTFE / Gore-Tex IP67**. |
| `LED1` | Module **LED RGB ronde WS2812B** ($\varnothing\,10\text{ mm}$) | Pilotée via RMT sur `D2`/`GPIO4` (+ $R_3 = 330\,\Omega$), alim `BAT+` | Logée à l'arrière devant l'évent ePTFE translucide (diffuseur sans trou supplémentaire). |
| `J1` | Connecteur **USB-C panneau étanche 2 fils** | Charge uniquement (`5V` / `GND`), firmware en OTA BLE | Orienté vers le bas (`PR-03`), protégé par le clapet oblong silicone à bouchon creux. |
| `BT1` | Batterie **LiPo 1S `502535`** | $3,7\text{ V}$, $400\text{–}500\text{ mAh}$ avec PCM intégré ($5 \times 25 \times 35\text{ mm}$) | Isolée par cloison interne $1,0\text{ mm}$ ; recharge stricte $0\text{–}45\,^\circ\text{C}$. |
| `SW1` | Micro-interrupteur glissière (`SS-12D00G3`) *(optionnel)* | Coupure physique ligne `BAT+` (P1) | Coupe aussi le courant de repos de la WS2812B hors session ; supprimé en V2. |
| `MECA` | Coque + Plaque arrière + Surcouche + Étanchéité | **PETG/ASA** (proto) $\to$ **PA12 MJF noir** (sans carbone) + surcouche **silicone RTV-2** Shore A 45–50 + joint tore $\varnothing\,1,5\text{ mm}$ + 4 vis M2.5×8 inox A4 & inserts laiton M2.5×4 + pastille ePTFE | Détails dimensionnels, moulage 3 parties, assemblage et fichiers dans [`cad/README.md`](cad/README.md). |

## Règles de conception mécanique, thermique & RF

1. **Couplage mécanique rigide (zéro jeu)** : le clip rigide en « U » inversé / crochet ($3,0\text{–}3,5\text{ mm}$ en PA12) pince le bord supérieur rigide du collier plastique de la chaussure ; le strap Velcro passe par-dessus dans le tunnel fermé uniquement pour verrouiller l'ensemble (évite d'absorber la bande $50\text{–}190\text{ Hz}$).
2. **Alignement IMU (`< 0,5°`)** : le `GY-LSM6DS3` repose à plat parallèlement à la face interne de la plaque arrière, sans contrainte de flexion.
3. **Dégagement antenne BLE** : placer l'antenne U.FL (ESP32-C3) ou céramique (nRF52840) en zone haute, à distance de la batterie LiPo et des boucles métalliques ; **aucun filament chargé fibre de carbone**.
4. **Étanchéité & choc thermique ($+25\,^\circ\text{C} \leftrightarrow -10\,^\circ\text{C}$)** : USB-C orienté vers le bas avec clapet silicone, joint torique $\varnothing\,1,5\text{ mm}$ dans gorge $1,1 \times 1,6\text{ mm}$, vernis de tropicalisation, et **pastille membrane respirante ePTFE/Gore-Tex IP67** (évent barométrique `BMP390` + équilibrage de dépression).
5. **Sécurité thermique LiPo** : charge interdite sous $0\,^\circ\text{C}$ et au-dessus de $+45\,^\circ\text{C}$ (thermistance NTC matérielle et Pogo pins magnétiques en V2).
