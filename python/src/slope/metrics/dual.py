"""Métriques bi-capteurs (SLOPE-L + SLOPE-R) — Parité Carv 2.

Calcule les indicateurs biomécaniques croisés nécessitant un IMU sur chaque chaussure :
- Alignement temporel automatique L <-> R (chocs de synchro ou corrélation gyroscopique)
- Similarité des carres (`edge_similarity_pct`) et ratio intérieur/extérieur
- Parallélisme des skis (`parallel_score_pct`) et détection d'A-frame (`a_frame_deg`)
- Appui ski extérieur (`outside_ski_balance_pct`) par rapport des charges normales
- Prise de carre précoce (`early_edging_pct`)
"""

from __future__ import annotations

from dataclasses import dataclass

import numpy as np
from numpy.typing import NDArray

from slope import GRAVITY_MPS2
from slope.calibration import (
    apply_boot_calibration,
    calibrate_sensor_to_boot,
    detect_sync_impacts,
)
from slope.filters import estimate_attitude_mahony, quat_to_rotmat
from slope.geometry import compute_edge_angle, estimate_slope_normals_from_gps, slope_normal_from_angles
from slope.io import GpsTrack, ImuStream
from slope.metrics import SessionSummary, TurnMetrics, segment_turns_and_score


@dataclass(frozen=True)
class DualTurnMetrics:
    """Métriques croisées gauche/droite pour un virage individuel."""

    turn_index: int
    direction: str                  # "right" (ski ext = L) ou "left" (ski ext = R)
    outside_edge_max_deg: float     # Angle de carre max du ski extérieur
    inside_edge_max_deg: float      # Angle de carre max du ski intérieur
    edge_similarity_pct: float      # Similarité des carres int/ext dans [0, 100]
    a_frame_deg: float              # theta_int - theta_ext à l'apex (< 0 => A-frame)
    parallel_score_pct: float       # Parallélisme L/R dans [0, 100]
    outside_ski_balance_pct: float  # Part de charge sur le ski extérieur dans [0, 100]
    early_edging_pct: float         # Précocité de prise de carre dans [0, 100]


@dataclass(frozen=True)
class DualSessionSummary:
    """Synthèse complète d'une descente bi-capteurs (SLOPE-L + SLOPE-R)."""

    offset_l_to_r_s: float          # Décalage appliqué : t_L_aligné = t_L + offset_l_to_r_s
    sync_method: str                # "impacts" ou "xcorr"
    sync_confidence: float          # Score de confiance dans [0, 1]
    summary_r: SessionSummary
    summary_l: SessionSummary
    dual_turns: list[DualTurnMetrics]
    mean_edge_similarity_pct: float
    mean_parallel_score_pct: float
    mean_outside_balance_pct: float
    mean_early_edging_pct: float
    mean_a_frame_deg: float


