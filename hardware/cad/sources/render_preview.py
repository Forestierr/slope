"""Génère une planche d'inspection visuelle 3D + coupes cotées du boîtier Slope P1.

Produit `hardware/cad/exports/slope_cad_preview.png` à partir des modèles
paramétriques `build123d` (sans dépendance GPU / OpenGL).
"""

from __future__ import annotations

from pathlib import Path
import tempfile

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.patches import Circle as MplCircle, FancyBboxPatch, Rectangle as MplRect
from mpl_toolkits.mplot3d.art3d import Poly3DCollection
import numpy as np
import trimesh

from build123d import Part, export_stl

from build_enclosure import (
    _flap_geometry_coords,
    build_piece1_front_shell,
    build_piece2_silicone_overmold,
    build_piece3_back_plate,
    build_rtv2_molds,
)
from components import make_all_components
from slope_params import PARAMS, EnclosureParams


def _part_to_trimesh(part: Part, tol: float = 0.25) -> trimesh.Trimesh:
    with tempfile.NamedTemporaryFile(suffix=".stl", delete=True) as tmp:
        export_stl(part, tmp.name, tolerance=tol, angular_tolerance=0.25)
        mesh = trimesh.load_mesh(tmp.name, force="mesh")
    return mesh


def _draw_mesh_3d(
    ax,
    mesh: trimesh.Trimesh,
    facecolor: tuple[float, float, float, float],
    offset_xyz: tuple[float, float, float] = (0.0, 0.0, 0.0),
    edge_alpha: float = 0.0,
) -> None:
    verts = mesh.vertices + np.array(offset_xyz, dtype=float)
    tris = verts[mesh.faces]

    # Éclairage directionnel double-source (studio) pour un rendu net sans trous
    v1 = tris[:, 1] - tris[:, 0]
    v2 = tris[:, 2] - tris[:, 0]
    normals = np.cross(v1, v2)
    norms = np.linalg.norm(normals, axis=1, keepdims=True)
    norms[norms == 0] = 1.0
    normals = normals / norms
    l1 = np.array([0.45, -0.35, 0.82])
    l1 /= np.linalg.norm(l1)
    l2 = np.array([-0.55, 0.45, 0.40])
    l2 /= np.linalg.norm(l2)
    shade = 0.35 + 0.50 * np.clip(np.abs(normals @ l1), 0.0, 1.0) + 0.25 * np.clip(np.abs(normals @ l2), 0.0, 1.0)

    r, g, b, a = facecolor
    rgba = np.zeros((len(tris), 4))
    rgba[:, 0] = np.clip(r * shade, 0, 1)
    rgba[:, 1] = np.clip(g * shade, 0, 1)
    rgba[:, 2] = np.clip(b * shade, 0, 1)
    rgba[:, 3] = a

    ec = (0.05, 0.05, 0.08, edge_alpha) if edge_alpha > 0 else "none"
    poly = Poly3DCollection(tris, facecolors=rgba, edgecolors=ec, linewidths=0.15)
    ax.add_collection3d(poly)


def _set_equal_3d(ax, xs, ys, zs) -> None:
    cx = 0.5 * (min(xs) + max(xs))
    cy = 0.5 * (min(ys) + max(ys))
    cz = 0.5 * (min(zs) + max(zs))
    span = 0.48 * max(max(xs) - min(xs), max(ys) - min(ys), max(zs) - min(zs))
    ax.set_xlim(cx - span, cx + span)
    ax.set_ylim(cy - span, cy + span)
    ax.set_zlim(cz - span, cz + span)


