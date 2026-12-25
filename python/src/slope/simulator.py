"""Jumeau numérique 3D d'un skieur sur piste inclinée (416 Hz IMU + 1 Hz GPS) et pipeline complet."""

from __future__ import annotations

from dataclasses import dataclass

import numpy as np
from numpy.typing import NDArray

from slope import GRAVITY_MPS2, IMU_INTERNAL_ODR_HZ
from slope.calibration import BootCalibration, apply_boot_calibration, calibrate_sensor_to_boot
from slope.filters import decimate_416_to_104, estimate_attitude_mahony, quat_to_rotmat
from slope.geometry import (
    compute_edge_angle,
    estimate_slope_normals_from_gps,
    slope_normal_from_angles,
)
from slope.io import GpsTrack, ImuStream, sanitize_imu_stream
from slope.metrics import ActivityState, SessionSummary, classify_activity, segment_turns_and_score


@dataclass(frozen=True)
class SimulatedRun:
    """Jeu de données synthétique complet avec sa vérité terrain exacte."""

    t_416_s: NDArray[np.float64]
    accel_sensor_416_mps2: NDArray[np.float64]
    gyro_sensor_416_rads: NDArray[np.float64]
    imu_104: ImuStream
    gps_1hz: GpsTrack
    true_edge_angle_104_rad: NDArray[np.float64]
    true_r_boot_from_sensor: NDArray[np.float64]
    true_gyro_bias_rads: NDArray[np.float64]
    true_slope_normal_enu: NDArray[np.float64]


def _euler_zyx_to_rotmat(yaw_rad: float, pitch_rad: float, roll_rad: float) -> NDArray[np.float64]:
    """Construit une matrice SO(3) arbitraire pour simuler la pose non alignée du clip capteur."""
    cy, sy = np.cos(yaw_rad), np.sin(yaw_rad)
    cp, sp = np.cos(pitch_rad), np.sin(pitch_rad)
    cr, sr = np.cos(roll_rad), np.sin(roll_rad)
    rz = np.array([[cy, -sy, 0.0], [sy, cy, 0.0], [0.0, 0.0, 1.0]])
    ry = np.array([[cp, 0.0, sp], [0.0, 1.0, 0.0], [-sp, 0.0, cp]])
    rx = np.array([[1.0, 0.0, 0.0], [0.0, cr, -sr], [0.0, sr, cr]])
    return rz @ ry @ rx


