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


if __name__ == "__main__":
    unittest.main()
