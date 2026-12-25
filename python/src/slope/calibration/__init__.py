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
    max_static_bias_rads: float = 0.35,
) -> NDArray[np.bool_]:
    """Identifie les instants quasi-immobiles (skieur à l'arrêt), robuste au biais gyro MEMS.

    Un LSM6DS3 en ±2000 °/s présente typiquement un biais zéro-rate de ±5 à ±10 °/s
    (~0,09 à 0,17 rad/s), supérieur à `max_gyro_norm_rads`. On estime donc d'abord ce biais
    constant par la médiane des échantillons à norme d'accélération proche de `g` et à faible
    variation instantanée de vitesse angulaire, puis on applique le seuil `max_gyro_norm_rads`
    sur le signal gyroscopique centré.
    """
    accel_norm = np.linalg.norm(accel_mps2, axis=-1)
    accel_ok = np.abs(accel_norm - GRAVITY_MPS2) < max_accel_dev_mps2
    raw_gyro_norm = np.linalg.norm(gyro_rads, axis=-1)

    if len(gyro_rads) >= 10:
        gyro_step = np.linalg.norm(
            np.diff(gyro_rads, axis=0, prepend=gyro_rads[:1]), axis=-1
        )
        steady_cand = accel_ok & (raw_gyro_norm < max_static_bias_rads) & (gyro_step < 0.05)
        if int(np.sum(steady_cand)) >= 10:
            bias_est = np.median(gyro_rads[steady_cand], axis=0)
            gyro_corr_norm = np.linalg.norm(gyro_rads - bias_est, axis=-1)
            return accel_ok & (gyro_corr_norm < max_gyro_norm_rads)

    return accel_ok & (raw_gyro_norm < max_gyro_norm_rads)


def calibrate_sensor_to_boot(
    accel_s_mps2: NDArray[np.float64],
    gyro_s_rads: NDArray[np.float64],
    min_turn_rate_rads: float = 0.35,
    *,
    ski_mask: NDArray[np.bool_] | None = None,
    ground_static_mask: NDArray[np.bool_] | None = None,
) -> BootCalibration:
    """Calibre automatiquement la rotation `R_{B <- S}` sans contrainte de pose du clip.

    Algorithme en 3 étapes (voir `docs/model.md` § 3) :
      1. **Axe vertical `Z_B` et biais gyro** : moyennés sur les échantillons statiques au sol
         (hors remontées mécaniques si `ground_static_mask` est fourni).
      2. **Direction longitudinale `+/- X_B` par PCA** : décomposition spectrale de la vitesse
         angulaire projetée dans le plan orthogonal à `Z_B` pendant les basculements de carre
         (restreinte à `ski_mask` si fourni pour exclure marche et balancement en télésiège).
      3. **Levée d'ambiguïté de signe (180°)** : invariant cinématique d'un virage incliné
         (comme un avion en virage coordonné : `omega_Y_B = -|psi_dot| * sin|phi| < 0` à gauche
         comme à droite lorsque `+X_B` pointe vers l'avant et `+Y_B = Z_B x X_B` vers la gauche).
    """
    static_mask = find_static_mask(accel_s_mps2, gyro_s_rads)
    if ground_static_mask is not None and len(ground_static_mask) == len(static_mask):
        refined_static = static_mask & ground_static_mask
        if int(np.sum(refined_static)) >= 10:
            static_mask = refined_static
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
    use_ski = ski_mask is not None and len(ski_mask) == len(perp_norm) and int(np.sum(ski_mask)) >= 20
    if use_ski:
        assert ski_mask is not None
        active_mask = ski_mask & (perp_norm >= min_turn_rate_rads)
        if int(np.sum(active_mask)) < 20:
            active_mask = ski_mask & (perp_norm >= np.percentile(perp_norm[ski_mask], 60.0))
    else:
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
    if use_ski:
        assert ski_mask is not None
        turning_mask = ski_mask & (np.abs(omega_z) >= np.percentile(np.abs(omega_z[ski_mask]), 65.0))
    else:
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


UINT32_US_WRAP_S: float = (2**32) * 1e-6  # 4294.967296 s (71 min 35 s)


