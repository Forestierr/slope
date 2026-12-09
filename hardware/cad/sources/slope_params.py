"""Paramètres géométriques centralisés pour le boîtier Slope (Prototype Phase 1).

Toutes les cotes sont exprimées en millimètres (mm) et respectent :
- la spécification mécanique `hardware/cad/README.md` ;
- les dimensions mesurées des composants fournis par l'utilisateur ;
- la géométrie de strap Velcro chaussure (~50 mm × > 5 mm).

Repère CAO global :
- X : largeur du boîtier (axe transversal du strap, -X gauche / +X droite)
- Y : hauteur du boîtier (axe vertical sur le collier, -Y bas / USB-C, +Y haut / antenne & évent)
- Z : épaisseur du boîtier :
    * Z = 0        : plan de joint entre Pièce 1 (coque avant) et Pièce 3 (plaque arrière)
    * Z > 0        : intérieur de la coque avant puis face avant extérieure
    * Z < 0        : plaque arrière (Pièce 3) puis tunnel de strap côté chaussure
"""

from dataclasses import dataclass


@dataclass(frozen=True)
class EnclosureParams:
    # ------------------------------------------------------------------
    # 1. Enveloppe extérieure de la Coque Avant (Pièce 1 — PA12 / PETG)
    # ------------------------------------------------------------------
    shell_width: float = 44.0          # Largeur X totale (mm)
    shell_height: float = 80.0         # Hauteur Y totale (mm) — adaptée au strap 50 mm + évent/LED haut
    shell_depth: float = 16.5          # Profondeur Z depuis Z=0 jusqu'à la face avant
    corner_radius_xy: float = 6.5      # Rayon d'angle XY (silhouette galbée type Carv 2)
    front_edge_fillet: float = 3.0     # Congé d'arête face avant (spec: R = 3.0 mm)
    wall_thickness: float = 1.5        # Épaisseur nominale des parois latérales et face avant
    mating_lip_height: float = 4.8     # Hauteur Z du rebord épaissi (gorge joint + inserts)
    mating_lip_width: float = 3.6      # Largeur du rebord de joint en périphérie droite

    # ------------------------------------------------------------------
    # 2. Visserie M2.5 et inserts laiton (×4 coins)
    # ------------------------------------------------------------------
    screw_x: float = 16.8              # Position ±X des 4 vis M2.5
    screw_y: float = 34.8              # Position ±Y des 4 vis M2.5
    insert_hole_dia: float = 3.6       # Perçage pour insert laiton M2.5 × 4 mm à chaud
    insert_hole_depth: float = 4.6     # Profondeur perçage insert (> 4 mm)
    insert_boss_dia: float = 6.6       # Diamètre extérieur du fût d'insert
    screw_clear_dia: float = 2.7       # Trou de passage vis M2.5 sur Pièce 3 (spec: Ø 2.7 mm)
    screw_csk_dia: float = 5.4         # Diamètre fraisage tête fraisée DIN 7991 M2.5
    screw_csk_angle: float = 90.0      # Angle de fraisage standard (°)

    # ------------------------------------------------------------------
    # 3. Gorge de joint torique périphérique (tore Ø 1.5 mm)
    # ------------------------------------------------------------------
    oring_groove_width: float = 1.6    # Largeur gorge (spec: 1.6 mm)
    oring_groove_depth: float = 1.1    # Profondeur gorge (spec: 1.1 mm, compression ~27%)
    oring_inset_from_outer: float = 2.2  # Distance centre gorge -> bord extérieur droit
    oring_corner_bypass_r: float = 5.2   # Contournement fluide intérieur autour des 4 fûts

    # ------------------------------------------------------------------
    # 4. Ancrage mécanique de la surcouche silicone (×6 trous traversants)
    # ------------------------------------------------------------------
    anchor_hole_dia: float = 2.0       # Spec: Ø 2.0 mm
    anchor_csk_depth: float = 0.5      # Fraisage intérieur 0.5 mm (rivet indémontable)
    anchor_y_positions: tuple[float, ...] = (-18.0, 2.0, 20.0)  # 3 à gauche + 3 à droite

    # ------------------------------------------------------------------
    # 5. Surcouche amortissante silicone RTV-2 (Pièce 2 — Shore A 45-50)
    # ------------------------------------------------------------------
    silicone_thickness: float = 2.5    # Épaisseur uniforme (spec: 2.5 mm)
    silicone_outer_fillet: float = 4.5 # Congé extérieur doux type Carv
    flap_hinge_thickness: float = 1.2  # Charnière souple du clapet USB-C (spec: 1.2 mm)
    flap_hinge_width: float = 8.5      # Largeur X de la charnière souple
    flap_cap_thickness: float = 2.0    # Épaisseur du capot oblong du clapet
    flap_collar_depth: float = 0.6     # Lèvre oblongue d'emboîtement périphérique (serrage léger)
    flap_plug_w: float = 8.55          # Largeur X bouchon mâle USB-C (port = 8.34 -> serrage +0.21 mm)
    flap_plug_h: float = 2.75          # Hauteur Z bouchon mâle USB-C (port = 2.56 -> serrage +0.19 mm)
    flap_plug_depth: float = 2.8       # Pénétration totale du bouchon mâle dans l'USB-C
    flap_plug_bead: float = 0.16       # Bourrelet annulaire de rétention (tient de force en Shore A 45-50)
    flap_tongue_slot_w: float = 7.2    # Fente interne de dégagement pour la languette centrale USB-C
    flap_tongue_slot_h: float = 1.25   # Hauteur fente dégagement languette USB-C (sans contact)
    flap_tab_w: float = 8.0            # Largeur X de la languette de préhension
    flap_tab_len: float = 3.0          # Longueur de la languette de préhension (avec nervures grip)
    flap_tab_t: float = 1.6            # Épaisseur de la languette de préhension
    logo_width: float = 24.0           # Largeur totale du « S » Slope moulé en face avant (mm)
    logo_depth: float = 0.65           # Profondeur gravure en creux dans le silicone (bossage sur Moule A)
    logo_center_y: float = 0.0         # Centrage vertical du « S » en face avant (mm)

    # ------------------------------------------------------------------
    # 6. Plaque arrière (Pièce 3) & Tunnel Strap Velcro (~50 mm × > 5 mm)
    # ------------------------------------------------------------------
    backplate_thickness: float = 2.0   # Épaisseur plaque arrière (spec: 2.0 mm)
    strap_slot_height: float = 53.0    # Hauteur Y interne pour strap ~50 mm (+3 mm jeu)
    strap_slot_depth: float = 8.5      # Profondeur Z interne pour Velcro épais (> 5 mm)
    strap_bridge_width: float = 24.0   # Largeur X du pont tunnel (laisse les 4 vis M2.5 libres)
    strap_wall_thickness: float = 3.0  # Épaisseur paroi extérieure tunnel (spec: >= 3.0 mm)
    strap_pillar_height: float = 3.5   # Épaisseur Y des piliers haut/bas du tunnel
    strap_center_y: float = -5.5       # Tunnel de Y=-35.5 à Y=+24.5 -> dégage le haut pour ePTFE+LED

    # ------------------------------------------------------------------
    # 7. Évent barométrique ePTFE + LED RGB ronde intégrée à l'arrière
    # ------------------------------------------------------------------
    vent_x: float = 0.0                # Centré en X sur la plaque arrière
    vent_y: float = 29.2               # Au-dessus du tunnel strap (24.5), dans le rebord de joint (36.0)
    vent_hole_dia: float = 2.4         # Trou traversant (air baro + diffusion lumière LED)
    eptfe_recess_dia: float = 8.5      # Lamage extérieur pour pastille ePTFE Ø 8 mm
    eptfe_recess_depth: float = 0.6    # Profondeur lamage pastille adhésive
    led_dia: float = 10.0              # Module LED RGB ronde Xnbada (Ø 10 mm)
    led_thickness: float = 3.2         # Épaisseur PCB + LED 5050
    led_clearance: float = 0.3         # Jeu radial du berceau LED
    led_air_gap_z: float = 1.2         # Jeu d'air entre PCB LED et paroi pour équilibrage baro

    # ------------------------------------------------------------------
    # 8. Connecteur USB-C panneau étanche (2 fils — image 1)
    # ------------------------------------------------------------------
    usbc_flange_w: float = 15.8        # Largeur X collerette extérieure
    usbc_flange_h: float = 9.3         # Hauteur Z collerette extérieure
    usbc_flange_t: float = 2.0         # Épaisseur collerette (11.0 - 9.0 mm)
    usbc_body_w: float = 12.2          # Largeur X corps encastré
    usbc_body_h: float = 5.5           # Hauteur Z corps encastré
    usbc_body_depth: float = 9.0       # Profondeur interne Y derrière collerette
    usbc_tab_span_w: float = 15.6      # Largeur hors-tout avec ergots de clipsage
    usbc_tab_w: float = 3.15           # Hauteur Z des ergots (côté 3.15 mm sur plan)
    usbc_center_z: float = 8.2         # Centre Z du connecteur USB-C sur la paroi inférieure
    usbc_cutout_tol: float = 0.25      # Jeu d'insertion découpe paroi

    # ------------------------------------------------------------------
    # 9. Dimensions des composants électroniques & jeux d'assemblage
    # ------------------------------------------------------------------
    pcb_clearance: float = 0.25        # Spec: +0.25 mm de jeu par côté
    wire_channel_w: float = 2.5        # Spec: canaux fils AWG 30 de 2.5 mm
    separator_wall_t: float = 1.0      # Spec: cloison protection batterie 1.0 mm

    # Batterie LiPo 502535 (5.0 × 25.0 × 35.0 mm + PCM)
    batt_w: float = 25.0
    batt_h: float = 35.0
    batt_pcm_extra_h: float = 2.5      # Protection PCM + sortie fils
    batt_t: float = 5.0
    batt_center_x: float = 0.0
    batt_center_y: float = -2.5        # Zone centrale (Y=-21.25 à +16.25), loin de l'USB-C et de l'antenne
    batt_z_front: float = 14.8         # Contre la paroi intérieure avant (Z_inner_front = 15.0)

    # Antenne U.FL autocollante (zone haute, loin de la LiPo)
    ant_w: float = 20.0
    ant_h: float = 10.0
    ant_t: float = 0.6
    ant_center_x: float = 0.0
    ant_center_y: float = 28.5         # Tout en haut, collée sur la face interne avant (Z=14.2..14.8)

    # Seeed Studio XIAO ESP32-C3 (21.0 × 17.5 × 3.5 mm + 2.5 mm U.FL)
    xiao_w: float = 21.0
    xiao_h: float = 17.5
    xiao_t: float = 3.5
    xiao_ufl_clearance: float = 2.5
    xiao_center_x: float = 0.0
    xiao_center_y: float = -15.5       # Zone basse (Y=-24.25 à -6.75), 6.75 mm au-dessus du corps USB-C
    xiao_z_back: float = 1.5           # Sur picots/entretoises à 1.5 mm de Z=0

    # IMU GY-LSM6DS3 (13.0 × 18.0 × 2.5 mm, 2 trous diagonaux)
    imu_w: float = 13.0
    imu_h: float = 18.0
    imu_t: float = 2.5
    imu_center_x: float = -8.5         # Côté gauche, parfaitement à plat (PR-04)
    imu_center_y: float = 10.0         # Y=+1.0 à +19.0
    imu_z_back: float = 2.0            # Sur colonnettes nylon M2/M2.5 (hauteur 2.0 mm)
    imu_hole_dx: float = 8.0           # Entraxe X approximatif des 2 trous diagonaux
    imu_hole_dy: float = 13.0          # Entraxe Y approximatif des 2 trous diagonaux

    # Baromètre BMP390 (12.0 × 22.9 × 2.8 mm, 2 trous opposés)
    baro_w: float = 12.0
    baro_h: float = 22.9
    baro_t: float = 2.8
    baro_center_x: float = 8.2         # Côté droit, à proximité directe de l'évent ePTFE
    baro_center_y: float = 11.0        # Y=-0.45 à +22.45 (dégage le berceau LED)
    baro_z_back: float = 2.0           # Sur colonnettes nylon
    baro_hole_dx: float = 7.0
    baro_hole_dy: float = 17.5

    # Colonnettes nylon / bossages internes PCB
    standoff_boss_dia: float = 4.6
    standoff_pilot_dia: float = 2.0    # Trou pilote pour vis/colonnette nylon M2 ou M2.5


PARAMS = EnclosureParams()
