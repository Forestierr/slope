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


def estimate_slope_normals_from_gps(
    t_gps_s: NDArray[np.float64],
    pos_enu_m: NDArray[np.float64],
    window_s: float = 12.0,
) -> NDArray[np.float64]:
    """Estime la normale locale `n_piste` le long d'une trace 3D ENU par régression plane glissante.

    Sur une fenêtre couvrant au moins deux virages (gauche + droite), la trajectoire (E, N) présente
    une excursion transversale suffisante pour ajuster le plan local `U = c0 + p_E * E + p_N * N`.
    Lorsque le skieur est immobile ou en ligne parfaitement droite (conditionnement faible),
    bascule proprement sur la pente longitudinale le long de la trajectoire.

    Args:
        t_gps_s: Timestamps GPS en secondes, forme (M,).
        pos_enu_m: Positions [Est, Nord, Haut] en mètres, forme (M, 3).
        window_s: Largeur de la fenêtre glissante en secondes (défaut 12 s ~ 3 à 5 virages).

    Returns:
        Tableau des normales unitaires sortantes `n_piste` de forme (M, 3).
    """
    m = len(t_gps_s)
    normals = np.tile(np.array([0.0, 0.0, 1.0], dtype=np.float64), (m, 1))
    if m < 4:
        return normals

    half_w = 0.5 * window_s
    for i in range(m):
        mask = np.abs(t_gps_s - t_gps_s[i]) <= half_w
        pts = pos_enu_m[mask]
        if len(pts) < 4:
            continue

        centered = pts - np.mean(pts, axis=0)
        xy = centered[:, :2]
        u = centered[:, 2]

        # Vérification de la richesse transversale via valeurs singulières de (E, N)
        # Sur vraie trace montre 1 Hz (bruit GPS ~1-2 m, pas baro 1 m), une régression plane 2D
        # n'est bien conditionnée que si la trajectoire serpente franchement (excursion >= 8 m).
        svals = np.linalg.svd(xy, compute_uv=False)
        if svals[0] < 2.0:
            # Quasi immobile : normale verticale par défaut
            continue

        aspect_ratio = float(svals[1] / max(svals[0], 1e-6))
        if svals[1] >= 8.0 and aspect_ratio >= 0.12:
            # Régression plane 2D régularisée U = p_E * E + p_N * N
            reg = 4.0 * len(pts)
            gram = xy.T @ xy + reg * np.eye(2)
            grad = np.linalg.solve(gram, xy.T @ u)
            p_e, p_n = float(grad[0]), float(grad[1])
        else:
            # Trace rectiligne ou très grande courbe : pente longitudinale le long de l'axe principal
            dir_xy = xy[-1] - xy[0]
            norm_xy = float(np.linalg.norm(dir_xy))
            if norm_xy < 2.0:
                continue
            dir_unit = dir_xy / norm_xy
            s_coord = xy @ dir_unit
            denom_s = float(np.sum(s_coord**2))
            if denom_s < 4.0:
                continue
            slope_along = float(np.sum(s_coord * u) / denom_s)
            p_e = slope_along * float(dir_unit[0])
            p_n = slope_along * float(dir_unit[1])

        # Garde-fou physique : borner la pente locale à 45° max (tan(45°) = 1.0)
        grad_norm = float(np.hypot(p_e, p_n))
        if grad_norm > 1.0:
            p_e /= grad_norm
            p_n /= grad_norm

        n_vec = np.array([-p_e, -p_n, 1.0], dtype=np.float64)
        normals[i] = n_vec / np.linalg.norm(n_vec)

    return normals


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
    """
    u_b = np.asarray(boot_forward_enu, dtype=np.float64)
    z_b = np.asarray(boot_up_enu, dtype=np.float64)
    n_p = np.asarray(slope_normal_enu, dtype=np.float64)

    u_b = u_b / np.linalg.norm(u_b, axis=-1, keepdims=True)
    z_b = z_b / np.linalg.norm(z_b, axis=-1, keepdims=True)
    n_p = n_p / np.linalg.norm(n_p, axis=-1, keepdims=True)

    dot_np_ub = np.sum(n_p * u_b, axis=-1, keepdims=True)
    n_perp = n_p - dot_np_ub * u_b
    n_perp = n_perp / np.linalg.norm(n_perp, axis=-1, keepdims=True)

    dot_zb_ub = np.sum(z_b * u_b, axis=-1, keepdims=True)
    z_perp = z_b - dot_zb_ub * u_b
    z_perp = z_perp / np.linalg.norm(z_perp, axis=-1, keepdims=True)

    cross_term = np.sum(np.cross(n_perp, z_perp) * u_b, axis=-1)
    dot_term = np.sum(n_perp * z_perp, axis=-1)
    angle = np.arctan2(cross_term, dot_term)

    if angle.ndim == 0:
        return float(angle)
    return angle