def simulate_ski_run(
    duration_ski_s: float = 24.0,
    static_start_s: float = 4.0,
    slope_deg: float = 22.0,
    aspect_deg: float = 0.0,
    speed_mps: float = 14.0,
    turn_freq_hz: float = 0.35,
    max_heading_swing_deg: float = 38.0,
    extra_angulation_deg: float = 8.0,
    mode: str = "carving",
    fault: str = "none",
    mount_angles_deg: tuple[float, float, float] = (18.0, -14.0, 11.0),
    seed: int = 42,
) -> SimulatedRun:
    """Simule rigoureusement en 3D un skieur descendant une piste inclinée d'angle `slope_deg`.

    Défauts techniques simulables (`fault`) pour tester le moteur de diagnostic en boucle fermée :
      - `"none"` : conduite équilibrée nominale.
      - `"slow_transition"` : plateau mort à plat (`|theta| < 5°`, ~0.45 s) entre chaque virage.
      - `"late_engagement"` : prise de carre retardée après la ligne de pente (`t_engage > 0.05`).
      - `"backseat"` : tangage tibia reculé de -10° pendant les virages.
    """
    rng = np.random.default_rng(seed)
    fs = float(IMU_INTERNAL_ODR_HZ)
    dt = 1.0 / fs
    total_s = static_start_s + duration_ski_s
    n = int(round(total_s * fs))
    t = np.arange(n, dtype=np.float64) * dt

    alpha = np.deg2rad(slope_deg)
    aspect = np.deg2rad(aspect_deg)
    n_piste = slope_normal_from_angles(alpha, aspect)

    # Base orthonormée du plan de la piste :
    # d_fall = ligne de plus grande pente descendante ; d_cross = traversée vers la droite
    d_fall = np.array(
        [np.cos(alpha) * np.sin(aspect), np.cos(alpha) * np.cos(aspect), -np.sin(alpha)],
        dtype=np.float64,
    )
    d_cross = np.cross(n_piste, d_fall)
    d_cross /= np.linalg.norm(d_cross)

    # Profil de vitesse doux (rampe de poussée de 1.5 s après static_start_s)
    tau = np.maximum(0.0, t - static_start_s)
    ramp = np.clip(tau / 1.5, 0.0, 1.0)
    ramp_smooth = ramp * ramp * (3.0 - 2.0 * ramp)
    v_mag = speed_mps * ramp_smooth

    # Angle de lacet sur le plan de la piste autour de la ligne de pente : psi_slope(tau)
    psi_max = np.deg2rad(max_heading_swing_deg)
    omega_turn = 2.0 * np.pi * turn_freq_hz
    psi_slope = psi_max * np.sin(omega_turn * tau) * ramp_smooth

    # Vecteur tangent unitaire d'avancement sur la piste (= X_B pendant la glisse)
    u_forward = np.outer(np.cos(psi_slope), d_fall) + np.outer(np.sin(psi_slope), d_cross)
    vel_w = u_forward * v_mag[:, None]
    pos_w = np.cumsum(vel_w * dt, axis=0)

    # Accélération cinématique exacte dans ENU : a_kin = dv/dt
    acc_kin_w = np.gradient(vel_w, dt, axis=0)
    # Réaction spécifique ressentie par un accéléromètre sans bruit : f_W = a_kin + g0 * U
    specific_force_w = acc_kin_w + np.array([0.0, 0.0, GRAVITY_MPS2])

    # Construction de l'orientation chaussure R_{W <- B}(t) :
    # Pendant la phase statique initiale (tau == 0), le skieur est debout sur une zone plate de départ
    r_wb = np.zeros((n, 3, 3), dtype=np.float64)
    true_edge = np.zeros(n, dtype=np.float64)
    ang_extra_rad = np.deg2rad(extra_angulation_deg)

    for i in range(n):
        if v_mag[i] < 0.05:
            # À l'arrêt sur le replat de départ, orienté vers l'azimut de la pente
            xb0 = np.array([np.sin(aspect), np.cos(aspect), 0.0], dtype=np.float64)
            zb0 = np.array([0.0, 0.0, 1.0], dtype=np.float64)
            yb0 = np.cross(zb0, xb0)
            r_wb[i] = np.column_stack([xb0, yb0, zb0])
            true_edge[i] = 0.0
        else:
            xb = u_forward[i]
            # Repère ski à plat sur la piste : Y_flat = n_piste x X_B (vers la gauche du skieur)
            y_flat = np.cross(n_piste, xb)
            y_flat /= np.linalg.norm(y_flat)

            # Composantes de la réaction apparente dans le plan transversal à la piste
            f_lat_left = float(np.dot(specific_force_w[i], y_flat))
            f_norm_piste = float(np.dot(specific_force_w[i], n_piste))

            # En virage à droite (virage vers +d_cross), l'accélération centripète pointe vers la droite
            # (-y_flat => f_lat_left < 0). Pour équilibrer le pendule inversé, Z_B penche vers la droite
            # (-y_flat), ce qui correspond à un angle de carre theta > 0 !
            theta_bal = np.arctan2(-f_lat_left, max(1.0, f_norm_piste))
            theta = theta_bal + ang_extra_rad * np.tanh(theta_bal / 0.25)

            # Injection contrôlée d'un défaut technique pour validation en boucle fermée
            if fault == "slow_transition":
                # Plateau continu à plat (|theta| < 5° pendant ~0.45 s) autour de chaque transition
                dead = np.deg2rad(38.0)
                if abs(theta) <= dead:
                    theta = 0.0
                else:
                    theta = np.sign(theta) * (abs(theta) - dead) * 2.2
            elif fault == "late_engagement":
                # Retarde l'engagement de carre par rapport au passage de la ligne de pente
                phase = (omega_turn * tau[i]) % np.pi
                if phase < 0.55 * np.pi:
                    theta *= 0.22

            true_edge[i] = theta

            # Rotation d'angle +theta autour de xb (règle de la main droite : Y_flat -> n_piste -> -Y_flat)
            ct, st = np.cos(theta), np.sin(theta)
            yb = ct * y_flat + st * n_piste
            zb = ct * n_piste - st * y_flat

            # Défaut "backseat" : bascule en arrière de -10° autour de yb (tangage négatif)
            if fault == "backseat":
                bp = np.deg2rad(-10.0) * ramp_smooth[i]
                cb, sb = np.cos(bp), np.sin(bp)
                xb_t = cb * xb - sb * zb
                zb_t = sb * xb + cb * zb
                xb, zb = xb_t, zb_t

            r_wb[i] = np.column_stack([xb, yb, zb])

    # Transition douce de l'orientation entre l'arrêt à plat et l'entrée sur la pente
    # Vitesse angulaire exacte dans R_B : Omega_x = R^T * dR/dt
    dr_dt = np.gradient(r_wb, dt, axis=0)
    gyro_b_true = np.zeros((n, 3), dtype=np.float64)
    accel_b_clean = np.zeros((n, 3), dtype=np.float64)
    for i in range(n):
        rt = r_wb[i].T
        skew = rt @ dr_dt[i]
        gyro_b_true[i] = np.array(
            [skew[2, 1] - skew[1, 2], skew[0, 2] - skew[2, 0], skew[1, 0] - skew[0, 1]]
        ) * 0.5
        accel_b_clean[i] = rt @ specific_force_w[i]

    # Ajout des vibrations haute fréquence (50-190 Hz) selon le style de ski
    chatter_b = np.zeros((n, 3), dtype=np.float64)
    for i in range(n):
        if v_mag[i] > 1.0:
            if mode == "carving":
                is_skid = False
            elif mode == "skidding":
                is_skid = True
            else:
                # Mode "mixed" : 1re moitié en carving pur, 2e moitié en virages dérapés
                is_skid = tau[i] > (0.5 * duration_ski_s)

            edge_factor = 0.4 + 0.6 * min(1.0, abs(true_edge[i]) / np.deg2rad(35.0))
            # Amplitudes 50-190 Hz réalistes (calibrées sur vraie neige hivernale :
            # carving propre ~0.15 g RMS vs dérapage marqué ~2.1 g RMS)
            amp_mps2 = (34.0 if is_skid else 2.2) * edge_factor
            chatter_lat = amp_mps2 * (
                0.7 * np.sin(2.0 * np.pi * 95.0 * t[i])
                + 0.5 * np.sin(2.0 * np.pi * 142.0 * t[i] + 0.7)
            )
            chatter_b[i, 1] = chatter_lat
            chatter_b[i, 2] = 0.35 * chatter_lat

    # Passage dans le repère Capteur R_S (clip posé de travers sur le collier) + biais + bruit
    r_boot_from_sensor = _euler_zyx_to_rotmat(
        np.deg2rad(mount_angles_deg[0]),
        np.deg2rad(mount_angles_deg[1]),
        np.deg2rad(mount_angles_deg[2]),
    )
    r_sensor_from_boot = r_boot_from_sensor.T

    true_gyro_bias = np.array([0.018, -0.012, 0.009], dtype=np.float64)  # ~1 deg/s de biais
    accel_s = (accel_b_clean + chatter_b) @ r_sensor_from_boot.T + rng.normal(0.0, 0.04, (n, 3))
    gyro_s = gyro_b_true @ r_sensor_from_boot.T + true_gyro_bias + rng.normal(0.0, 0.003, (n, 3))

    # Décimation 416 -> 104 Hz identique au firmware
    t_104, acc_104, gyr_104, vib_104 = decimate_416_to_104(t, accel_s, gyro_s)
    imu_104 = ImuStream(
        t_s=t_104,
        accel_mps2=acc_104,
        gyro_rads=gyr_104,
        vib_rms_mps2=vib_104,
        boot_side="R",
        is_simulated=True,
    )

    # Sous-échantillonnage GPS à 1 Hz
    gps_step = int(round(fs))
    gps_idx = np.arange(0, n, gps_step)
    gps_track = GpsTrack(
        t_s=t[gps_idx],
        pos_enu_m=pos_w[gps_idx] + rng.normal(0.0, 0.15, (len(gps_idx), 3)),
        vel_enu_mps=vel_w[gps_idx] + rng.normal(0.0, 0.08, (len(gps_idx), 3)),
    )

    return SimulatedRun(
        t_416_s=t,
        accel_sensor_416_mps2=accel_s,
        gyro_sensor_416_rads=gyro_s,
        imu_104=imu_104,
        gps_1hz=gps_track,
        true_edge_angle_104_rad=true_edge[3::4],
        true_r_boot_from_sensor=r_boot_from_sensor,
        true_gyro_bias_rads=true_gyro_bias,
        true_slope_normal_enu=n_piste,
    )


