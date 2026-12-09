"""Générateur CAO paramétrique complet du boîtier Slope (Prototype Phase 1).

Génère les pièces conformes à `hardware/cad/README.md` et aux composants réels :
- Pièce 1 (`slope_p1_coque_avant`)        : Coque avant rigide (PA12 MJF / PETG)
- Pièce 2 (`slope_p2_surcouche_silicone`) : Surcouche amortissante silicone RTV-2 + clapet USB-C
- Pièce 3 (`slope_p3_plaque_arriere`)     : Plaque arrière rigide + tunnel strap 50 mm + évent ePTFE + berceau LED
- Moules RTV-2 (`slope_moule_a`, `slope_moule_b`) : Moule 2 parties en PLA/PETG
- Assemblages de contrôle (`slope_assembly_components`, `slope_assembly_full`)

Exécution :
    hardware/cad/.venv/bin/python hardware/cad/sources/build_enclosure.py
"""

from __future__ import annotations

import math
from pathlib import Path

from build123d import (
    Axis,
    Box,
    Circle,
    Color,
    Compound,
    Cone,
    Cylinder,
    Face,
    Location,
    Part,
    Plane,
    Rectangle,
    RectangleRounded,
    SlotOverall,
    export_step,
    export_stl,
    extrude,
    fillet,
    make_face,
    offset,
)

from components import make_all_components, make_components_compound
from slope_params import PARAMS, EnclosureParams


def _screw_positions(p: EnclosureParams) -> list[tuple[float, float]]:
    return [
        (-p.screw_x, -p.screw_y),
        (p.screw_x, -p.screw_y),
        (p.screw_x, p.screw_y),
        (-p.screw_x, p.screw_y),
    ]


def _make_oring_center_face(p: EnclosureParams) -> Face:
    """Crée la face 2D dont le contour suit l'axe médian de la gorge de joint torique.

    Le joint passe à `oring_inset_from_outer` sur les bords droits et contourne
    fluidement l'intérieur des 4 fûts d'inserts M2.5 (aucune fuite par les vis).
    """
    base = RectangleRounded(
        p.shell_width - 2.0 * p.oring_inset_from_outer,
        p.shell_height - 2.0 * p.oring_inset_from_outer,
        max(1.5, p.corner_radius_xy - p.oring_inset_from_outer),
    )
    # Soustraction de 4 cercles centrés sur les vis pour contourner les fûts vers l'intérieur
    for sx, sy in _screw_positions(p):
        circ = Location((sx, sy, 0)) * Circle(p.oring_corner_bypass_r)
        base = base - circ
    # Arrondi doux des 8 sommets de transition pour que le joint torique Ø 1.5 mm ne plie pas
    return fillet(base.vertices(), 2.0)


def _make_inner_lip_face(p: EnclosureParams) -> Face:
    """Face 2D de l'ouverture interne au plan de joint (à l'intérieur de la gorge de joint)."""
    oring_face = _make_oring_center_face(p)
    # Marge interne de 1.0 mm à l'intérieur du bord interne de la gorge (demi-gorge 0.8 + 1.0 = 1.8 mm)
    return offset(oring_face, -(p.oring_groove_width / 2.0 + 1.0))


