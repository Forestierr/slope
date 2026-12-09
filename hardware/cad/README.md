# Spécification technique de fabrication, d'assemblage et de conception CAO (CAD)

**Système :** Boîtier de capteur d'angle pour chaussure de ski (**Slope**)  
**Plage thermique opérationnelle :** $-10\,^\circ\text{C}$ à $+25\,^\circ\text{C}$ *(stockage/tests froid jusqu'à $-15\,^\circ\text{C}$)*  
**Cible :** Prototype Phase 1 (**Seeed XIAO ESP32-C3** + `GY-LSM6DS3` + `BMP390`) et architecture boîtier rigide + surcouche amortissante

---

## 1. Matériaux et composants

### 1.1 Matériaux structurels

- **Matériau A (Structure rigide) :** Polyamide 12 (Nylon PA12) noir, procédé de frittage MJF — **sans fibre de carbone** (transparence RF $2,4\text{ GHz}$). *(Pour les itérations rapides de prototypage FDM avant commande MJF : PETG ou ASA sans fibre de carbone).*
- **Matériau B (Enveloppe souple) :** Élastomère de silicone bicomposant (RTV-2 polyaddition), dureté **Shore A 45 à 50**, pigmenté noir dans la masse.
- **Matériau C (Moule temporaire) :** Acide polylactique (PLA) ou polyéthylène téréphtalate glycolisé (PETG).

### 1.2 Éléments de liaison et d'étanchéité

- **Joint principal :** Joint torique en silicone ou nitrile (NBR), diamètre de tore **$1,5\text{ mm}$** (+ graisse silicone).
- **Visserie :** 4 vis à tête fraisée en acier inoxydable A4, filetage **M2.5**, longueur **$8\text{ mm}$**.
- **Inserts :** 4 inserts filetés en laiton **M2.5**, longueur **$4\text{ mm}$**.
- **Ventilation barométrique & équilibrage de pression :** Pastille adhésive à membrane respirante **ePTFE / Gore-Tex** étanche IP67 ($\varnothing\,5\text{ mm}$ ou $\varnothing\,8\text{ mm}$).
- **Protection électronique :** Vernis de tropicalisation (*conformal coating*) acrylique ou silicone.

### 1.3 Sous-ensemble électronique

- Microcontrôleur **Seeed Studio XIAO ESP32-C3** + antenne externe **U.FL** autocollante *(évolutif vers Seeed XIAO nRF52840 Sense en V1)*.
- Capteur inertiel (IMU) 6 axes **`GY-LSM6DS3`** (sans magnétomètre).
- Baromètre **`BMP390`** (dénivelé fin et auto-pause télésiège).
- Connecteur **USB-C** étanche certifié IP67 (avec joint torique périphérique) ou port USB-C du XIAO ESP32-C3 affleurant la paroi inférieure avec clapet silicone en prototype P1.
- Batterie **Lithium-Polymère (LiPo) 1S $3,7\text{ V}$** ($400\text{–}500\text{ mAh}$) avec circuit de protection (PCM) intégré.
- Micro-interrupteur à glissière (ex. `SS-12D00G3`) sur la ligne `BAT+`.

---

## 2. Description des formes et dimensions

### 2.1 Coque avant (Pièce 1 — Matériau A)

- La coque avant est un boîtier creux à 5 faces (face avant et 4 parois latérales).
- L'épaisseur minimale des parois est de **$1,5\text{ mm}$** (réduite localement à **$1,2\text{ mm}$ max** autour du port USB-C en prototype XIAO pour permettre l'engagement complet de la fiche mâle).
- Les arêtes extérieures ont un rayon de congé de **$3,0\text{ mm}$**.
- La paroi inférieure comporte une découpe ajustée au connecteur USB-C.
- Les parois comportent **6 trous traversants de $\varnothing\,2,0\text{ mm}$** avec un **fraisage intérieur de $0,5\text{ mm}$**. Ces trous assurent l'ancrage mécanique du silicone.
- La face arrière ouverte comporte **4 fûts d'angle** pour recevoir les inserts filetés M2.5.
- Le plan de joint arrière comporte une **gorge périphérique** de profondeur **$1,1\text{ mm}$** et de largeur **$1,6\text{ mm}$** (compression nominale du tore $\varnothing\,1,5\text{ mm}$ d'environ $27\,\%$).
- La paroi supérieure/latérale comporte un **trou d'aération de $\varnothing\,2,0\text{ mm}$** en regard du baromètre `BMP390`, recouvert de la pastille membrane ePTFE/Gore-Tex et protégé de toute obstruction par le silicone.

### 2.2 Surcouche amortissante (Pièce 2 — Matériau B)

- La surcouche recouvre en continu la face avant et les 4 parois latérales de la Pièce 1 *(en laissant libre l'évent barométrique ePTFE)*.
- L'épaisseur uniforme de la surcouche est de **$2,5\text{ mm}$**.
- La surcouche remplit les **6 trous d'ancrage** de la Pièce 1 pour former des rivets internes indémontables.
- La partie inférieure intègre un **clapet d'étanchéité** relié par une **charnière souple de $1,2\text{ mm}$ d'épaisseur**.
- Le clapet comporte un **bouchon mâle** qui pénètre de **$2,5\text{ mm}$** dans l'orifice du connecteur USB-C.

### 2.3 Plaque arrière (Pièce 3 — Matériau A)

- La plaque arrière est une surface plane d'épaisseur **$2,0\text{ mm}$** qui ferme la Pièce 1.
- La face intérieure de la plaque arrière est parfaitement plane en périphérie pour comprimer le joint torique, et intègre des **picots/nervures de maintien en Z** venant bloquer les bords des PCB (et une mousse EVA $1\text{ mm}$ sur la LiPo) sans contrainte de flexion sur l'IMU.
- La face extérieure assure un **couplage mécanique rigide** avec la chaussure de ski :
  - **Clip rigide en « U » inversé / crochet** (épaisseur **$3,0\text{ à }3,5\text{ mm}$** en PA12) pinçant le bord supérieur rigide du collier en plastique de la chaussure (sous le strap Velcro), afin de ne pas amortir la bande vibratoire $50\text{–}190\text{ Hz}$.
  - **Tunnel fermé de verrouillage** (épaisseur minimale des parois **$3,0\text{ mm}$**) pour le passage du strap Velcro par-dessus, verrouillant le boîtier sans jeu.
- La plaque comporte **4 trous fraisés de $\varnothing\,2,7\text{ mm}$** alignés avec les inserts de la Pièce 1.

---

## 3. Prescriptions générales

- **PR-01 (Température de moulage) :** Maintenir une température ambiante de **$20\,^\circ\text{C} \pm 3\,^\circ\text{C}$** lors du moulage du silicone.
- **PR-02 (Inhibition silicone) :** Ne **jamais** utiliser de gants en latex lors de la manipulation du silicone polyaddition (risque d'inhibition de la polymérisation). Utiliser exclusivement des **gants en nitrile**.
- **PR-03 (Orientation USB-C) :** Orienter l'orifice USB-C **vers le bas** lors du montage sur la chaussure de ski (gravité contre l'infiltration d'eau/neige fondue).
- **PR-04 (Alignement IMU) :** Aligner le plan du capteur inertiel (IMU) parallèlement à la face intérieure de la Pièce 3 avec une tolérance **inférieure à $0,5^\circ$**, sans aucune flexion mécanique du PCB.
- **PR-05 (Évent barométrique & RF) :** Ne jamais obturer la membrane ePTFE/Gore-Tex par le silicone ou le vernis de tropicalisation ; maintenir l'antenne U.FL à distance de la batterie LiPo et des boucles métalliques, dans un boîtier sans fibre de carbone.
- **PR-06 (Sécurité thermique LiPo) :** Interdire strictement la charge de la batterie LiPo sous **$0\,^\circ\text{C}$** et au-dessus de **$45\,^\circ\text{C}$** (recharge au chaud uniquement en Phase 1, coupure matérielle par NTC en V2).

---

## 4. Procédure de fabrication

### 4.1 Préparation de la coque avant (Pièce 1)

1. Nettoyer la Pièce 1 à l'air comprimé pour éliminer toute poudre résiduelle de frittage MJF.
2. Insérer à chaud les **4 inserts filetés en laiton M2.5 × 4 mm** dans les fûts d'angle de la Pièce 1.
3. Vérifier que les inserts affleurent le plan de joint sans dépasser.

### 4.2 Moulage de la surcouche (Pièce 2)

1. Imprimer le moule externe en deux parties avec le Matériau C (**PLA ou PETG**, hauteur de couche **$0,16\text{ mm}$**).
2. Poncer les surfaces internes du moule au papier abrasif **grain 600**.
3. Appliquer **deux couches fines de vernis acrylique** sur les surfaces internes du moule.
4. Laisser sécher le vernis pendant **2 heures**.
5. Insérer un bouchon d'obturation temporaire dans la découpe USB-C (et masquer l'évent barométrique $\varnothing\,2,0\text{ mm}$) de la Pièce 1.
6. Positionner la Pièce 1 sur le noyau central du moule.
7. Fermer les deux parties du moule autour de la Pièce 1.
8. Peser les composants A et B du Matériau B selon le ratio prescrit par le fabricant (avec gants nitrile, cf. **PR-02**).
9. Mélanger lentement les composants pendant **2 minutes** sans incorporer d'air.
10. Verser le mélange dans l'orifice de coulée du moule jusqu'au débordement par les évents.
11. Tapoter le moule pendant **60 secondes** pour évacuer les bulles d'air.
12. Laisser polymériser pendant **16 heures minimum** à $20\,^\circ\text{C} \pm 3\,^\circ\text{C}$ (cf. **PR-01**).
13. Ouvrir le moule et retirer l'ensemble surmoulé (Pièce 1 + Pièce 2).
14. Retirer le bouchon d'obturation temporaire de l'orifice USB-C (et le masquage de l'évent).

---

## 5. Procédure d'assemblage final

### 5.1 Préparation de l'électronique

1. Masquer l'intérieur du connecteur USB-C, le connecteur U.FL, le micro-interrupteur `SW1` et l'orifice du capteur de pression `BMP390` avec un **ruban adhésif polyimide (Kapton)**.
2. Appliquer **deux couches de vernis de tropicalisation** sur l'ensemble des circuits imprimés (XIAO ESP32-C3, `GY-LSM6DS3`, `BMP390`).
3. Laisser sécher le vernis pendant **60 minutes**.
4. Retirer soigneusement tous les rubans adhésifs Kapton.

### 5.2 Intégration et fermeture

1. Coller la **pastille membrane ePTFE / Gore-Tex** sur le trou d'aération $\varnothing\,2,0\text{ mm}$ (surface propre et dégraissée).
2. Placer le sous-ensemble électronique dans ses logements dédiés de la Pièce 1 en acheminant les fils AWG 30 dans les canaux de $2,5\text{ mm}$ (sans pincement), l'IMU `GY-LSM6DS3` aligné selon **PR-04** et l'antenne U.FL collée en zone haute.
3. Engager le connecteur USB-C dans la découpe inférieure jusqu'en butée (compression du joint torique périphérique si connecteur IP67, ou affleurement paroi $1,2\text{ mm}$ pour le port du XIAO).
4. Fixer la batterie LiPo dans son compartiment central (derrière la cloison interne $1,0\text{ mm}$) avec un **adhésif double-face mousse** (et mousse EVA $1,0\text{ mm}$ côté plaque arrière).
5. Insérer le **joint principal** ($\varnothing\,1,5\text{ mm}$, légèrement enduit de graisse silicone) dans la gorge périphérique de la Pièce 1.
6. Positionner la Pièce 3 sur le plan de joint arrière de la Pièce 1.
7. Insérer les **4 vis M2.5 × 8 mm** dans les trous fraisés de la Pièce 3.
8. Serrer les 4 vis **en croix** au couple de **$0,35\text{ N}\cdot\text{m}$**.
9. Fermer le clapet en silicone dans l'orifice USB-C.

---

## 6. Contrôle qualité

1. Vérifier visuellement l'absence de bulles, de manques de matière ou d'inhibition collante sur la Pièce 2.
2. Vérifier l'adhérence mécanique des **6 rivets internes** en silicone à l'intérieur de la Pièce 1.
3. Vérifier l'intégrité de la pastille ePTFE/Gore-Tex et l'absence d'obstruction de l'évent barométrique.
4. *(Test d'étanchéité avant intégration définitive ou avec papier indicateur d'humidité)* Immerger le boîtier assemblé (clapet USB-C fermé) dans **$30\text{ cm}$ d'eau à $20\,^\circ\text{C}$ pendant 15 minutes**.
5. Sécher soigneusement l'extérieur du boîtier.
6. Ouvrir la Pièce 3 et vérifier l'absence totale d'humidité à l'intérieur.

---

## 7. Matériel nécessaire pour tout fabriquer (Prototype Phase 1)

### 7.1 Électronique et composants (par capteur)

| Composant | Référence / Spécification | Notes d'intégration |
| :--- | :--- | :--- |
| **MCU** | **Seeed Studio XIAO ESP32-C3** | Livré avec une **antenne externe U.FL autocollante** (pas d'antenne céramique sur le PCB contrairement au nRF52840 Sense) : prévoir impérativement un emplacement plat sur la coque, loin de la batterie. Chargeur LiPo USB-C intégré. |
| **IMU 6 axes** | Module **`GY-LSM6DS3`** | Bus I²C $3,3\text{ V}$ (câblage dans [`firmware/README.md`](../../firmware/README.md)). Fixation rigide sans flexion. |
| **Baromètre** | Module **`BMP390`** (Adafruit, Waveshare ou générique) | Même bus I²C $3,3\text{ V}$ que l'IMU. Placer derrière l'évent $\varnothing\,2\text{ mm}$ + membrane ePTFE. |
| **Batterie** | **LiPo 1S $3,7\text{ V}$** ($400\text{ à }500\text{ mAh}$), format `502535` ou `602035` | **PCM intégré obligatoire.** Charge uniquement entre $0\,^\circ\text{C}$ et $+45\,^\circ\text{C}$. |
| **Interrupteur** | Micro-interrupteur à glissière (ex. **`SS-12D00G3`**) | Coupure physique de la ligne `BAT+` (indispensable en P1 car l'ESP32-C3 consomme davantage en deep-sleep que le nRF52840). |
| **Câblage** | Fil multibrins souple **AWG 30 gaine silicone** | Couleurs recommandées : rouge (`3V3`), noir (`GND`), bleu (`SDA`), jaune (`SCL`). |

### 7.2 Mécanique, étanchéité et assemblage

| Poste | Spécification | Approvisionnement / Notes |
| :--- | :--- | :--- |
| **Ventilation barométrique** | Pastilles adhésives membrane **ePTFE / Gore-Tex** étanches IP67 ($\varnothing\,5\text{ mm}$ ou $\varnothing\,8\text{ mm}$) | Rechercher *« waterproof breathable membrane adhesive vents »* ($\approx 5\text{ CHF}$ les 50). |
| **Visserie & inserts** | 4 vis inox A4 tête fraisée **M2.5 × 8 mm** + 4 inserts laiton **M2.5 × 4 mm** | Pose des inserts à chaud dans les fûts d'angle de la Pièce 1. |
| **Joint principal** | Cordon torique silicone $\varnothing\,1,5\text{ mm}$ (ou joint découpé) + **graisse silicone** | Logé dans la gorge $1,1 \times 1,6\text{ mm}$ de la Pièce 1. |
| **Surmoulage amortissant** | **Silicone RTV-2** Shore A 45–50 + pigment noir + moule PLA/PETG | Optionnel sur les tout premiers prototypes de banc ; recommandé pour l'usage ski. |
| **Impression 3D coque** | **PETG ou ASA** (tests immédiats) puis **Nylon PA12 MJF noir** | Strictement **sans fibre de carbone** (atténuation BLE $2,4\text{ GHz}$). |

---

## 8. Guide de conception CAO (FreeCAD / OpenSCAD)

Méthode pas-à-pas pour modéliser le boîtier autour des composants électroniques en respectant les contraintes mécaniques, vibratoires et RF.

### Étape 1 — Récupérer les modèles 3D (`.step`) et encombrements de référence

Ne pas modéliser les cartes électroniques à la main : importer leurs fichiers `.step` officiels (GrabCAD, GitHub Seeed Studio / Adafruit) ou créer des volumes d'encombrement mesurés au pied à coulisse :

| Volume CAO | Fichier / Forme | Encombrement indicatif ($L \times l \times h$) |
| :--- | :--- | :--- |
| MCU | `XIAO-ESP32C3.step` | $21 \times 17,5 \times 3,5\text{ mm}$ *(+ $\approx 2,5\text{ mm}$ au-dessus pour le connecteur U.FL)* |
| IMU | `GY-LSM6DS3.step` | $\approx 13 \times 18 \times 2,5\text{ mm}$ |
| Baromètre | `BMP390.step` | $\approx 17 \times 19 \times 2,8\text{ mm}$ |
| Batterie LiPo | Parallélépipède (`602035` / `502535`) | $\approx 20 \times 35 \times 6,0\text{ mm}$ *(ou $25 \times 35 \times 5,0\text{ mm}$)* |
| Antenne BLE | Volume plat U.FL autocollant | $\approx 10 \times 20 \times 0,5\text{ mm}$ |

### Étape 2 — Placement stratégique dans l'assemblage (Règles d'or)

Positionner les volumes des composants dans l'espace **avant** de dessiner les parois autour d'eux :

1. **Plan de référence (Plaque arrière côté chaussure) :**
   - Placer le **`GY-LSM6DS3`** bien à plat contre la face interne de la plaque arrière (ou dans un logement dédié parfaitement parallèle à la surface d'appui du clip, tolérance $< 0,5^\circ$ selon **PR-04**). C'est l'élément qui mesure l'angle de la chaussure : il ne doit subir **aucune flexion**.
2. **Zone basse (orientée vers le bas sur la chaussure — PR-03) :**
   - Placer le **`XIAO ESP32-C3`** tout en bas du boîtier afin que son port USB-C affleure la paroi inférieure (**épaisseur de paroi $\le 1,2\text{ mm}$** autour de l'USB-C pour permettre l'enfoncement complet de la fiche mâle).
   - Prévoir un **dégagement en hauteur d'environ $2,5\text{ mm}$** au-dessus du XIAO pour le connecteur d'antenne U.FL et le rayon de courbure du coaxial.
3. **Zone centrale :**
   - Placer la **batterie LiPo** au centre, séparée des cartes électroniques par une **cloison interne plastique de $1,0\text{ mm}$** pour empêcher tout appui sur les soudures des capteurs en cas de choc.
4. **Zone haute (loin de la batterie et des boucles métalliques) :**
   - Coller l'**antenne U.FL** contre la face interne avant (en haut du boîtier), au plus loin de la LiPo et du métal des boucles pour maximiser la portée BLE vers le smartphone.
   - Placer le **`BMP390`** juste derrière le **trou d'aération $\varnothing\,2,0\text{ mm}$** percé dans la coque rigide et couvert par la pastille ePTFE/Gore-Tex (à l'intérieur ou à l'extérieur sous le rebord du clip), de sorte qu'il ne soit jamais obstrué par la surcouche silicone.
5. **Passage des câbles :**
   - Réserver des **canaux de $2,5\text{ mm}$ de largeur** entre chaque logement de composant pour router les fils AWG 30 sans risque de pincement lors de la fermeture.

### Étape 3 — Modélisation squelettique et couplage rigide

- **Jeux d'assemblage :** ajouter **$+0,25\text{ mm}$** de jeu périphérique tout autour de chaque poche de module électronique (longueur et largeur) pour un montage sans contrainte.
- **Maintien en Z (vertical) :** ajouter sur la face interne de la plaque arrière (Pièce 3) de petits **picots ou nervures** venant appuyer sur les bords des PCB (et sur une fine **mousse EVA de $1,0\text{ mm}$** au-dessus de la LiPo) lorsque les 4 vis M2.5 sont serrées au couple de $0,35\text{ N}\cdot\text{m}$.
- **Couplage mécanique rigide (Règle n° 1) :** un simple passant sur le strap Velcro absorbe les vibrations haute fréquence ($50\text{–}190\text{ Hz}$) indispensables à la détection *carving vs dérapage*. Concevoir sur la Pièce 3 un **clip en « U » inversé ou crochet rigide (épaisseur $3,0\text{ à }3,5\text{ mm}$ en PA12)** venant pincer le bord supérieur rigide du collier plastique de la chaussure (sous le strap Velcro), complété par le **tunnel fermé ($3,0\text{ mm}$ min.)** dans lequel passe le strap Velcro pour verrouiller fermement le boîtier sans jeu.

---

## 9. Récapitulatif des cotes critiques CAO

| Paramètre | Valeur nominale | Pièce concernée |
| :--- | :--- | :--- |
| Épaisseur parois coque (standard / autour USB-C) | $\ge 1,5\text{ mm}$ / $\le 1,2\text{ mm}$ | Pièce 1 (PA12) |
| Congés arêtes extérieures | $R = 3,0\text{ mm}$ | Pièce 1 (PA12) |
| Trous d'ancrage silicone (×6) | $\varnothing\,2,0\text{ mm}$, fraisage int. $0,5\text{ mm}$ | Pièce 1 (PA12) |
| Gorge de joint torique ($\varnothing\,1,5\text{ mm}$) | Profondeur $1,1\text{ mm}$ × Largeur $1,6\text{ mm}$ | Pièce 1 (PA12) |
| Évent barométrique (`BMP390`) | $\varnothing\,2,0\text{ mm}$ + lamage pastille ePTFE ($\varnothing\,5\text{ ou }8\text{ mm}$) | Pièce 1 (PA12) |
| Cloison interne batterie / canaux fils AWG 30 | $1,0\text{ mm}$ / largeur $2,5\text{ mm}$ | Pièce 1 (PA12) |
| Jeu périphérique logements PCB | $+0,25\text{ mm}$ par côté | Pièce 1 (PA12) |
| Surcouche silicone / charnière / bouchon USB-C | $2,5\text{ mm}$ / $1,2\text{ mm}$ / pénétration $2,5\text{ mm}$ | Pièce 2 (RTV-2) |
| Épaisseur plaque arrière / perçages vis M2.5 (×4) | $2,0\text{ mm}$ / $\varnothing\,2,7\text{ mm}$ fraisés | Pièce 3 (PA12) |
| Parois tunnel strap & clip rigide collier | $3,0\text{ à }3,5\text{ mm}$ | Pièce 3 (PA12) |

---

## 10. Convention d'organisation des fichiers CAO dans `hardware/cad/`

- `sources/` : scripts paramétriques Python **`build123d`** (`slope_params.py`, `components.py`, `build_enclosure.py`, `render_preview.py`).
- `exports/step/` : exports neutres prêts pour fabrication MJF et inspection CAO (`slope_p1_coque_avant.step`, `slope_p2_surcouche_silicone.step`, `slope_p3_plaque_arriere.step`, `slope_moule_a.step`, `slope_moule_b.step`, `slope_moule_c_insert_usbc.step`, `slope_components_ref.step`, `slope_assembly_full.step`, `slope_moule_assembly.step`).
- `exports/stl/` : maillages étanches (`watertight = True`, 1 seul solide) prêts pour impression FDM proto (`slope_p1_coque_avant.stl`, `slope_p2_surcouche_silicone.stl`, `slope_p3_plaque_arriere.stl`, `slope_moule_a.stl`, `slope_moule_b.stl`, `slope_moule_c_insert_usbc.stl`).
- `exports/` : aperçus 3D interactifs (`slope_assembly_full.glb`, `slope_moule_3parts.glb`) et planches de coupes cotées (`slope_cad_preview.png`, `slope_usbc_flap_mold_preview.png`, `slope_logo_preview.png`).
