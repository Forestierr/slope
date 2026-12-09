"""Modèles CAO 3D de référence des composants électroniques Slope (Phase 1).

Ces volumes représentent fidèlement les encombrements mesurés des composants
(XIAO ESP32-C3, GY-LSM6DS3, BMP390, LiPo 502535, USB-C panneau étanche 2 fils,
LED RGB ronde Ø 10 mm et antenne U.FL) afin de :
1. vérifier mathématiquement l'absence de collision (intersection booléenne = 0) ;
2. exporter un assemblage complet (.step) ouvrable dans FreeCAD / Fusion 360 ;
3. générer des vues en coupe réalistes.
"""

from __future__ import annotations

from build123d import (
    Align,
    Axis,
    Box,
    Color,
    Compound,
    Cylinder,
    Location,
    Part,
    Plane,
    RectangleRounded,
    SlotOverall,
    extrude,
)

from slope_params import PARAMS, EnclosureParams


def _centered_box(w: float, h: float, t: float, cx: float, cy: float, z_min: float) -> Part:
    """Crée un parallélépipède centré en (cx, cy) et posé sur z_min."""
    return Location((cx, cy, z_min + t / 2.0)) * Box(w, h, t)


def make_battery_502535(p: EnclosureParams = PARAMS) -> Part:
    """Batterie LiPo 502535 (5.0 × 25.0 × 35.0 mm) + carte PCM en haut."""
    z_min = p.batt_z_front - p.batt_t
    total_h = p.batt_h + p.batt_pcm_extra_h
    cell_cy = p.batt_center_y - p.batt_pcm_extra_h / 2.0
    pcm_cy = p.batt_center_y + p.batt_h / 2.0

    # Cellule pochette aluminium (coins légèrement arrondis)
    cell_sk = Plane.XY.offset(z_min) * Location((p.batt_center_x, cell_cy, 0)) * RectangleRounded(
        p.batt_w, p.batt_h, 1.5
    )
    cell = extrude(cell_sk, p.batt_t)

    # Bandeau PCM jaune Kapton en tête de batterie
    pcm = _centered_box(p.batt_w - 2.0, p.batt_pcm_extra_h, p.batt_t - 0.8, p.batt_center_x, pcm_cy, z_min + 0.4)
    part = Part() + cell + pcm
    part.label = "LiPo_502535"
    part.color = Color(0.75, 0.78, 0.82, 1.0)
    return part


def make_antenna_ufl(p: EnclosureParams = PARAMS) -> Part:
    """Antenne BLE FPC autocollante U.FL collée en zone haute contre la face interne avant."""
    z_min = p.batt_z_front - p.ant_t
    ant = _centered_box(p.ant_w, p.ant_h, p.ant_t, p.ant_center_x, p.ant_center_y, z_min)
    ant.label = "Antenna_UFL"
    ant.color = Color(0.15, 0.15, 0.15, 1.0)
    return ant


def make_xiao_esp32c3(p: EnclosureParams = PARAMS) -> Part:
    """Seeed Studio XIAO ESP32-C3 (21.0 × 17.5 × 3.5 mm) + volume connecteur U.FL."""
    pcb_t = 1.2
    pcb = _centered_box(p.xiao_w, p.xiao_h, pcb_t, p.xiao_center_x, p.xiao_center_y, p.xiao_z_back)
    # Blindage métallique RF + port USB-C interne côté +Z
    shield = _centered_box(13.5, 12.0, p.xiao_t - pcb_t, p.xiao_center_x + 1.5, p.xiao_center_y, p.xiao_z_back + pcb_t)
    usbc_int = _centered_box(
        7.5, 9.0, 3.2,
        p.xiao_center_x - p.xiao_w / 2.0 + 3.2,
        p.xiao_center_y,
        p.xiao_z_back + pcb_t,
    )
    # Connecteur coaxial U.FL (dégagement Z)
    ufl = Location((p.xiao_center_x + 7.0, p.xiao_center_y + 5.0, p.xiao_z_back + p.xiao_t + 0.9)) * Cylinder(
        1.8, 1.8
    )
    part = Part() + pcb + shield + usbc_int + ufl
    part.label = "XIAO_ESP32C3"
    part.color = Color(0.12, 0.18, 0.25, 1.0)
    return part


def make_imu_gy_lsm6ds3(p: EnclosureParams = PARAMS) -> Part:
    """Module IMU GY-LSM6DS3 violet (13.0 × 18.0 × 2.5 mm) avec 2 trous diagonaux."""
    pcb_t = 1.6
    pcb = _centered_box(p.imu_w, p.imu_h, pcb_t, p.imu_center_x, p.imu_center_y, p.imu_z_back)
    chip = _centered_box(3.5, 3.5, p.imu_t - pcb_t, p.imu_center_x, p.imu_center_y, p.imu_z_back + pcb_t)
    part = Part() + pcb + chip
    # Perçages de fixation diagonaux (Ø 3.0 mm)
    for sx, sy in ((-1, 1), (1, -1)):
        hx = p.imu_center_x + sx * (p.imu_hole_dx / 2.0)
        hy = p.imu_center_y + sy * (p.imu_hole_dy / 2.0)
        hole = Location((hx, hy, p.imu_z_back + pcb_t / 2.0)) * Cylinder(1.5, pcb_t + 0.5)
        part = part - hole
    part.label = "IMU_GY_LSM6DS3"
    part.color = Color(0.45, 0.15, 0.58, 1.0)
    return part