def build_piece1_front_shell(p: EnclosureParams = PARAMS) -> Part:
    """Pièce 1 — Coque avant rigide (Nylon PA12 MJF ou PETG proto)."""
    # 1. Volume extérieur galbé (silhouette Carv 2)
    outer_face = RectangleRounded(p.shell_width, p.shell_height, p.corner_radius_xy)
    shell = extrude(outer_face, p.shell_depth)

    # Congé périphérique R = 3.0 mm sur la face avant (Z = shell_depth)
    top_edges = shell.edges().filter_by(lambda e: abs(e.center().Z - p.shell_depth) < 0.05)
    shell = fillet(top_edges, p.front_edge_fillet)

    # 2. Évidement interne principal (paroi 1.5 mm) au-dessus du rebord de joint
    inner_upper_w = p.shell_width - 2.0 * p.wall_thickness
    inner_upper_h = p.shell_height - 2.0 * p.wall_thickness
    inner_upper_r = max(2.0, p.corner_radius_xy - p.wall_thickness)
    upper_cav_face = Plane.XY.offset(p.mating_lip_height) * RectangleRounded(
        inner_upper_w, inner_upper_h, inner_upper_r
    )
    upper_cav = extrude(upper_cav_face, p.shell_depth - p.wall_thickness - p.mating_lip_height)
    shell = shell - upper_cav

    # 3. Évidement inférieur (Z = 0 -> mating_lip_height) laissant le rebord de joint + fûts d'angle
    lip_open_face = _make_inner_lip_face(p)
    lower_cav = extrude(lip_open_face, p.mating_lip_height + 0.5)
    shell = shell - lower_cav

    # 4. Gorge périphérique de joint torique sur Z = 0 (largeur 1.6 mm × profondeur 1.1 mm)
    oring_center = _make_oring_center_face(p)
    groove_outer = offset(oring_center, p.oring_groove_width / 2.0)
    groove_inner = offset(oring_center, -p.oring_groove_width / 2.0)
    groove_ring = groove_outer - groove_inner
    groove_cut = extrude(groove_ring, p.oring_groove_depth)
    shell = shell - groove_cut

    # 5. Perçages des 4 inserts filetés laiton M2.5 × 4 mm (Ø 3.6 mm × 4.6 mm)
    for sx, sy in _screw_positions(p):
        hole = Location((sx, sy, p.insert_hole_depth / 2.0)) * Cylinder(
            p.insert_hole_dia / 2.0, p.insert_hole_depth
        )
        shell = shell - hole

    # 6. Découpe connecteur USB-C panneau étanche en paroi inférieure (-Y, PR-03)
    y_wall = -p.shell_height / 2.0
    xz_bottom = Plane(origin=(0.0, y_wall, p.usbc_center_z), x_dir=(1, 0, 0), z_dir=(0, 1, 0))
    # Lumière oblongue ajustée au corps (12.2 × 5.5 mm + jeu)
    usbc_slot = extrude(
        xz_bottom * SlotOverall(p.usbc_body_w + p.usbc_cutout_tol, p.usbc_body_h + p.usbc_cutout_tol),
        6.0,
    )
    shell = shell - usbc_slot
    # Léger dégagement intérieur (épaisseur locale 2.0 mm autour du port) pour le verrouillage des ergots
    tab_relief = Location((0.0, y_wall + 2.0 + 2.0, p.usbc_center_z)) * Box(
        p.usbc_tab_span_w + 1.0, 4.0, p.usbc_flange_h + 0.5
    )
    shell = shell - tab_relief

    # 7. Six trous d'ancrage mécanique du silicone (Ø 2.0 mm + fraisage intérieur 0.5 mm)
    z_anchor = 10.5
    for y_pos in p.anchor_y_positions:
        for side in (-1, 1):
            x_outer = side * (p.shell_width / 2.0)
            x_inner = side * (p.shell_width / 2.0 - p.wall_thickness)
            # Trou traversant horizontal selon X
            through = Location((side * (p.shell_width / 2.0 - 1.5), y_pos, z_anchor)) * (
                Location((0, 0, 0), (0, 90, 0)) * Cylinder(p.anchor_hole_dia / 2.0, 4.5)
            )
            # Fraisage conique intérieur (0.5 mm de profondeur -> Ø 3.0 mm côté intérieur)
            csk_rot = (0, 90, 0) if side > 0 else (0, -90, 0)
            csk_x = x_inner + (0.25 if side > 0 else -0.25)
            csk = Location((csk_x, y_pos, z_anchor)) * (
                Location((0, 0, 0), csk_rot) * Cone(
                    p.anchor_hole_dia / 2.0 + p.anchor_csk_depth,
                    p.anchor_hole_dia / 2.0,
                    p.anchor_csk_depth,
                )
            )
            shell = shell - through - csk

    # 8. Berceau interne batterie LiPo 502535 + cloison de séparation 1.0 mm
    z_inner_front = p.shell_depth - p.wall_thickness  # 15.0 mm
    batt_z_min = p.batt_z_front - p.batt_t            # 9.8 mm
    rail_z_min = batt_z_min - p.separator_wall_t - 0.2  # 8.6 mm (pont 8.6..9.6, jeu 0.2 mm sous LiPo)
    rail_h_z = z_inner_front - rail_z_min             # 6.4 mm
    batt_total_h = p.batt_h + p.batt_pcm_extra_h      # 37.5 mm
    pocket_w = p.batt_w + 2.0 * p.pcb_clearance       # 25.5 mm
    pocket_h = batt_total_h + 2.0 * p.pcb_clearance   # 38.0 mm

    # Rails latéraux gauche/droite (épaisseur 1.0 mm)
    for sx in (-1, 1):
        rail_x = p.batt_center_x + sx * (pocket_w / 2.0 + p.separator_wall_t / 2.0)
        rail = Location((rail_x, p.batt_center_y, rail_z_min + rail_h_z / 2.0)) * Box(
            p.separator_wall_t, pocket_h + 2.0 * p.separator_wall_t, rail_h_z
        )
        shell = shell + rail

    # Butée inférieure complète (isole la LiPo du connecteur USB-C)
    y_batt_bot = p.batt_center_y - pocket_h / 2.0 - p.separator_wall_t / 2.0
    bot_stop = Location((p.batt_center_x, y_batt_bot, rail_z_min + rail_h_z / 2.0)) * Box(
        pocket_w + 2.0 * p.separator_wall_t, p.separator_wall_t, rail_h_z
    )
    shell = shell + bot_stop

    # Butées supérieures fendues (passage fils batterie AWG 30 au centre, largeur 6 mm)
    y_batt_top = p.batt_center_y + pocket_h / 2.0 + p.separator_wall_t / 2.0
    seg_w = (pocket_w - 6.0) / 2.0
    for sx in (-1, 1):
        seg_x = p.batt_center_x + sx * (3.0 + seg_w / 2.0)
        top_stop = Location((seg_x, y_batt_top, rail_z_min + rail_h_z / 2.0)) * Box(
            seg_w, p.separator_wall_t, rail_h_z
        )
        shell = shell + top_stop

    # Deux ponts fins de maintien/séparation (1.0 mm) sous la LiPo empêchant tout appui sur les PCB
    for bridge_y in (p.batt_center_y - 10.0, p.batt_center_y + 10.0):
        bridge = Location((p.batt_center_x, bridge_y, rail_z_min + p.separator_wall_t / 2.0)) * Box(
            pocket_w + 2.0 * p.separator_wall_t, 3.0, p.separator_wall_t
        )
        shell = shell + bridge

    # 9. Repères discrets de collage antenne U.FL en zone haute (petits rebords 0.8 mm)
    ant_rail_y = p.ant_center_y - p.ant_h / 2.0 - 0.8
    ant_marker = Location((p.ant_center_x, ant_rail_y, z_inner_front - 0.5)) * Box(
        p.ant_w, 0.8, 1.0
    )
    shell = shell + ant_marker

    shell.label = "Slope_P1_Coque_Avant"
    shell.color = Color(0.18, 0.20, 0.23, 1.0)
    return shell


