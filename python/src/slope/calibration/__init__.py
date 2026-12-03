"""Calibration automatique capteur -> chaussure (gravité + PCA roulis) et synchro temporelle."""

from __future__ import annotations

from dataclasses import dataclass

import numpy as np
from numpy.typing import NDArray

from slope import GRAVITY_MPS2


@dataclass(frozen=True)
class BootCalibration:
    """Résultat de l'auto-calibrage R_{B <- S} et du biais gyroscopique initial."""

    r_boot_from_sensor: NDArray[np.float64]  # Matrice SO(3) (3, 3) : v_boot = R @ v_sensor
    gyro_bias_rads: NDArray[np.float64]      # Biais gyroscopique mesuré à l'arrêt (3,) en rad/s
    static_samples: int                      # Nombre d'échantillons statiques utilisés
    pca_explained_ratio: float               # Ratio lambda_1 / (lambda_1 + lambda_2) de l'axe roulis


def find_static_mask(
    accel_mps2: NDArray[np.float64],
    gyro_rads: NDArray[np.float64],
    max_gyro_norm_rads: float = 0.08,
    max_accel_dev_mps2: float = 0.45,
) -> NDArray[np.bool_]:
    """Identifie les instants quasi-immobiles (skieur à l'arrêt)."""
    gyro_norm = np.linalg.norm(gyro_rads, axis=-1)
    accel_norm = np.linalg.norm(accel_mps2, axis=-1)
    return (gyro_norm < max_gyro_norm_rads) & (np.abs(accel_norm - GRAVITY_MPS2) < max_accel_dev_mps2)


