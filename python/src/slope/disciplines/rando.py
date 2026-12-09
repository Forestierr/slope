"""Analyse spécifique Ski de randonnée / Montée (`docs/model.md` § 9.3).

En mode marche (collier déverrouillé), `R_{B<-S}` ski ne s'applique plus :
l'IMU est traité comme un capteur de tibia (cadence, oscillation) et le baromètre
pilote la VAM (m/h lissée sur 60 s). En montée, l'IMU peut passer à 52 Hz pour
préserver la batterie, puis revenir à 416 Hz à la transition descente.
"""

from __future__ import annotations

from dataclasses import dataclass

import numpy as np
from numpy.typing import NDArray


@dataclass(frozen=True)
class KickTurnEvent:
    """Conversion détectée en montée (~180° en lacet à vitesse quasi nulle)."""

    t_start_s: float
    t_end_s: float
    duration_s: float
    yaw_deg: float


@dataclass(frozen=True)
class RandoAscentSummary:
    """Synthèse biomécanique et énergétique d'une phase de montée en rando."""

    duration_s: float
    elevation_gain_m: float
    mean_vam_mph: float                 # Vitesse ascensionnelle moyenne (m/h)
    vam_regularity_cv: float            # Régularité de la VAM sur fenêtres de 60 s
    cadence_spm: float                  # Cadence de pas (pas / min) via oscillation du tibia
    tibia_swing_deg: float              # Amplitude angulaire typique du tibia par foulée
    kick_turns: list[KickTurnEvent]
    stop_duration_s: float
    vam_per_bpm: float | None           # Efficacité (VAM / FC) si ceinture cardio BLE fournie
    recommended_imu_odr_hz: int = 52    # 52 Hz en montée, retour auto 416 Hz en descente


def detect_kick_turns(
    t_s: NDArray[np.float64],
    gyro_z_rads: NDArray[np.float64],
    speed_mps: NDArray[np.float64] | None = None,
    min_yaw_deg: float = 135.0,
    max_window_s: float = 10.0,
) -> list[KickTurnEvent]:
    """Détecte les conversions (~180° en lacet à vitesse quasi nulle)."""
    n = len(t_s)
    if n < 20:
        return []

    dt = float(np.median(np.diff(t_s)))
    win = max(5, int(round(max_window_s / max(dt, 1e-4))))
    cum_yaw_deg = np.cumsum(np.rad2deg(gyro_z_rads) * dt)

    events: list[KickTurnEvent] = []
    i = 0
    while i < n - 5:
        j_end = min(n - 1, i + win)
        dyaw = cum_yaw_deg[i:j_end + 1] - cum_yaw_deg[i]
        idx_rel = int(np.argmax(np.abs(dyaw)))
        peak_yaw = float(dyaw[idx_rel])
        if abs(peak_yaw) >= min_yaw_deg and idx_rel >= 3:
            j = i + idx_rel
            slow_enough = True
            if speed_mps is not None:
                slow_enough = float(np.mean(speed_mps[i : j + 1])) < 1.2
            if slow_enough:
                events.append(
                    KickTurnEvent(
                        t_start_s=float(t_s[i]),
                        t_end_s=float(t_s[j]),
                        duration_s=float(t_s[j] - t_s[i]),
                        yaw_deg=peak_yaw,
                    )
                )
                i = j + max(1, int(round(2.0 / max(dt, 1e-4))))
                continue
        i += max(1, int(round(0.5 / max(dt, 1e-4))))
    return events


def analyze_rando_ascent(
    t_s: NDArray[np.float64],
    altitude_baro_m: NDArray[np.float64],
    gyro_tibia_rads: NDArray[np.float64],
    *,
    speed_mps: NDArray[np.float64] | None = None,
    mean_hr_bpm: float | None = None,
    vam_window_s: float = 60.0,
) -> RandoAscentSummary:
    """Analyse une phase de montée rando (VAM 60 s, cadence tibia, conversions, arrêts)."""
    n = len(t_s)
    if n < 10:
        return RandoAscentSummary(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, [], 0.0, None)

    dur = float(t_s[-1] - t_s[0])
    dt = float(np.median(np.diff(t_s)))
    gain_m = float(max(0.0, altitude_baro_m[-1] - altitude_baro_m[0]))
    mean_vam = float(gain_m / max(dur / 3600.0, 1e-4))

    # VAM glissante sur ~60 s pour la régularité
    win_n = max(2, int(round(vam_window_s / max(dt, 1e-4))))
    if n > win_n:
        vam_series = (altitude_baro_m[win_n:] - altitude_baro_m[:-win_n]) / (
            np.maximum(t_s[win_n:] - t_s[:-win_n], 1.0) / 3600.0
        )
        pos_vam = vam_series[vam_series > 30.0]
        vam_cv = (
            float(np.std(pos_vam) / max(float(np.mean(pos_vam)), 1.0))
            if len(pos_vam) >= 3
            else 0.0
        )
    else:
        vam_cv = 0.0

    # Cadence du tibia par spectre FFT sur la composante principale d'oscillation (0.4 - 2.0 Hz)
    omega_norm = np.linalg.norm(gyro_tibia_rads, axis=-1)
    stop_mask = omega_norm < 0.12
    stop_s = float(np.sum(stop_mask) * dt)

    sig = omega_norm - float(np.mean(omega_norm))
    spec = np.abs(np.fft.rfft(sig))
    freqs = np.fft.rfftfreq(n, d=dt)
    band = (freqs >= 0.35) & (freqs <= 2.2)
    if np.any(band) and float(np.max(spec[band])) > 0.0:
        f_dom = float(freqs[band][int(np.argmax(spec[band]))])
        cadence_spm = f_dom * 60.0
    else:
        cadence_spm = 0.0

    # Proxy d'amplitude angulaire d'oscillation du tibia par foulée
    step_period_s = 60.0 / max(cadence_spm, 20.0)
    tibia_swing_deg = float(np.rad2deg(float(np.mean(omega_norm[~stop_mask])) * 0.5 * step_period_s)) if np.any(~stop_mask) else 0.0

    kick_turns = detect_kick_turns(t_s, gyro_tibia_rads[:, 2], speed_mps=speed_mps)
    vam_eff = float(mean_vam / mean_hr_bpm) if mean_hr_bpm is not None and mean_hr_bpm > 40.0 else None

    return RandoAscentSummary(
        duration_s=dur,
        elevation_gain_m=gain_m,
        mean_vam_mph=mean_vam,
        vam_regularity_cv=vam_cv,
        cadence_spm=float(cadence_spm),
        tibia_swing_deg=tibia_swing_deg,
        kick_turns=kick_turns,
        stop_duration_s=stop_s,
        vam_per_bpm=vam_eff,
    )