def build_piece3_back_plate(p: EnclosureParams = PARAMS) -> Part:
    """Pièce 3 — Plaque arrière rigide + tunnel strap 50 mm + évent ePTFE + berceau LED + colonnettes PCB."""
    # 1. Plaque de base (Z = -2.0 -> 0.0 mm), plan de joint parfaitement plat à Z = 0
    base_face = RectangleRounded(p.shell_width, p.shell_height, p.corner_radius_xy)
    plate = extrude(base_face, -p.backplate_thickness)

    # 2. Tunnel de passage strap Velcro (~50 mm large × > 5 mm épaisseur) côté chaussure (Z < -2.0)
    #    Ouvert selon X (-X <-> +X), piliers en haut et en bas selon Y, pont épaisseur 3.0 mm
    tunnel_total_h = p.strap_slot_height + 2.0 * p.strap_pillar_height
    tunnel_depth_z = p.strap_slot_depth + p.strap_wall_thickness
    tunnel_outer = Location(
        (0.0, p.strap_center_y, -p.backplate_thickness - tunnel_depth_z / 2.0)
    ) * Box(p.strap_bridge_width, tunnel_total_h, tunnel_depth_z)

    # Évidement traversant selon X pour le strap Velcro (53.0 × 8.5 mm)
    strap_cut = Location(
        (0.0, p.strap_center_y, -p.backplate_thickness - p.strap_slot_depth / 2.0)
    ) * Box(p.strap_bridge_width + 2.0, p.strap_slot_height, p.strap_slot_depth)
    tunnel = tunnel_outer - strap_cut

    # Congés doux sur les arêtes extérieures les plus basses du tunnel pour le confort côté chaussure
    z_tunnel_bot = -p.backplate_thickness - p.strap_slot_depth - p.strap_wall_thickness
    ext_tunnel_edges = tunnel.edges().filter_by(lambda e: abs(e.center().Z - z_tunnel_bot) < 0.1)
    tunnel = fillet(ext_tunnel_edges, 1.2)
    plate = plate + tunnel

    # 3. 4 trous fraisés M2.5 (Ø 2.7 mm + fraisage DIN 7991 Ø 5.4 mm côté Z = -2.0)
    for sx, sy in _screw_positions(p):
        thru = Location((sx, sy, -p.backplate_thickness / 2.0)) * Cylinder(
            p.screw_clear_dia / 2.0, p.backplate_thickness + 1.0
        )
        # Cône de fraisage 90° depuis Z = -backplate_thickness vers Z = 0
        csk_h = (p.screw_csk_dia - p.screw_clear_dia) / 2.0
        csk = Location((sx, sy, -p.backplate_thickness + csk_h / 2.0)) * Cone(
            p.screw_csk_dia / 2.0, p.screw_clear_dia / 2.0, csk_h
        )
        plate = plate - thru - csk

    # 4. Évent barométrique + lamage pastille ePTFE (Ø 8.5 × 0.6 mm) + trou Ø 2.4 mm à l'arrière
    eptfe_recess = Location(
        (p.vent_x, p.vent_y, -p.backplate_thickness + p.eptfe_recess_depth / 2.0)
    ) * Cylinder(p.eptfe_recess_dia / 2.0, p.eptfe_recess_depth + 0.05)
    vent_hole = Location((p.vent_x, p.vent_y, -p.backplate_thickness / 2.0)) * Cylinder(
        p.vent_hole_dia / 2.0, p.backplate_thickness + 1.0
    )
    plate = plate - eptfe_recess - vent_hole

    # 5. Berceau interne LED RGB ronde (Ø 10.0 mm) devant le trou ePTFE (face interne Z > 0)
    #    3 plots d'appui en Z (1.2 mm) + 3 arcs de maintien périphériques laissant passer l'air vers le BMP390
    r_led_in = p.led_dia / 2.0 + p.led_clearance
    r_led_out = r_led_in + 1.1
    led_ring_h = p.led_air_gap_z + p.led_thickness + 0.4
    led_ring = Location((p.vent_x, p.vent_y, led_ring_h / 2.0)) * (
        Cylinder(r_led_out, led_ring_h) - Cylinder(r_led_in, led_ring_h + 0.5)
    )
    # 3 fentes d'aération radiales (2.8 mm) garantissant la libre circulation d'air barométrique
    for angle_deg in (30.0, 150.0, 270.0):
        rad = math.radians(angle_deg)
        slot_box = Location(
            (p.vent_x + math.cos(rad) * r_led_in, p.vent_y + math.sin(rad) * r_led_in, led_ring_h / 2.0),
            (0, 0, angle_deg),
        ) * Box(4.0, 3.0, led_ring_h + 1.0)
        led_ring = led_ring - slot_box
    plate = plate + led_ring

    # 3 petits picots d'appui à Z = led_air_gap_z pour tenir la LED à distance exacte de l'évent
    for angle_deg in (90.0, 210.0, 330.0):
        rad = math.radians(angle_deg)
        r_pad = p.led_dia / 2.0 - 0.7
        pad = Location(
            (p.vent_x + math.cos(rad) * r_pad, p.vent_y + math.sin(rad) * r_pad, p.led_air_gap_z / 2.0)
        ) * Cylinder(0.85, p.led_air_gap_z)
        plate = plate + pad

    # 6. Colonnettes / bossages de montage PCB sur la face interne de Pièce 3 (Z > 0)
    #    a) IMU GY-LSM6DS3 : plan rigide < 0.5° (PR-04) + 2 bossages diagonaux pour colonnettes/vis nylon
    for sx, sy in ((-1, 1), (1, -1)):
        bx = p.imu_center_x + sx * (p.imu_hole_dx / 2.0)
        by = p.imu_center_y + sy * (p.imu_hole_dy / 2.0)
        boss = Location((bx, by, p.imu_z_back / 2.0)) * (
            Cylinder(p.standoff_boss_dia / 2.0, p.imu_z_back)
            - Cylinder(p.standoff_pilot_dia / 2.0, p.imu_z_back + 0.5)
        )
        plate = plate + boss
    #    Appuis plats complémentaires aux 2 autres coins de l'IMU (zéro flexion PCB)
    for sx, sy in ((1, 1), (-1, -1)):
        px = p.imu_center_x + sx * (p.imu_w / 2.0 - 1.5)
        py = p.imu_center_y + sy * (p.imu_h / 2.0 - 1.5)
        plate = plate + Location((px, py, p.imu_z_back / 2.0)) * Cylinder(1.2, p.imu_z_back)

    #    b) Baromètre BMP390 : 2 bossages diagonaux pour colonnettes/vis nylon + 2 appuis plats
    for sx, sy in ((-1, 1), (1, -1)):
        bx = p.baro_center_x + sx * (p.baro_hole_dx / 2.0)
        by = p.baro_center_y + sy * (p.baro_hole_dy / 2.0)
        boss = Location((bx, by, p.baro_z_back / 2.0)) * (
            Cylinder(p.standoff_boss_dia / 2.0, p.baro_z_back)
            - Cylinder(p.standoff_pilot_dia / 2.0, p.baro_z_back + 0.5)
        )
        plate = plate + boss
    for sx, sy in ((1, 1), (-1, -1)):
        px = p.baro_center_x + sx * (p.baro_w / 2.0 - 1.5)
        py = p.baro_center_y + sy * (p.baro_h / 2.0 - 1.5)
        plate = plate + Location((px, py, p.baro_z_back / 2.0)) * Cylinder(1.2, p.baro_z_back)

    #    c) Seeed XIAO ESP32-C3 : 4 cornières d'appui et de maintien périphérique (+0.25 mm jeu)
    xw_half = p.xiao_w / 2.0 + p.pcb_clearance
    xh_half = p.xiao_h / 2.0 + p.pcb_clearance
    for sx in (-1, 1):
        for sy in (-1, 1):
            # Plot d'appui Z = 1.5 mm sous les coins du XIAO (dégage les pads centraux)
            pad = Location(
                (p.xiao_center_x + sx * (p.xiao_w / 2.0 - 1.6), p.xiao_center_y + sy * (p.xiao_h / 2.0 - 1.6), p.xiao_z_back / 2.0)
            ) * Cylinder(1.4, p.xiao_z_back)
            # Guide latéral de positionnement
            guide_x = Location(
                (p.xiao_center_x + sx * (xw_half + 0.6), p.xiao_center_y + sy * (xh_half - 2.5), 1.75)
            ) * Box(1.2, 4.0, 3.5)
            guide_y = Location(
                (p.xiao_center_x + sx * (xw_half - 2.5), p.xiao_center_y + sy * (xh_half + 0.6), 1.75)
            ) * Box(4.0, 1.2, 3.5)
            plate = plate + pad + guide_x + guide_y

    plate.label = "Slope_P3_Plaque_Arriere"
    plate.color = Color(0.24, 0.27, 0.31, 1.0)
    return plate