def render_preview(out_path: Path, p: EnclosureParams = PARAMS) -> None:
    p1 = build_piece1_front_shell(p)
    p3 = build_piece3_back_plate(p)
    p2 = build_piece2_silicone_overmold(p, p1)
    comps = make_all_components(p)

    # Maillage propre sans décimation destructive (tolérance équilibrée)
    m_p1 = _part_to_trimesh(p1, tol=0.55)
    m_p2 = _part_to_trimesh(p2, tol=0.65)
    m_p3 = _part_to_trimesh(p3, tol=0.55)
    m_comps = {k: _part_to_trimesh(v, tol=0.35) for k, v in comps.items()}

    # Export GLB interactif (ouvrable dans n'importe quel visualiseur 3D / Blender / navigateur)
    comp_colors = {
        "battery": (0.82, 0.85, 0.90, 1.0),
        "antenna": (0.25, 0.28, 0.32, 1.0),
        "xiao": (0.12, 0.62, 0.88, 1.0),
        "imu": (0.65, 0.25, 0.85, 1.0),
        "baro": (0.20, 0.50, 0.95, 1.0),
        "led": (0.18, 0.90, 0.40, 1.0),
        "usbc": (0.95, 0.48, 0.15, 1.0),
    }
    scene = trimesh.Scene()
    for name, mesh, rgba in [
        ("P1_Coque_Avant", m_p1.copy(), (95, 110, 130, 180)),
        ("P2_Silicone", m_p2.copy(), (45, 52, 60, 110)),
        ("P3_Plaque_Arriere", m_p3.copy(), (135, 155, 175, 255)),
    ]:
        mesh.visual.face_colors = rgba
        scene.add_geometry(mesh, node_name=name)
    for k, m in m_comps.items():
        mc = m.copy()
        r, g, b, a = comp_colors[k]
        mc.visual.face_colors = (int(r * 255), int(g * 255), int(b * 255), int(a * 255))
        scene.add_geometry(mc, node_name=f"Comp_{k}")
    glb_path = out_path.parent / "slope_assembly_full.glb"
    scene.export(str(glb_path))
    print(f"Assemblage 3D GLB enregistré : {glb_path}")

    fig = plt.figure(figsize=(15.5, 12.0), dpi=160, facecolor="#0f1419")
    fig.suptitle(
        f"Slope P1 — Conception CAO 3D ({p.shell_width:.0f}×{p.shell_height:.0f}×{p.shell_depth + p.backplate_thickness:.1f} mm PA12 | "
        f"{p.shell_width + 2*p.silicone_thickness:.0f}×{p.shell_height + 2*p.silicone_thickness:.0f}×{p.shell_depth + p.silicone_thickness + p.backplate_thickness:.1f} mm avec Silicone)",
        color="#f1f5f9",
        fontsize=13,
        fontweight="bold",
        y=0.98,
    )

    # ------------------------------------------------------------------
    # Panneau 1 : Vue isométrique 3D éclatée (face avant -> composants -> plaque arrière)
    # ------------------------------------------------------------------
    ax1 = fig.add_subplot(2, 2, 1, projection="3d", facecolor="#161e27")
    ax1.set_title("1. Vue éclatée 3D (Silicone P2 + Coque P1 + Électronique + Plaque P3)", color="#e2e8f0", fontsize=10, pad=6)
    _draw_mesh_3d(ax1, m_p3, (0.58, 0.68, 0.78, 0.98), offset_xyz=(0, 0, -24))
    for k, m in m_comps.items():
        _draw_mesh_3d(ax1, m, comp_colors[k], offset_xyz=(0, 0, 0))
    _draw_mesh_3d(ax1, m_p1, (0.45, 0.54, 0.65, 0.72), offset_xyz=(0, 0, 22))
    _draw_mesh_3d(ax1, m_p2, (0.30, 0.36, 0.44, 0.42), offset_xyz=(0, 0, 48))
    _set_equal_3d(ax1, [-26, 26], [-48, 44], [-38, 68])
    ax1.view_init(elev=22, azim=-46)
    ax1.set_axis_off()

    # ------------------------------------------------------------------
    # Panneau 2 : Vue arrière assemblée (Tunnel strap 50 mm + Évent ePTFE/LED + 4 vis M2.5 + USB-C bas)
    # ------------------------------------------------------------------
    ax2 = fig.add_subplot(2, 2, 2, projection="3d", facecolor="#161e27")
    ax2.set_title("2. Vue arrière assemblée (Tunnel strap 50 mm, évent ePTFE+LED, 4 vis M2.5, USB-C bas)", color="#e2e8f0", fontsize=10, pad=6)
    _draw_mesh_3d(ax2, m_p1, (0.42, 0.50, 0.60, 0.96), offset_xyz=(0, 0, 0))
    _draw_mesh_3d(ax2, m_p3, (0.64, 0.74, 0.84, 1.0), offset_xyz=(0, 0, 0))
    _draw_mesh_3d(ax2, m_comps["usbc"], (0.95, 0.48, 0.15, 1.0), offset_xyz=(0, 0, 0))
    _draw_mesh_3d(ax2, m_comps["led"], (0.18, 0.92, 0.40, 1.0), offset_xyz=(0, 0, 0))
    _set_equal_3d(ax2, [-24, 24], [-42, 42], [-16, 18])
    ax2.view_init(elev=-32, azim=-125)
    ax2.set_axis_off()

    # ------------------------------------------------------------------
    # Panneau 3 : Plan interne XY coté (implantation composants + vis + joint + strap)
    # ------------------------------------------------------------------
    ax3 = fig.add_subplot(2, 2, 3, facecolor="#131920")
    ax3.set_title("3. Implantation interne XY (mm) — 0 collision vérifiée", color="#e2e8f0", fontsize=10)

    # Enveloppes silicone & coque PA12
    sil_w = p.shell_width + 2 * p.silicone_thickness
    sil_h = p.shell_height + 2 * p.silicone_thickness
    ax3.add_patch(FancyBboxPatch((-sil_w / 2, -sil_h / 2), sil_w, sil_h, boxstyle=f"round,pad=0,rounding_size={p.corner_radius_xy + p.silicone_thickness}", fc="#1e242b", ec="#64748b", lw=1.2, ls="--", label="Silicone RTV-2 (+2.5 mm)"))
    ax3.add_patch(FancyBboxPatch((-p.shell_width / 2, -p.shell_height / 2), p.shell_width, p.shell_height, boxstyle=f"round,pad=0,rounding_size={p.corner_radius_xy}", fc="#26303c", ec="#94a3b8", lw=1.6, label="Coque PA12 (44×80 mm)"))

    # Empreinte du tunnel strap (pointillés arrière)
    tunnel_h = p.strap_slot_height + 2 * p.strap_pillar_height
    ax3.add_patch(MplRect((-p.strap_bridge_width / 2, p.strap_center_y - tunnel_h / 2), p.strap_bridge_width, tunnel_h, fc="none", ec="#f59e0b", lw=1.2, ls=":", label="Tunnel strap 53×8.5 mm (arrière)"))

    # Batterie LiPo 502535 (couche avant)
    batt_tot_h = p.batt_h + p.batt_pcm_extra_h
    ax3.add_patch(MplRect((p.batt_center_x - p.batt_w / 2, p.batt_center_y - batt_tot_h / 2), p.batt_w, batt_tot_h, fc="#cbd5e1", ec="#e2e8f0", alpha=0.22, lw=1.2, label="LiPo 502535 (avant Z=9.8..14.8)"))
    ax3.text(p.batt_center_x, p.batt_center_y - 1.5, "LiPo 502535\n(avant)", color="#cbd5e1", fontsize=7.5, ha="center", va="center", alpha=0.85)

    # Antenne U.FL (couche avant haute)
    ax3.add_patch(MplRect((p.ant_center_x - p.ant_w / 2, p.ant_center_y - p.ant_h / 2), p.ant_w, p.ant_h, fc="#334155", ec="#94a3b8", alpha=0.35, lw=1.0))
    ax3.text(p.ant_center_x, p.ant_center_y + 7.2, "Antenne U.FL (avant)", color="#cbd5e1", fontsize=6.5, ha="center", va="center")

    # XIAO ESP32-C3 (couche arrière)
    ax3.add_patch(MplRect((p.xiao_center_x - p.xiao_w / 2, p.xiao_center_y - p.xiao_h / 2), p.xiao_w, p.xiao_h, fc="#0ea5e9", ec="#7dd3fc", alpha=0.58, lw=1.4))
    ax3.text(p.xiao_center_x, p.xiao_center_y, "XIAO ESP32-C3\n21×17.5", color="#f8fafc", fontsize=7.5, fontweight="bold", ha="center", va="center")

    # IMU GY-LSM6DS3
    ax3.add_patch(MplRect((p.imu_center_x - p.imu_w / 2, p.imu_center_y - p.imu_h / 2), p.imu_w, p.imu_h, fc="#9333ea", ec="#d8b4fe", alpha=0.68, lw=1.4))
    ax3.text(p.imu_center_x, p.imu_center_y, "IMU\n13×18", color="#f8fafc", fontsize=7.5, fontweight="bold", ha="center", va="center")

    # Baromètre BMP390
    ax3.add_patch(MplRect((p.baro_center_x - p.baro_w / 2, p.baro_center_y - p.baro_h / 2), p.baro_w, p.baro_h, fc="#2563eb", ec="#93c5fd", alpha=0.68, lw=1.4))
    ax3.text(p.baro_center_x, p.baro_center_y, "BMP390\n12×22.9", color="#f8fafc", fontsize=7.0, fontweight="bold", ha="center", va="center")

    # LED RGB ronde + évent ePTFE
    ax3.add_patch(MplCircle((p.vent_x, p.vent_y), p.led_dia / 2, fc="#22c55e", ec="#bbf7d0", alpha=0.68, lw=1.4))
    ax3.add_patch(MplCircle((p.vent_x, p.vent_y), p.vent_hole_dia / 2, fc="#ffffff", ec="#16a34a", lw=1.0))
    ax3.text(p.vent_x, p.vent_y - 6.8, "LED Ø10 + ePTFE", color="#86efac", fontsize=7.0, fontweight="bold", ha="center")

    # USB-C panneau en bas
    ax3.add_patch(MplRect((-p.usbc_flange_w / 2, -p.shell_height / 2 - p.usbc_flange_t), p.usbc_flange_w, p.usbc_flange_t, fc="#f97316", ec="#fed7aa", lw=1.2))
    ax3.add_patch(MplRect((-p.usbc_body_w / 2, -p.shell_height / 2), p.usbc_body_w, p.usbc_body_depth, fc="#ea580c", ec="#fdba74", alpha=0.80, lw=1.2))
    ax3.text(0, -p.shell_height / 2 + 4.5, "USB-C (bas)", color="#fff7ed", fontsize=7.0, fontweight="bold", ha="center", va="center")

    # 4 vis M2.5 d'angle
    for sx in (-p.screw_x, p.screw_x):
        for sy in (-p.screw_y, p.screw_y):
            ax3.add_patch(MplCircle((sx, sy), p.insert_boss_dia / 2, fc="#64748b", ec="#e2e8f0", alpha=0.6, lw=0.8))
            ax3.add_patch(MplCircle((sx, sy), p.screw_clear_dia / 2, fc="#0f1419", ec="#f8fafc", lw=0.8))

    ax3.set_aspect("equal")
    ax3.set_xlim(-32, 46)
    ax3.set_ylim(-47, 47)
    ax3.set_xlabel("X (mm)", color="#94a3b8", fontsize=8)
    ax3.set_ylabel("Y (mm) — Bas (USB-C) → Haut (ePTFE/Antenne)", color="#94a3b8", fontsize=8)
    ax3.tick_params(colors="#94a3b8", labelsize=8)
    ax3.grid(color="#1e293b", linestyle="-", linewidth=0.5)
    ax3.legend(loc="center right", fontsize=6.8, facecolor="#0f1419", edgecolor="#334155", labelcolor="#e2e8f0")

    # ------------------------------------------------------------------
    # Panneau 4 : Coupe latérale YZ (X = 0) montrant l'empilement Z complet
    # ------------------------------------------------------------------
    ax4 = fig.add_subplot(2, 2, 4, facecolor="#131920")
    ax4.set_title("4. Coupe latérale YZ (empilement Z : Tunnel strap → PCB → Cloison → LiPo → Silicone)", color="#e2e8f0", fontsize=10)

    # Silicone + Coque P1 + Plaque P3
    ax4.add_patch(MplRect((-sil_h / 2, 0), sil_h, p.shell_depth + p.silicone_thickness, fc="#1e242b", ec="#64748b", lw=1.2, ls="--"))
    ax4.add_patch(MplRect((-p.shell_height / 2, 0), p.shell_height, p.shell_depth, fc="#334155", ec="#cbd5e1", lw=1.4))
    ax4.add_patch(MplRect((-p.shell_height / 2 + 1.5, 0), p.shell_height - 3.0, p.shell_depth - 1.5, fc="#131920", ec="none"))
    ax4.add_patch(MplRect((-p.shell_height / 2, -p.backplate_thickness), p.shell_height, p.backplate_thickness, fc="#475569", ec="#cbd5e1", lw=1.4))

    # Tunnel strap (Z = -13.5..-2.0)
    t_bot = p.strap_center_y - p.strap_slot_height / 2
    t_top = p.strap_center_y + p.strap_slot_height / 2
    t_z_min = -p.backplate_thickness - p.strap_slot_depth - p.strap_wall_thickness
    ax4.add_patch(MplRect((t_bot - p.strap_pillar_height, t_z_min), p.strap_pillar_height, p.strap_slot_depth + p.strap_wall_thickness, fc="#475569", ec="#cbd5e1", lw=1.1))
    ax4.add_patch(MplRect((t_top, t_z_min), p.strap_pillar_height, p.strap_slot_depth + p.strap_wall_thickness, fc="#475569", ec="#cbd5e1", lw=1.1))
    ax4.add_patch(MplRect((t_bot - p.strap_pillar_height, t_z_min), p.strap_slot_height + 2 * p.strap_pillar_height, p.strap_wall_thickness, fc="#475569", ec="#cbd5e1", lw=1.1))
    ax4.add_patch(MplRect((p.strap_center_y - 25.0, -p.backplate_thickness - 7.0), 50.0, 6.0, fc="#f59e0b", ec="#fde68a", alpha=0.45, lw=1.0, hatch="///"))
    ax4.text(p.strap_center_y, -p.backplate_thickness - 4.0, "Strap Velcro ~50 × >5 mm (passage 53 × 8.5 mm)", color="#fef3c7", fontsize=7.5, ha="center", va="center", fontweight="bold")

    # LiPo 502535 + pont séparateur 1.0 mm + Antenne
    ax4.add_patch(MplRect((p.batt_center_y - batt_tot_h / 2, p.batt_z_front - p.batt_t), batt_tot_h, p.batt_t, fc="#cbd5e1", ec="#f8fafc", alpha=0.78, lw=1.1))
    ax4.text(p.batt_center_y, p.batt_z_front - p.batt_t / 2, "LiPo 502535 (5 mm)", color="#0f172a", fontsize=7.5, fontweight="bold", ha="center", va="center")
    ax4.add_patch(MplRect((p.batt_center_y - 12, 8.6), 24, 1.0, fc="#64748b", ec="#e2e8f0", lw=0.8))
    ax4.add_patch(MplRect((p.ant_center_y - p.ant_h / 2, p.batt_z_front - p.ant_t), p.ant_h, p.ant_t, fc="#1e293b", ec="#94a3b8", lw=1.0))
    ax4.text(p.ant_center_y, 12.6, "Ant. U.FL", color="#cbd5e1", fontsize=6.8, ha="center")

    # Couche arrière PCB : XIAO, IMU/BMP, LED + évent ePTFE
    ax4.add_patch(MplRect((p.xiao_center_y - p.xiao_h / 2, p.xiao_z_back), p.xiao_h, p.xiao_t, fc="#0ea5e9", ec="#7dd3fc", alpha=0.88, lw=1.1))
    ax4.add_patch(MplRect((p.xiao_center_y - p.xiao_h / 2, p.xiao_z_back + p.xiao_t), p.xiao_h, p.xiao_ufl_clearance, fc="#0ea5e9", ec="#7dd3fc", alpha=0.20, ls=":", lw=0.9))
    ax4.text(p.xiao_center_y, p.xiao_z_back + p.xiao_t / 2, "XIAO", color="#f8fafc", fontsize=7.5, fontweight="bold", ha="center", va="center")

    ax4.add_patch(MplRect((p.baro_center_y - p.baro_h / 2, p.baro_z_back), p.baro_h, p.baro_t, fc="#2563eb", ec="#93c5fd", alpha=0.85, lw=1.1))
    ax4.text(p.baro_center_y, p.baro_z_back + p.baro_t / 2, "IMU / BMP390", color="#f8fafc", fontsize=7.0, fontweight="bold", ha="center", va="center")

    ax4.add_patch(MplRect((p.vent_y - p.led_dia / 2, p.led_air_gap_z), p.led_dia, p.led_thickness, fc="#22c55e", ec="#bbf7d0", alpha=0.92, lw=1.1))
    ax4.text(p.vent_y, p.led_air_gap_z + p.led_thickness + 1.4, "LED", color="#86efac", fontsize=7.2, fontweight="bold", ha="center")
    # Évent ePTFE sur la plaque arrière
    ax4.add_patch(MplRect((p.vent_y - p.vent_hole_dia / 2, -p.backplate_thickness), p.vent_hole_dia, p.backplate_thickness, fc="#ffffff", ec="none"))
    ax4.add_patch(MplRect((p.vent_y - p.eptfe_recess_dia / 2, -p.backplate_thickness), p.eptfe_recess_dia, p.eptfe_recess_depth, fc="#f8fafc", ec="#22c55e", lw=1.2))
    ax4.annotate("ePTFE + lumière LED", xy=(p.vent_y, -2.2), xytext=(p.vent_y + 4.5, -10.5), color="#86efac", fontsize=7.5, arrowprops=dict(arrowstyle="->", color="#86efac", lw=1.0), ha="center")

    # USB-C panneau en bas
    ax4.add_patch(MplRect((-p.shell_height / 2 - p.usbc_flange_t, p.usbc_center_z - p.usbc_flange_h / 2), p.usbc_flange_t, p.usbc_flange_h, fc="#f97316", ec="#fed7aa", lw=1.1))
    ax4.add_patch(MplRect((-p.shell_height / 2, p.usbc_center_z - p.usbc_body_h / 2), p.usbc_body_depth, p.usbc_body_h, fc="#ea580c", ec="#fdba74", alpha=0.90, lw=1.1))
    ax4.text(-p.shell_height / 2 + 4.5, p.usbc_center_z, "USB-C", color="#fff7ed", fontsize=6.5, fontweight="bold", ha="center", va="center")

    ax4.set_aspect("equal")
    ax4.set_xlim(-47, 47)
    ax4.set_ylim(-17, 23)
    ax4.set_xlabel("Y (mm) — Bas (USB-C) → Haut (ePTFE / Antenne)", color="#94a3b8", fontsize=8)
    ax4.set_ylabel("Z (mm) — Chaussure (-Z) → Avant (+Z)", color="#94a3b8", fontsize=8)
    ax4.tick_params(colors="#94a3b8", labelsize=8)
    ax4.grid(color="#1e293b", linestyle="-", linewidth=0.5)

    plt.tight_layout(rect=[0, 0, 1, 0.955])
    out_path.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(out_path, dpi=160, facecolor=fig.get_facecolor())
    plt.close(fig)
    print(f"Aperçu CAO enregistré : {out_path}")


