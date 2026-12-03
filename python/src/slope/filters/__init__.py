"""Filtres inertiels : Biquads 416->104 Hz et filtre de Mahony 6-DoF adaptatif (rejet centripète)."""

from __future__ import annotations

import numpy as np
from numpy.typing import NDArray

from slope import GRAVITY_MPS2, IMU_INTERNAL_ODR_HZ, STREAM_ODR_HZ

# Coefficients Butterworth d'ordre 2 exacts à 416 Hz (strictement identiques à slope_dsp.h)
_LP30_B = (0.038529266, 0.077058532, 0.038529266)
_LP30_A = (-1.373126852, 0.527243917)

_HP50_B = (0.581994825, -1.163989650, 0.581994825)
_HP50_A = (-0.980878941, 0.347100359)

_LP190_B = (0.824986401, 1.649972803, 0.824986401)
_LP190_A = (1.619104835, 0.680840770)


def _apply_biquad(
    x: NDArray[np.float64],
    b: tuple[float, float, float],
    a: tuple[float, float],
) -> NDArray[np.float64]:
    """Applique un filtre biquad Direct-Form II Transposed le long de l'axe 0."""
    b0, b1, b2 = b
    a1, a2 = a
    y = np.empty_like(x, dtype=np.float64)
    shape_tail = x.shape[1:]
    z1 = np.zeros(shape_tail, dtype=np.float64)
    z2 = np.zeros(shape_tail, dtype=np.float64)
    for i in range(len(x)):
        xi = x[i]
        yi = b0 * xi + z1
        z1 = b1 * xi - a1 * yi + z2
        z2 = b2 * xi - a2 * yi
        y[i] = yi
    return y


def decimate_416_to_104(
    t_416_s: NDArray[np.float64],
    accel_416_mps2: NDArray[np.float64],
    gyro_416_rads: NDArray[np.float64],
    rms_window: int = 40,
) -> tuple[NDArray[np.float64], NDArray[np.float64], NDArray[np.float64], NDArray[np.float64]]:
    """Reproduit en Python le pipeline exact du MCU : LP 30 Hz -> 104 Hz + RMS 50-190 Hz."""
    factor = IMU_INTERNAL_ODR_HZ // STREAM_ODR_HZ
    acc_lp = _apply_biquad(accel_416_mps2, _LP30_B, _LP30_A)
    gyr_lp = _apply_biquad(gyro_416_rads, _LP30_B, _LP30_A)

    acc_hp = _apply_biquad(accel_416_mps2, _HP50_B, _HP50_A)
    acc_bp = _apply_biquad(acc_hp, _LP190_B, _LP190_A)
    mag_sq = np.sum(acc_bp**2, axis=-1)

    # Moyenne glissante causale sur `rms_window` échantillons (~96.15 ms)
    csum = np.cumsum(np.insert(mag_sq, 0, 0.0))
    idx = np.arange(1, len(mag_sq) + 1)
    start_idx = np.maximum(0, idx - rms_window)
    counts = idx - start_idx
    vib_rms_416 = np.sqrt(np.maximum(0.0, (csum[idx] - csum[start_idx]) / counts))

    sl = slice(factor - 1, None, factor)
    return t_416_s[sl], acc_lp[sl], gyr_lp[sl], vib_rms_416[sl]


# ============================================================================
# Algèbre des quaternions [q_w, q_x, q_y, q_z] (rotation R_B -> R_W)
# ============================================================================
def quat_normalize(q: NDArray[np.float64]) -> NDArray[np.float64]:
    """Normalise un ou plusieurs quaternions de forme (..., 4)."""
    return q / np.linalg.norm(q, axis=-1, keepdims=True)


def quat_mul(q1: NDArray[np.float64], q2: NDArray[np.float64]) -> NDArray[np.float64]:
    """Produit de Hamilton q1 * q2 pour deux quaternions scalaires en premier (4,)."""
    w1, x1, y1, z1 = q1
    w2, x2, y2, z2 = q2
    return np.array(
        [
            w1 * w2 - x1 * x2 - y1 * y2 - z1 * z2,
            w1 * x2 + x1 * w2 + y1 * z2 - z1 * y2,
            w1 * y2 - x1 * z2 + y1 * w2 + z1 * x2,
            w1 * z2 + x1 * y2 - y1 * x2 + z1 * w2,
        ],
        dtype=np.float64,
    )