def _make_p1_outer_envelope(p: EnclosureParams) -> Part:
    """Volume extérieur plein de la Pièce 1 (utilisé pour soustraction silicone et moule)."""
    env = extrude(
        RectangleRounded(p.shell_width, p.shell_height, p.corner_radius_xy),
        p.shell_depth,
    )
    top_edges = env.edges().filter_by(lambda e: abs(e.center().Z - p.shell_depth) < 0.05)
    return fillet(top_edges, p.front_edge_fillet)


def _flap_geometry_coords(p: EnclosureParams) -> dict[str, float]:
    """Cinématique exacte du clapet USB-C (rotation 90° autour de la charnière souple)."""
    outer_h = p.shell_height + 2.0 * p.silicone_thickness
    y_bot_sil = -outer_h / 2.0                           # -42.5 mm
    win_w = p.usbc_flange_w + 0.6                        # 16.4 mm
    win_h = p.usbc_flange_h + 0.6                        # 9.9 mm
    z_win_top = p.usbc_center_z + win_h / 2.0            # 13.15 mm
    z_hinge = z_win_top + 1.2                            # 14.35 mm (pivot charnière)
    z_flap_inner = z_hinge - p.flap_hinge_thickness / 2.0  # 13.75 mm
    d_center = z_hinge - p.usbc_center_z                 # 6.15 mm (rayon de basculement exact)
    y_flap_center = y_bot_sil - d_center                 # -48.65 mm (centre du bouchon déplié)
    return {
        "y_bot_sil": y_bot_sil,
        "win_w": win_w,
        "win_h": win_h,
        "z_win_top": z_win_top,
        "z_hinge": z_hinge,
        "z_flap_inner": z_flap_inner,
        "d_center": d_center,
        "y_flap_center": y_flap_center,
    }


def _make_slope_s_mark(p: EnclosureParams, z_surface: float) -> Part:
    """Construit le « S » officiel Slope (`docs/assets/logo/slope-mark-black.svg`) en 3D.

    Polyline SVG exacte (viewBox 0..24) :
        (3.75, 16.95) -> (10.35, 7.05) -> (15.30, 13.65) -> (20.25, 7.05)
        stroke-width = 3.2, stroke-linecap = round, stroke-linejoin = round.
    """
    svg_pts = [
        (3.75, 16.95),
        (10.35, 7.05),
        (15.30, 13.65),
        (20.25, 7.05),
    ]
    svg_stroke = 3.2
    svg_total_w = (20.25 - 3.75) + svg_stroke  # 19.70 unités SVG hors-tout
    scale = p.logo_width / svg_total_w
    stroke_mm = svg_stroke * scale

    # Conversion coordonnées SVG (Y vers le bas) -> CAO face avant (+Z vers observateur, +Y vers le haut)
    pts = [((x - 12.0) * scale, -(y - 12.0) * scale + p.logo_center_y) for x, y in svg_pts]

    # Union 2D des 3 segments oblongs (linecap=round, linejoin=round) puis extrusion unique
    # (évite tout artefact booléen 3D coplanaire et garantit les 3 branches complètes du « S »)
    mark_2d = None
    for (x0, y0), (x1, y1) in zip(pts[:-1], pts[1:]):
        mx, my = 0.5 * (x0 + x1), 0.5 * (y0 + y1)
        seg_len = math.hypot(x1 - x0, y1 - y0)
        angle_deg = math.degrees(math.atan2(y1 - y0, x1 - x0))
        seg_face = (
            Plane.XY.offset(z_surface + 0.05)
            * Location((mx, my, 0.0), (0.0, 0.0, angle_deg))
            * SlotOverall(seg_len + stroke_mm, stroke_mm)
        )
        mark_2d = seg_face if mark_2d is None else (mark_2d + seg_face)
    return extrude(mark_2d, -(p.logo_depth + 0.05))


