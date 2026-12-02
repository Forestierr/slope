"""Tests unitaires validant le calcul géométrique 3D de l'angle de carre sur pente."""

import numpy as np

from slope.geometry import compute_edge_angle, slope_normal_from_angles


def test_straight_down_slope_flat_ski_gives_zero_edge_angle() -> None:
    """En trace directe skis à plat sur une piste à 25°, le tangage vaut -25° mais carre = 0°."""
    alpha = np.deg2rad(25.0)
    # Piste qui descend plein Nord (aspect = 0) -> normale [0, sin(alpha), cos(alpha)]
    n_piste = slope_normal_from_angles(slope_rad=alpha, aspect_rad=0.0)

    # Skieur descendant plein Nord, ski posé à plat sur la pente :
    # L'avant du ski pointe vers le Nord en descendant de alpha
    u_boot = np.array([0.0, np.cos(alpha), -np.sin(alpha)])
    z_boot = n_piste.copy()

    theta = compute_edge_angle(u_boot, z_boot, n_piste)
    assert np.isclose(theta, 0.0, atol=1e-12)


def test_traverse_flat_on_slope_gives_zero_edge_angle() -> None:
    """En traversée horizontale skis à plat sur la pente (roulis horizon = 25°), carre = 0°."""
    alpha = np.deg2rad(25.0)
    n_piste = slope_normal_from_angles(slope_rad=alpha, aspect_rad=0.0)

    # Traversée plein Est à altitude constante, semelle plaquée à plat sur la pente
    u_boot = np.array([1.0, 0.0, 0.0])
    z_boot = n_piste.copy()

    theta = compute_edge_angle(u_boot, z_boot, n_piste)
    assert np.isclose(theta, 0.0, atol=1e-12)


def test_traverse_horizontal_boot_bites_slope_at_exact_slope_angle() -> None:
    """En traversée vers l'Est avec chaussure verticale (semelle horizontale), carre = -25° (amont)."""
    alpha = np.deg2rad(25.0)
    # Piste qui descend plein Nord : l'amont est au Sud (-N), donc à droite du skieur allant vers l'Est (+E)
    n_piste = slope_normal_from_angles(slope_rad=alpha, aspect_rad=0.0)

    u_boot = np.array([1.0, 0.0, 0.0])
    z_boot = np.array([0.0, 0.0, 1.0])  # Chaussure parfaitement verticale dans le monde

    theta = compute_edge_angle(u_boot, z_boot, n_piste)
    # En avançant vers +E sur une pente qui plonge vers +N (à gauche), garder le ski horizontal
    # fait mordre la carre droite (amont, côté Sud) -> angle positif de +25° !
    assert np.isclose(np.rad2deg(theta), 25.0, atol=1e-9)