class ClockSynchronizer:
    """Recalage linéaire d'horloge `t_phone = alpha * t_sensor + beta` (protocole Sync NTP BLE).

    Gère automatiquement :
    - la remise à zéro lors d'un redémarrage / réveil deep-sleep du capteur (`t2_sensor_s` recule
      ou l'offset saute de > 2 s) pour éviter de mélanger deux époques dans la régression ;
    - le déroulage 32 bits (`unwrap_sensor_timestamp_32`) de `LiveData.t0_us` au-delà de 71 min 35 s ;
    - le garde-fou sur la pente `alpha` (dérive quartz réaliste bornée à ±1 %).
    """

    def __init__(self, max_rtt_s: float = 0.060) -> None:
        self.max_rtt_s = max_rtt_s
        self._t_sensor: list[float] = []
        self._t_phone_mid: list[float] = []

    @property
    def has_exchange(self) -> bool:
        return bool(self._t_sensor)

    def add_exchange(self, t1_phone_s: float, t2_sensor_s: float, t3_phone_s: float) -> bool:
        """Enregistre un ping-pong BLE si son aller-retour (RTT) est inférieur à `max_rtt_s`."""
        rtt = t3_phone_s - t1_phone_s
        if rtt < 0.0 or rtt > self.max_rtt_s:
            return False
        t_mid = 0.5 * (t1_phone_s + t3_phone_s)
        if self._t_sensor:
            prev_offset = self._t_phone_mid[-1] - self._t_sensor[-1]
            new_offset = t_mid - t2_sensor_s
            if t2_sensor_s < self._t_sensor[-1] - 1.0 or abs(new_offset - prev_offset) > 2.0:
                self._t_sensor.clear()
                self._t_phone_mid.clear()
        self._t_sensor.append(t2_sensor_s)
        self._t_phone_mid.append(t_mid)
        return True

    def unwrap_sensor_timestamp_32(self, t32_sensor_s: float) -> float:
        """Déroule un timestamp `LiveData.t0_us` 32 bits (modulo 4294.967296 s) sur la référence 64 bits."""
        if not self._t_sensor:
            return t32_sensor_s
        ref = self._t_sensor[-1]
        k = round((ref - t32_sensor_s) / UINT32_US_WRAP_S)
        return t32_sensor_s + k * UINT32_US_WRAP_S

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
            return t_sensor_s + float(tp[-1] - ts[-1])
        alpha = float(np.dot(dt_s, dt_p) / denom)
        if alpha < 0.99 or alpha > 1.01:
            return t_sensor_s + float(tp[-1] - ts[-1])
        beta = float(np.mean(dt_p - alpha * dt_s))
        return tp0 + alpha * (t_sensor_s - ts0) + beta


def detect_sync_impacts(
    t_s: NDArray[np.float64],
    accel_mps2: NDArray[np.float64],
    threshold_g: float = 5.0,
    min_gap_s: float = 0.18,
) -> list[float]:
    """Détecte les pics impulsionnels (chocs bâton ou chaussures) pour la synchro < 5 ms.

    Utilisé pour aligner exactement `SLOPE-L`, `SLOPE-R` et la vidéo terrain (voir
    `docs/validation-protocol.md` § 2 : séquence de 3 chocs francs au départ).

    Returns:
        Liste triée des timestamps (en secondes) des pics d'impact détectés.
    """
    acc_g = np.linalg.norm(accel_mps2, axis=-1) / GRAVITY_MPS2
    above = np.flatnonzero(acc_g >= threshold_g)
    if len(above) == 0:
        return []

    impacts: list[float] = []
    i = 0
    while i < len(above):
        j = i
        while j + 1 < len(above) and (t_s[above[j + 1]] - t_s[above[j]]) <= min_gap_s:
            j += 1
        cluster = above[i : j + 1]
        peak_idx = cluster[int(np.argmax(acc_g[cluster]))]
        impacts.append(float(t_s[peak_idx]))
        i = j + 1
    return impacts