def calibrate_sensor_to_boot(
    accel_s_mps2: NDArray[np.float64],
    gyro_s_rads: NDArray[np.float64],
    min_turn_rate_rads: float = 0.35,
) -> BootCalibration:
    """Calibre automatiquement la rotation `R_{B <- S}` sans contrainte de pose du clip.

    Algorithme en 3 étapes (voir `docs/model.md` § 3) :
      1. **Axe vertical `Z_B` et biais gyro** : moyennés sur les échantillons statiques au départ.
      2. **Direction longitudinale `+/- X_B` par PCA** : décomposition spectrale de la vitesse
         angulaire projetée dans le plan orthogonal à `Z_B` pendant les basculements de carre.
      3. **Levée d'ambiguïté de signe (180°)** : invariant cinématique d'un virage incliné
         (comme un avion en virage coordonné : `omega_Y_B = -|psi_dot| * sin|phi| < 0` à gauche
         comme à droite lorsque `+X_B` pointe vers l'avant et `+Y_B = Z_B x X_B` vers la gauche).
    """
    static_mask = find_static_mask(accel_s_mps2, gyro_s_rads)
    static_count = int(np.sum(static_mask))

    if static_count >= 10:
        gyro_bias = np.mean(gyro_s_rads[static_mask], axis=0)
        mean_acc_static = np.mean(accel_s_mps2[static_mask], axis=0)
    else:
        # Repli robuste sur le décile le plus calme en vitesse angulaire
        quiet_idx = np.argsort(np.linalg.norm(gyro_s_rads, axis=-1))[: max(10, len(gyro_s_rads) // 20)]
        gyro_bias = np.mean(gyro_s_rads[quiet_idx], axis=0)
        mean_acc_static = np.mean(accel_s_mps2[quiet_idx], axis=0)
        static_count = len(quiet_idx)

    # 1. Axe vertical unitaire Z_B exprimé dans R_S (réaction du sol +g0 * U)
    z_b_in_s = mean_acc_static / np.linalg.norm(mean_acc_static)

    # 2. Projection des vitesses angulaires corrigées orthogonalement à Z_B
    omega_corr = gyro_s_rads - gyro_bias
    omega_z = omega_corr @ z_b_in_s
    omega_perp = omega_corr - np.outer(omega_z, z_b_in_s)

    perp_norm = np.linalg.norm(omega_perp, axis=-1)
    active_mask = perp_norm >= min_turn_rate_rads
    if int(np.sum(active_mask)) < 20:
        active_mask = perp_norm >= np.percentile(perp_norm, 60.0)

    omega_active = omega_perp[active_mask]
    cov = (omega_active.T @ omega_active) / max(1, len(omega_active))

    # Forcer l'orthogonalité numérique stricte à z_b_in_s
    eigvals, eigvecs = np.linalg.eigh(cov)
    order = np.argsort(eigvals)[::-1]
    eigvals = eigvals[order]
    eigvecs = eigvecs[:, order]

    x_cand = eigvecs[:, 0]
    x_cand = x_cand - np.dot(x_cand, z_b_in_s) * z_b_in_s
    x_cand = x_cand / np.linalg.norm(x_cand)
    y_cand = np.cross(z_b_in_s, x_cand)
    y_cand = y_cand / np.linalg.norm(y_cand)

    denom = float(eigvals[0] + eigvals[1])
    pca_ratio = float(eigvals[0] / denom) if denom > 1e-12 else 1.0

    # 3. Levée d'ambiguïté de signe (180°) via l'invariant de virage incliné :
    # En virage engagé (|omega_Z| significatif), omega_Y = <omega, Z x X> a une moyenne strictement < 0
    # si +X pointe vers la spatule avant, et > 0 si +X pointe vers le talon.
    turning_mask = np.abs(omega_z) >= np.percentile(np.abs(omega_z), 65.0)
    mean_omega_y = float(np.mean(omega_corr[turning_mask] @ y_cand))
    if mean_omega_y > 0.0:
        x_cand = -x_cand
        y_cand = -y_cand

    r_boot_from_sensor = np.vstack([x_cand, y_cand, z_b_in_s])
    return BootCalibration(
        r_boot_from_sensor=r_boot_from_sensor,
        gyro_bias_rads=gyro_bias,
        static_samples=static_count,
        pca_explained_ratio=pca_ratio,
    )


def apply_boot_calibration(
    accel_s_mps2: NDArray[np.float64],
    gyro_s_rads: NDArray[np.float64],
    cal: BootCalibration,
) -> tuple[NDArray[np.float64], NDArray[np.float64]]:
    """Exprime les accélérations et vitesses angulaires corrigées dans le repère chaussure R_B."""
    accel_b = accel_s_mps2 @ cal.r_boot_from_sensor.T
    gyro_b = (gyro_s_rads - cal.gyro_bias_rads) @ cal.r_boot_from_sensor.T
    return accel_b, gyro_b


class ClockSynchronizer:
    """Recalage linéaire d'horloge `t_phone = alpha * t_sensor + beta` (protocole Sync NTP BLE)."""

    def __init__(self, max_rtt_s: float = 0.060) -> None:
        self.max_rtt_s = max_rtt_s
        self._t_sensor: list[float] = []
        self._t_phone_mid: list[float] = []

    def add_exchange(self, t1_phone_s: float, t2_sensor_s: float, t3_phone_s: float) -> bool:
        """Enregistre un ping-pong BLE si son aller-retour (RTT) est inférieur à `max_rtt_s`."""
        rtt = t3_phone_s - t1_phone_s
        if rtt < 0.0 or rtt > self.max_rtt_s:
            return False
        self._t_sensor.append(t2_sensor_s)
        self._t_phone_mid.append(0.5 * (t1_phone_s + t3_phone_s))
        return True

    def map_sensor_to_phone(self, t_sensor_s: NDArray[np.float64]) -> NDArray[np.float64]:
        """Convertit les timestamps locaux du capteur dans l'échelle de temps du téléphone."""
        if not self._t_sensor:
            return t_sensor_s.copy()
        if len(self._t_sensor) == 1:
            offset = self._t_phone_mid[0] - self._t_sensor[0]
            return t_sensor_s + offset

        ts = np.asarray(self._t_sensor, dtype=np.float64)
        tp = np.asarray(self._t_phone_mid, dtype=np.float64)
        ts0 = ts[0]
        tp0 = tp[0]
        # Régression linéaire centrée pour précision numérique maximale (dérive de quelques ppm)
        dt_s = ts - ts0
        dt_p = tp - tp0
        denom = float(np.dot(dt_s, dt_s))
        if denom < 1e-9:
            return t_sensor_s + float(np.mean(tp - ts))
        alpha = float(np.dot(dt_s, dt_p) / denom)
        beta = float(np.mean(dt_p - alpha * dt_s))
        return tp0 + alpha * (t_sensor_s - ts0) + beta
