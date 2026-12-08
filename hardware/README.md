# Hardware Slope — Électronique (PCB) & Mécanique (CAO 3D)

Ce dossier regroupe les fichiers de conception matérielle du capteur Slope.

## Structure

- `cad/` : Modèles 3D du boîtier, du moule silicone et du clip de fixation rigide sur chaussure de ski (`.step`, `.fcstd` / `.scad`, `.stl` / `.3mf`) — **voir la spécification complète de fabrication, d'assemblage et de conception CAO dans [`cad/README.md`](cad/README.md)**.
- `pcb/` : Schémas électroniques et routage KiCad pour la version custom **V2**.

## BOM Prototype Phase 1 (par capteur)

| Réf. | Composant | Spécification | Notes |
| :--- | :--- | :--- | :--- |
| `U1` | **Seeed XIAO ESP32-C3** *(P1)* / **XIAO nRF52840 Sense** *(cible V1)* | MCU BLE 5 + chargeur LiPo USB-C intégré | Le XIAO ESP32-C3 utilise une **antenne externe U.FL autocollante** (à éloigner de la LiPo). En V1, le nRF52840 Sense intègre l'IMU et la Flash QSPI 2 Mo. |
| `U2` | Module **`GY-LSM6DS3`** *(P1 ESP32-C3)* | IMU 6 axes I²C $3,3\text{ V}$ @ $416\text{ Hz}$ | Monté à plat contre la plaque arrière ($< 0,5^\circ$, zéro flexion). |
| `U3` | Module **`BMP390`** | Baromètre I²C $3,3\text{ V}$ (dénivelé fin & auto-pause télésiège) | Placé derrière l'évent $\varnothing\,2,0\text{ mm}$ protégé par pastille **ePTFE / Gore-Tex IP67**. |
| `BT1` | Batterie **LiPo 1S** | $3,7\text{ V}$, $400\text{–}500\text{ mAh}$ avec PCM intégré (`502535` ou `602035`) | Isolée par cloison interne $1,0\text{ mm}$ ; recharge stricte $0\text{–}45\,^\circ\text{C}$. |
| `SW1` | Micro-interrupteur glissière (`SS-12D00G3`) | Coupure physique ligne `BAT+` (P1) | Indispensable sur ESP32-C3 ; supprimé en V2 (*Wake-on-Motion*). |
| `MECA` | Coque + Plaque arrière + Surcouche + Étanchéité | **PETG/ASA** (proto) $\to$ **PA12 MJF noir** (sans carbone) + surcouche **silicone RTV-2** Shore A 45–50 + joint tore $\varnothing\,1,5\text{ mm}$ + 4 vis M2.5×8 inox A4 & inserts laiton M2.5×4 + pastille ePTFE | Détails dimensionnels, moulage, assemblage et guide CAO dans [`cad/README.md`](cad/README.md). |

## Règles de conception mécanique, thermique & RF

1. **Couplage mécanique rigide (zéro jeu)** : le clip rigide en « U » inversé / crochet ($3,0\text{–}3,5\text{ mm}$ en PA12) pince le bord supérieur rigide du collier plastique de la chaussure ; le strap Velcro passe par-dessus dans le tunnel fermé uniquement pour verrouiller l'ensemble (évite d'absorber la bande $50\text{–}190\text{ Hz}$).
2. **Alignement IMU (`< 0,5°`)** : le `GY-LSM6DS3` repose à plat parallèlement à la face interne de la plaque arrière, sans contrainte de flexion.
3. **Dégagement antenne BLE** : placer l'antenne U.FL (ESP32-C3) ou céramique (nRF52840) en zone haute, à distance de la batterie LiPo et des boucles métalliques ; **aucun filament chargé fibre de carbone**.
4. **Étanchéité & choc thermique ($+25\,^\circ\text{C} \leftrightarrow -10\,^\circ\text{C}$)** : USB-C orienté vers le bas avec clapet silicone, joint torique $\varnothing\,1,5\text{ mm}$ dans gorge $1,1 \times 1,6\text{ mm}$, vernis de tropicalisation, et **pastille membrane respirante ePTFE/Gore-Tex IP67** (évent barométrique `BMP390` + équilibrage de dépression).
5. **Sécurité thermique LiPo** : charge interdite sous $0\,^\circ\text{C}$ et au-dessus de $+45\,^\circ\text{C}$ (thermistance NTC matérielle et Pogo pins magnétiques en V2).
