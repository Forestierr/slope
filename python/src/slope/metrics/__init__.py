"""Segmentation d'état, découpage des virages et calcul du Score Slope (`docs/model.md` § 6-7)."""

from __future__ import annotations

from dataclasses import dataclass
from enum import StrEnum

import numpy as np
from numpy.typing import NDArray

from slope import GRAVITY_MPS2

# Plafond pédagogique et sécurité pour la cible d'angle de carre par niveau (docs/model.md § 7.2)
LEVEL_TARGET_EDGE_DEG: dict[int, float] = {
    1: 25.0,
    2: 38.0,
    3: 52.0,
    4: 65.0,
}


class ActivityState(StrEnum):
    """États macroscopiques d'une sortie de ski."""

    IDLE = "idle"
    WALK = "walk"
    LIFT = "lift"
    SKIING = "skiing"


@dataclass(frozen=True)
class TurnMetrics:
    """Indicateurs biomécaniques d'un virage individuel (mono-capteur + contexte)."""

    turn_index: int
    direction: str                          # "right" (theta > 0) ou "left" (theta < 0)
    t_start_s: float
    t_apex_s: float
    t_end_s: float
    duration_s: float
    max_edge_angle_deg: float               # |theta_carre|_max à l'apex (degrés)
    peak_edge_rate_degs: float              # Vitesse max de prise de carre en initiation (deg/s)
    mean_load_g: float                      # Charge apparente moyenne ||a|| / g0 autour de l'apex
    mean_vib_rms_g: float                   # Vibration haute fréquence moyenne (50-190 Hz) en g
    carving_index: float                    # Pureté du coupé dans [0.0, 1.0]
    # --- Nouvelles features Piste (docs/model.md § 7.1) ---
    t_flat_s: float = 0.0                   # Durée continue à plat (|theta| < 5°) avant/sur la transition
    t_engage_rel: float | None = None       # (t_{|theta|>15°} - t_ligne_de_pente) / T_virage (>0 = tardif)
    measured_radius_m: float | None = None  # Rayon mesuré R = v² / a_lat (m)
    skid_ratio: float | None = None         # R_mesuré / (r_sidecut * cos(theta_max))
    fore_aft_pitch_deg: float | None = None # Tangage relatif du tibia à l'apex (<0 = position reculée)
    load_rise_time_s: float = 0.0           # Temps de montée de ||a|| jusqu'à son pic (s)
    load_jerk_rms_gs: float = 0.0           # RMS de d(||a||/g)/dt en mise en charge (g/s)
    mean_speed_mps: float | None = None     # Vitesse moyenne sur le virage (m/s)
    mean_slope_deg: float | None = None     # Pente locale moyenne sur le virage (degrés)
    vib_norm_speed_g: float | None = None   # E_vib normalisé à vitesse de référence 10 m/s (g)


@dataclass(frozen=True)
class SessionSummary:
    """Synthèse technique globale d'une descente avec sous-scores toujours visibles."""

    turns: list[TurnMetrics]
    mean_max_edge_deg: float
    mean_carving_index: float
    symmetry_score: float                   # [0.0, 1.0] (équilibre angles max Gauche vs Droite)
    rhythm_score: float                     # [0.0, 1.0] (régularité des durées de virage)
    slope_score: float                      # Score global Slope sur [0, 100]
    # Sous-scores explicites (docs/model.md § 7.2 : jamais masqués derrière un score unique)
    subscore_angle: float = 0.0             # [0.0, 1.0] plafonné selon le niveau
    subscore_carve: float = 0.0             # [0.0, 1.0]
    subscore_transition: float = 0.0        # [0.0, 1.0]
    subscore_symmetry: float = 0.0          # [0.0, 1.0]
    mean_slope_deg: float | None = None
    mean_speed_mps: float | None = None
    applied_level_cap: int | None = None


