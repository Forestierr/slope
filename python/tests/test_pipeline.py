"""Tests unitaires de bout en bout (codec .slp, PCA 3D, Mahony centripète, carving vs dérapage)."""

from __future__ import annotations

import unittest

import numpy as np

from slope.calibration import ClockSynchronizer
from slope.geometry import compute_edge_angle, slope_normal_from_angles
from slope.io import decode_slp_bytes, encode_slp_blocks
from slope.simulator import run_offline_pipeline, simulate_ski_run


class TestSlopePipeline(unittest.TestCase):
    def test_3d_geometry_no_slope_trap(self) -> None:
        alpha = np.deg2rad(25.0)
        n_piste = slope_normal_from_angles(alpha, 0.0)

        # Trace directe à plat sur pente 25° -> carre = 0°
        u_down = np.array([0.0, np.cos(alpha), -np.sin(alpha)])
        self.assertAlmostEqual(float(compute_edge_angle(u_down, n_piste, n_piste)), 0.0, places=9)

        # Traversée horizontale à plat sur pente 25° -> carre = 0°
        u_trav = np.array([1.0, 0.0, 0.0])
        self.assertAlmostEqual(float(compute_edge_angle(u_trav, n_piste, n_piste)), 0.0, places=9)

        # Traversée horizontale chaussure verticale -> carre = +25°
        z_world = np.array([0.0, 0.0, 1.0])
        edge_deg = float(np.rad2deg(compute_edge_angle(u_trav, z_world, n_piste)))
        self.assertAlmostEqual(edge_deg, 25.0, places=7)

    def test_slp_binary_roundtrip_and_crc_detection(self) -> None:
        sim = simulate_ski_run(duration_ski_s=4.0, static_start_s=1.0)
        raw = encode_slp_blocks(sim.imu_104, session_id=7)
        self.assertEqual(len(raw) % 256, 0)

        decoded = decode_slp_bytes(raw, verify_crc=True)
        n = len(decoded.t_s)
        self.assertGreater(n, 400)
        np.testing.assert_allclose(decoded.accel_mps2, sim.imu_104.accel_mps2[:n], atol=0.02)
        np.testing.assert_allclose(decoded.gyro_rads, sim.imu_104.gyro_rads[:n], atol=0.003)

        # Corruption d'un bit -> doit lever une erreur CRC-16
        corrupted = bytearray(raw)
        corrupted[42] ^= 0x04
        with self.assertRaises(ValueError):
            decode_slp_bytes(bytes(corrupted), verify_crc=True)

    def test_pca_autocalibration_and_180deg_disambiguation(self) -> None:
        # Test avec deux poses très différentes (dont une retournée à près de 160° en lacet !)
        for yaw_deg in (22.0, -155.0):
            sim = simulate_ski_run(
                duration_ski_s=16.0,
                mount_angles_deg=(yaw_deg, -15.0, 12.0),
                seed=123,
            )
            out = run_offline_pipeline(sim.imu_104, sim.gps_1hz)
            r_err = out.calibration.r_boot_from_sensor @ sim.true_r_boot_from_sensor.T
            ang_err_deg = float(
                np.rad2deg(np.arccos(np.clip((np.trace(r_err) - 1.0) / 2.0, -1.0, 1.0)))
            )
            self.assertLess(ang_err_deg, 2.0, msg=f"Échec calibration pour yaw={yaw_deg}°")

    def test_static_mask_and_calibration_with_lsm6ds3_gyro_bias(self) -> None:
        from slope.calibration import calibrate_sensor_to_boot, find_static_mask

        sim = simulate_ski_run(duration_ski_s=14.0, static_start_s=2.0, seed=42)
        # Biais statique typique mesuré sur GY-LSM6DS3 (±2000 dps) : (+2.7, -5.8, -2.6) °/s
        extra_bias_rads = np.deg2rad(np.array([2.7, -5.8, -2.6]))
        biased_gyro = sim.imu_104.gyro_rads + extra_bias_rads

        mask = find_static_mask(sim.imu_104.accel_mps2, biased_gyro)
        self.assertGreaterEqual(int(np.sum(mask)), 150)

        cal = calibrate_sensor_to_boot(sim.imu_104.accel_mps2, biased_gyro)
        np.testing.assert_allclose(cal.gyro_bias_rads, extra_bias_rads, atol=0.025)
        r_err = cal.r_boot_from_sensor @ sim.true_r_boot_from_sensor.T
        ang_err_deg = float(
            np.rad2deg(np.arccos(np.clip((np.trace(r_err) - 1.0) / 2.0, -1.0, 1.0)))
        )
        self.assertLess(ang_err_deg, 2.5)

    def test_carving_vs_skidding_discrimination_and_edge_accuracy(self) -> None:
        sim_carve = simulate_ski_run(duration_ski_s=20.0, mode="carving", seed=7)
        sim_skid = simulate_ski_run(duration_ski_s=20.0, mode="skidding", seed=7)

        out_carve = run_offline_pipeline(sim_carve.imu_104, sim_carve.gps_1hz)
        out_skid = run_offline_pipeline(sim_skid.imu_104, sim_skid.gps_1hz)

        # Précision de l'angle de carre sous accélération centripète > 1.8g
        ski_mask = sim_carve.imu_104.t_s > 8.0
        rmse_deg = float(
            np.sqrt(
                np.mean(
                    np.rad2deg(
                        out_carve.edge_angle_rad[ski_mask]
                        - sim_carve.true_edge_angle_104_rad[ski_mask]
                    )
                    ** 2
                )
            )
        )
        self.assertLess(rmse_deg, 5.0)
        self.assertGreaterEqual(len(out_carve.summary.turns), 10)

        # Séparation nette de l'Indice de Carving et du Score Slope
        self.assertGreater(out_carve.summary.mean_carving_index, 0.80)
        self.assertLess(out_skid.summary.mean_carving_index, 0.30)
        self.assertGreater(out_carve.summary.slope_score, out_skid.summary.slope_score + 15.0)

    def test_clock_synchronizer_drift_compensation(self) -> None:
        sync = ClockSynchronizer(max_rtt_s=0.050)
        # Horloge capteur décalée de -100 s et dérivant de +40 ppm (froid -10°C)
        true_alpha = 1.000040
        true_beta = 100.250
        for k in range(12):
            t_sens = k * 10.0
            t_true_phone = true_alpha * t_sens + true_beta
            sync.add_exchange(t_true_phone - 0.008, t_sens, t_true_phone + 0.008)

        # Paquet retardé (RTT = 90 ms) -> doit être rejeté
        rejected = sync.add_exchange(200.0, 99.75, 200.090)
        self.assertFalse(rejected)

        t_query = np.array([0.0, 600.0, 1800.0])  # Jusqu'à 30 minutes de run
        mapped = sync.map_sensor_to_phone(t_query)
        expected = true_alpha * t_query + true_beta
        max_err_ms = float(np.max(np.abs(mapped - expected)) * 1000.0)
        self.assertLess(max_err_ms, 1.0)

    def test_sync_impacts_and_imu_to_watch_alignment(self) -> None:
        from slope import GRAVITY_MPS2
        from slope.calibration import align_imu_to_gps_by_activity, detect_sync_impacts

        # 1. Séquence de 3 chocs bâton espacés de 0.6 s
        fs = 104.0
        t = np.arange(0.0, 5.0, 1.0 / fs)
        acc = np.tile(np.array([0.0, 0.0, GRAVITY_MPS2]), (len(t), 1))
        true_taps = [1.0, 1.6, 2.2]
        for tap_t in true_taps:
            idx = int(round(tap_t * fs))
            acc[idx, 2] = 9.5 * GRAVITY_MPS2
        detected = detect_sync_impacts(t, acc)
        self.assertEqual(len(detected), 3)
        for d, expected in zip(detected, true_taps):
            self.assertAlmostEqual(d, expected, delta=0.02)

        # 2. Recalage d'un run IMU de 30 s décalé de +420 s dans une trace montre de 600 s
        t_gps = np.arange(0.0, 600.0, 1.0)
        vel_gps = np.zeros((len(t_gps), 3))
        # Descente active entre t=425 s et t=455 s
        vel_gps[425:455, 1] = 12.0

        t_imu = np.arange(0.0, 40.0, 0.1)
        gyro_imu = np.zeros((len(t_imu), 3))
        # Activité angulaire correspondante entre t_imu=5 s et t_imu=35 s -> offset exact = +420 s
        gyro_imu[50:350, 0] = 1.2

        offset_s, corr = align_imu_to_gps_by_activity(t_imu, gyro_imu, t_gps, vel_gps)
        self.assertGreater(corr, 0.85)
        self.assertAlmostEqual(offset_s, 420.0, delta=2.0)

    def test_jump_and_freestyle_trick_detection(self) -> None:
        from slope import GRAVITY_MPS2
        from slope.metrics.jumps import detect_jumps_and_tricks

        fs = 104.0
        t = np.arange(0.0, 12.0, 1.0 / fs)
        acc = np.tile(np.array([0.0, 0.0, GRAVITY_MPS2]), (len(t), 1))
        gyro = np.zeros((len(t), 3))
        speed = np.full(len(t), 12.0)  # 12 m/s ~ 43 km/h

        # Saut 1 : t=[2.0 .. 2.70s] (airtime 0.70 s -> h ~ 0.60 m, L ~ 8.4 m) avec 360° en lacet
        m1 = (t >= 2.0) & (t < 2.70)
        acc[m1] = 0.05 * GRAVITY_MPS2
        gyro[m1, 2] = np.deg2rad(360.0 / 0.70)
        acc[(t >= 2.70) & (t < 2.78), 2] = 3.2 * GRAVITY_MPS2

        # Saut 2 : t=[6.0 .. 6.85s] (airtime 0.85 s -> h ~ 0.89 m, L ~ 10.2 m) avec Backflip (-360° pitch)
        m2 = (t >= 6.0) & (t < 6.85)
        acc[m2] = 0.05 * GRAVITY_MPS2
        gyro[m2, 1] = np.deg2rad(-360.0 / 0.85)
        acc[(t >= 6.85) & (t < 6.95), 2] = 3.8 * GRAVITY_MPS2

        jumps = detect_jumps_and_tricks(t, acc, gyro, speed_mps=speed)
        self.assertEqual(len(jumps), 2)

        self.assertEqual(jumps[0].trick_label, "360")
        self.assertAlmostEqual(jumps[0].airtime_s, 0.70, delta=0.03)
        self.assertAlmostEqual(jumps[0].est_height_m, 0.60, delta=0.06)
        self.assertAlmostEqual(jumps[0].est_length_m, 8.4, delta=0.5)

        self.assertEqual(jumps[1].trick_label, "Backflip")
        self.assertAlmostEqual(jumps[1].airtime_s, 0.85, delta=0.03)
        self.assertAlmostEqual(jumps[1].est_height_m, 0.89, delta=0.08)

    def test_fall_detection_and_coach_tips(self) -> None:
        from slope import GRAVITY_MPS2
        from slope.metrics.coach import format_strava_summary, generate_coach_tips
        from slope.metrics.falls import detect_falls

        fs = 104.0
        t = np.arange(0.0, 15.0, 1.0 / fs)
        acc = np.tile(np.array([0.0, 0.0, GRAVITY_MPS2]), (len(t), 1))
        gyro = np.tile(np.array([0.8, 0.0, 0.0]), (len(t), 1))  # En train de skier activement
        vib = np.full(len(t), 0.05 * GRAVITY_MPS2)

        # Choc 1 à t=3s (réception de saut 7g mais le skieur continue de tourner) -> PAS une chute !
        acc[int(3.0 * fs), 2] = 7.0 * GRAVITY_MPS2

        # Choc 2 à t=8s (chute 8.5g précédée de broutement 350mg + arrêt complet de 5s) -> CHUTE !
        vib[(t >= 7.0) & (t < 8.0)] = 0.35 * GRAVITY_MPS2
        acc[int(8.0 * fs), 1] = 8.5 * GRAVITY_MPS2
        gyro[t >= 8.5] = 0.02

        falls = detect_falls(t, acc, gyro, vib_rms_mps2=vib)
        self.assertEqual(len(falls), 1)
        self.assertAlmostEqual(falls[0].t_impact_s, 8.0, delta=0.2)
        self.assertIn("broutement", falls[0].cause_hint.lower())

        # Vérification Coach Slope & Résumé Strava sur simulation dérapée
        sim_skid = simulate_ski_run(duration_ski_s=16.0, mode="skidding", seed=9)
        out_skid = run_offline_pipeline(sim_skid.imu_104, sim_skid.gps_1hz)
        tips = generate_coach_tips(out_skid.summary, falls=falls, mean_slope_deg=22.0)
        self.assertTrue(any(tip.category == "carving" for tip in tips))
        self.assertTrue(any(tip.category == "falls" for tip in tips))

        strava_txt = format_strava_summary("Glacier 3000", out_skid.summary, falls=falls)
        self.assertIn("Score Slope", strava_txt)
        self.assertIn("1 chute", strava_txt)

    def test_dual_boot_alignment_and_carv_metrics(self) -> None:
        from slope.io import ImuStream
        from slope.metrics.dual import analyze_dual_boot

        sim = simulate_ski_run(duration_ski_s=20.0, mode="carving", seed=21)
        right = sim.imu_104
        # Simuler un capteur gauche décalé de +1.35 s dans son horloge locale
        true_offset = 1.35
        left = ImuStream(
            t_s=right.t_s - true_offset,
            accel_mps2=right.accel_mps2.copy(),
            gyro_rads=right.gyro_rads.copy(),
            vib_rms_mps2=right.vib_rms_mps2.copy(),
            boot_side="L",
        )
        dual = analyze_dual_boot(left, right, gps=sim.gps_1hz)
        self.assertAlmostEqual(dual.offset_l_to_r_s, true_offset, delta=0.05)
        self.assertGreaterEqual(len(dual.dual_turns), 4)
        self.assertGreater(dual.mean_edge_similarity_pct, 90.0)
        self.assertGreater(dual.mean_parallel_score_pct, 90.0)
        self.assertAlmostEqual(dual.mean_outside_balance_pct, 50.0, delta=3.0)

    def test_ble_wrap32_reboot_sanitizer_and_walking_steps_regression(self) -> None:
        from slope import GRAVITY_MPS2
        from slope.calibration import UINT32_US_WRAP_S
        from slope.io import ImuStream, sanitize_imu_stream
        from slope.metrics.falls import detect_falls
        from slope.metrics.jumps import detect_jumps_and_tricks
        from slope.metrics.steps import detect_walking_steps

        # 1. ClockSynchronizer : unwrap 32 bits au-delà de 71 min 35 s + reset sur reboot capteur
        sync = ClockSynchronizer(max_rtt_s=0.050)
        sync.add_exchange(4400.0, 4390.0, 4400.010)
        sync.add_exchange(4410.0, 4400.0, 4410.010)
        t32_wrapped = 4405.0 - UINT32_US_WRAP_S  # ~110.03 s après wrap 32 bits
        t64_unwrapped = sync.unwrap_sensor_timestamp_32(t32_wrapped)
        self.assertAlmostEqual(t64_unwrapped, 4405.0, delta=1e-4)

        # Reboot capteur : t2 repart à 5.0 s -> le synchroniseur doit purger l'ancienne époque
        sync.add_exchange(5000.0, 5.0, 5000.010)
        mapped = float(sync.map_sensor_to_phone(np.array([10.0]))[0])
        self.assertAlmostEqual(mapped, 5005.005, delta=0.02)

        # 2. sanitize_imu_stream : déduplique les paquets de 10 éch. et répare un wrap 32 bits
        fs = 104.0
        n_pkt = 6
        base_acc = np.arange(n_pkt * 10 * 3, dtype=np.float64).reshape(n_pkt, 10, 3) * 0.01
        base_gyr = np.arange(n_pkt * 10 * 3, dtype=np.float64).reshape(n_pkt, 10, 3) * 0.001
        base_vib = np.full((n_pkt, 10), 0.1, dtype=np.float64)
        # Dupliquer les 3 derniers paquets (comme sur reconnexion BLE)
        pkts_acc = np.concatenate([base_acc[:3], np.repeat(base_acc[3:], 2, axis=0)], axis=0).reshape(-1, 3)
        pkts_gyr = np.concatenate([base_gyr[:3], np.repeat(base_gyr[3:], 2, axis=0)], axis=0).reshape(-1, 3)
        pkts_vib = np.concatenate([base_vib[:3], np.repeat(base_vib[3:], 2, axis=0)], axis=0).reshape(-1)
        t_corrupt = np.arange(len(pkts_vib), dtype=np.float64) / fs + 4294.7
        t_corrupt[40:] -= UINT32_US_WRAP_S  # Wrap 32 bits
        dirty = ImuStream(t_corrupt, pkts_acc, pkts_gyr, pkts_vib)
        clean, rep = sanitize_imu_stream(dirty)
        self.assertEqual(rep.duplicate_packets_removed, 3)
        self.assertEqual(len(clean.t_s), 60)
        self.assertGreaterEqual(rep.wrap32_repaired, 1)
        self.assertTrue(np.all(np.diff(clean.t_s) > 0.0))

        # 3. Marche en chaussures de ski : pas détectés, 0 faux saut, 0 fausse chute sur déchaussage
        t_w = np.arange(0.0, 20.0, 1.0 / fs)
        acc_w = np.tile(np.array([0.0, 0.0, GRAVITY_MPS2]), (len(t_w), 1))
        gyr_w = np.zeros((len(t_w), 3))
        vib_w = np.full(len(t_w), 0.010 * GRAVITY_MPS2)  # 10 mg en marchant
        spd_w = np.full(len(t_w), 1.1)  # ~4 km/h
        # 6 foulées espacées de 1.4 s (swing omega_Y = -3.8 rad/s sur 0.30 s => ~-65° + choc talon 3.5 g)
        for k in range(6):
            t0 = 2.0 + k * 1.4
            m_sw = (t_w >= t0) & (t_w < t0 + 0.30)
            gyr_w[m_sw, 1] = -3.8
            m_hs = (t_w >= t0 + 0.32) & (t_w < t0 + 0.38)
            acc_w[m_hs, 2] = 3.5 * GRAVITY_MPS2
        # Choc de déchaussage 8.5 g à t=12 s suivi d'un arrêt complet (vitesse marche = 1.1 m/s)
        acc_w[int(12.0 * fs), 2] = 8.5 * GRAVITY_MPS2

        steps = detect_walking_steps(t_w, acc_w, gyr_w, vib_rms_mps2=vib_w, speed_mps=spd_w)
        self.assertEqual(steps.strides_count, 6)
        self.assertEqual(steps.estimated_steps_count, 12)
        self.assertAlmostEqual(steps.mean_cadence_spm, 85.7, delta=3.0)

        # Aucun faux saut (même sans vitesse GPS !) et aucune fausse chute
        self.assertEqual(len(detect_jumps_and_tricks(t_w, acc_w, gyr_w, vib_rms_mps2=vib_w)), 0)
        self.assertEqual(len(detect_falls(t_w, acc_w, gyr_w, vib_rms_mps2=vib_w, speed_mps=spd_w)), 0)


if __name__ == "__main__":
    unittest.main()
