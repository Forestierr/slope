"""Générateur du schéma de câblage électrique Slope Phase 1 (Seeed XIAO ESP32-C3).

Produit deux sorties strictement identiques à partir du même rendu vectoriel :
- `hardware/pcb/slope_p1_esp32c3_wiring.svg` (vectoriel haute précision)
- `hardware/pcb/slope_p1_esp32c3_wiring.png` (220 DPI pour aperçu immédiat)

Synchronisé avec les broches réelles du firmware :
- `firmware/include/hal_imu.h`   : I2C Fast Mode 400 kHz (D4=GPIO6 SDA, D5=GPIO7 SCL), 0x6A/0x6B
- `firmware/include/hal_power.h` : INT1 Wake-on-Motion sur D1 (GPIO3, broche RTC)
- `firmware/src/main.cpp`        : SLOPE_PIN_VBAT optionnel sur D0 (GPIO2, pont 200k/200k)
"""

from __future__ import annotations

from pathlib import Path
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.patches import Circle, FancyBboxPatch


# Palette COROS / Slope Dark Telemetry (contraste élevé, lisible impression & écran)
BG_DARK = "#0D111A"
CARD_BG = "#141B26"
BORDER_SUBTLE = "#2B394F"
TEXT_MAIN = "#F1F5F9"
TEXT_MUTED = "#94A3B8"
SLOPE_RED = "#E62E2D"

# Couleurs de fils normalisées (AWG 30 gaine silicone — cf. hardware/cad/README.md)
C_5V = "#F97316"       # Orange     : 5V VBUS (charge USB-C -> XIAO)
C_BAT = "#F43F5E"      # Rose-rouge : BAT+ (LiPo 3.7V)
C_3V3 = "#EF4444"      # Rouge      : 3V3 régulé capteurs
C_GND = "#94A3B8"      # Gris clair (représentant fil Noir AWG 30 sur fond sombre)
C_SDA = "#38BDF8"      # Bleu       : I2C SDA (D4 / GPIO6)
C_SCL = "#FACC15"      # Jaune      : I2C SCL (D5 / GPIO7)
C_INT = "#C084FC"      # Violet     : INT1 Wake-on-Motion (D1 / GPIO3)
C_LED = "#22C55E"      # Vert       : LED RGB DIN (D2 / GPIO4)
C_ADC = "#2DD4BF"      # Cyan       : VBAT ADC (D0 / GPIO2)


def _box(ax, x, y, w, h, fc=CARD_BG, ec=BORDER_SUBTLE, lw=1.4, r=10.0, zorder=2):
    patch = FancyBboxPatch(
        (x, y), w, h,
        boxstyle=f"round,pad=0,rounding_size={r}",
        facecolor=fc, edgecolor=ec, linewidth=lw, zorder=zorder,
    )
    ax.add_patch(patch)
    return patch


def _wire(ax, pts: list[tuple[float, float]], color: str, lw: float = 2.4, ls: str = "-", zorder: int = 4):
    xs = [p[0] for p in pts]
    ys = [p[1] for p in pts]
    ax.plot(xs, ys, color=color, linewidth=lw, linestyle=ls, solid_capstyle="round", solid_joinstyle="round", zorder=zorder)


def _dot(ax, x: float, y: float, color: str, r: float = 4.2, zorder: int = 6):
    ax.add_patch(Circle((x, y), r, facecolor=color, edgecolor=BG_DARK, linewidth=1.0, zorder=zorder))


def _pill_label(ax, x: float, y: float, text: str, color: str, fontsize: float = 7.0, ha: str = "center"):
    ax.text(
        x, y, text,
        color=color, fontsize=fontsize, fontweight="bold", ha=ha, va="center", zorder=9,
        bbox=dict(boxstyle="round,pad=0.22", facecolor=BG_DARK, edgecolor="none", alpha=0.92),
    )


def _pin(ax, x: float, y: float, label: str, side: str, color: str = "#CBD5E1", sub: str = ""):
    """Dessine une pastille de broche et son étiquette proprement alignée."""
    ax.add_patch(Circle((x, y), 4.8, facecolor=color, edgecolor=BG_DARK, linewidth=1.2, zorder=7))
    if side == "left":
        ax.text(x + 11, y, label, color=TEXT_MAIN, fontsize=8.2, fontweight="bold", va="center", ha="left", zorder=8)
        if sub:
            ax.text(x + 48, y, sub, color=TEXT_MUTED, fontsize=6.7, va="center", ha="left", zorder=8)
    else:
        ax.text(x - 11, y, label, color=TEXT_MAIN, fontsize=8.2, fontweight="bold", va="center", ha="right", zorder=8)
        if sub:
            ax.text(x - 52, y, sub, color=TEXT_MUTED, fontsize=6.7, va="center", ha="right", zorder=8)


