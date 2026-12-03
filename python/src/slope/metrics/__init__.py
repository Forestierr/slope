"""Segmentation d'état, découpage des virages et calcul du Score Slope (`docs/model.md` § 6-7)."""

from __future__ import annotations

from dataclasses import dataclass
from enum import StrEnum

import numpy as np
from numpy.typing import NDArray

from slope import GRAVITY_MPS2


class ActivityState(StrEnum):
    """États macroscopiques d'une sortie de ski."""

    IDLE = "idle"
    WALK = "walk"
    LIFT = "lift"
    SKIING = "skiing"


@dataclass(frozen=True)
class TurnMetrics:
    """Indicateurs biomécaniques d'un virage individuel."""

    turn_index: int
    direction: str                  # "right" (theta > 0) ou "left" (theta < 0)
    t_start_s: float
    t_apex_s: float
    t_end_s: float
    duration_s: float
    max_edge_angle_deg: float       # |theta_carre|_max à l'apex (degrés)
    peak_edge_rate_degs: float      # Vitesse max de prise de carre en initiation (deg/s)
    mean_load_g: float              # Charge apparente moyenne ||a|| / g0 autour de l'apex
    mean_vib_rms_g: float           # Vibration haute fréquence moyenne (50-190 Hz) en g
    carving_index: float            # Pureté du coupé dans [0.0, 1.0]


@dataclass(frozen=True)
class SessionSummary:
    """Synthèse technique globale d'une descente."""

    turns: list[TurnMetrics]
    mean_max_edge_deg: float
    mean_carving_index: float
    symmetry_score: float           # [0.0, 1.0] (équilibre angles max Gauche vs Droite)
    rhythm_score: float             # [0.0, 1.0] (régularité des durées de virage)
    slope_score: float              # Score global Slope sur [0, 100]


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


def segment_turns_and_score(
    t_s: NDArray[np.float64],
    edge_angle_rad: NDArray[np.float64],
    accel_b_mps2: NDArray[np.float64],
    vib_rms_mps2: NDArray[np.float64],
    active_mask: NDArray[np.bool_] | None = None,
    hysteresis_deg: float = 5.0,
    min_turn_duration_s: float = 0.35,
    min_peak_edge_deg: float = 12.0,
    carving_gamma: float = 0.22,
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
    """
    n = len(t_s)
    if n < 10:
        return SessionSummary([], 0.0, 0.0, 0.0, 0.0, 0.0)

    theta_deg = np.rad2deg(_smooth_moving_average(edge_angle_rad, half_win=4))
    theta_rate_degs = np.gradient(theta_deg, t_s)
    accel_g = np.linalg.norm(accel_b_mps2, axis=-1) / GRAVITY_MPS2
    vib_g = vib_rms_mps2 / GRAVITY_MPS2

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
    for i0, i1, sign in raw_segments:
        dur = float(t_s[i1] - t_s[i0])
        if dur < min_turn_duration_s or i1 <= i0 + 3:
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

        # Indice de Carving : ratio vibration HF / charge normale
        ratio = mean_vib / max(1e-3, carving_gamma * mean_load)
        carve_idx = float(np.clip(1.0 - ratio, 0.0, 1.0))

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
    if len(durations) >= 2:
        cv_dur = float(np.std(durations) / max(float(np.mean(durations)), 1e-3))
        rhythm = float(np.clip(1.0 - cv_dur, 0.0, 1.0))
    else:
        rhythm = 0.8

    # Normalisation des sous-scores (60° de prise de carre soutenue ~ 100% d'engagement)
    s_angle = float(np.clip(mean_edge / 60.0, 0.0, 1.0))
    s_carve = mean_carve
    s_rhythm = rhythm
    s_sym = symmetry

    slope_score = 100.0 * (0.30 * s_angle + 0.30 * s_carve + 0.20 * s_rhythm + 0.20 * s_sym)
    return SessionSummary(
        turns=turns,
        mean_max_edge_deg=mean_edge,
        mean_carving_index=mean_carve,
        symmetry_score=symmetry,
        rhythm_score=rhythm,
        slope_score=float(slope_score),
    )
