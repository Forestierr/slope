"""Détection de chutes à vocation télémétrique (impact brutal + arrêt prolongé, hors saut)."""

from __future__ import annotations

from dataclasses import dataclass

import numpy as np
from numpy.typing import NDArray

from slope import GRAVITY_MPS2


@dataclass(frozen=True)
class FallEvent:
    """Événement de chute détecté dans une session de ski (télémétrie uniquement)."""

    fall_index: int
    t_impact_s: float
    impact_g: float
    post_still_s: float
    pre_vib_mg: float
    cause_hint: str


def detect_falls(
    t_s: NDArray[np.float64],
    accel_b_mps2: NDArray[np.float64],
    gyro_b_rads: NDArray[np.float64],
    vib_rms_mps2: NDArray[np.float64] | None = None,
    speed_mps: NDArray[np.float64] | None = None,
    impact_threshold_g: float = 6.0,
    still_window_s: float = 3.0,
    cooldown_s: float = 8.0,
    *,
    active_mask: NDArray[np.bool_] | None = None,
    min_pre_speed_mps: float = 2.5,
    min_pre_gyro_rads: float = 0.35,
) -> list[FallEvent]:
    """Détecte les chutes en combinant pic d'impact et immobilisation prolongée post-choc.

    Critères discriminants :
    - Face à un saut : après un saut, le skieur continue à glisser et tourner ; après une chute,
      l'impact (>= 6 g) est suivi sous 1,5 s d'un arrêt quasi-complet (>= 3 s).
    - Face à la marche / déchaussage : le skieur doit être en phase de glisse active juste avant
      l'impact (`active_mask` SKIING, ou vitesse >= 2,5 m/s, ou gyro RMS >= 0,35 rad/s en IMU seul),
      afin d'exclure les chocs de déchaussage / déneigement des chaussures à l'arrêt.
    """
    n = len(t_s)
    if n < 50:
        return []

    acc_g = np.linalg.norm(accel_b_mps2, axis=-1) / GRAVITY_MPS2
    gyro_norm = np.linalg.norm(gyro_b_rads, axis=-1)
    vib_mg = (
        (vib_rms_mps2 / GRAVITY_MPS2 * 1000.0)
        if vib_rms_mps2 is not None
        else np.zeros(n, dtype=np.float64)
    )

    peaks = np.flatnonzero(acc_g >= impact_threshold_g)
    if len(peaks) == 0:
        return []

    falls: list[FallEvent] = []
    last_fall_t = -1e9

    for idx in peaks:
        t_imp = float(t_s[idx])
        if t_imp - last_fall_t < cooldown_s:
            continue

        # Chercher le pic maximal dans une fenêtre courte de 0.6 s autour de l'impact
        cluster_mask = (t_s >= t_imp) & (t_s <= t_imp + 0.6)
        cluster_idx = np.flatnonzero(cluster_mask)
        peak_i = int(cluster_idx[int(np.argmax(acc_g[cluster_idx]))])
        t_peak = float(t_s[peak_i])
        peak_g = float(acc_g[peak_i])

        # Garde-fou anti-faux-positifs (marche / déchaussage / coup de bâton à l'arrêt) :
        # vérifier une activité de glisse dans les [1.5 s .. 0.1 s] précédant l'impact.
        pre_act_mask = (t_s >= t_peak - 1.5) & (t_s <= t_peak - 0.1)
        if int(np.sum(pre_act_mask)) < 5:
            continue
        if active_mask is not None and len(active_mask) == n:
            if float(np.mean(active_mask[pre_act_mask])) < 0.30:
                continue
        elif speed_mps is not None and len(speed_mps) == n:
            if float(np.mean(speed_mps[pre_act_mask])) < min_pre_speed_mps:
                continue
        else:
            pre_gyro_rms = float(np.sqrt(np.mean(gyro_norm[pre_act_mask] ** 2)))
            if pre_gyro_rms < min_pre_gyro_rads:
                continue

        # Vérifier la période d'immobilisation post-impact (entre +1.5 s et +1.5 s + still_window_s)
        post_mask = (t_s >= t_peak + 1.5) & (t_s <= t_peak + 1.5 + still_window_s)
        if int(np.sum(post_mask)) < 10:
            continue
        post_dts = np.diff(t_s[post_mask])
        if len(post_dts) > 0 and float(np.max(post_dts)) > 0.5:
            continue

        post_gyro_rms = float(np.sqrt(np.mean(gyro_norm[post_mask] ** 2)))
        is_still = post_gyro_rms < 0.25
        if is_still and speed_mps is not None:
            post_speed = float(np.mean(speed_mps[post_mask]))
            is_still = post_speed < 1.8

        if is_still:
            # Mesurer la durée totale d'arrêt après la chute
            after_idx = np.flatnonzero(t_s >= t_peak + 1.5)
            still_dur = still_window_s
            for k in after_idx:
                if gyro_norm[k] > 0.6:
                    still_dur = max(still_window_s, float(t_s[k] - (t_peak + 1.5)))
                    break
            else:
                still_dur = float(t_s[-1] - (t_peak + 1.5))

            # Diagnostic rapide sur la seconde précédant l'impact
            pre_mask = (t_s >= t_peak - 1.2) & (t_s < t_peak - 0.05)
            pre_vib = float(np.mean(vib_mg[pre_mask])) if np.any(pre_mask) else 0.0
            cause = (
                "Décrochage / broutement de carre avant impact"
                if pre_vib >= 220.0
                else "Impact brutal / faute de carre soudaine"
            )

            falls.append(
                FallEvent(
                    fall_index=len(falls) + 1,
                    t_impact_s=t_peak,
                    impact_g=peak_g,
                    post_still_s=still_dur,
                    pre_vib_mg=pre_vib,
                    cause_hint=cause,
                )
            )
            last_fall_t = t_peak

    return falls