def render_flap_and_mold_preview(out_path: Path, p: EnclosureParams = PARAMS) -> None:
    """Planche dédiée : clapet USB-C oblong + cinématique 90° + moule RTV-2 en 3 parties (A + B + Insert C)."""
    p1 = build_piece1_front_shell(p)
    p2 = build_piece2_silicone_overmold(p, p1)
    moule_a, moule_b, insert_c = build_rtv2_molds(p, p2)
    fg = _flap_geometry_coords(p)

    m_p1 = _part_to_trimesh(p1, tol=0.55)
    m_p2 = _part_to_trimesh(p2, tol=0.40)
    m_ma = _part_to_trimesh(moule_a, tol=0.60)
    m_mb = _part_to_trimesh(moule_b, tol=0.55)
    m_ic = _part_to_trimesh(insert_c, tol=0.40)

    # Export GLB du moule 3 parties (vue éclatée légère pour inspection 3D)
    mold_scene = trimesh.Scene()
    for name, mesh, rgba, dz in [
        ("Moule_A_Externe", m_ma.copy(), (220, 145, 45, 165), 14.0),
        ("Piece2_Silicone", m_p2.copy(), (45, 185, 110, 235), 0.0),
        ("Piece1_PA12", m_p1.copy(), (100, 118, 138, 255), 0.0),
        ("Insert_C_USBC", m_ic.copy(), (225, 65, 58, 255), -6.0),
        ("Moule_B_Base", m_mb.copy(), (55, 165, 200, 255), -20.0),
    ]:
        mesh.apply_translation([0.0, 0.0, dz])
        mesh.visual.face_colors = rgba
        mold_scene.add_geometry(mesh, node_name=name)
    glb_mold = out_path.parent / "slope_moule_3parts.glb"
    mold_scene.export(str(glb_mold))
    print(f"Moule 3 parties GLB enregistré : {glb_mold}")

    fig = plt.figure(figsize=(16.0, 10.5), dpi=160, facecolor="#0f1419")
    fig.suptitle(
        "Slope P1 — Clapet USB-C oblong à rétention + Moule RTV-2 en 3 parties (Moule A + Moule B + Insert C amovible)",
        color="#f1f5f9",
        fontsize=12.5,
        fontweight="bold",
        y=0.975,
    )

    # ------------------------------------------------------------------
    # Panneau 1 : Zoom 3D sur le clapet oblong silicone (vu côté bouchon creux + languette)
    # ------------------------------------------------------------------
    ax1 = fig.add_subplot(2, 2, 1, projection="3d", facecolor="#161e27")
    ax1.set_title("1. Zoom 3D : Clapet oblong, bouchon creux à bourrelet, languette & encoche ongle", color="#e2e8f0", fontsize=9.8, pad=6)
    _draw_mesh_3d(ax1, m_p2, (0.28, 0.78, 0.52, 0.98), offset_xyz=(0, 0, 0))
    _set_equal_3d(ax1, [-18, 18], [-60, -28], [0, 22])
    ax1.view_init(elev=-35, azim=-55)
    ax1.set_axis_off()

    # ------------------------------------------------------------------
    # Panneau 2 : Vue éclatée 3D du moule RTV-2 en 3 parties (A + B + Insert C + P1/P2)
    # ------------------------------------------------------------------
    ax2 = fig.add_subplot(2, 2, 2, projection="3d", facecolor="#161e27")
    ax2.set_title("2. Moule RTV-2 en 3 parties (Moule A orange + Insert C rouge + Moule B cyan)", color="#e2e8f0", fontsize=9.8, pad=6)
    _draw_mesh_3d(ax2, m_mb, (0.25, 0.72, 0.85, 0.96), offset_xyz=(0, 0, -34))
    _draw_mesh_3d(ax2, m_ic, (0.92, 0.28, 0.25, 0.98), offset_xyz=(0, -14, -10))
    _draw_mesh_3d(ax2, m_p1, (0.50, 0.58, 0.68, 0.92), offset_xyz=(0, 0, 0))
    _draw_mesh_3d(ax2, m_p2, (0.24, 0.80, 0.50, 0.88), offset_xyz=(0, 0, 14))
    _draw_mesh_3d(ax2, m_ma, (0.90, 0.58, 0.18, 0.55), offset_xyz=(0, 0, 42))
    _set_equal_3d(ax2, [-34, 34], [-78, 56], [-42, 72])
    ax2.view_init(elev=22, azim=-48)
    ax2.set_axis_off()

    # ------------------------------------------------------------------
    # Panneau 3 : Coupe YZ détaillée du moulage (comment Insert C rend le clapet mobile)
    # ------------------------------------------------------------------
    ax3 = fig.add_subplot(2, 2, 3, facecolor="#131920")
    ax3.set_title("3. Coupe YZ de coulée (X=0) : Insert C sépare le clapet et moule le bouchon creux", color="#e2e8f0", fontsize=9.8)

    y_bot_sil = fg["y_bot_sil"]         # -42.5
    y_p1_bot = -p.shell_height / 2.0    # -40.0
    z_in = fg["z_flap_inner"]           # 13.75
    yc = fg["y_flap_center"]            # -48.65
    cap_h = fg["win_h"] + 0.2           # 10.1
    z_win_bot = p.usbc_center_z - fg["win_h"] / 2.0
    z_win_top = p.usbc_center_z + fg["win_h"] / 2.0

    # Moule A (haut Z=13.75..25) & Moule B (bas Z=-5..0)
    ax3.add_patch(MplRect((-63.0, 0.0), 33.0, 25.0, fc="#92400e", ec="#f59e0b", alpha=0.35, lw=1.2, label="Moule A (coque externe)"))
    ax3.add_patch(MplRect((-63.0, -5.0), 33.0, 5.0, fc="#0e7490", ec="#38bdf8", alpha=0.55, lw=1.2, label="Moule B (base + verrou Insert C)"))

    # Pièce 1 (coque PA12)
    ax3.add_patch(MplRect((y_p1_bot, 0.0), 10.0, p.shell_depth, fc="#475569", ec="#cbd5e1", lw=1.2, label="Pièce 1 (PA12)"))
    ax3.add_patch(MplRect((y_p1_bot + 1.5, 4.8), 8.5, p.shell_depth - 6.3, fc="#131920", ec="none"))
    ax3.add_patch(MplRect((y_p1_bot, p.usbc_center_z - p.usbc_body_h / 2.0), 2.5, p.usbc_body_h, fc="#131920", ec="none"))

    # Insert C (rouge — bloc tiroir + nez obturateur USB-C + broche centrale fente)
    ax3.add_patch(MplRect((-63.0, 0.0), 63.0 + y_bot_sil, z_in, fc="#dc2626", ec="#fca5a5", alpha=0.72, lw=1.3, label="Insert C amovible (tiroir USB-C)"))
    ax3.add_patch(MplRect((y_bot_sil, z_win_bot), p.silicone_thickness, fg["win_h"], fc="#dc2626", ec="#fca5a5", alpha=0.72, lw=1.1))
    ax3.add_patch(MplRect((y_bot_sil, 0.0), 2.2, z_win_bot, fc="#dc2626", ec="#fca5a5", alpha=0.72, lw=1.0))
    ax3.add_patch(MplRect((y_p1_bot, p.usbc_center_z - (p.usbc_body_h / 2.0)), 4.0, p.usbc_body_h, fc="#b91c1c", ec="#fecaca", alpha=0.88, lw=1.1))

    # Silicone RTV-2 (vert — paroi + charnière 1.2 mm + clapet + bouchon creux + languette)
    ax3.add_patch(MplRect((y_bot_sil, z_win_top), p.silicone_thickness, 19.0 - z_win_top, fc="#16a34a", ec="#86efac", alpha=0.92, lw=1.2, label="Silicone RTV-2 (Pièce 2)"))
    ax3.add_patch(MplRect((y_p1_bot, p.shell_depth), 10.0, p.silicone_thickness, fc="#16a34a", ec="#86efac", alpha=0.92, lw=1.2))
    # Charnière 1.2 mm + capot + languette
    ax3.add_patch(MplRect((yc + cap_h / 2.0, z_in), y_bot_sil - (yc + cap_h / 2.0), p.flap_hinge_thickness, fc="#22c55e", ec="#bbf7d0", lw=1.2))
    ax3.add_patch(MplRect((yc - cap_h / 2.0, z_in), cap_h, p.flap_cap_thickness, fc="#22c55e", ec="#bbf7d0", lw=1.2))
    ax3.add_patch(MplRect((yc - cap_h / 2.0 - p.flap_tab_len, z_in), p.flap_tab_len, p.flap_tab_t, fc="#22c55e", ec="#bbf7d0", lw=1.1))
    # Collerette + bouchon mâle à bourrelet + broche centrale rouge (fente languette USB-C)
    ax3.add_patch(MplRect((yc - fg["win_h"] / 2.0, z_in - p.flap_collar_depth), fg["win_h"], p.flap_collar_depth, fc="#22c55e", ec="#bbf7d0", lw=1.0))
    ax3.add_patch(MplRect((yc - p.flap_plug_h / 2.0, z_in - p.flap_plug_depth), p.flap_plug_h, p.flap_plug_depth, fc="#22c55e", ec="#bbf7d0", lw=1.0))
    ax3.add_patch(MplRect((yc - p.flap_tongue_slot_h / 2.0, z_in - p.flap_plug_depth), p.flap_tongue_slot_h, p.flap_plug_depth - 0.45, fc="#dc2626", ec="#fecaca", lw=0.9))

    # Évent d'air en bout de languette (Ø 1.5 mm)
    ax3.add_patch(MplRect((-63.0, z_in + 0.1), 63.0 + (yc - cap_h / 2.0 - p.flap_tab_len), 1.5, fc="#0f1419", ec="#facc15", ls="--", lw=1.1))
    ax3.annotate("Évent air Ø1.5\n(zéro bulle)", xy=(-59.5, z_in + 0.9), xytext=(-59.0, 21.0), color="#fde047", fontsize=7.2, arrowprops=dict(arrowstyle="->", color="#fde047", lw=1.0), ha="center")
    ax3.annotate("Charnière 1.2 mm\n(seul lien silicone)", xy=(-43.1, z_in + 0.6), xytext=(-47.0, 21.0), color="#86efac", fontsize=7.2, arrowprops=dict(arrowstyle="->", color="#86efac", lw=1.0), ha="center")
    ax3.annotate("Insert C : obture P1\n& forme le bouchon creux", xy=(-48.65, 8.0), xytext=(-53.0, 3.0), color="#fecaca", fontsize=7.2, arrowprops=dict(arrowstyle="->", color="#fecaca", lw=1.0), ha="center")

    ax3.set_aspect("equal")
    ax3.set_xlim(-64.5, -31.0)
    ax3.set_ylim(-6.5, 26.0)
    ax3.set_xlabel("Y (mm) — Bas du moule (-Y) → Coque (+Y)", color="#94a3b8", fontsize=8)
    ax3.set_ylabel("Z (mm)", color="#94a3b8", fontsize=8)
    ax3.tick_params(colors="#94a3b8", labelsize=8)
    ax3.grid(color="#1e293b", lw=0.5)
    ax3.legend(loc="lower right", fontsize=6.6, facecolor="#0f1419", edgecolor="#334155", labelcolor="#e2e8f0")

    # ------------------------------------------------------------------
    # Panneau 4 : Cinématique de fermeture 90° (bouchon creux dans l'USB-C + languette dans encoche)
    # ------------------------------------------------------------------
    ax4 = fig.add_subplot(2, 2, 4, facecolor="#131920")
    ax4.set_title("4. Cinématique fermeture 90° : serrage dans l'USB-C sans toucher la languette interne", color="#e2e8f0", fontsize=9.8)

    # Coque PA12 + Silicone bas + Connecteur USB-C installé (avec languette PCB interne jaune !)
    ax4.add_patch(MplRect((y_p1_bot, 0.0), 14.0, p.shell_depth, fc="#475569", ec="#cbd5e1", lw=1.2))
    ax4.add_patch(MplRect((y_p1_bot + 1.5, 4.8), 12.5, p.shell_depth - 6.3, fc="#131920", ec="none"))
    ax4.add_patch(MplRect((y_bot_sil, z_win_top), p.silicone_thickness, 19.0 - z_win_top, fc="#16a34a", ec="#86efac", alpha=0.65, lw=1.1))
    ax4.add_patch(MplRect((y_p1_bot, p.shell_depth), 14.0, p.silicone_thickness, fc="#16a34a", ec="#86efac", alpha=0.65, lw=1.1))

    # Connecteur USB-C panneau (collerette orange + coque + languette PCB centrale jaune)
    ax4.add_patch(MplRect((y_p1_bot - p.usbc_flange_t, p.usbc_center_z - p.usbc_flange_h / 2.0), p.usbc_flange_t, p.usbc_flange_h, fc="#ea580c", ec="#fed7aa", lw=1.1))
    ax4.add_patch(MplRect((y_p1_bot, p.usbc_center_z - p.usbc_body_h / 2.0), p.usbc_body_depth, p.usbc_body_h, fc="#c2410c", ec="#fdba74", lw=1.1))
    # Cavité femelle USB-C (2.56 mm) + languette centrale PCB (0.70 mm)
    ax4.add_patch(MplRect((y_p1_bot - p.usbc_flange_t, p.usbc_center_z - 1.28), 6.2, 2.56, fc="#0f1419", ec="#94a3b8", lw=0.8))
    ax4.add_patch(MplRect((y_p1_bot - p.usbc_flange_t + 1.2, p.usbc_center_z - 0.35), 5.0, 0.70, fc="#eab308", ec="#fef08a", lw=0.9))

    # Clapet en position FERMÉE (pivoté de 90° autour de (y_bot_sil, z_hinge))
    # Capot extérieur : Y = -44.5..-42.5, Z = 8.2 ± 5.05
    ax4.add_patch(MplRect((y_bot_sil - p.flap_cap_thickness, p.usbc_center_z - cap_h / 2.0), p.flap_cap_thickness, cap_h, fc="#22c55e", ec="#bbf7d0", alpha=0.88, lw=1.3))
    # Collerette serrage périphérique
    ax4.add_patch(MplRect((y_bot_sil, p.usbc_center_z - fg["win_h"] / 2.0), p.flap_collar_depth, fg["win_h"], fc="#22c55e", ec="#bbf7d0", alpha=0.88, lw=1.0))
    # Bouchon mâle creux engagé dans le port USB-C (serrage paroi + bourrelet, évite la languette jaune !)
    ax4.add_patch(MplRect((y_bot_sil, p.usbc_center_z - p.flap_plug_h / 2.0), p.flap_plug_depth, p.flap_plug_h, fc="#22c55e", ec="#bbf7d0", alpha=0.88, lw=1.1))
    ax4.add_patch(MplRect((y_bot_sil + 0.45, p.usbc_center_z - p.flap_tongue_slot_h / 2.0), p.flap_plug_depth - 0.45, p.flap_tongue_slot_h, fc="#0f1419", ec="#86efac", lw=0.8))
    # Re-dessine la languette PCB jaune au premier plan pour montrer le jeu libre !
    ax4.add_patch(MplRect((y_p1_bot - p.usbc_flange_t + 1.2, p.usbc_center_z - 0.35), 5.0, 0.70, fc="#eab308", ec="#fef08a", lw=0.9))
    # Languette de préhension avec 2 nervures, nichée dans l'encoche ongle (Z = 0.15..3.15)
    ax4.add_patch(MplRect((y_bot_sil - p.flap_tab_t, p.usbc_center_z - cap_h / 2.0 - p.flap_tab_len), p.flap_tab_t, p.flap_tab_len, fc="#22c55e", ec="#bbf7d0", alpha=0.92, lw=1.2))
    for dz_r in (0.9, 2.2):
        ax4.add_patch(MplRect((y_bot_sil - p.flap_tab_t - 0.45, p.usbc_center_z - cap_h / 2.0 - dz_r), 0.45, 0.65, fc="#86efac", ec="none"))

    # Silhouette en pointillés du clapet ouvert (moulé) + arc de basculement 90°
    ax4.add_patch(MplRect((yc - cap_h / 2.0, z_in), cap_h, p.flap_cap_thickness, fc="none", ec="#86efac", ls=":", lw=1.2))
    theta = np.linspace(np.pi, 1.5 * np.pi, 40)
    r_arc = fg["d_center"]
    ax4.plot(y_bot_sil + r_arc * np.cos(theta), fg["z_hinge"] + r_arc * np.sin(theta), color="#38bdf8", ls="--", lw=1.2)
    ax4.text(-50.5, 11.5, "Basculement 90°", color="#38bdf8", fontsize=7.5, fontweight="bold", ha="center")

    ax4.annotate("Bouchon creux + bourrelet\n(serre la cage, évite la languette jaune)", xy=(-40.4, 8.2), xytext=(-35.5, 19.8), color="#fde047", fontsize=7.2, arrowprops=dict(arrowstyle="->", color="#fde047", lw=1.0), ha="center")
    ax4.annotate("Languette nervurée\n+ encoche ongle (prise facile)", xy=(-43.6, 1.6), xytext=(-52.5, 1.8), color="#86efac", fontsize=7.2, arrowprops=dict(arrowstyle="->", color="#86efac", lw=1.0), ha="center")

    ax4.set_aspect("equal")
    ax4.set_xlim(-60.0, -28.0)
    ax4.set_ylim(-2.5, 22.5)
    ax4.set_xlabel("Y (mm)", color="#94a3b8", fontsize=8)
    ax4.set_ylabel("Z (mm)", color="#94a3b8", fontsize=8)
    ax4.tick_params(colors="#94a3b8", labelsize=8)
    ax4.grid(color="#1e293b", lw=0.5)

    plt.tight_layout(rect=[0, 0, 1, 0.95])
    out_path.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(out_path, dpi=160, facecolor=fig.get_facecolor())
    plt.close(fig)
    print(f"Aperçu clapet & moule 3 parties enregistré : {out_path}")


if __name__ == "__main__":
    cad_root = Path(__file__).resolve().parent.parent
    render_preview(cad_root / "exports" / "slope_cad_preview.png")
    render_flap_and_mold_preview(cad_root / "exports" / "slope_usbc_flap_mold_preview.png")