def classify_activity(
    t_s: NDArray[np.float64],
    gyro_b_rads: NDArray[np.float64],
    t_gps_s: NDArray[np.float64] | None = None,
    vel_gps_enu_mps: NDArray[np.float64] | None = None,
    window_s: float = 2.0,
) -> list[ActivityState]:
    """Classifie chaque échantillon en `IDLE`, `LIFT`, `WALK` ou `SKIING`."""
    n = len(t_s)
    if n == 0:
        return []

    dt = float(np.median(np.diff(t_s))) if n > 1 else 0.01
    win = max(1, int(round(window_s / max(dt, 1e-4))))

    omega_sq = np.sum(gyro_b_rads**2, axis=-1)
    csum = np.cumsum(np.insert(omega_sq, 0, 0.0))
    idx = np.arange(1, n + 1)
    i0 = np.maximum(0, idx - win)
    omega_rms = np.sqrt((csum[idx] - csum[i0]) / (idx - i0))

    if t_gps_s is not None and vel_gps_enu_mps is not None and len(t_gps_s) >= 2:
        ve = np.interp(t_s, t_gps_s, vel_gps_enu_mps[:, 0])
        vn = np.interp(t_s, t_gps_s, vel_gps_enu_mps[:, 1])
        vu = np.interp(t_s, t_gps_s, vel_gps_enu_mps[:, 2])
        v_horiz = np.hypot(ve, vn)
    else:
        v_horiz = np.where(omega_rms > 0.15, 8.0, 0.0)
        vu = np.where(omega_rms > 0.15, -2.0, 0.0)

    states: list[ActivityState] = []
    for i in range(n):
        if omega_rms[i] < 0.08 and v_horiz[i] < 0.8:
            states.append(ActivityState.IDLE)
        elif vu[i] > 0.4 and 1.5 <= v_horiz[i] <= 7.5 and omega_rms[i] < 0.25:
            states.append(ActivityState.LIFT)
        elif v_horiz[i] < 2.2 and abs(vu[i]) < 0.4:
            states.append(ActivityState.WALK)
        else:
            states.append(ActivityState.SKIING)
    return states


def _smooth_moving_average(x: NDArray[np.float64], half_win: int = 4) -> NDArray[np.float64]:
    """Lissage symétrique léger (~80 ms à 104 Hz) sans déphasage pour la segmentation."""
    if len(x) < 2 * half_win + 1:
        return x.copy()
    kernel = np.ones(2 * half_win + 1, dtype=np.float64) / (2 * half_win + 1)
    return np.convolve(x, kernel, mode="same")


def _fall_line_unit_vectors(slope_normals_enu: NDArray[np.float64]) -> tuple[NDArray[np.float64], NDArray[np.bool_]]:
    """Calcule la direction unitaire descendante de la ligne de plus grande pente depuis `n_piste`."""
    ne = slope_normals_enu[:, 0]
    nn = slope_normals_enu[:, 1]
    nu = slope_normals_enu[:, 2]
    horiz_sq = ne * ne + nn * nn
    d_fall = np.column_stack([ne * nu, nn * nu, -horiz_sq])
    norms = np.linalg.norm(d_fall, axis=-1)
    valid = norms > 1e-3
    safe_norms = np.where(valid, norms, 1.0)
    d_fall = d_fall / safe_norms[:, None]
    return d_fall, valid