def make_baro_bmp390(p: EnclosureParams = PARAMS) -> Part:
    """Module baromètre BMP390 bleu (12.0 × 22.9 × 2.8 mm) avec capteur métallique."""
    pcb_t = 1.6
    pcb = _centered_box(p.baro_w, p.baro_h, pcb_t, p.baro_center_x, p.baro_center_y, p.baro_z_back)
    sensor_can = _centered_box(
        3.0, 3.0, p.baro_t - pcb_t,
        p.baro_center_x - 0.5,
        p.baro_center_y + 2.0,
        p.baro_z_back + pcb_t,
    )
    part = Part() + pcb + sensor_can
    for sx, sy in ((-1, 1), (1, -1)):
        hx = p.baro_center_x + sx * (p.baro_hole_dx / 2.0)
        hy = p.baro_center_y + sy * (p.baro_hole_dy / 2.0)
        hole = Location((hx, hy, p.baro_z_back + pcb_t / 2.0)) * Cylinder(1.5, pcb_t + 0.5)
        part = part - hole
    part.label = "Baro_BMP390"
    part.color = Color(0.10, 0.35, 0.72, 1.0)
    return part


def make_led_rgb_round(p: EnclosureParams = PARAMS) -> Part:
    """Module LED RGB ronde Xnbada (Ø 10.0 × 3.2 mm), face lumineuse tournée vers -Z (évent ePTFE)."""
    pcb_t = 1.6
    dome_t = p.led_thickness - pcb_t
    # La face lumineuse est à Z = led_air_gap_z, orientée vers l'évent arrière (Z = 0)
    dome = Location((p.vent_x, p.vent_y, p.led_air_gap_z + dome_t / 2.0)) * Box(5.0, 5.0, dome_t)
    pcb = Location((p.vent_x, p.vent_y, p.led_air_gap_z + dome_t + pcb_t / 2.0)) * Cylinder(
        p.led_dia / 2.0, pcb_t
    )
    part = Part() + pcb + dome
    part.label = "LED_RGB_Round"
    part.color = Color(0.15, 0.85, 0.35, 1.0)
    return part


def make_usbc_panel_mount(p: EnclosureParams = PARAMS) -> Part:
    """Connecteur USB-C panneau étanche 2 fils (plan image 1), monté en paroi inférieure (-Y).

    - Collerette extérieure : 15.80 × 9.30 × 2.00 mm (à l'extérieur de la coque PA12, Y < -H/2)
    - Corps encastré : 12.20 × 5.50 × 9.00 mm (pénétrant vers +Y dans la coque)
    - Ergots de maintien latéraux : 15.60 mm hors-tout × 3.15 mm
    """
    y_wall = -p.shell_height / 2.0

    # Plan XZ positionné sur la face extérieure de la paroi inférieure (normal = +Y)
    xz_outer = Plane(origin=(0.0, y_wall, p.usbc_center_z), x_dir=(1, 0, 0), z_dir=(0, 1, 0))

    # Collerette frontale vers -Y (extérieur, épaisseur 2.0 mm)
    flange = extrude(xz_outer * SlotOverall(p.usbc_flange_w, p.usbc_flange_h), -p.usbc_flange_t)

    # Corps arrière pénétrant vers +Y (profondeur 9.0 mm)
    body = extrude(xz_outer * SlotOverall(p.usbc_body_w, p.usbc_body_h), p.usbc_body_depth)

    # Ergots de clipsage latéraux situés derrière la paroi de 2.0 mm (verrouillage par clipsage)
    tab_len = p.usbc_body_depth - 2.6
    tabs = Location((0.0, y_wall + 2.1 + tab_len / 2.0, p.usbc_center_z)) * Box(
        p.usbc_tab_span_w, tab_len, p.usbc_tab_w
    )

    # 2 départs de fils de charge (longueur schématique 3.5 mm pour contrôler le dégagement)
    wires = Part()
    for dx in (-2.0, 2.0):
        w = Location((dx, y_wall + p.usbc_body_depth + 1.75, p.usbc_center_z)) * (
            Location((0, 0, 0), (90, 0, 0)) * Cylinder(0.9, 3.5)
        )
        wires = wires + w

    part = Part() + flange + body + tabs + wires
    part.label = "USBC_Panel_Waterproof"
    part.color = Color(0.18, 0.18, 0.20, 1.0)
    return part


def make_all_components(p: EnclosureParams = PARAMS) -> dict[str, Part]:
    """Construit et retourne le dictionnaire de tous les composants positionnés."""
    return {
        "battery": make_battery_502535(p),
        "antenna": make_antenna_ufl(p),
        "xiao": make_xiao_esp32c3(p),
        "imu": make_imu_gy_lsm6ds3(p),
        "baro": make_baro_bmp390(p),
        "led": make_led_rgb_round(p),
        "usbc": make_usbc_panel_mount(p),
    }


def make_components_compound(p: EnclosureParams = PARAMS) -> Compound:
    """Assemble tous les composants dans un Compound CAO unique."""
    comps = make_all_components(p)
    return Compound(label="Slope_Electronics_P1", children=list(comps.values()))
