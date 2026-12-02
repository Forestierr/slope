"""Géométrie 3D de la piste et calcul exact de l'angle de carre (voir docs/model.md § 5)."""

from __future__ import annotations

import numpy as np
from numpy.typing import NDArray


def slope_normal_from_angles(slope_rad: float, aspect_rad: float) -> NDArray[np.float64]:
    """Calcule le vecteur normal unitaire sortant de la piste dans le repère ENU.

    Args:
        slope_rad: Inclinaison de la ligne de plus grande pente (>= 0, en radians).
        aspect_rad: Azimut vers lequel la piste descend (0 = plein Nord, pi/2 = plein Est, en rad).

    Returns:
        Vecteur normal unitaire [n_E, n_N, n_U] de forme (3,).
    """
    sin_a = np.sin(slope_rad)
    return np.array(
        [
            sin_a * np.sin(aspect_rad),
            sin_a * np.cos(aspect_rad),
            np.cos(slope_rad),
        ],
        dtype=np.float64,
    )


def compute_edge_angle(
    boot_forward_enu: NDArray[np.float64],
    boot_up_enu: NDArray[np.float64],
    slope_normal_enu: NDArray[np.float64],
) -> NDArray[np.float64] | float:
    """Calcule l'angle de carre 3D signé exact autour de l'axe longitudinal du ski.

    Projette la normale à la piste dans le plan orthogonal à l'axe d'avancement `boot_forward_enu`
    et mesure l'angle signé avec l'axe haut de la chaussure `boot_up_enu`.

    Convention de signe (main droite autour de X_B avant) :
        - 0.0 rad : semelle à plat sur la neige locale
        - > 0 rad : prise de carre droite (virage à droite)
        - < 0 rad : prise de carre gauche (virage à gauche)

    Args:
        boot_forward_enu: Axe longitudinal unitaire X_B dans ENU, forme (..., 3).
        boot_up_enu: Axe vertical unitaire Z_B de la chaussure dans ENU, forme (..., 3).
        slope_normal_enu: Normale unitaire sortante de la piste dans ENU, forme (..., 3) ou (3,).

    Returns:
        Angle(s) de carre signé(s) en radians.
    """
    u_b = np.asarray(boot_forward_enu, dtype=np.float64)
    z_b = np.asarray(boot_up_enu, dtype=np.float64)
    n_p = np.asarray(slope_normal_enu, dtype=np.float64)

    u_b = u_b / np.linalg.norm(u_b, axis=-1, keepdims=True)
    z_b = z_b / np.linalg.norm(z_b, axis=-1, keepdims=True)
    n_p = n_p / np.linalg.norm(n_p, axis=-1, keepdims=True)

    # Projection de la normale piste dans le plan orthogonal à l'axe longitudinal u_b
    dot_np_ub = np.sum(n_p * u_b, axis=-1, keepdims=True)
    n_perp = n_p - dot_np_ub * u_b
    n_perp = n_perp / np.linalg.norm(n_perp, axis=-1, keepdims=True)

    # Projeté orthogonal de z_b par sécurité numérique
    dot_zb_ub = np.sum(z_b * u_b, axis=-1, keepdims=True)
    z_perp = z_b - dot_zb_ub * u_b
    z_perp = z_perp / np.linalg.norm(z_perp, axis=-1, keepdims=True)

    cross_term = np.sum(np.cross(n_perp, z_perp) * u_b, axis=-1)
    dot_term = np.sum(n_perp * z_perp, axis=-1)
    angle = np.arctan2(cross_term, dot_term)

    if angle.ndim == 0:
        return float(angle)
    return angle