@dataclass(frozen=True)
class PipelineOutput:
    """Sortie complète de bout en bout du pipeline d'analyse Slope."""

    calibration: BootCalibration
    quats_wb: NDArray[np.float64]
    slope_normals_104_enu: NDArray[np.float64]
    edge_angle_rad: NDArray[np.float64]
    summary: SessionSummary


def run_offline_pipeline(
    imu: ImuStream,
    gps: GpsTrack,
    *,
    ski_sidecut_radius_m: float | None = None,
    skier_level: int | None = None,
) -> PipelineOutput:
    """Exécute toute la chaîne algorithmique Phase 2 sur un flux IMU 104 Hz + trace GPS 1 Hz."""
    imu, _ = sanitize_imu_stream(imu)

    # Masques GPS grossiers pour isoler la calibration sur la glisse et le statique au sol
    # (exclut les balancements en télésiège et la marche en chaussures de ski)
    v_h_gps = np.hypot(gps.vel_enu_mps[:, 0], gps.vel_enu_mps[:, 1])
    v_u_gps = gps.vel_enu_mps[:, 2]
    v_h_104 = np.interp(imu.t_s, gps.t_s, v_h_gps)
    v_u_104 = np.interp(imu.t_s, gps.t_s, v_u_gps)
    gps_ski_mask = (v_h_104 > 2.5) & (v_u_104 < -0.25)
    gps_ground_static = (v_h_104 < 0.8) & (np.abs(v_u_104) < 0.25)

    cal = calibrate_sensor_to_boot(
        imu.accel_mps2,
        imu.gyro_rads,
        ski_mask=gps_ski_mask if int(np.sum(gps_ski_mask)) >= 50 else None,
        ground_static_mask=gps_ground_static if int(np.sum(gps_ground_static)) >= 20 else None,
    )
    accel_b, gyro_b = apply_boot_calibration(imu.accel_mps2, imu.gyro_rads, cal)

    quats = estimate_attitude_mahony(
        imu.t_s,
        accel_b,
        gyro_b,
        t_gps_s=gps.t_s,
        vel_gps_enu_mps=gps.vel_enu_mps,
    )
    rot_wb = quat_to_rotmat(quats)
    boot_forward_enu = rot_wb[:, :, 0]
    boot_up_enu = rot_wb[:, :, 2]

    normals_gps = estimate_slope_normals_from_gps(gps.t_s, gps.pos_enu_m, window_s=12.0)
    normals_104 = np.column_stack(
        [np.interp(imu.t_s, gps.t_s, normals_gps[:, k]) for k in range(3)]
    )
    normals_104 /= np.linalg.norm(normals_104, axis=-1, keepdims=True)

    speed_gps = np.linalg.norm(gps.vel_enu_mps, axis=-1)
    speed_104 = np.interp(imu.t_s, gps.t_s, speed_gps)

    edge_rad = np.asarray(
        compute_edge_angle(boot_forward_enu, boot_up_enu, normals_104), dtype=np.float64
    )
    states = classify_activity(
        imu.t_s, gyro_b, t_gps_s=gps.t_s, vel_gps_enu_mps=gps.vel_enu_mps
    )
    skiing_mask = np.array([st == ActivityState.SKIING for st in states], dtype=np.bool_)
    summary = segment_turns_and_score(
        imu.t_s,
        edge_rad,
        accel_b,
        imu.vib_rms_mps2,
        active_mask=skiing_mask,
        rot_wb=rot_wb,
        slope_normals_enu=normals_104,
        speed_mps=speed_104,
        gyro_b_rads=gyro_b,
        ski_sidecut_radius_m=ski_sidecut_radius_m,
        skier_level=skier_level,
    )

    return PipelineOutput(
        calibration=cal,
        quats_wb=quats,
        slope_normals_104_enu=normals_104,
        edge_angle_rad=edge_rad,
        summary=summary,
    )