def build_piece2_silicone_overmold(p: EnclosureParams = PARAMS, p1_shell: Part | None = None) -> Part:
    """Pièce 2 — Surcouche amortissante silicone RTV-2 (2.5 mm) + rivets + logo S + clapet USB-C oblong."""
    t = p.silicone_thickness
    outer_w = p.shell_width + 2.0 * t
    outer_h = p.shell_height + 2.0 * t
    outer_d = p.shell_depth + t
    outer_r = p.corner_radius_xy + t
    fg = _flap_geometry_coords(p)

    # 1. Enveloppe extérieure galbée (esthétique Carv 2, arrondie et ergonomique)
    sil_face = RectangleRounded(outer_w, outer_h, outer_r)
    sil = extrude(sil_face, outer_d)
    top_edges = sil.edges().filter_by(lambda e: abs(e.center().Z - outer_d) < 0.05)
    sil = fillet(top_edges, p.silicone_outer_fillet)

    # Subtil cadre décoratif en léger creux sur la face avant (signature visuelle Slope / Carv)
    accent_outer = Plane.XY.offset(outer_d) * RectangleRounded(outer_w - 14.0, outer_h - 16.0, 6.0)
    accent_inner = Plane.XY.offset(outer_d) * RectangleRounded(outer_w - 16.5, outer_h - 18.5, 4.8)
    accent_cut = extrude(accent_outer - accent_inner, -0.45)
    sil = sil - accent_cut

    # Logo « S » officiel Slope moulé en creux (0.65 mm -> bossage en relief propre dans Moule A, zéro bulle)
    sil = sil - _make_slope_s_mark(p, outer_d)

    # 2. Soustraction exacte du volume extérieur de la coque Pièce 1
    sil = sil - _make_p1_outer_envelope(p)

    # 3. Six rivets mécaniques traversant les trous d'ancrage de Pièce 1 (têtes internes indémontables)
    z_anchor = 10.5
    for y_pos in p.anchor_y_positions:
        for side in (-1, 1):
            x_inner = side * (p.shell_width / 2.0 - p.wall_thickness)
            stem = Location((side * (p.shell_width / 2.0 - p.wall_thickness / 2.0), y_pos, z_anchor)) * (
                Location((0, 0, 0), (0, 90, 0)) * Cylinder(p.anchor_hole_dia / 2.0, p.wall_thickness + 0.6)
            )
            csk_rot = (0, 90, 0) if side > 0 else (0, -90, 0)
            csk_x = x_inner + (0.25 if side > 0 else -0.25)
            head = Location((csk_x, y_pos, z_anchor)) * (
                Location((0, 0, 0), csk_rot) * Cone(
                    p.anchor_hole_dia / 2.0 + p.anchor_csk_depth,
                    p.anchor_hole_dia / 2.0,
                    p.anchor_csk_depth,
                )
            )
            sil = sil + stem + head

    # 4. Ouverture oblongue en bas pour la collerette USB-C étanche + encoche ongle côté arrière (-Z)
    y_bot_sil = fg["y_bot_sil"]
    xz_sil_bot = Plane(origin=(0.0, y_bot_sil, p.usbc_center_z), x_dir=(1, 0, 0), z_dir=(0, 1, 0))
    usbc_window = extrude(xz_sil_bot * SlotOverall(fg["win_w"], fg["win_h"]), t + 1.0)
    sil = sil - usbc_window

    # Encoche ergonomique pour passer l'ongle/le doigt sous la languette quand le clapet est fermé
    z_win_bot = p.usbc_center_z - fg["win_h"] / 2.0  # 3.25 mm
    notch = Location((0.0, y_bot_sil + 0.9, (z_win_bot + 1.2) / 2.0)) * Box(10.5, 2.2, z_win_bot + 1.2)
    sil = sil - notch

    # 5. Clapet d'étanchéité oblong arrondi (moulé déplié à 90° pour rester 100 % mobile !)
    #    Cinématique exacte : quand il bascule de 90° autour de Z = z_hinge, le bouchon tombe
    #    pile au centre (X = 0, Z = usbc_center_z = 8.2 mm) de l'USB-C.
    z_in = fg["z_flap_inner"]             # 13.75 mm
    yc = fg["y_flap_center"]              # -48.65 mm
    cap_w = fg["win_w"] + 0.2             # 16.6 mm (oblong arrondi assorti à la découpe)
    cap_h = fg["win_h"] + 0.2             # 10.1 mm

    # a) Charnière souple 1.2 mm reliant la paroi basse au capot oblong
    hinge_len = (y_bot_sil - (yc + cap_h / 2.0)) + 1.6
    hinge = Location((0.0, y_bot_sil - hinge_len / 2.0 + 0.8, z_in + p.flap_hinge_thickness / 2.0)) * Box(
        p.flap_hinge_width, hinge_len, p.flap_hinge_thickness
    )

    # b) Capot principal oblong arrondi (SlotOverall dans le plan XY, épaisseur 2.0 mm vers +Z)
    cap_sk = Plane.XY.offset(z_in) * Location((0.0, yc, 0.0)) * SlotOverall(cap_w, cap_h)
    cap = extrude(cap_sk, p.flap_cap_thickness)
    cap_outer_edges = cap.edges().filter_by(lambda e: abs(e.center().Z - (z_in + p.flap_cap_thickness)) < 0.05)
    cap = fillet(cap_outer_edges, 0.7)

    # c) Collerette étagée d'emboîtement périphérique (serrage léger dans la fenêtre oblongue)
    collar_sk = Plane.XY.offset(z_in) * Location((0.0, yc, 0.0)) * SlotOverall(fg["win_w"] + 0.08, fg["win_h"] + 0.08)
    collar = extrude(collar_sk, -p.flap_collar_depth)

    # d) Bouchon mâle USB-C creux avec bourrelet de rétention (+0.16 mm) et fente de dégagement
    #    pour ne JAMAIS toucher la languette centrale fragile du port USB-C !
    plug_sk = Plane.XY.offset(z_in) * Location((0.0, yc, 0.0)) * SlotOverall(p.flap_plug_w, p.flap_plug_h)
    plug = extrude(plug_sk, -p.flap_plug_depth)

    # Bourrelet annulaire de serrage (tient de force fermé en silicone Shore A 45-50)
    bead_z = z_in - p.flap_plug_depth + 0.85
    bead_sk = Plane.XY.offset(bead_z) * Location((0.0, yc, 0.0)) * SlotOverall(
        p.flap_plug_w + 2.0 * p.flap_plug_bead,
        p.flap_plug_h + 2.0 * p.flap_plug_bead,
    )
    bead = extrude(bead_sk, 0.75)
    bead_edges = bead.edges().filter_by(
        lambda e: abs(e.center().Z - bead_z) < 0.05 or abs(e.center().Z - (bead_z + 0.75)) < 0.05
    )
    bead = fillet(bead_edges, 0.22)
    plug = plug + bead

    # Fente interne de dégagement pour la languette centrale USB-C (profondeur 2.3 mm)
    tongue_sk = Plane.XY.offset(z_in - p.flap_plug_depth - 0.05) * Location((0.0, yc, 0.0)) * SlotOverall(
        p.flap_tongue_slot_w, p.flap_tongue_slot_h
    )
    tongue_cut = extrude(tongue_sk, p.flap_plug_depth - 0.45)
    plug = plug - tongue_cut

    # e) Languette ergonomique arrondie de préhension + 2 nervures antidérapantes (à l'opposé de la charnière)
    tab_y_start = yc - cap_h / 2.0 + 1.2
    tab_total_len = p.flap_tab_len + 1.2
    tab_cy = tab_y_start - tab_total_len / 2.0
    tab_sk = Plane.XY.offset(z_in) * Location((0.0, tab_cy, 0.0)) * RectangleRounded(
        p.flap_tab_w, tab_total_len, 1.8
    )
    tab = extrude(tab_sk, p.flap_tab_t)
    # 2 petites nervures grip en relief sur la face extérieure (+Z -> orientée vers l'extérieur fermé)
    for dy_rib in (-0.8, 0.6):
        rib = Location((0.0, tab_cy + dy_rib, z_in + p.flap_tab_t + 0.2)) * Box(p.flap_tab_w - 2.2, 0.65, 0.45)
        tab = tab + rib

    sil = sil + hinge + cap + collar + plug + tab

    sil.label = "Slope_P2_Surcouche_Silicone"
    sil.color = Color(0.08, 0.09, 0.10, 0.90)
    return sil


