#!/usr/bin/env python3
"""Démonstration complète de bout en bout du pipeline Slope sur un skieur 3D simulé."""

from __future__ import annotations

import numpy as np

from slope.io import decode_slp_bytes, encode_slp_blocks
from slope.simulator import run_offline_pipeline, simulate_ski_run


def main() -> None:
    print("======================================================================")
    print(" Slope — Simulation 3D (Piste 22°, Pose clip désalignée, Charge ~2g)")
    print("======================================================================")

    sim = simulate_ski_run(
        duration_ski_s=24.0,
        slope_deg=22.0,
        speed_mps=14.0,
        mode="mixed",  # 1re moitié en carving coupé, 2e moitié en virages dérapés
        mount_angles_deg=(18.0, -14.0, 11.0),
    )

    # Passage par l'encodage/décodage binaire Flash .slp (256 o + CRC-16) comme sur l'ESP32-C3
    raw_slp = encode_slp_blocks(sim.imu_104, session_id=1)
    imu_decoded = decode_slp_bytes(raw_slp, verify_crc=True)
    print(f"Format Flash .slp vérifié : {len(raw_slp)} octets ({len(raw_slp) // 256} pages CRC-16 OK)")

    out = run_offline_pipeline(imu_decoded, sim.gps_1hz)

    r_err = out.calibration.r_boot_from_sensor @ sim.true_r_boot_from_sensor.T
    ang_err_deg = float(np.rad2deg(np.arccos(np.clip((np.trace(r_err) - 1.0) / 2.0, -1.0, 1.0))))
    print(
        f"Auto-calibration PCA      : erreur 3D = {ang_err_deg:.2f}° "
        f"(ratio PCA roulis = {out.calibration.pca_explained_ratio:.1%})"
    )

    n_valid = len(imu_decoded.t_s)
    ski_mask = imu_decoded.t_s > 8.0
    rmse_deg = float(
        np.sqrt(
            np.mean(
                np.rad2deg(
                    out.edge_angle_rad[ski_mask] - sim.true_edge_angle_104_rad[:n_valid][ski_mask]
                )
                ** 2
            )
        )
    )
    print(f"Précision Angle Carre 3D  : RMSE = {rmse_deg:.2f}° sur pente 22°\n")

    print(f"{'#':>2} | {'Côté':<6} | {'Début':>6} | {'Durée':>5} | {'Carre Max':>9} | {'Vitesse':>9} | {'Charge':>6} | {'Vib HF':>7} | {'Carving':>7}")
    print("-" * 78)
    for trn in out.summary.turns:
        side_fr = "Droite" if trn.direction == "right" else "Gauche"
        print(
            f"{trn.turn_index:2d} | {side_fr:<6} | {trn.t_start_s:5.1f}s | {trn.duration_s:4.2f}s | "
            f"{trn.max_edge_angle_deg:8.1f}° | {trn.peak_edge_rate_degs:6.0f}°/s | "
            f"{trn.mean_load_g:5.2f}g | {trn.mean_vib_rms_g * 1000:5.0f}mg | {trn.carving_index:6.0%}"
        )

    print("-" * 78)
    s = out.summary
    print(
        f"BILAN SESSION : {len(s.turns)} virages | Carre moy = {s.mean_max_edge_deg:.1f}° | "
        f"Carving = {s.mean_carving_index:.0%} | Symétrie G/D = {s.symmetry_score:.0%} | "
        f"SCORE SLOPE = {s.slope_score:.1f} / 100"
    )


if __name__ == "__main__":
    main()