def quat_to_rotmat(q: NDArray[np.float64]) -> NDArray[np.float64]:
    """Convertit un tableau de quaternions (..., 4) en matrices de rotation R_{W <- B} (..., 3, 3)."""
    q = quat_normalize(np.asarray(q, dtype=np.float64))
    qw = q[..., 0]
    qx = q[..., 1]
    qy = q[..., 2]
    qz = q[..., 3]

    r00 = 1.0 - 2.0 * (qy * qy + qz * qz)
    r01 = 2.0 * (qx * qy - qw * qz)
    r02 = 2.0 * (qx * qz + qw * qy)

    r10 = 2.0 * (qx * qy + qw * qz)
    r11 = 1.0 - 2.0 * (qx * qx + qz * qz)
    r12 = 2.0 * (qy * qz - qw * qx)

    r20 = 2.0 * (qx * qz - qw * qy)
    r21 = 2.0 * (qy * qz + qw * qx)
    r22 = 1.0 - 2.0 * (qx * qx + qy * qy)

    row0 = np.stack([r00, r01, r02], axis=-1)
    row1 = np.stack([r10, r11, r12], axis=-1)
    row2 = np.stack([r20, r21, r22], axis=-1)
    return np.stack([row0, row1, row2], axis=-2)


def _initial_quat_from_gravity_and_heading(
    acc_b0: NDArray[np.float64],
    heading_xy_enu: NDArray[np.float64],
) -> NDArray[np.float64]:
    """Construit le quaternion initial q_{W <- B}(0) aligné sur la verticale et le cap initial."""
    # Au repos, acc_b0 pointe vers +U dans le repère chaussure : R^T @ [0,0,1] = acc_unit
    u_in_b = acc_b0 / np.linalg.norm(acc_b0)
    # Choisissons temporairement X_W = Est, Y_W = Nord, U = [0, 0, 1]
    # Le vecteur avant X_B projeté à l'horizontale doit pointer vers `heading_xy_enu`
    hx, hy = float(heading_xy_enu[0]), float(heading_xy_enu[1])
    h_norm = np.hypot(hx, hy)
    if h_norm < 1e-6:
        hx, hy = 0.0, 1.0
    else:
        hx /= h_norm
        hy /= h_norm

    # Dans le repère monde ENU : Z_B_world ~ U si à plat ; plus généralement construisons R_{W <- B}
    # tel que R^T @ U = u_in_b :
    # Partons d'une rotation envoyant u_in_b sur U = [0, 0, 1]
    u_world = np.array([0.0, 0.0, 1.0], dtype=np.float64)
    v = np.cross(u_in_b, u_world)
    s = float(np.linalg.norm(v))
    c = float(np.dot(u_in_b, u_world))
    if s < 1e-8:
        r_tilt = np.eye(3) if c > 0 else np.diag([1.0, -1.0, -1.0])
    else:
        vx = np.array(
            [[0.0, -v[2], v[1]], [v[2], 0.0, -v[0]], [-v[1], v[0], 0.0]], dtype=np.float64
        )
        r_tilt = np.eye(3) + vx + (vx @ vx) * ((1.0 - c) / (s * s))

    # Ajustons le lacet autour de U pour que la colonne 0 (X_B dans ENU) pointe vers (hx, hy)
    xb_horiz = r_tilt[:, 0].copy()
    cur_yaw = np.arctan2(xb_horiz[0], xb_horiz[1])   # Azimut depuis le Nord vers l'Est
    tgt_yaw = np.arctan2(hx, hy)
    dyaw = cur_yaw - tgt_yaw  # Rotation autour de +U est anti-horaire (Nord -> Ouest), azimut est horaire
    cy, sy = np.cos(dyaw), np.sin(dyaw)
    r_yaw = np.array([[cy, -sy, 0.0], [sy, cy, 0.0], [0.0, 0.0, 1.0]], dtype=np.float64)
    r0 = r_yaw @ r_tilt

    # Conversion matrice SO(3) -> quaternion [qw, qx, qy, qz]
    tr = float(np.trace(r0))
    if tr > 0.0:
        sq = np.sqrt(tr + 1.0) * 2.0
        q = np.array([0.25 * sq, (r0[2, 1] - r0[1, 2]) / sq, (r0[0, 2] - r0[2, 0]) / sq, (r0[1, 0] - r0[0, 1]) / sq])
    else:
        q = np.array([1.0, 0.0, 0.0, 0.0])
    return quat_normalize(q)