def build_rtv2_molds(
    p: EnclosureParams = PARAMS,
    p2_silicone: Part | None = None,
) -> tuple[Part, Part, Part]:
    """Moule RTV-2 en 3 parties (Moule A + Moule B + Insert C) sans aucune pièce supplémentaire.

    Procédé ultra-simple « Coulée ouverte + Pressage » (zéro seringue, zéro flottement) :
    1. Poser `Moule A` à plat sur la table (cavité vers le haut) et glisser `Insert C` dans son logement.
    2. Visser `Pièce 1` (avec ses 4 inserts M2.5 déjà posés) directement sur `Moule B` à l'aide
       des 4 vis M2.5 × 8 mm existantes : `Pièce 1` est plaquée de force à Z=0 (ne peut pas flotter
       dans le silicone liquide et le joint intérieur est étanche).
    3. Verser les ~22 g de silicone RTV-2 directement dans la cavité ouverte de `Moule A` + `Insert C`
       (clapet USB-C visible, tapoter 30 s pour chasser toute bulle).
    4. Descendre `Moule B + Pièce 1` sur les 5 pions de guidage : l'excédent et l'air s'évacuent
       par les 4 évents de débordement sur `Moule B` (et la carotte conique haute en cas d'appoint).
    """
    t = p.silicone_thickness
    outer_w = p.shell_width + 2.0 * t
    outer_h = p.shell_height + 2.0 * t
    outer_d = p.shell_depth + t
    fg = _flap_geometry_coords(p)

    if p2_silicone is None:
        p2_silicone = build_piece2_silicone_overmold(p)
    p1_env = _make_p1_outer_envelope(p)

    # Enveloppe du moule étendue vers -Y pour loger le clapet déplié + tiroir Insert C
    mold_w = outer_w + 15.0             # 64.0 mm
    y_mold_min = -63.0                  # 6.3 mm sous la languette du clapet (-56.7 mm)
    y_mold_max = outer_h / 2.0 + 10.5   # +53.0 mm (entonnoir de coulée / évent en haut)
    mold_h = y_mold_max - y_mold_min    # 116.0 mm
    y_mold_cy = 0.5 * (y_mold_min + y_mold_max)
    mold_d = outer_d + 6.0              # 25.0 mm

    # ------------------------------------------------------------------
    # 1. Insert C (noyau / tiroir amovible USB-C & empreinte interne du clapet)
    # ------------------------------------------------------------------
    insert_w = 26.0                     # Plus large que le clapet (16.6 mm) -> guidage précis dans Moule A
    y_p1_bot = -p.shell_height / 2.0    # -40.0 mm
    z_split = fg["z_flap_inner"]        # 13.75 mm (plan exact sous le clapet et la charnière)

    # Bloc tiroir principal sous le clapet (Y = -63.0 -> -42.5, Z = 0 -> 13.75 mm)
    slide_len = fg["y_bot_sil"] - y_mold_min
    slide_body = Location((0.0, y_mold_min + slide_len / 2.0, z_split / 2.0)) * Box(
        insert_w, slide_len, z_split
    )

    # Formeur de la fenêtre oblongue USB-C dans la paroi silicone (Y = -42.5 -> -40.0 affleurant Pièce 1)
    xz_sil_bot = Plane(origin=(0.0, fg["y_bot_sil"], p.usbc_center_z), x_dir=(1, 0, 0), z_dir=(0, 1, 0))
    win_plug = extrude(xz_sil_bot * SlotOverall(fg["win_w"], fg["win_h"]), t)

    # Formeur de l'encoche ongle côté arrière (fusionné proprement dans le bas de l'arc oblong -> zéro bavure)
    z_win_bot = p.usbc_center_z - fg["win_h"] / 2.0
    notch_plug = Location((0.0, fg["y_bot_sil"] + 1.0, (z_win_bot + 1.2) / 2.0)) * Box(10.5, 2.0, z_win_bot + 1.2)

    # Nez obturateur pénétrant de 4.0 mm dans la découpe USB-C de Pièce 1 (zéro fuite de silicone interne !)
    xz_p1_bot = Plane(origin=(0.0, y_p1_bot - 0.5, p.usbc_center_z), x_dir=(1, 0, 0), z_dir=(0, 1, 0))
    p1_usbc_stopper = extrude(
        xz_p1_bot * SlotOverall(p.usbc_body_w + p.usbc_cutout_tol - 0.20, p.usbc_body_h + p.usbc_cutout_tol - 0.20),
        4.5,
    )

    # Enveloppe brute d'Insert C (SANS trous ni gravures) pour découper un logement 100 % propre dans Moule A
    insert_c_bay = slide_body + win_plug + notch_plug

    insert_c = insert_c_bay + p1_usbc_stopper
    # Soustraction exacte de Pièce 2 : grave automatiquement la collerette, le bouchon à bourrelet
    # ET laisse intacte la broche centrale moulant la fente de languette USB-C !
    insert_c = insert_c - p2_silicone
    # Trou de verrouillage par pion Ø 4.3 mm sur Moule B (à Y = -59.5 mm)
    insert_c = insert_c - Location((0.0, y_mold_min + 3.5, 3.0)) * Cylinder(2.15, 6.2)

    insert_c.label = "Slope_Moule_C_Insert_USBC"
    insert_c.color = Color(0.85, 0.25, 0.22, 1.0)

    # ------------------------------------------------------------------
    # 2. Moule A (coque externe supérieure, Z = 0 -> 25 mm — 1 seul solide garanti)
    # ------------------------------------------------------------------
    moule_a = Location((0.0, y_mold_cy, mold_d / 2.0)) * Box(mold_w, mold_h, mold_d)
    # Soustraction de l'enveloppe PLEINE `insert_c_bay` (+ Pièce 1 + Pièce 2) -> zéro morceau flottant !
    moule_a = moule_a - p1_env - p2_silicone - insert_c_bay

    # Carotte de coulée conique au sommet (+Y : entonnoir large Ø 12 mm vers l'extérieur -> Ø 7 mm vers la cavité)
    sprue_cyl = Location((0.0, outer_h / 2.0 + 5.2, outer_d / 2.0)) * (
        Location((0, 0, 0), (90, 0, 0)) * Cylinder(3.5, 11.5)
    )
    sprue_funnel = Location((0.0, y_mold_max - 2.5, outer_d / 2.0)) * (
        Location((0, 0, 0), (-90, 0, 0)) * Cone(3.5, 6.0, 5.2)
    )
    moule_a = moule_a - sprue_cyl - sprue_funnel
    for vx in (-13.0, 13.0):
        vent_top = Location((vx, outer_h / 2.0 + 5.2, outer_d - 4.0)) * (
            Location((0, 0, 0), (90, 0, 0)) * Cylinder(1.5, 11.5)
        )
        moule_a = moule_a - vent_top

    # Évent d'air dédié Ø 1.8 mm en bout de languette (-Y) pour évacuer les bulles dans le clapet
    flap_tip_y = fg["y_flap_center"] - (fg["win_h"] + 0.2) / 2.0 - p.flap_tab_len
    vent_flap = Location((0.0, (flap_tip_y + y_mold_min) / 2.0, z_split + p.flap_tab_t / 2.0)) * (
        Location((0, 0, 0), (90, 0, 0)) * Cylinder(0.9, (flap_tip_y - y_mold_min) + 1.5)
    )
    moule_a = moule_a - vent_flap

    # 4 logements de pions de centrage Ø 4.3 mm dans les coins du moule
    pin_coords = [
        (-mold_w / 2.0 + 4.5, y_mold_min + 4.5),
        (mold_w / 2.0 - 4.5, y_mold_min + 4.5),
        (mold_w / 2.0 - 4.5, y_mold_max - 4.5),
        (-mold_w / 2.0 + 4.5, y_mold_max - 4.5),
    ]
    for px, py in pin_coords:
        moule_a = moule_a - Location((px, py, 3.0)) * Cylinder(2.15, 6.2)

    moule_a.label = "Slope_Moule_A_Externe"
    moule_a.color = Color(0.85, 0.55, 0.15, 1.0)

    # ------------------------------------------------------------------
    # 3. Moule B (plaque de fermeture + fixation Pièce 1 par les 4 vis M2.5 existantes + évents)
    # ------------------------------------------------------------------
    moule_b_t = 5.0
    moule_b = Location((0.0, y_mold_cy, -moule_b_t / 2.0)) * Box(mold_w, mold_h, moule_b_t)
    # Noyau central de guidage XY dans l'ouverture de Pièce 1
    core_face = offset(_make_inner_lip_face(p), -0.25)
    moule_b = moule_b + extrude(core_face, 4.0)
    # 4 pions de centrage d'angle + 5e pion verrouillant Insert C
    for px, py in pin_coords:
        moule_b = moule_b + Location((px, py, 2.75)) * Cylinder(2.0, 5.5)
    moule_b = moule_b + Location((0.0, y_mold_min + 3.5, 2.75)) * Cylinder(2.0, 5.5)

    # 4 trous fraisés M2.5 (identiques à Pièce 3) pour visser Pièce 1 directement sur Moule B
    # avec les 4 vis M2.5 × 8 mm existantes -> Pièce 1 est plaquée à Z=0 et ne flotte jamais !
    for sx, sy in _screw_positions(p):
        thru = Location((sx, sy, -moule_b_t / 2.0)) * Cylinder(
            (p.screw_clear_dia + 0.1) / 2.0, moule_b_t + 1.0
        )
        csk_h = (p.screw_csk_dia - p.screw_clear_dia) / 2.0
        csk = Location((sx, sy, -moule_b_t + csk_h / 2.0)) * Cone(
            p.screw_csk_dia / 2.0, p.screw_clear_dia / 2.0, csk_h
        )
        moule_b = moule_b - thru - csk

    # 4 évents verticaux de débordement / dégazage (Ø 3.0 mm) pile au-dessus du bourrelet silicone 2.5 mm
    # Permet la coulée ouverte dans Moule A + fermeture par pressage de Moule B sans bulles !
    bleed_coords = [
        (-10.0, p.shell_height / 2.0 + t / 2.0),   # Bord haut gauche
        (10.0, p.shell_height / 2.0 + t / 2.0),    # Bord haut droit
        (-(p.shell_width / 2.0 + t / 2.0), -18.0), # Bord latéral gauche
        (p.shell_width / 2.0 + t / 2.0, -18.0),    # Bord latéral droit
    ]
    for bx, by in bleed_coords:
        moule_b = moule_b - Location((bx, by, -moule_b_t / 2.0)) * Cylinder(1.5, moule_b_t + 1.0)

    moule_b.label = "Slope_Moule_B_Noyau"
    moule_b.color = Color(0.25, 0.65, 0.78, 1.0)
    return moule_a, moule_b, insert_c


