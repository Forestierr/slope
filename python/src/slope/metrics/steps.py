"""Détection des pas et cadence de marche en chaussures de ski (`docs/model.md` § 6.1)."""

from __future__ import annotations

from dataclasses import dataclass

import numpy as np
from numpy.typing import NDArray

from slope import GRAVITY_MPS2


@dataclass(frozen=True)
class WalkStepEvent:
    """Foulée individuelle (cycle complet du pied instrumenté = 2 pas bipèdes)."""

    stride_index: int
    t_swing_s: float         # Instant du pic de balancement avant du tibia (omega_Y < 0)
    t_heel_strike_s: float   # Instant du choc talon au sol
    swing_pitch_dps: float   # Vitesse angulaire pic de balancement (deg/s, < 0 vers l'avant)
    heel_strike_g: float     # Pic d'accélération au posé talon (g)
    stride_duration_s: float # Intervalle depuis la foulée précédente (0.0 pour la 1re d'un bloc)


@dataclass(frozen=True)
class WalkStepSummary:
    """Synthèse de marche sur une session (chaussures de ski, portage, transitions)."""

    strides_count: int              # Nombre de foulées du pied équipé
    estimated_steps_count: int      # Nombre estimé de pas totaux (2 × foulées en mono-capteur)
    walk_duration_s: float          # Durée cumulée des phases de marche active (s)
    mean_cadence_spm: float         # Cadence moyenne en pas/min (bipède)
    mean_heel_strike_g: float       # Pic d'impact moyen au talon (g)
    events: list[WalkStepEvent]
    walk_mask: NDArray[np.bool_]    # Masque temporel des phases de marche validées