def segment_turns_and_score(
    t_s: NDArray[np.float64],
    edge_angle_rad: NDArray[np.float64],
    accel_b_mps2: NDArray[np.float64],
    vib_rms_mps2: NDArray[np.float64],
    active_mask: NDArray[np.bool_] | None = None,
    hysteresis_deg: float = 5.0,
    min_turn_duration_s: float = 0.35,
    max_turn_duration_s: float = 8.0,
    min_peak_edge_deg: float = 12.0,
    carving_gamma: float = 1.15,
    *,
    rot_wb: NDArray[np.float64] | None = None,
    slope_normals_enu: NDArray[np.float64] | None = None,
    speed_mps: NDArray[np.float64] | None = None,
    gyro_b_rads: NDArray[np.float64] | None = None,
    ski_sidecut_radius_m: float | None = None,
    static_pitch_rad: float = 0.0,
    skier_level: int | None = None,
    flat_threshold_deg: float = 5.0,
    engage_threshold_deg: float = 15.0,
) -> SessionSummary:
    """Segmente les virages avec hystérésis et calcule toutes les métriques et le Score Slope.

    Args:
        t_s: Timestamps à 104 Hz en secondes.
        edge_angle_rad: Angle de carre 3D signé en radians (>0 droite, <0 gauche).
        accel_b_mps2: Accélération dans le repère chaussure en m/s².
        vib_rms_mps2: Énergie vibratoire RMS (50-190 Hz) en m/s².
        active_mask: Masque booléen optionnel indiquant les instants en état `SKIING`.
        hysteresis_deg: Seuil d'hystérésis autour de 0° en degrés (défaut 5°).
        min_turn_duration_s: Durée minimale d'un virage valide (défaut 0.35 s).
        min_peak_edge_deg: Angle de carre minimal à l'apex pour valider un virage (défaut 12°).
        carving_gamma: Constante de normalisation vibratoire `E_vib / (gamma * ||a||)`.
        rot_wb: Matrices de rotation `R_{W <- B}` optionnelles de forme `(N, 3, 3)`.
        slope_normals_enu: Normales locales à la piste `n_piste` optionnelles `(N, 3)`.
        speed_mps: Vitesse d'avancement optionnelle `(N,)` en m/s (Doppler GPS).
        gyro_b_rads: Vitesse angulaire dans le repère boot optionnelle `(N, 3)` en rad/s.
        ski_sidecut_radius_m: Rayon de courbure du ski `r_sidecut` en mètres (pour `skid_ratio`).
        static_pitch_rad: Tangage statique d'étalonnage du tibia en radians (défaut 0.0).
        skier_level: Niveau 1..4 pour plafonner `subscore_angle` (sécurité, défaut None = 60°).
        flat_threshold_deg: Seuil |theta| définissant le ski à plat pour `t_flat_s` (défaut 5°).
        engage_threshold_deg: Seuil |theta| d'engagement de carre pour `t_engage_rel` (défaut 15°).
    """
    n = len(t_s)
    if n < 10:
        return SessionSummary([], 0.0, 0.0, 0.0, 0.0, 0.0)

    theta_deg = np.rad2deg(_smooth_moving_average(edge_angle_rad, half_win=4))
    theta_rate_degs = np.gradient(theta_deg, t_s)
    accel_g = np.linalg.norm(accel_b_mps2, axis=-1) / GRAVITY_MPS2
    load_jerk_gs = np.gradient(accel_g, t_s)
    vib_g = vib_rms_mps2 / GRAVITY_MPS2

    # Pré-calculs vectorisés pour les features géométriques 3D si disponibles
    has_geo = rot_wb is not None and slope_normals_enu is not None
    if has_geo:
        assert rot_wb is not None and slope_normals_enu is not None
        boot_fwd = rot_wb[:, :, 0]
        d_fall, fall_valid = _fall_line_unit_vectors(slope_normals_enu)
        # Accélération cinématique mondiale : a_kin = R_{W<-B} a_B - g0 U
        acc_w = np.einsum("nij,nj->ni", rot_wb, accel_b_mps2)
        acc_kin_w = acc_w - np.array([0.0, 0.0, GRAVITY_MPS2], dtype=np.float64)
        # Axe latéral dans le plan de la piste : y_flat = normalize(n_piste x u_B)
        y_flat = np.cross(slope_normals_enu, boot_fwd)
        y_flat_norm = np.maximum(np.linalg.norm(y_flat, axis=-1, keepdims=True), 1e-6)
        y_flat = y_flat / y_flat_norm
        a_lat_mps2 = np.abs(np.sum(acc_kin_w * y_flat, axis=-1))
        # Tangage relatif du tibia par rapport à la piste (>0 = appui languette, <0 = reculé)
        pitch_rad = np.arcsin(np.clip(-np.sum(boot_fwd * slope_normals_enu, axis=-1), -1.0, 1.0))
        rel_pitch_deg = np.rad2deg(pitch_rad - static_pitch_rad)
        slope_deg_arr = np.rad2deg(np.arccos(np.clip(slope_normals_enu[:, 2], -1.0, 1.0)))
        if gyro_b_rads is not None:
            gyro_w = np.einsum("nij,nj->ni", rot_wb, gyro_b_rads)
            omega_slope_rads = np.abs(np.sum(gyro_w * slope_normals_enu, axis=-1))
        else:
            omega_slope_rads = None
    else:
        boot_fwd = None
        d_fall = None
        fall_valid = None
        a_lat_mps2 = None
        rel_pitch_deg = None
        slope_deg_arr = (
            np.rad2deg(np.arccos(np.clip(slope_normals_enu[:, 2], -1.0, 1.0)))
            if slope_normals_enu is not None
            else None
        )
        omega_slope_rads = None

    # Machine à états d'hystérésis : -1 (virage gauche), 0 (neutre), +1 (virage droit)
    state = 0
    seg_start = 0
    raw_segments: list[tuple[int, int, int]] = []

    for i in range(n):
        if active_mask is not None and not bool(active_mask[i]):
            if state != 0 and i > seg_start + 3:
                raw_segments.append((seg_start, i - 1, state))
            state = 0
            continue

        val = float(theta_deg[i])
        if state == 0:
            if val >= hysteresis_deg:
                state = 1
                seg_start = i
            elif val <= -hysteresis_deg:
                state = -1
                seg_start = i
        elif state == 1:
            if val <= -hysteresis_deg:
                peak_idx = seg_start + int(np.argmax(theta_deg[seg_start : i + 1]))
                zero_idx = peak_idx + int(np.argmin(np.abs(theta_deg[peak_idx : i + 1])))
                raw_segments.append((seg_start, zero_idx, 1))
                state = -1
                seg_start = zero_idx
        elif state == -1:
            if val >= hysteresis_deg:
                peak_idx = seg_start + int(np.argmin(theta_deg[seg_start : i + 1]))
                zero_idx = peak_idx + int(np.argmin(np.abs(theta_deg[peak_idx : i + 1])))
                raw_segments.append((seg_start, zero_idx, -1))
                state = 1
                seg_start = zero_idx

    if state != 0 and (n - 1 - seg_start) >= 5:
        raw_segments.append((seg_start, n - 1, state))

    turns: list[TurnMetrics] = []
    abs_theta_deg = np.abs(theta_deg)

    for seg_k, (i0, i1, sign) in enumerate(raw_segments):
        dur = float(t_s[i1] - t_s[i0])
        if dur < min_turn_duration_s or dur > max_turn_duration_s or i1 <= i0 + 3:
            continue

        seg_abs = sign * theta_deg[i0 : i1 + 1]
        peak_rel = int(np.argmax(seg_abs))
        max_edge = float(seg_abs[peak_rel])
        if max_edge < min_peak_edge_deg:
            continue

        i_apex = i0 + peak_rel
        # Phase d'initiation : du début du virage jusqu'à l'apex
        init_rates = np.abs(theta_rate_degs[i0 : max(i0 + 2, i_apex + 1)])
        peak_rate = float(np.max(init_rates))

        # Zone de conduite (Apex : |theta| >= 50% de max_edge)
        apex_mask_rel = seg_abs >= (0.5 * max_edge)
        apex_indices = np.arange(i0, i1 + 1)[apex_mask_rel]
        if len(apex_indices) == 0:
            apex_indices = np.array([i_apex])

        mean_load = float(np.mean(accel_g[apex_indices]))
        mean_vib = float(np.mean(vib_g[apex_indices]))

        # Contexte vitesse et normalisation vitesse de E_vib (référence 10 m/s)
        mean_spd: float | None = None
        vib_norm_spd: float | None = None
        if speed_mps is not None:
            mean_spd = float(np.mean(speed_mps[apex_indices]))
            speed_factor = float(np.clip(mean_spd / 10.0, 0.6, 1.8))
            vib_norm_spd = float(mean_vib / max(mean_spd / 10.0, 0.5))
        else:
            speed_factor = 1.0

        # Indice de Carving : ratio vibration HF (50-190 Hz) / (gamma * charge * facteur vitesse)
        # Calibré sur vraie neige hivernale (Gryon : gamma = 1.15 ; carving ~0.3-0.5, dérapage >1.1)
        ratio = mean_vib / max(1e-3, carving_gamma * mean_load * speed_factor)
        carve_idx = float(np.clip(1.0 - ratio, 0.0, 1.0))

        # Temps à plat à cheval sur la transition d'entrée (|theta| < flat_threshold_deg)
        if seg_k > 0:
            prev_i0 = raw_segments[seg_k - 1][0]
            # Avancer depuis i0 jusqu'à sortir de la zone plate
            j_right = i0
            while j_right < i_apex and abs_theta_deg[j_right] < flat_threshold_deg:
                j_right += 1
            # Reculer depuis i0 tant qu'on est dans la zone plate de fin du virage précédent
            j_left = i0
            while j_left > prev_i0 and abs_theta_deg[j_left - 1] < flat_threshold_deg:
                j_left -= 1
            t_flat = float(max(0.0, t_s[j_right] - t_s[j_left]))
        else:
            t_flat = 0.0

        # Progressivité de charge : temps de montée et jerk RMS jusqu'au pic de ||a||
        seg_load = accel_g[i0 : i1 + 1]
        load_peak_rel = int(np.argmax(seg_load))
        i_load_peak = i0 + load_peak_rel
        load_rise_s = float(max(0.0, t_s[i_load_peak] - t_s[i0]))
        if i_load_peak > i0 + 1:
            load_jerk = float(np.sqrt(np.mean(load_jerk_gs[i0 : i_load_peak + 1] ** 2)))
        else:
            load_jerk = 0.0

        mean_slp: float | None = None
        if slope_deg_arr is not None:
            mean_slp = float(np.mean(slope_deg_arr[i0 : i1 + 1]))

        # Engagement relatif par rapport à la ligne de pente : t_engage = (t_{|theta|>15°} - t_fall) / T
        t_engage_rel: float | None = None
        if has_geo and boot_fwd is not None and d_fall is not None and fall_valid is not None:
            seg_valid_fall = fall_valid[i0 : i1 + 1]
            if np.any(seg_valid_fall):
                align = np.sum(boot_fwd[i0 : i1 + 1] * d_fall[i0 : i1 + 1], axis=-1)
                i_fall = i0 + int(np.argmax(align))
                above_eng = np.flatnonzero(seg_abs >= engage_threshold_deg)
                if len(above_eng) > 0:
                    i_eng = i0 + int(above_eng[0])
                    t_engage_rel = float((t_s[i_eng] - t_s[i_fall]) / max(dur, 1e-3))

        # Rayon mesuré R = v² / a_lat (fallback v / omega_slope) et skid_ratio
        measured_r: float | None = None
        skid_ratio: float | None = None
        if mean_spd is not None and mean_spd >= 2.0:
            r_candidates: list[float] = []
            if a_lat_mps2 is not None:
                a_lat_apex = float(np.mean(a_lat_mps2[apex_indices]))
                if a_lat_apex >= 0.8:
                    r_candidates.append(float((mean_spd**2) / a_lat_apex))
            if omega_slope_rads is not None:
                om_apex = float(np.mean(omega_slope_rads[apex_indices]))
                if om_apex >= 0.08:
                    r_candidates.append(float(mean_spd / om_apex))
            if r_candidates:
                measured_r = float(r_candidates[0])
                if ski_sidecut_radius_m is not None and ski_sidecut_radius_m > 1.0:
                    cos_th = max(float(np.cos(np.deg2rad(max_edge))), 0.15)
                    r_theo = ski_sidecut_radius_m * cos_th
                    skid_ratio = float(measured_r / r_theo)

        # Tangage relatif du tibia à l'apex (Fore/Aft)
        fore_aft_deg: float | None = None
        if rel_pitch_deg is not None:
            fore_aft_deg = float(np.mean(rel_pitch_deg[apex_indices]))

        turns.append(
            TurnMetrics(
                turn_index=len(turns) + 1,
                direction="right" if sign > 0 else "left",
                t_start_s=float(t_s[i0]),
                t_apex_s=float(t_s[i_apex]),
                t_end_s=float(t_s[i1]),
                duration_s=dur,
                max_edge_angle_deg=max_edge,
                peak_edge_rate_degs=peak_rate,
                mean_load_g=mean_load,
                mean_vib_rms_g=mean_vib,
                carving_index=carve_idx,
                t_flat_s=t_flat,
                t_engage_rel=t_engage_rel,
                measured_radius_m=measured_r,
                skid_ratio=skid_ratio,
                fore_aft_pitch_deg=fore_aft_deg,
                load_rise_time_s=load_rise_s,
                load_jerk_rms_gs=load_jerk,
                mean_speed_mps=mean_spd,
                mean_slope_deg=mean_slp,
                vib_norm_speed_g=vib_norm_spd,
            )
        )

    if not turns:
        return SessionSummary([], 0.0, 0.0, 0.0, 0.0, 0.0)

    mean_edge = float(np.mean([t.max_edge_angle_deg for t in turns]))
    mean_carve = float(np.mean([t.carving_index for t in turns]))

    left_angles = [t.max_edge_angle_deg for t in turns if t.direction == "left"]
    right_angles = [t.max_edge_angle_deg for t in turns if t.direction == "right"]
    if left_angles and right_angles:
        ml = float(np.mean(left_angles))
        mr = float(np.mean(right_angles))
        symmetry = float(np.clip(1.0 - abs(ml - mr) / max(ml, mr, 1e-3), 0.0, 1.0))
    else:
        symmetry = 0.8

    durations = np.array([t.duration_s for t in turns], dtype=np.float64)
    if len(durations) >= 6:
        # Estimateur robuste (IQR normalisé / médiane) : résiste aux rares transitions atypiques
        # ou changements de piste sur une journée complète
        q25, q50, q75 = np.percentile(durations, [25.0, 50.0, 75.0])
        robust_std = 0.7413 * float(q75 - q25)
        cv_dur = robust_std / max(float(q50), 1e-3)
        rhythm = float(np.clip(1.0 - cv_dur, 0.0, 1.0))
    elif len(durations) >= 2:
        cv_dur = float(np.std(durations) / max(float(np.mean(durations)), 1e-3))
        rhythm = float(np.clip(1.0 - cv_dur, 0.0, 1.0))
    else:
        rhythm = 0.8

    # Plafonnement de l'angle cible selon le niveau (sécurité : ne jamais pousser au-delà du niveau)
    level_key = int(np.clip(skier_level, 1, 4)) if skier_level is not None else None
    target_edge_deg = LEVEL_TARGET_EDGE_DEG[level_key] if level_key is not None else 60.0
    s_angle = float(np.clip(mean_edge / target_edge_deg, 0.0, 1.0))
    s_carve = mean_carve
    s_rhythm = rhythm
    s_sym = symmetry

    slope_score = 100.0 * (0.30 * s_angle + 0.30 * s_carve + 0.20 * s_rhythm + 0.20 * s_sym)

    valid_slopes = [t.mean_slope_deg for t in turns if t.mean_slope_deg is not None]
    valid_speeds = [t.mean_speed_mps for t in turns if t.mean_speed_mps is not None]

    return SessionSummary(
        turns=turns,
        mean_max_edge_deg=mean_edge,
        mean_carving_index=mean_carve,
        symmetry_score=symmetry,
        rhythm_score=rhythm,
        slope_score=float(slope_score),
        subscore_angle=s_angle,
        subscore_carve=s_carve,
        subscore_transition=s_rhythm,
        subscore_symmetry=s_sym,
        mean_slope_deg=float(np.mean(valid_slopes)) if valid_slopes else None,
        mean_speed_mps=float(np.mean(valid_speeds)) if valid_speeds else None,
        applied_level_cap=level_key,
    )