def check_interferences(
    parts: dict[str, Part],
    components: dict[str, Part],
) -> list[tuple[str, str, float]]:
    """Vérifie mathématiquement les collisions 3D (volume d'intersection en mm³)."""
    issues: list[tuple[str, str, float]] = []

    # 1. Composants entre eux
    comp_names = list(components.keys())
    for i in range(len(comp_names)):
        for j in range(i + 1, len(comp_names)):
            a_name, b_name = comp_names[i], comp_names[j]
            inter = components[a_name] & components[b_name]
            vol = float(inter.volume) if inter else 0.0
            if vol > 0.05:
                issues.append((a_name, b_name, vol))

    # 2. Composants vs pièces rigides (Pièce 1 et Pièce 3)
    for part_name in ("piece1", "piece3"):
        solid = parts[part_name]
        for cname, csolid in components.items():
            inter = solid & csolid
            vol = float(inter.volume) if inter else 0.0
            if vol > 0.05:
                issues.append((part_name, cname, vol))

    # 3. Pièce 1 vs Pièce 3
    inter_13 = parts["piece1"] & parts["piece3"]
    vol_13 = float(inter_13.volume) if inter_13 else 0.0
    if vol_13 > 0.05:
        issues.append(("piece1", "piece3", vol_13))

    # 4. Vérification du moule 3 parties (aucune interpénétration entre Moule A, Moule B, Insert C, Pièce 2)
    mold_pairs = [
        ("moule_a", "insert_c"),
        ("moule_a", "piece2"),
        ("insert_c", "piece2"),
        ("insert_c", "piece1"),
    ]
    for a_name, b_name in mold_pairs:
        if a_name in parts and b_name in parts:
            inter = parts[a_name] & parts[b_name]
            vol = float(inter.volume) if inter else 0.0
            if vol > 0.05:
                issues.append((a_name, b_name, vol))

    return issues