def _resistor_h(ax, cx: float, cy: float, label: str, val: str, color: str = "#E2E8F0"):
    w, h = 36, 14
    _box(ax, cx - w / 2, cy - h / 2, w, h, fc="#1E293B", ec=color, lw=1.4, r=3.0, zorder=6)
    _pill_label(ax, cx, cy + 16, f"{label} {val}", color, fontsize=7.0)


def _resistor_v(ax, cx: float, cy: float, label: str, val: str, color: str = "#E2E8F0", text_side: str = "left"):
    w, h = 14, 30
    _box(ax, cx - w / 2, cy - h / 2, w, h, fc="#1E293B", ec=color, lw=1.4, r=3.0, zorder=6)
    if text_side == "right":
        ax.text(cx + 12, cy, f"{label} {val}", color=color, fontsize=6.9, fontweight="bold", ha="left", va="center", zorder=8)
    else:
        ax.text(cx - 12, cy, f"{label} {val}", color=color, fontsize=6.9, fontweight="bold", ha="right", va="center", zorder=8)


def build_wiring_diagram(out_svg: Path, out_png: Path) -> None:
    fig = plt.figure(figsize=(16.5, 10.2), dpi=220, facecolor=BG_DARK)
    ax = fig.add_axes([0.0, 0.0, 1.0, 1.0], facecolor=BG_DARK)
    ax.set_xlim(0, 1650)
    ax.set_ylim(0, 1020)
    ax.set_aspect("equal")
    ax.axis("off")

    # Grille technique discrète en arrière-plan
    for gx in range(50, 1650, 50):
        ax.plot([gx, gx], [60, 930], color="#141C28", lw=0.5, zorder=0)
    for gy in range(80, 940, 50):
        ax.plot([30, 1620], [gy, gy], color="#141C28", lw=0.5, zorder=0)

    # =========================================================================
    # 1. EN-TÊTE (Header Slope)
    # =========================================================================
    _box(ax, 30, 935, 1590, 62, fc="#111827", ec="#243247", lw=1.4, r=10.0)
    sx, sy = 56, 954
    ax.plot([sx, sx + 10, sx + 18, sx + 26], [sy, sy + 20, sy + 7, sy + 20],
            color=SLOPE_RED, lw=4.0, solid_capstyle="round", solid_joinstyle="round", zorder=5)
    ax.text(102, 974, "SLOPE P1 — SCHÉMA DE CÂBLAGE ÉLECTRIQUE (SEEED XIAO ESP32-C3)",
            color=TEXT_MAIN, fontsize=13.4, fontweight="bold", va="center")
    ax.text(102, 951, "Bus I²C 400 kHz · GY-LSM6DS3 @ 416 Hz FIFO + INT1 Wake-on-Motion · BMP390 · LED RGB WS2812B · LiPo 502535 · USB-C Étanche (OTA)",
            color=TEXT_MUTED, fontsize=8.5, va="center")
    ax.text(1600, 966, "REV P1.0 · FW v0.3.0", color="#38BDF8", fontsize=9.0, fontweight="bold", ha="right", va="center")

    # =========================================================================
    # 2. U1 — SEEED STUDIO XIAO ESP32-C3 (CENTRE)
    # =========================================================================
    ux, uy, uw, uh = 655, 345, 355, 440
    _box(ax, ux, uy, uw, uh, fc="#111926", ec="#38BDF8", lw=2.0, r=14.0, zorder=3)
    _box(ax, ux + 14, uy + uh - 54, uw - 28, 40, fc="#17253B", ec="#1E3A5F", lw=1.0, r=8.0, zorder=4)
    ax.text(ux + uw / 2, uy + uh - 28, "U1 · Seeed XIAO ESP32-C3", color=TEXT_MAIN, fontsize=10.8, fontweight="bold", ha="center", va="center", zorder=5)
    ax.text(ux + uw / 2, uy + uh - 44, "MCU BLE 5.0 · Chargeur LiPo intégré · 3,3 V", color="#7DD3FC", fontsize=7.4, ha="center", va="center", zorder=5)

    # Blindage RF interne compact au centre (totalement dégagé des étiquettes broches)
    _box(ax, ux + 135, uy + 146, 86, 150, fc="#1E293B", ec="#475569", lw=1.1, r=6.0, zorder=4)
    ax.text(ux + 178, uy + 240, "ESP32-C3\nRISC-V\nBLE 5.0", color="#94A3B8", fontsize=8.0, fontweight="bold", ha="center", va="center", zorder=5)
    ax.text(ux + 178, uy + 174, "USB-C int.\n(1er flash,\npuis OTA)", color="#64748B", fontsize=6.4, ha="center", va="center", zorder=5)

    # Connecteur U.FL en haut du XIAO
    _box(ax, ux + 140, uy + uh - 4, 76, 18, fc="#334155", ec="#94A3B8", lw=1.1, r=4.0, zorder=5)
    ax.text(ux + 178, uy + uh + 5, "U.FL RF", color=TEXT_MAIN, fontsize=7.2, fontweight="bold", ha="center", va="center", zorder=6)

    # Broches GAUCHE du XIAO (D0..D6)
    y_pins = [710, 660, 610, 560, 510, 460, 410]
    left_defs = [
        ("D0", "GPIO2 · ADC", C_ADC),
        ("D1", "GPIO3 · RTC", C_INT),
        ("D2", "GPIO4", C_LED),
        ("D3", "GPIO5 (libre)", "#475569"),
        ("D4", "GPIO6 · SDA", C_SDA),
        ("D5", "GPIO7 · SCL", C_SCL),
        ("D6", "GPIO21 (TX)", "#475569"),
    ]
    left_xy = {}
    for (name, sub, col), yp in zip(left_defs, y_pins):
        _pin(ax, ux, yp, name, "left", col, sub)
        left_xy[name] = (ux, yp)

    # Broches DROITE du XIAO (5V, GND, 3V3, D10..D7)
    right_defs = [
        ("5V", "VBUS IN", C_5V),
        ("GND", "Masse", C_GND),
        ("3V3", "Reg 3.3V", C_3V3),
        ("D10", "GPIO10", "#475569"),
        ("D9", "GPIO9 BOOT", "#475569"),
        ("D8", "GPIO8", "#475569"),
        ("D7", "GPIO20 RX", "#475569"),
    ]
    right_xy = {}
    for (name, sub, col), yp in zip(right_defs, y_pins):
        _pin(ax, ux + uw, yp, name, "right", col, sub)
        right_xy[name] = (ux + uw, yp)

    # Pads arrière BAT+ / BAT- en bas du XIAO
    _box(ax, ux + 62, uy + 10, 230, 38, fc="#1F1522", ec="#881337", lw=1.0, r=6.0, zorder=4)
    ax.text(ux + 177, uy + 38, "PADS ARRIÈRE (SOUS PCB XIAO)", color="#FDA4AF", fontsize=6.7, fontweight="bold", ha="center", va="center", zorder=5)
    bat_p_xy = (ux + 122, uy)
    bat_m_xy = (ux + 232, uy)
    ax.add_patch(Circle(bat_p_xy, 5.2, facecolor=C_BAT, edgecolor=BG_DARK, lw=1.2, zorder=7))
    ax.add_patch(Circle(bat_m_xy, 5.2, facecolor=C_GND, edgecolor=BG_DARK, lw=1.2, zorder=7))
    ax.text(bat_p_xy[0], uy + 18, "BAT+", color="#FDA4AF", fontsize=8.0, fontweight="bold", ha="center", va="center", zorder=6)
    ax.text(bat_m_xy[0], uy + 18, "BAT−", color="#CBD5E1", fontsize=8.0, fontweight="bold", ha="center", va="center", zorder=6)

    # =========================================================================
    # 3. ANT1 — ANTENNE U.FL (AU-DESSUS DU XIAO)
    # =========================================================================
    _box(ax, 692, 835, 282, 68, fc=CARD_BG, ec="#64748B", lw=1.5, r=10.0, zorder=3)
    ax.text(833, 882, "ANT1 · Antenne BLE FPC 2,4 GHz", color=TEXT_MAIN, fontsize=9.4, fontweight="bold", ha="center", va="center", zorder=5)
    ax.text(833, 862, "Câble coaxial U.FL clipsé sur XIAO", color=TEXT_MUTED, fontsize=7.5, ha="center", va="center", zorder=5)
    ax.text(833, 847, "Collée en zone haute · Boîtier SANS fibre de carbone", color="#FDE047", fontsize=7.1, ha="center", va="center", zorder=5)
    _wire(ax, [(833, uy + uh + 14), (833, 835)], "#CBD5E1", lw=3.0)

    # =========================================================================
    # 4. BT1 — BATTERIE LIPO 502535 + SW1 (SOUS LE XIAO)
    # =========================================================================
    bx, by, bw, bh = 655, 114, 355, 116
    _box(ax, bx, by, bw, bh, fc="#1D1622", ec=C_BAT, lw=1.6, r=10.0, zorder=3)
    ax.text(bx + bw / 2, by + bh - 20, "BT1 · Batterie LiPo 1S 502535 (3,7 V)", color=TEXT_MAIN, fontsize=9.6, fontweight="bold", ha="center", va="center", zorder=5)
    ax.text(bx + bw / 2, by + bh - 39, "400–500 mAh · PCM de protection intégré obligatoire", color="#FDA4AF", fontsize=7.4, ha="center", va="center", zorder=5)
    ax.text(bx + bw / 2, by + 31, "PR-06 : Recharge STRICTEMENT entre 0 °C et +45 °C", color="#FDE047", fontsize=7.3, fontweight="bold", ha="center", va="center", zorder=5)
    ax.text(bx + bw / 2, by + 16, "(au chaud uniquement — jamais sur neige ou au froid)", color="#CBD5E1", fontsize=6.8, ha="center", va="center", zorder=5)

    bt_p_xy = (bat_p_xy[0], by + bh)
    bt_m_xy = (bat_m_xy[0], by + bh)
    ax.add_patch(Circle(bt_p_xy, 5.0, facecolor=C_BAT, edgecolor=BG_DARK, lw=1.2, zorder=7))
    ax.add_patch(Circle(bt_m_xy, 5.0, facecolor=C_GND, edgecolor=BG_DARK, lw=1.2, zorder=7))
    ax.text(bt_p_xy[0], by + bh - 58, "+ (Rouge)", color="#FDA4AF", fontsize=7.5, fontweight="bold", ha="center")
    ax.text(bt_m_xy[0], by + bh - 58, "− (Noir)", color="#CBD5E1", fontsize=7.5, fontweight="bold", ha="center")

    # Interrupteur optionnel SW1 sur la ligne BAT+ (entre BT1+ et XIAO BAT+)
    sw_y = 284
    _wire(ax, [bt_p_xy, (bt_p_xy[0], sw_y - 16)], C_BAT, lw=2.8)
    _wire(ax, [(bat_p_xy[0], sw_y + 16), bat_p_xy], C_BAT, lw=2.8)
    _box(ax, bat_p_xy[0] - 44, sw_y - 16, 88, 32, fc="#2B1628", ec=C_BAT, lw=1.4, r=6.0, zorder=6)
    ax.text(bat_p_xy[0], sw_y + 4, "SW1 (opt.)", color=TEXT_MAIN, fontsize=7.4, fontweight="bold", ha="center", va="center", zorder=7)
    ax.text(bat_p_xy[0], sw_y - 8, "SS-12D00G3", color="#FDA4AF", fontsize=6.4, ha="center", va="center", zorder=7)

    # Ligne BAT- directe
    _wire(ax, [bt_m_xy, bat_m_xy], C_GND, lw=2.8)

    # =========================================================================
    # 5. COLONNE GAUCHE — CAPTEURS, LED & PONT VBAT
    # =========================================================================
    lx, lw_card = 34, 368

    # --- 5A. Pont diviseur VBAT optionnel (Haut-Gauche) ---
    vx, vy, vw, vh = lx, 755, lw_card, 148
    _box(ax, vx, vy, vw, vh, fc=CARD_BG, ec=C_ADC, lw=1.4, r=10.0, zorder=3)
    ax.text(vx + 14, vy + vh - 19, "MESURE BATTERIE (Opt. · -DSLOPE_PIN_VBAT=D0)", color=C_ADC, fontsize=7.7, fontweight="bold", va="center")
    ax.text(vx + 14, vy + 16, "Pont ÷2 (fuite ≈ 10 µA) · Lecture ADC exacte dans main.cpp", color=TEXT_MUTED, fontsize=6.9, va="center")

    rx_div = vx + 190
    y_div_top = vy + 114
    y_div_mid = vy + 74
    y_div_bot = vy + 36
    _wire(ax, [(rx_div, y_div_top), (rx_div, y_div_mid + 23)], C_BAT, lw=2.2)
    _resistor_v(ax, rx_div, y_div_mid + 20, "R1", "200 kΩ", C_BAT, text_side="left")
    _wire(ax, [(rx_div, y_div_mid + 5), (rx_div, y_div_mid - 5)], C_ADC, lw=2.2)
    _resistor_v(ax, rx_div, y_div_bot + 16, "R2", "200 kΩ", C_GND, text_side="left")
    _wire(ax, [(rx_div, y_div_bot + 1), (rx_div, y_div_bot)], C_GND, lw=2.2)
    # C1 optionnel en parallèle de R2
    cx_cap = rx_div + 72
    _wire(ax, [(rx_div, y_div_mid), (cx_cap, y_div_mid), (cx_cap, y_div_bot + 21)], C_ADC, lw=1.6, ls="--")
    ax.plot([cx_cap - 10, cx_cap + 10], [y_div_bot + 21, y_div_bot + 21], color=C_ADC, lw=2.0, zorder=6)
    ax.plot([cx_cap - 10, cx_cap + 10], [y_div_bot + 14, y_div_bot + 14], color=C_ADC, lw=2.0, zorder=6)
    _wire(ax, [(cx_cap, y_div_bot + 14), (cx_cap, y_div_bot), (rx_div, y_div_bot)], C_GND, lw=1.6, ls="--")
    ax.text(cx_cap + 14, y_div_bot + 18, "C1 100 nF\n(opt.)", color=TEXT_MUTED, fontsize=6.5, va="center")
    # Étiquettes BAT+ et GND bien à l'intérieur du cadre
    ax.text(rx_div - 16, y_div_top, "BAT+ (après SW1)", color="#FDA4AF", fontsize=7.0, fontweight="bold", ha="right", va="center")
    ax.text(rx_div - 16, y_div_bot, "GND", color="#CBD5E1", fontsize=7.0, fontweight="bold", ha="right", va="center")
    _dot(ax, rx_div, y_div_mid, C_ADC)
    # Sortie point milieu vers D0 (GPIO2)
    _wire(ax, [(rx_div, y_div_mid), (vx + vw, y_div_mid), (452, y_div_mid), (452, 710), left_xy["D0"]], C_ADC, lw=2.3, ls="--")
    _dot(ax, vx + vw, y_div_mid, C_ADC)

    # --- 5B. LED1 — LED RGB Ronde Xnbada WS2812B (Milieu-Haut Gauche) ---
    ledx, ledy, ledw, ledh = lx, 575, lw_card, 145
    _box(ax, ledx, ledy, ledw, ledh, fc="#112219", ec=C_LED, lw=1.5, r=10.0, zorder=3)
    ax.text(ledx + 14, ledy + ledh - 19, "LED1 · LED RGB Ronde (WS2812B · Ø 10 mm)", color="#86EFAC", fontsize=8.2, fontweight="bold", va="center")
    ax.text(ledx + 14, ledy + ledh - 36, "Montée à l'arrière devant l'évent ePTFE (diffuseur translucide)", color=TEXT_MUTED, fontsize=6.9, va="center")
    ax.text(ledx + 14, ledy + 22, "Astuce : VCC sur BAT+ (3,6–4,2 V) → logique 3,3 V OK", color="#BBF7D0", fontsize=6.8, va="center")
    ax.text(ledx + 14, ledy + 9, "(0,7×4,2 V = 2,94 V < 3,3 V) ; coupée par SW1 hors session", color=TEXT_MUTED, fontsize=6.5, va="center")

    led_din = (ledx + ledw, ledy + 84)
    led_vcc = (ledx + ledw, ledy + 58)
    led_gnd = (ledx + ledw, ledy + 36)
    _pin(ax, led_din[0], led_din[1], "DIN", "right", C_LED)
    _pin(ax, led_vcc[0], led_vcc[1], "VCC (BAT+)", "right", C_BAT)
    _pin(ax, led_gnd[0], led_gnd[1], "GND", "right", C_GND)

    # R3 = 330 Ohm sur DIN vers D2 (GPIO4)
    _wire(ax, [led_din, (486, led_din[1]), (486, 610), left_xy["D2"]], C_LED, lw=2.3)
    _resistor_h(ax, 542, 610, "R3", "330 Ω", C_LED)

    # --- 5C. U2 — IMU GY-LSM6DS3 (Milieu-Bas Gauche) ---
    imux, imuy, imuw, imuh = lx, 330, lw_card, 212
    _box(ax, imux, imuy, imuw, imuh, fc="#1D132B", ec="#A855F7", lw=1.6, r=10.0, zorder=3)
    ax.text(imux + 14, imuy + imuh - 19, "U2 · IMU GY-LSM6DS3 (PCB Violet · 13×18 mm)", color="#E9D5FF", fontsize=8.3, fontweight="bold", va="center")
    ax.text(imux + 14, imuy + imuh - 36, "I²C 400 kHz · Addr 0x6A · FIFO 416 Hz (±16g, ±2000°/s)", color=TEXT_MUTED, fontsize=7.0, va="center")
    ax.text(imux + 14, imuy + 16, "Plaqué < 0,5° sur Pièce 3 · CS→3V3 (I²C) · SA0→GND (0x6A)", color="#D8B4FE", fontsize=6.8, va="center")

    imu_int1 = (imux + imuw, imuy + 148)
    imu_sda = (imux + imuw, imuy + 118)
    imu_scl = (imux + imuw, imuy + 88)
    imu_vcc = (imux + imuw, imuy + 58)
    imu_gnd = (imux + imuw, imuy + 34)
    _pin(ax, imu_int1[0], imu_int1[1], "INT1 (WoM)", "right", C_INT)
    _pin(ax, imu_sda[0], imu_sda[1], "SDA", "right", C_SDA)
    _pin(ax, imu_scl[0], imu_scl[1], "SCL", "right", C_SCL)
    _pin(ax, imu_vcc[0], imu_vcc[1], "VCC + CS", "right", C_3V3)
    _pin(ax, imu_gnd[0], imu_gnd[1], "GND + SA0", "right", C_GND)

    # INT1 -> D1 (GPIO3)
    _wire(ax, [imu_int1, (430, imu_int1[1]), (430, 660), left_xy["D1"]], C_INT, lw=2.5)
    _pill_label(ax, 542, 675, "INT1 Wake-on-Motion (requis Deep Sleep)", "#D8B4FE", fontsize=6.9)

    # --- 5D. U3 — Baromètre BMP390 (Bas-Gauche) ---
    barox, baroy, barow, baroh = lx, 114, lw_card, 182
    _box(ax, barox, baroy, barow, baroh, fc="#111C31", ec="#3B82F6", lw=1.6, r=10.0, zorder=3)
    ax.text(barox + 14, baroy + baroh - 19, "U3 · Baromètre BMP390 (Bleu · 22,9×12 mm)", color="#BFDBFE", fontsize=8.2, fontweight="bold", va="center")
    ax.text(barox + 14, baroy + baroh - 36, "I²C 400 kHz partagé · Addr 0x77 · Dénivelé & auto-pause", color=TEXT_MUTED, fontsize=7.0, va="center")
    ax.text(barox + 14, baroy + 15, "Orifice métal face évent ePTFE · Masquer au Kapton avant vernis !", color="#93C5FD", fontsize=6.6, va="center")

    baro_sda = (barox + barow, baroy + 118)
    baro_scl = (barox + barow, baroy + 88)
    baro_vcc = (barox + barow, baroy + 58)
    baro_gnd = (barox + barow, baroy + 34)
    _pin(ax, baro_sda[0], baro_sda[1], "SDA", "right", C_SDA)
    _pin(ax, baro_scl[0], baro_scl[1], "SCL", "right", C_SCL)
    _pin(ax, baro_vcc[0], baro_vcc[1], "VCC + CS + SDO", "right", C_3V3)
    _pin(ax, baro_gnd[0], baro_gnd[1], "GND", "right", C_GND)

    # =========================================================================
    # 6. BUS COMMUNS (I2C SDA/SCL, RAIL 3V3, RAIL BAT+, RAIL GND)
    # =========================================================================
    # Bus I2C SDA (Bleu) — X = 512
    x_sda = 512
    _wire(ax, [imu_sda, (x_sda, imu_sda[1]), (x_sda, 510), left_xy["D4"]], C_SDA, lw=2.5)
    _wire(ax, [baro_sda, (x_sda, baro_sda[1]), (x_sda, imu_sda[1])], C_SDA, lw=2.5)
    _dot(ax, x_sda, imu_sda[1], C_SDA)
    _pill_label(ax, 582, 524, "Bus I²C SDA (Bleu)", C_SDA, fontsize=7.0)

    # Bus I2C SCL (Jaune) — X = 534
    x_scl = 534
    _wire(ax, [imu_scl, (x_scl, imu_scl[1]), (x_scl, 460), left_xy["D5"]], C_SCL, lw=2.5)
    _wire(ax, [baro_scl, (x_scl, baro_scl[1]), (x_scl, imu_scl[1])], C_SCL, lw=2.5)
    _dot(ax, x_scl, imu_scl[1], C_SCL)
    _pill_label(ax, 582, 474, "Bus I²C SCL (Jaune)", C_SCL, fontsize=7.0)

    # Rail 3V3 (Rouge) — part de XIAO 3V3 (droite), passe sous XIAO à Y=324, remonte sur X=562 vers IMU + BMP390
    x_3v3 = 562
    y_3v3_bus = 324
    _wire(ax, [right_xy["3V3"], (1060, right_xy["3V3"][1]), (1060, y_3v3_bus), (x_3v3, y_3v3_bus), (x_3v3, imu_vcc[1]), imu_vcc], C_3V3, lw=2.6)
    _wire(ax, [(x_3v3, y_3v3_bus), (x_3v3, baro_vcc[1]), baro_vcc], C_3V3, lw=2.6)
    _dot(ax, x_3v3, y_3v3_bus, C_3V3)
    _pill_label(ax, 1035, 628, "3,3 V", C_3V3, fontsize=7.2)

    # Rail GND (Gris clair = fil Noir AWG 30) — part de XIAO GND, passe à Y=306, remonte sur X=586 vers BMP390 + IMU + LED
    x_gnd = 586
    y_gnd_bus = 306
    _wire(ax, [right_xy["GND"], (1084, right_xy["GND"][1]), (1084, y_gnd_bus), (x_gnd, y_gnd_bus), (x_gnd, led_gnd[1]), led_gnd], C_GND, lw=2.4)
    _wire(ax, [(x_gnd, imu_gnd[1]), imu_gnd], C_GND, lw=2.4)
    _wire(ax, [(x_gnd, y_gnd_bus), (x_gnd, baro_gnd[1]), baro_gnd], C_GND, lw=2.4)
    _dot(ax, x_gnd, y_gnd_bus, C_GND)
    _dot(ax, x_gnd, imu_gnd[1], C_GND)

    # Rail BAT+ (après SW1) vers LED VCC et Pont diviseur R1 — remonte proprement à X = 468
    x_bat_dist = 468
    _wire(ax, [(bat_p_xy[0], 315), (620, 315), (620, 633), (x_bat_dist, 633), (x_bat_dist, led_vcc[1]), led_vcc], C_BAT, lw=2.1, ls="--")
    _dot(ax, bat_p_xy[0], 315, C_BAT)
    _wire(ax, [(x_bat_dist, 633), (x_bat_dist, y_div_top), (rx_div, y_div_top)], C_BAT, lw=1.9, ls="--")
    _dot(ax, x_bat_dist, 633, C_BAT)

    # =========================================================================
    # 7. COLONNE DROITE — USB-C PANNEAU + LÉGENDE FILS + CHECKLIST SÉCURITÉ
    # =========================================================================
    rx, rw_card = 1142, 478

    # --- 7A. J1 — Connecteur USB-C panneau étanche 2 fils (Haut-Droite) ---
    jx, jy, jw, jh = rx, 660, rw_card, 240
    _box(ax, jx, jy, jw, jh, fc="#23160E", ec=C_5V, lw=1.6, r=10.0, zorder=3)
    ax.text(jx + 16, jy + jh - 22, "J1 · Connecteur USB-C Panneau Étanche (2 fils)", color="#FDBA74", fontsize=9.1, fontweight="bold", va="center")
    ax.text(jx + 16, jy + jh - 41, "Charge uniquement (5 V → chargeur LiPo interne du XIAO) · Firmware en OTA", color=TEXT_MUTED, fontsize=7.1, va="center")

    j_vbus = (jx, jy + 142)
    j_gnd = (jx, jy + 102)
    _pin(ax, j_vbus[0], j_vbus[1], "VBUS (+5 V · fil Rouge)", "left", C_5V)
    _pin(ax, j_gnd[0], j_gnd[1], "GND (fil Noir)", "left", C_GND)

    _wire(ax, [right_xy["5V"], (1108, right_xy["5V"][1]), (1108, j_vbus[1]), j_vbus], C_5V, lw=2.8)
    _wire(ax, [(1084, right_xy["GND"][1]), (1108, right_xy["GND"][1]), (1108, j_gnd[1]), j_gnd], C_GND, lw=2.6)
    _dot(ax, 1084, right_xy["GND"][1], C_GND)

    _box(ax, jx + 14, jy + 14, jw - 28, 70, fc="#18110B", ec="#9A3412", lw=1.0, r=6.0, zorder=4)
    ax.text(jx + 24, jy + 66, "• Câble USB-A → USB-C recommandé (2 fils sans résistances CC 5,1 kΩ).", color="#FED7AA", fontsize=6.9, va="center", zorder=5)
    ax.text(jx + 24, jy + 48, "• Ne JAMAIS brancher J1 et l'USB-C interne du XIAO en même temps.", color="#FCA5A5", fontsize=6.9, fontweight="bold", va="center", zorder=5)
    ax.text(jx + 24, jy + 30, "• Orienté vers le bas (PR-03) + bouchon silicone oblong fermé sur neige.", color="#CBD5E1", fontsize=6.9, va="center", zorder=5)

    # --- 7B. Légende Code Couleur AWG 30 (Milieu-Droite) ---
    lgx, lgy, lgw, lgh = rx, 395, rw_card, 234
    _box(ax, lgx, lgy, lgw, lgh, fc=CARD_BG, ec=BORDER_SUBTLE, lw=1.4, r=10.0, zorder=3)
    ax.text(lgx + 16, lgy + lgh - 20, "CODE COULEUR FILS SOUPLES AWG 30 (SILICONE)", color=TEXT_MAIN, fontsize=8.6, fontweight="bold", va="center")
    legend_rows = [
        (C_5V,   "5V VBUS (Orange)",  "J1 USB-C → XIAO 5V (charge batterie uniquement)"),
        (C_BAT,  "BAT+ (Rose/Rouge)", "LiPo 3,7 V → SW1 → XIAO BAT+ / LED1 / R1"),
        (C_3V3,  "3V3 (Rouge)",       "XIAO 3V3 → IMU VCC+CS & BMP390 VCC+CS+SDO"),
        (C_GND,  "GND (Noir)",        "Masse commune (XIAO, USB-C, IMU+SA0, BMP, LED, R2)"),
        (C_SDA,  "SDA (Bleu)",        "XIAO D4 (GPIO6) ↔ IMU SDA & BMP390 SDA (400 kHz)"),
        (C_SCL,  "SCL (Jaune)",       "XIAO D5 (GPIO7) ↔ IMU SCL & BMP390 SCL (400 kHz)"),
        (C_INT,  "INT1 (Violet)",     "IMU INT1 → XIAO D1 (GPIO3) · Wake-on-Motion"),
        (C_LED,  "LED DIN (Vert)",    "XIAO D2 (GPIO4) → R3 (330 Ω) → LED1 DIN"),
        (C_ADC,  "VBAT ADC (Cyan)",   "Point milieu R1/R2 (200k/200k) → XIAO D0 (GPIO2)"),
    ]
    for idx, (col, name, desc) in enumerate(legend_rows):
        ry = lgy + lgh - 45 - idx * 21.5
        ax.plot([lgx + 16, lgx + 44], [ry, ry], color=col, lw=3.2, solid_capstyle="round", zorder=5)
        ax.text(lgx + 52, ry, name, color=TEXT_MAIN, fontsize=7.0, fontweight="bold", va="center")
        ax.text(lgx + 170, ry, desc, color=TEXT_MUTED, fontsize=6.7, va="center")

    # --- 7C. Règles Critiques & Checklist avant mise sous tension (Bas-Droite) ---
    ckx, cky, ckw, ckh = rx, 114, rw_card, 250
    _box(ax, ckx, cky, ckw, ckh, fc="#131926", ec="#334155", lw=1.4, r=10.0, zorder=3)
    ax.text(ckx + 16, cky + ckh - 20, "CHECKLIST AVANT MISE SOUS TENSION & MONTAGE", color="#38BDF8", fontsize=8.6, fontweight="bold", va="center")
    checks = [
        ("1. Adresses I²C :",     "GY-LSM6DS3 = 0x6A (SA0→GND) · BMP390 = 0x77 (SDO→3V3)."),
        ("2. Pull-ups I²C :",     "Déjà soudées (10 kΩ « 103 ») sur les deux PCB capteurs."),
        ("3. Capteurs 3,3 V :",   "NE JAMAIS relier IMU ou BMP390 sur le rail 5V ou BAT+."),
        ("4. Deep Sleep :",       "Sans fil INT1 sur D1 (GPIO3), le firmware bloque la veille."),
        ("5. Pins strapping :",   "Ne pas tirer D8 (GPIO8) ou D9 (BOOT) à GND au démarrage."),
        ("6. Tropicalisation :",  "Masquer U.FL, USB-C, SW1 et l'orifice BMP390 au Kapton."),
        ("7. Sécurité LiPo :",    "Charge interdite < 0 °C et > 45 °C (au chaud uniquement)."),
        ("8. Soudure directe :",  "Fils AWG 30 soudés sans headers mâles ni câbles Dupont."),
    ]
    for idx, (head, body) in enumerate(checks):
        cy = cky + ckh - 46 - idx * 26.0
        ax.text(ckx + 16, cy, head, color="#F8FAFC", fontsize=7.0, fontweight="bold", va="center")
        ax.text(ckx + 132, cy, body, color="#CBD5E1", fontsize=6.75, va="center")

    # =========================================================================
    # 8. PIED DE PAGE (Cartouche technique)
    # =========================================================================
    _box(ax, 30, 26, 1590, 58, fc="#111827", ec="#243247", lw=1.2, r=8.0)
    ax.text(50, 62, "PROJET : SLOPE (Open-Source Ski Telemetry)   |   CIBLE : Prototype Phase 1 (Seeed XIAO ESP32-C3)",
            color=TEXT_MAIN, fontsize=8.2, fontweight="bold", va="center")
    ax.text(50, 42, "FICHIERS : hardware/pcb/slope_p1_esp32c3_wiring.svg · firmware/include/hal_imu.h · firmware/include/hal_power.h · hardware/cad/README.md",
            color=TEXT_MUTED, fontsize=7.4, va="center")
    ax.text(1600, 52, "Trait plein = requis P1   ·   Pointillés = optionnel (VBAT ADC / LED sur BAT+)",
            color="#94A3B8", fontsize=7.6, ha="right", va="center")

    out_svg.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(out_svg, format="svg", facecolor=BG_DARK)
    fig.savefig(out_png, format="png", dpi=220, facecolor=BG_DARK)
    plt.close(fig)
    print(f"Schéma SVG généré : {out_svg}")
    print(f"Schéma PNG généré : {out_png}")


if __name__ == "__main__":
    pcb_dir = Path(__file__).resolve().parent
    build_wiring_diagram(
        pcb_dir / "slope_p1_esp32c3_wiring.svg",
        pcb_dir / "slope_p1_esp32c3_wiring.png",
    )