def estimate_attitude_mahony(
    t_s: NDArray[np.float64],
    accel_b_mps2: NDArray[np.float64],
    gyro_b_rads: NDArray[np.float64],
    t_gps_s: NDArray[np.float64] | None = None,
    vel_gps_enu_mps: NDArray[np.float64] | None = None,
    kp_gravity: float = 0.8,
    sigma_accel_rel: float = 0.08,
    kp_yaw_gps: float = 0.6,
) -> NDArray[np.float64]:
    """Filtre de Mahony 6 axes à rejet dynamique d'accélération centripète (`docs/model.md` § 4).

    - Lorsque `||a_B||` s'écarte de `g_0` (ex. 1.5g à 2.2g en virage coupé), le gain de rappel
      gravitaire `kp(t) = kp_gravity * exp(-eps_a^2 / (2 * sigma^2))` chute exponentiellement vers 0 :
      le filtre intègre alors purement le gyroscope sans confondre la force centrifuge avec le bas !
    - En transition entre deux virages (allègement / inflexion où `a_c -> 0`), le rappel gravitaire
      recale l'inclinaison.
    - Si une vitesse GPS `vel_gps_enu_mps` est fournie et `v_horiz > 2.0 m/s`, un faible rappel
      horizontal recale lentement le lacet de `X_B` sur le vecteur vitesse GPS (zéro magnétomètre).

    Returns:
        Quaternions normalisés `q_{W <- B}` de forme `(N, 4)`.
    """
    n = len(t_s)
    quats = np.zeros((n, 4), dtype=np.float64)

    # Estimation du cap initial à partir des premiers points GPS en mouvement
    init_heading_xy = np.array([0.0, 1.0], dtype=np.float64)
    vel_interp: NDArray[np.float64] | None = None
    if t_gps_s is not None and vel_gps_enu_mps is not None and len(t_gps_s) >= 2:
        vel_interp = np.column_stack(
            [np.interp(t_s, t_gps_s, vel_gps_enu_mps[:, k]) for k in range(3)]
        )
        speeds_xy = np.hypot(vel_gps_enu_mps[:, 0], vel_gps_enu_mps[:, 1])
        moving = np.flatnonzero(speeds_xy > 2.0)
        if len(moving) > 0:
            init_heading_xy = vel_gps_enu_mps[moving[0], :2]

    acc_init = np.mean(accel_b_mps2[: min(50, n)], axis=0)
    q = _initial_quat_from_gravity_and_heading(acc_init, init_heading_xy)
    quats[0] = q

    bias_dyn = np.zeros(3, dtype=np.float64)
    ki_zupt = 0.02

    for i in range(1, n):
        dt = float(t_s[i] - t_s[i - 1])
        if dt <= 0.0 or dt > 0.5:
            dt = 1.0 / STREAM_ODR_HZ

        acc = accel_b_mps2[i]
        gyr = gyro_b_rads[i] - bias_dyn
        acc_norm = float(np.linalg.norm(acc))
        gyr_norm = float(np.linalg.norm(gyr))

        # ZUPT : mise à jour douce du biais résiduel si strictement immobile
        if gyr_norm < 0.05 and abs(acc_norm - GRAVITY_MPS2) < 0.25:
            bias_dyn += ki_zupt * gyro_b_rads[i] * dt

        # Matrice courante R_{W <- B} depuis q
        qw, qx, qy, qz = q
        # Direction verticale monde U = [0, 0, 1] exprimée dans R_B (= 3e ligne de R_{W <- B})
        u_est_b = np.array(
            [
                2.0 * (qx * qz - qw * qy),
                2.0 * (qy * qz + qw * qx),
                1.0 - 2.0 * (qx * qx + qy * qy),
            ],
            dtype=np.float64,
        )

        omega_corr = np.zeros(3, dtype=np.float64)

        # 1. Rappel gravitaire pondéré contre l'accélération centripète
        if acc_norm > 1e-3:
            eps_a = abs(acc_norm - GRAVITY_MPS2) / GRAVITY_MPS2
            # Pénalise aussi légèrement les forts taux de lacet/roulis (virage engagé)
            gain_grav = kp_gravity * np.exp(-0.5 * (eps_a / sigma_accel_rel) ** 2)
            if gain_grav > 1e-4:
                acc_unit = acc / acc_norm
                err_grav_b = np.cross(acc_unit, u_est_b)
                omega_corr += gain_grav * err_grav_b

        # 2. Rappel de cap horizontal pur (autour de U uniquement) sur le vecteur vitesse GPS
        if vel_interp is not None:
            v_enu = vel_interp[i]
            v_xy_norm = float(np.hypot(v_enu[0], v_enu[1]))
            if v_xy_norm > 2.0:
                # 1re colonne de R_{W <- B} = axe avant X_B exprimé dans ENU
                xb_enu = np.array(
                    [
                        1.0 - 2.0 * (qy * qy + qz * qz),
                        2.0 * (qx * qy + qw * qz),
                        2.0 * (qx * qz - qw * qy),
                    ],
                    dtype=np.float64,
                )
                xb_xy_norm = float(np.hypot(xb_enu[0], xb_enu[1]))
                if xb_xy_norm > 0.2:
                    # Produit vectoriel horizontal (xb_xy x v_xy)_U = xb_E * v_N - xb_N * v_E
                    sin_yaw_err = (xb_enu[0] * v_enu[1] - xb_enu[1] * v_enu[0]) / (
                        xb_xy_norm * v_xy_norm
                    )
                    # Rotation corrective purement autour de la verticale monde U exprimée dans R_B
                    omega_corr += (kp_yaw_gps * sin_yaw_err) * u_est_b

        omega_total = gyr + omega_corr
        half_dt = 0.5 * dt
        dq = np.array(
            [1.0, omega_total[0] * half_dt, omega_total[1] * half_dt, omega_total[2] * half_dt],
            dtype=np.float64,
        )
        q = quat_normalize(quat_mul(q, dq))
        quats[i] = q

    return quats