def align_imu_to_gps_by_activity(
    t_imu_s: NDArray[np.float64],
    gyro_imu_rads: NDArray[np.float64],
    t_gps_s: NDArray[np.float64],
    vel_gps_enu_mps: NDArray[np.float64],
    grid_dt_s: float = 1.0,
) -> tuple[float, float]:
    """Estime automatiquement `offset_s` tel que `t_gps ≈ t_imu + offset_s` par corrélation croisée.

    Permet de recaler un fichier `.slp` (horloge locale MCU en µs depuis le démarrage) au bon
    endroit d'une journée complète de montre `.fit` (ex. COROS Pace 4 de plusieurs heures).

    Returns:
        Tuple `(offset_s, correlation_score)` avec `correlation_score` dans `[-1, 1]`.
    """
    if len(t_imu_s) < 10 or len(t_gps_s) < 10:
        return 0.0, 0.0

    # 1. Enveloppe d'activité IMU rééchantillonnée sur grille régulière `grid_dt_s`
    # Garde-fou : si les timestamps bruts contiennent des sauts négatifs ou wraps 32 bits,
    # reconstruire un axe monotone pour éviter que `t_imu_rel[-1]` ne s'effondre.
    dt_raw = np.diff(t_imu_s)
    if np.any(dt_raw <= 0.0):
        pos_dts = dt_raw[(dt_raw > 1e-4) & (dt_raw < 1.0)]
        nom_dt = float(np.median(pos_dts)) if len(pos_dts) > 0 else (1.0 / 104.0)
        safe_dt = np.where((dt_raw > 0.0) & (dt_raw < 2.0), dt_raw, nom_dt)
        t_imu_rel = np.concatenate([[0.0], np.cumsum(safe_dt)])
    else:
        t_imu_rel = t_imu_s - t_imu_s[0]
    n_imu = max(2, int(np.floor(t_imu_rel[-1] / grid_dt_s)) + 1)
    t_imu_grid = np.arange(n_imu, dtype=np.float64) * grid_dt_s
    gyro_norm = np.linalg.norm(gyro_imu_rads, axis=-1)
    # Binarisation douce de l'activité angulaire (actif en virage/descente, 0 à l'arrêt)
    imu_act = np.interp(t_imu_grid, t_imu_rel, np.clip(gyro_norm / 0.8, 0.0, 1.5))

    # 2. Enveloppe de vitesse GPS horizontale sur grille régulière `grid_dt_s`
    t_gps_rel = t_gps_s - t_gps_s[0]
    n_gps = max(2, int(np.floor(t_gps_rel[-1] / grid_dt_s)) + 1)
    t_gps_grid = np.arange(n_gps, dtype=np.float64) * grid_dt_s
    v_horiz = np.hypot(vel_gps_enu_mps[:, 0], vel_gps_enu_mps[:, 1])
    gps_act = np.interp(t_gps_grid, t_gps_rel, np.clip(v_horiz / 8.0, 0.0, 1.5))

    # 3. Corrélation de Pearson locale exacte (centrée sur chaque fenêtre glissante GPS)
    a_raw = imu_act
    b_raw = gps_act
    best_score = -2.0
    best_lag = 0
    min_overlap = max(5, int(0.5 * len(a_raw)))

    for lag in range(-(len(a_raw) - min_overlap), len(b_raw) - min_overlap + 1):
        start_b = max(0, lag)
        end_b = min(len(b_raw), lag + len(a_raw))
        overlap = end_b - start_b
        if overlap < min_overlap:
            continue
        start_a = start_b - lag
        a_win = a_raw[start_a : start_a + overlap]
        b_win = b_raw[start_b:end_b]

        a_c = a_win - float(np.mean(a_win))
        b_c = b_win - float(np.mean(b_win))
        denom = float(np.linalg.norm(a_c) * np.linalg.norm(b_c))
        if denom < 1e-6:
            continue
        score = float(np.dot(a_c, b_c) / denom)
        if score > best_score:
            best_score = score
            best_lag = lag

    offset_s = float(t_gps_s[0] - t_imu_s[0] + best_lag * grid_dt_s)
    return offset_s, best_score

