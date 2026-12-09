"""Détection de sauts (airtime, hauteur, longueur) et figures freestyle 3D (`docs/model.md` § 9.2)."""

from __future__ import annotations

from dataclasses import dataclass

import numpy as np
from numpy.typing import NDArray

from slope import GRAVITY_MPS2

_TRAPEZOID = getattr(np, "trapezoid", np.trapz)


@dataclass(frozen=True)
class JumpEvent:
    """Métriques physiques et classification freestyle d'un saut détecté."""

    jump_index: int
    t_takeoff_s: float
    t_landing_s: float
    airtime_s: float
    est_height_m: float         # Hauteur balistique indicative h = g * t² / 8 (m)
    est_length_m: float         # Longueur horizontale estimée via vitesse au décollage (m)
    landing_impact_g: float     # Pic de réception en g (si saturé => traiter comme ">= 16 g")
    yaw_spin_deg: float         # Rotation cumulée autour de Z_B (180, 360, 540...)
    pitch_flip_deg: float       # Rotation cumulée autour de Y_B (backflip < 0, frontflip > 0)
    roll_cork_deg: float        # Rotation cumulée autour de X_B
    trick_label: str            # Étiquette lisible (ex. "Straight Air", "360", "Backflip")
    impact_saturated_16g: bool = False  # True si l'accéléromètre ±16 g a saturé à l'atterrissage
    detection_mode: str = "freefall"    # "freefall" | "vib_collapse"


def classify_trick(yaw_deg: float, pitch_deg: float, roll_deg: float) -> str:
    """Classifie une figure aérienne à partir des angles gyroscopiques intégrés pendant le vol."""
    abs_yaw = abs(yaw_deg)
    abs_pitch = abs(pitch_deg)
    abs_roll = abs(roll_deg)

    # Arrondi au multiple de 180° le plus proche pour le spin en lacet
    spin_180 = int(round(abs_yaw / 180.0)) * 180
    has_flip = abs_pitch >= 270.0
    has_cork = abs_roll >= 150.0 and spin_180 >= 360

    if has_flip:
        flip_name = "Backflip" if pitch_deg < 0 else "Frontflip"
        return f"{flip_name} {spin_180}" if spin_180 >= 180 else flip_name
    if has_cork:
        return f"Cork {spin_180}"
    if spin_180 >= 180:
        return f"{spin_180}"
    return "Straight Air"


def detect_jumps_and_tricks(
    t_s: NDArray[np.float64],
    accel_b_mps2: NDArray[np.float64],
    gyro_b_rads: NDArray[np.float64],
    speed_mps: NDArray[np.float64] | None = None,
    freefall_threshold_g: float = 0.35,
    min_airtime_s: float = 0.25,
    min_landing_g: float = 1.6,
    *,
    vib_rms_mps2: NDArray[np.float64] | None = None,
    vib_air_threshold_g: float = 0.025,
    rotation_air_omega_rads: float = 2.0,
    saturation_threshold_g: float = 15.6,
) -> list[JumpEvent]:
    """Détecte les sauts par micro-gravité OU effondrement de `E_vib` en rotation 3D.

    En rotation rapide (flat spin / flip), l'accélération centripète `ω²·r` à la chaussure
    masque l'apesanteur (`||a||` peut atteindre 1 à 4 g). Lorsque `vib_rms_mps2` est fourni,
    la perte de contact neige (`E_vib < vib_air_threshold_g` pendant une rotation soutenue)
    permet de détecter le vol de façon fiable entre le décollage et l'impact d'atterrissage.
    """
    n = len(t_s)
    if n < 20:
        return []

    acc_g = np.linalg.norm(accel_b_mps2, axis=-1) / GRAVITY_MPS2
    acc_axis_max_g = np.max(np.abs(accel_b_mps2), axis=-1) / GRAVITY_MPS2
    omega_norm = np.linalg.norm(gyro_b_rads, axis=-1)

    in_freefall = acc_g < freefall_threshold_g
    if vib_rms_mps2 is not None and len(vib_rms_mps2) == n:
        vib_g = vib_rms_mps2 / GRAVITY_MPS2
        # Perte de contact neige durant une rotation aérienne (ω²·r masque ||a|| ≈ 0)
        in_rot_air = (vib_g < vib_air_threshold_g) & (omega_norm >= rotation_air_omega_rads)
        in_air = in_freefall | in_rot_air
    else:
        in_rot_air = np.zeros(n, dtype=np.bool_)
        in_air = in_freefall

    jumps: list[JumpEvent] = []
    i = 0
    while i < n:
        if not in_air[i]:
            i += 1
            continue
        j = i
        while j < n and in_air[j]:
            j += 1

        t0 = float(t_s[i])
        t1 = float(t_s[min(j, n - 1)])
        airtime = t1 - t0

        if airtime >= min_airtime_s:
            # Vérifier la présence d'un pic d'atterrissage dans les 0.35 s suivant la sortie de vol
            land_mask = (t_s >= t1) & (t_s <= t1 + 0.35)
            landing_g = float(np.max(acc_g[land_mask])) if np.any(land_mask) else 0.0
            saturated = (
                bool(np.any(acc_axis_max_g[land_mask] >= saturation_threshold_g))
                or landing_g >= saturation_threshold_g
            ) if np.any(land_mask) else False

            if landing_g >= min_landing_g:
                seg_t = t_s[i : min(j + 1, n)]
                seg_g = gyro_b_rads[i : min(j + 1, n)]
                if len(seg_t) >= 2:
                    d_angles_deg = np.rad2deg(_TRAPEZOID(seg_g, seg_t, axis=0))
                else:
                    d_angles_deg = np.zeros(3, dtype=np.float64)

                roll_deg = float(d_angles_deg[0])
                pitch_deg = float(d_angles_deg[1])
                yaw_deg = float(d_angles_deg[2])

                # Hauteur balistique indicative sur plat : h = 1/8 * g * T_air²
                est_height = 0.125 * GRAVITY_MPS2 * (airtime**2)
                v_takeoff = float(speed_mps[i]) if (speed_mps is not None and i < len(speed_mps)) else 0.0
                est_length = max(0.0, v_takeoff * airtime)

                det_mode = "vib_collapse" if bool(np.mean(in_rot_air[i:j]) > 0.5) else "freefall"

                jumps.append(
                    JumpEvent(
                        jump_index=len(jumps) + 1,
                        t_takeoff_s=t0,
                        t_landing_s=t1,
                        airtime_s=airtime,
                        est_height_m=est_height,
                        est_length_m=est_length,
                        landing_impact_g=landing_g,
                        yaw_spin_deg=yaw_deg,
                        pitch_flip_deg=pitch_deg,
                        roll_cork_deg=roll_deg,
                        trick_label=classify_trick(yaw_deg, pitch_deg, roll_deg),
                        impact_saturated_16g=saturated,
                        detection_mode=det_mode,
                    )
                )
        i = j

    return jumps