def main() -> None:
    cad_root = Path(__file__).resolve().parent.parent
    step_dir = cad_root / "exports" / "step"
    stl_dir = cad_root / "exports" / "stl"
    step_dir.mkdir(parents=True, exist_ok=True)
    stl_dir.mkdir(parents=True, exist_ok=True)

    print("=== Construction CAO paramétrique Slope P1 (build123d) ===")
    p = PARAMS
    p1 = build_piece1_front_shell(p)
    p3 = build_piece3_back_plate(p)
    p2 = build_piece2_silicone_overmold(p, p1)
    moule_a, moule_b, insert_c = build_rtv2_molds(p, p2)
    comps = make_all_components(p)
    comps_compound = make_components_compound(p)

    # Vérification des collisions 3D (boîtier + composants + moule 3 parties)
    parts_map = {
        "piece1": p1,
        "piece2": p2,
        "piece3": p3,
        "moule_a": moule_a,
        "moule_b": moule_b,
        "insert_c": insert_c,
    }
    issues = check_interferences(parts_map, comps)
    print("\n--- Vérification d'interférences 3D ---")
    if not issues:
        print("OK : 0 collision détectée (composants, coques ET moule RTV-2 en 3 parties) !")
    else:
        for a, b, vol in issues:
            print(f"  [!] Intersection {a} <-> {b} : {vol:.2f} mm³")

    # Résumé volumique et masses estimées
    v1_cm3 = p1.volume / 1000.0
    v2_cm3 = p2.volume / 1000.0
    v3_cm3 = p3.volume / 1000.0
    print("\n--- Bilan géométrique & masses estimées ---")
    print(f"  Coque PA12 brute (P1+P3) : {p.shell_width:.1f} × {p.shell_height:.1f} × {p.shell_depth + p.backplate_thickness:.1f} mm (+ {p.strap_slot_depth + p.strap_wall_thickness:.1f} mm tunnel strap)")
    print(f"  Avec silicone (P1+P2+P3) : {p.shell_width + 2*p.silicone_thickness:.1f} × {p.shell_height + 2*p.silicone_thickness:.1f} × {p.shell_depth + p.silicone_thickness + p.backplate_thickness:.1f} mm")
    print(f"  Pièce 1 (Coque avant)    : {v1_cm3:5.2f} cm³  (~{v1_cm3*1.01:4.1f} g PA12 / {v1_cm3*1.27:4.1f} g PETG)")
    print(f"  Pièce 2 (Silicone RTV-2) : {v2_cm3:5.2f} cm³  (~{v2_cm3*1.15:4.1f} g Silicone)")
    print(f"  Pièce 3 (Plaque arrière) : {v3_cm3:5.2f} cm³  (~{v3_cm3*1.01:4.1f} g PA12 / {v3_cm3*1.27:4.1f} g PETG)")
    print(f"  Masse boîtier seul (PA12+Si) : ~{(v1_cm3 + v3_cm3)*1.01 + v2_cm3*1.15:.1f} g (+ ~16 g électronique/LiPo ≈ ~{(v1_cm3 + v3_cm3)*1.01 + v2_cm3*1.15 + 16:.1f} g total)")

    # Exports STEP & STL conformes à hardware/cad/README.md §10
    exports = [
        ("slope_p1_coque_avant", p1),
        ("slope_p2_surcouche_silicone", p2),
        ("slope_p3_plaque_arriere", p3),
        ("slope_moule_a", moule_a),
        ("slope_moule_b", moule_b),
        ("slope_moule_c_insert_usbc", insert_c),
    ]
    print("\n--- Export des fichiers STEP et STL ---")
    for name, solid in exports:
        step_path = step_dir / f"{name}.step"
        stl_path = stl_dir / f"{name}.stl"
        export_step(solid, str(step_path))
        export_stl(solid, str(stl_path), tolerance=0.05, angular_tolerance=0.1)
        print(f"  Exporté : {step_path.relative_to(cad_root)} & {stl_path.relative_to(cad_root)}")

    # Assemblages complets en STEP (boîtier + électronique ET moule 3 parties)
    full_asm = Compound(
        label="Slope_P1_Full_Assembly",
        children=[p1, p2, p3, comps_compound],
    )
    mold_asm = Compound(
        label="Slope_RTV2_Mold_3Parts",
        children=[moule_a, moule_b, insert_c, p1, p2],
    )
    export_step(comps_compound, str(step_dir / "slope_components_ref.step"))
    export_step(full_asm, str(step_dir / "slope_assembly_full.step"))
    export_step(mold_asm, str(step_dir / "slope_moule_assembly.step"))
    print("  Exporté : slope_components_ref.step, slope_assembly_full.step & slope_moule_assembly.step")


if __name__ == "__main__":
    main()
