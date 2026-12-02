# Hardware Slope — Électronique (PCB) & Mécanique (CAO 3D)

Ce dossier regroupe les fichiers de conception matérielle du capteur Slope.

## Structure

- `cad/` : Modèles 3D du boîtier et du clip de fixation rigide sur chaussure de ski (formats `.step`, `.fcstd` / `.scad`, exports `.stl` / `.3mf`).
- `pcb/` : Schémas électroniques et routage KiCad pour la version custom **V2**.

## BOM Prototype Phase 1 (par capteur)

| Réf. | Composant | Spécification | Notes |
| :--- | :--- | :--- | :--- |
| `U1` | Seeed XIAO nRF52840 Sense | MCU BLE 5 + LSM6DS3 + Flash QSPI 2 Mo | Chargeur LiPo intégré |
| `BT1` | Batterie LiPo 1S | $3,7\text{ V}$, $350\text{–}500\text{ mAh}$ avec PCM intégré | Format compact type `602035` ou `502535` |
| `SW1` | Micro-interrupteur glissière | Coupure physique ligne `BAT+` (P1) | Supprimé en V2 (*Wake-on-Motion*) |
| `MECA` | Coque + Clip rigide | Impression 3D **PETG** ou **PA12** + patin **TPU 95A** | Sans fibre de carbone (transparence RF $2,4\text{ GHz}$) |

## Règles de conception mécanique & RF

1. **Zéro jeu mécanique** : le clip prend appui sur la coque plastique rigide du collier ou la boucle supérieure (éviter une fixation sur sangle élastique seule qui filtre la bande $50\text{–}200\text{ Hz}$).
2. **Dégagement antenne BLE** : ne jamais plaquer la batterie LiPo contre l'antenne céramique du XIAO ; éviter tout filament chargé carbone.
3. **Cible V2 IP67** : joint torique silicone, vernis de tropicalisation, connecteur magnétique Pogo pins, thermistance NTC ($0\,^\circ\text{C} \text{ / } 45\,^\circ\text{C}$) et **membrane respirante type Gore** pour équilibrer la dépression liée au choc thermique $+20\,^\circ\text{C} \to -15\,^\circ\text{C}$.