def align_dual_streams(
    left: ImuStream,
    right: ImuStream,
    grid_dt_s: float = 0.01,
    max_lag_s: float = 10.0,
) -> tuple[float, str, float]:
    """Estime `offset_s` tel que `t_right ≈ t_left + offset_s`.

    Essaie d'abord les chocs de synchronisation (protocole 3 chocs au départ),
    puis bascule sur la corrélation croisée de la norme gyroscopique `||omega||`.
    """
    imp_l = detect_sync_impacts(left.t_s, left.accel_mps2, threshold_g=4.5)
    imp_r = detect_sync_impacts(right.t_s, right.accel_mps2, threshold_g=4.5)
    if len(imp_l) >= 2 and len(imp_r) >= 2:
        # Comparaison des intervalles inter-chocs sur les 3 premiers impacts
        k = min(3, len(imp_l), len(imp_r))
        diffs_l = np.diff(imp_l[:k])
        diffs_r = np.diff(imp_r[:k])
        if float(np.max(np.abs(diffs_l - diffs_r))) < 0.08:
            offset_s = float(np.median(np.asarray(imp_r[:k]) - np.asarray(imp_l[:k])))
            return offset_s, "impacts", 0.99

    # Corrélation croisée sur la norme gyroscopique (grille 100 Hz par défaut)
    t_l0 = float(left.t_s[0])
    t_r0 = float(right.t_s[0])
    dur_l = float(left.t_s[-1] - t_l0)
    dur_r = float(right.t_s[-1] - t_r0)
    n_l = max(10, int(np.floor(dur_l / grid_dt_s)) + 1)
    n_r = max(10, int(np.floor(dur_r / grid_dt_s)) + 1)

    grid_l = np.arange(n_l, dtype=np.float64) * grid_dt_s
    grid_r = np.arange(n_r, dtype=np.float64) * grid_dt_s
    g_l = np.interp(grid_l, left.t_s - t_l0, np.linalg.norm(left.gyro_rads, axis=-1))
    g_r = np.interp(grid_r, right.t_s - t_r0, np.linalg.norm(right.gyro_rads, axis=-1))

    g_l = g_l - float(np.mean(g_l))
    g_r = g_r - float(np.mean(g_r))

    max_shift = min(int(round(max_lag_s / grid_dt_s)), min(n_l, n_r) // 2)
    best_score = -1.0
    best_lag = 0
    min_overlap = max(20, min(n_l, n_r) // 3)

    for lag in range(-max_shift, max_shift + 1):
        start_r = max(0, lag)
        end_r = min(n_r, lag + n_l)
        ov = end_r - start_r
        if ov < min_overlap:
            continue
        start_l = start_r - lag
        a = g_l[start_l : start_l + ov]
        b = g_r[start_r:end_r]
        denom = float(np.linalg.norm(a) * np.linalg.norm(b))
        if denom < 1e-6:
            continue
        score = float(np.dot(a, b) / denom)
        if score > best_score:
            best_score = score
            best_lag = lag

    offset_s = float((t_r0 - t_l0) + best_lag * grid_dt_s)
    return offset_s, "xcorr", float(np.clip(best_score, 0.0, 1.0))


def _compute_boot_kinematics(
    imu: ImuStream,
    gps: GpsTrack | None = None,
    fallback_slope_deg: float = 15.0,
) -> tuple[NDArray[np.float64], NDArray[np.float64], NDArray[np.float64], NDArray[np.float64]]:
    """Retourne `(edge_angle_rad, accel_b_mps2, gyro_b_rads, vib_rms_mps2)` pour un pied."""
    cal = calibrate_sensor_to_boot(imu.accel_mps2, imu.gyro_rads)
    accel_b, gyro_b = apply_boot_calibration(imu.accel_mps2, imu.gyro_rads, cal)

    if gps is not None and len(gps.t_s) >= 2:
        normals_gps = estimate_slope_normals_from_gps(gps.t_s, gps.pos_enu_m)
        normals = np.column_stack([
            np.interp(imu.t_s, gps.t_s, normals_gps[:, k]) for k in range(3)
        ])
        normals /= np.maximum(np.linalg.norm(normals, axis=-1, keepdims=True), 1e-9)
        quats = estimate_attitude_mahony(
            imu.t_s, accel_b, gyro_b, t_gps_s=gps.t_s, vel_gps_enu_mps=gps.vel_enu_mps
        )
    else:
        n_pts = len(imu.t_s)
        n_const = slope_normal_from_angles(np.deg2rad(fallback_slope_deg), np.pi / 2.0)
        normals = np.tile(n_const, (n_pts, 1))
        quats = estimate_attitude_mahony(imu.t_s, accel_b, gyro_b)

    rot_wb = quat_to_rotmat(quats)
    boot_forward_enu = rot_wb[:, :, 0]
    boot_up_enu = rot_wb[:, :, 2]
    edge_rad = np.asarray(
        compute_edge_angle(boot_forward_enu, boot_up_enu, normals), dtype=np.float64
    )
    return edge_rad, accel_b, gyro_b, imu.vib_rms_mps2


def analyze_dual_boot(
    left: ImuStream,
    right: ImuStream,
    gps: GpsTrack | None = None,
    fallback_slope_deg: float = 15.0,
) -> DualSessionSummary:
    """Analyse une session synchronisée à 2 capteurs (`SLOPE-L` + `SLOPE-R`)."""
    offset_s, sync_method, sync_conf = align_dual_streams(left, right)

    edge_r, acc_r, gyro_r, vib_r = _compute_boot_kinematics(right, gps, fallback_slope_deg)
    left_aligned = ImuStream(
        t_s=left.t_s + offset_s,
        accel_mps2=left.accel_mps2,
        gyro_rads=left.gyro_rads,
        vib_rms_mps2=left.vib_rms_mps2,
        boot_side=left.boot_side,
    )
    edge_l, acc_l, gyro_l, vib_l = _compute_boot_kinematics(left_aligned, gps, fallback_slope_deg)

    summary_r = segment_turns_and_score(right.t_s, edge_r, acc_r, vib_r)
    summary_l = segment_turns_and_score(left_aligned.t_s, edge_l, acc_l, vib_l)

    # Rééchantillonnage du pied gauche sur la base de temps du pied droit
    t_ref = right.t_s
    edge_r_deg = np.rad2deg(edge_r)
    edge_l_deg = np.rad2deg(np.interp(t_ref, left_aligned.t_s, edge_l))
    load_r_g = np.linalg.norm(acc_r, axis=-1) / GRAVITY_MPS2
    load_l_g = np.interp(t_ref, left_aligned.t_s, np.linalg.norm(acc_l, axis=-1) / GRAVITY_MPS2)
    gz_r_rads = gyro_r[:, 2]
    gz_l_rads = np.interp(t_ref, left_aligned.t_s, gyro_l[:, 2])

    dual_turns: list[DualTurnMetrics] = []
    ref_turns: list[TurnMetrics] = summary_r.turns if len(summary_r.turns) >= len(summary_l.turns) else summary_l.turns

    for turn in ref_turns:
        mask = (t_ref >= turn.t_start_s) & (t_ref <= turn.t_end_s)
        idx = np.flatnonzero(mask)
        if len(idx) < 5:
            continue

        sign = 1.0 if turn.direction == "right" else -1.0
        th_r = sign * edge_r_deg[idx]
        th_l = sign * edge_l_deg[idx]

        # Virage à droite => ski extérieur = GAUCHE, ski intérieur = DROIT
        # Virage à gauche => ski extérieur = DROIT,  ski intérieur = GAUCHE
        if turn.direction == "right":
            th_ext, th_int = th_l, th_r
            load_ext, load_int = load_l_g[idx], load_r_g[idx]
        else:
            th_ext, th_int = th_r, th_l
            load_ext, load_int = load_r_g[idx], load_l_g[idx]

        ext_max = float(np.max(th_ext))
        int_max = float(np.max(th_int))
        if ext_max < 8.0:
            continue

        # 1. Similarité des carres (RMS normalisé sur la durée du virage)
        rms_diff = float(np.sqrt(np.mean((th_ext - th_int) ** 2)))
        edge_sim_pct = float(np.clip(100.0 * (1.0 - rms_diff / max(ext_max, 15.0)), 0.0, 100.0))

        # 2. A-frame : écart d'angle à l'apex (< 0 => ski intérieur moins incliné)
        a_frame_deg = float(int_max - ext_max)

        # 3. Parallélisme des skis : divergence de lacet relatif L vs R intégrée sur le virage
        dt_seg = np.diff(t_ref[idx])
        if len(dt_seg) > 0:
            dyaw_rad = np.cumsum(0.5 * ((gz_l_rads[idx[:-1]] - gz_r_rads[idx[:-1]]) +
                                        (gz_l_rads[idx[1:]] - gz_r_rads[idx[1:]])) * dt_seg)
            max_div_deg = float(np.rad2deg(np.max(np.abs(dyaw_rad))))
        else:
            max_div_deg = 0.0
        # 20° de divergence relative (chasse-neige prononcé) => 0%
        parallel_pct = float(np.clip(100.0 * (1.0 - max_div_deg / 20.0), 0.0, 100.0))

        # 4. Appui ski extérieur autour de l'apex (|theta_ext| >= 50% max)
        apex_rel = th_ext >= (0.5 * ext_max)
        if not np.any(apex_rel):
            apex_rel = np.ones_like(th_ext, dtype=bool)
        mean_ext = float(np.mean(load_ext[apex_rel]))
        mean_int = float(np.mean(load_int[apex_rel]))
        out_bal_pct = float(np.clip(100.0 * mean_ext / max(mean_ext + mean_int, 1e-3), 0.0, 100.0))

        # 5. Early Edging : rapidité d'atteinte de 50% de l'angle max (0.20 => 100%, 0.65 => 0%)
        above_half = np.flatnonzero(th_ext >= 0.5 * ext_max)
        frac_half = float(above_half[0]) / max(1.0, float(len(idx) - 1)) if len(above_half) > 0 else 0.5
        early_pct = float(np.clip(100.0 * (0.65 - frac_half) / 0.45, 0.0, 100.0))

        dual_turns.append(
            DualTurnMetrics(
                turn_index=turn.turn_index,
                direction=turn.direction,
                outside_edge_max_deg=ext_max,
                inside_edge_max_deg=int_max,
                edge_similarity_pct=edge_sim_pct,
                a_frame_deg=a_frame_deg,
                parallel_score_pct=parallel_pct,
                outside_ski_balance_pct=out_bal_pct,
                early_edging_pct=early_pct,
            )
        )

    if not dual_turns:
        return DualSessionSummary(
            offset_l_to_r_s=offset_s,
            sync_method=sync_method,
            sync_confidence=sync_conf,
            summary_r=summary_r,
            summary_l=summary_l,
            dual_turns=[],
            mean_edge_similarity_pct=0.0,
            mean_parallel_score_pct=0.0,
            mean_outside_balance_pct=50.0,
            mean_early_edging_pct=0.0,
            mean_a_frame_deg=0.0,
        )

    return DualSessionSummary(
        offset_l_to_r_s=offset_s,
        sync_method=sync_method,
        sync_confidence=sync_conf,
        summary_r=summary_r,
        summary_l=summary_l,
        dual_turns=dual_turns,
        mean_edge_similarity_pct=float(np.mean([t.edge_similarity_pct for t in dual_turns])),
        mean_parallel_score_pct=float(np.mean([t.parallel_score_pct for t in dual_turns])),
        mean_outside_balance_pct=float(np.mean([t.outside_ski_balance_pct for t in dual_turns])),
        mean_early_edging_pct=float(np.mean([t.early_edging_pct for t in dual_turns])),
        mean_a_frame_deg=float(np.mean([t.a_frame_deg for t in dual_turns])),
    )