def detect_walking_steps(
    t_s: NDArray[np.float64],
    accel_b_mps2: NDArray[np.float64],
    gyro_b_rads: NDArray[np.float64],
    *,
    vib_rms_mps2: NDArray[np.float64] | None = None,
    speed_mps: NDArray[np.float64] | None = None,
    walk_mask: NDArray[np.bool_] | None = None,
    max_walk_speed_mps: float = 2.5,
    min_swing_pitch_rads: float = 1.4,
    min_heel_strike_g: float = 1.35,
    min_stride_s: float = 0.65,
    max_stride_s: float = 2.8,
    min_bout_strides: int = 2,
) -> WalkStepSummary:
    """Détecte les pas de marche en chaussures de ski à partir du cycle balancement + choc talon.

    Signature biomécanique validée sur données terrain (chaussure de ski rigide) :
      1. **Balancement avant (*swing*)** : rotation négative autour de `Y_B` (`omega_Y < -1,4 rad/s`,
         soit `~80–270 °/s`) pendant `0,10 à 0,70 s` avec vibration neige quasi nulle (`E_vib < 80 mg`).
      2. **Posé talon (*heel strike*)** : pic d'accélération `>= 1,35 g` (typiquement `2,5–5 g`)
         dans les `0,55 s` suivant le pic de balancement.
      3. **Régularité en rafale** : regroupement en séquences d'au moins `min_bout_strides` foulées
         consécutives espacées de `0,65 à 2,8 s` (exclut les coups isolés / déchaussages).
    """
    n = len(t_s)
    empty_mask = np.zeros(n, dtype=np.bool_)
    if n < 30:
        return WalkStepSummary(0, 0, 0.0, 0.0, 0.0, [], empty_mask)

    acc_g = np.linalg.norm(accel_b_mps2, axis=-1) / GRAVITY_MPS2
    gy = gyro_b_rads[:, 1]
    vib_g = (
        vib_rms_mps2 / GRAVITY_MPS2
        if vib_rms_mps2 is not None and len(vib_rms_mps2) == n
        else None
    )

    allowed = np.ones(n, dtype=np.bool_)
    if walk_mask is not None and len(walk_mask) == n:
        allowed &= walk_mask
    if speed_mps is not None and len(speed_mps) == n:
        allowed &= speed_mps <= max_walk_speed_mps

    # En mode IMU seul (sans vitesse GPS), exclure les fenêtres à forte vibration neige continue
    if speed_mps is None and walk_mask is None and vib_g is not None:
        dt_med = float(np.median(np.diff(t_s))) if n > 1 else 0.01
        win = max(5, int(round(1.5 / max(dt_med, 1e-4))))
        csum = np.cumsum(np.insert(vib_g, 0, 0.0))
        idx = np.arange(1, n + 1)
        i0 = np.maximum(0, idx - win)
        vib_mean_win = (csum[idx] - csum[i0]) / (idx - i0)
        allowed &= vib_mean_win < 0.30

    # 1. Extraction des foulées candidates (swing + heel strike)
    # Tuple: (i_start, pk_idx, hs_idx, t_swing, t_hs, swing_dps, hs_g)
    candidates: list[tuple[int, int, int, float, float, float, float]] = []
    i = 0
    while i < n:
        if not (allowed[i] and gy[i] <= -min_swing_pitch_rads):
            i += 1
            continue
        j = i
        while j < n and gy[j] <= -0.5 * min_swing_pitch_rads and (j == i or (t_s[j] - t_s[j - 1]) <= 0.15):
            j += 1
        end_idx = min(j, n - 1)
        swing_dur = float(t_s[end_idx] - t_s[i])
        if 0.08 <= swing_dur <= 0.70:
            pk = i + int(np.argmin(gy[i : end_idx + 1]))
            t_pk = float(t_s[pk])
            swing_ok = True
            if vib_g is not None:
                if float(np.median(vib_g[i : end_idx + 1])) > 0.08:
                    swing_ok = False
            if swing_ok:
                hs_end = int(np.searchsorted(t_s, t_pk + 0.55, side="right"))
                if hs_end > pk + 1:
                    hs_rel = int(np.argmax(acc_g[pk:hs_end]))
                    hs_idx = pk + hs_rel
                    hs_g = float(acc_g[hs_idx])
                    if hs_g >= min_heel_strike_g:
                        if not candidates or (t_pk - candidates[-1][3]) >= min_stride_s:
                            candidates.append(
                                (i, pk, hs_idx, t_pk, float(t_s[hs_idx]), float(np.rad2deg(gy[pk])), hs_g)
                            )
        i = max(j, i + 1)

    if not candidates:
        return WalkStepSummary(0, 0, 0.0, 0.0, 0.0, [], empty_mask)

    # 2. Filtrage en séquences rythmiques de marche (>= min_bout_strides foulées consécutives)
    events: list[WalkStepEvent] = []
    detected_mask = np.zeros(n, dtype=np.bool_)
    bout_durations_s: list[float] = []
    stride_intervals_s: list[float] = []

    k = 0
    while k < len(candidates):
        m = k
        while m + 1 < len(candidates) and (candidates[m + 1][3] - candidates[m][3]) <= max_stride_s:
            m += 1
        bout_len = m - k + 1
        if bout_len >= min_bout_strides:
            t_b0 = candidates[k][3]
            t_b1 = candidates[m][4]
            bout_durations_s.append(max(0.0, t_b1 - t_b0))
            idx0 = candidates[k][0]
            idx1 = min(n - 1, candidates[m][2])
            detected_mask[idx0 : idx1 + 1] = True
            for p in range(k, m + 1):
                _, _, _, t_sw, t_hs, sw_dps, hs_g = candidates[p]
                s_dur = float(t_sw - candidates[p - 1][3]) if p > k else 0.0
                if s_dur > 0.0:
                    stride_intervals_s.append(s_dur)
                events.append(
                    WalkStepEvent(
                        stride_index=len(events) + 1,
                        t_swing_s=t_sw,
                        t_heel_strike_s=t_hs,
                        swing_pitch_dps=sw_dps,
                        heel_strike_g=hs_g,
                        stride_duration_s=s_dur,
                    )
                )
        k = m + 1

    if not events:
        return WalkStepSummary(0, 0, 0.0, 0.0, 0.0, [], empty_mask)

    strides = len(events)
    med_stride = float(np.median(stride_intervals_s)) if stride_intervals_s else 1.4
    cadence_spm = (2.0 * 60.0 / med_stride) if med_stride > 1e-3 else 0.0
    mean_hs = float(np.mean([e.heel_strike_g for e in events]))
    walk_dur = float(sum(bout_durations_s))

    return WalkStepSummary(
        strides_count=strides,
        estimated_steps_count=strides * 2,
        walk_duration_s=walk_dur,
        mean_cadence_spm=cadence_spm,
        mean_heel_strike_g=mean_hs,
        events=events,
        walk_mask=detected_mask,
    )