def simulate_dual_a_frame_run(
    duration_ski_s: float = 20.0,
    inside_attenuation: float = 0.52,
    seed: int = 33,
) -> tuple[ImuStream, ImuStream, GpsTrack]:
    """Simule une paire `(left_imu, right_imu, gps)` présentant un défaut d'A-frame.

    Sur chaque virage, le ski extérieur prend tout l'angle de carre nominal tandis que
    le ski intérieur reste plus à plat (`inside_attenuation * theta`), générant un
    `d_theta_apex_deg > 15°` détectable par `analyze_dual_boot` + `diagnose_piste_run`.
    """
    sim_ext = simulate_ski_run(
        duration_ski_s=duration_ski_s,
        mode="carving",
        extra_angulation_deg=12.0,
        mount_angles_deg=(0.0, 0.0, 0.0),
        seed=seed,
    )
    sim_int = simulate_ski_run(
        duration_ski_s=duration_ski_s,
        mode="carving",
        max_heading_swing_deg=38.0 * inside_attenuation,
        extra_angulation_deg=0.0,
        mount_angles_deg=(0.0, 0.0, 0.0),
        seed=seed,
    )
    # En virage à droite (true_edge > 0) : gauche = extérieur, droite = intérieur
    # En virage à gauche (true_edge < 0) : droite = extérieur, gauche = intérieur
    is_right = sim_ext.true_edge_angle_104_rad >= 0.0
    n = len(sim_ext.imu_104.t_s)
    m = is_right[:n]

    acc_l = np.where(m[:, None], sim_ext.imu_104.accel_mps2, sim_int.imu_104.accel_mps2)
    gyr_l = np.where(m[:, None], sim_ext.imu_104.gyro_rads, sim_int.imu_104.gyro_rads)
    acc_r = np.where(m[:, None], sim_int.imu_104.accel_mps2, sim_ext.imu_104.accel_mps2)
    gyr_r = np.where(m[:, None], sim_int.imu_104.gyro_rads, sim_ext.imu_104.gyro_rads)

    left = ImuStream(
        t_s=sim_ext.imu_104.t_s.copy(),
        accel_mps2=acc_l,
        gyro_rads=gyr_l,
        vib_rms_mps2=sim_ext.imu_104.vib_rms_mps2.copy(),
        boot_side="L",
        is_simulated=True,
    )
    right = ImuStream(
        t_s=sim_ext.imu_104.t_s.copy(),
        accel_mps2=acc_r,
        gyro_rads=gyr_r,
        vib_rms_mps2=sim_ext.imu_104.vib_rms_mps2.copy(),
        boot_side="R",
        is_simulated=True,
    )
    return left, right, sim_ext.gps_1hz
