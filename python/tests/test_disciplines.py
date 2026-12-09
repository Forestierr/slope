"""Tests unitaires synthétiques pour le moteur de diagnostic piste et les modules par discipline."""

from __future__ import annotations

import unittest

import numpy as np

from slope import GRAVITY_MPS2
from slope.disciplines import DataQuality, Discipline, suggest_discipline
from slope.disciplines.freeride import SnowTypeProxy, analyze_freeride_run
from slope.disciplines.freestyle import analyze_freestyle_session
from slope.disciplines.nordic import analyze_classic_nordic, analyze_skating_nordic
from slope.disciplines.piste import (
    SkierBaseline,
    compute_piste_quality,
    diagnose_piste_run,
    should_emit_live_audio_cue,
)
from slope.disciplines.rando import analyze_rando_ascent
from slope.metrics import SessionSummary, TurnMetrics
from slope.metrics.dual import DualTurnMetrics
from slope.metrics.jumps import detect_jumps_and_tricks
from slope.simulator import run_offline_pipeline, simulate_ski_run


def _make_turn(
    idx: int,
    direction: str = "right",
    *,
    max_edge_deg: float = 42.0,
    carving_index: float = 0.85,
    t_flat_s: float = 0.12,
    t_engage_rel: float | None = -0.05,
    skid_ratio: float | None = 1.05,
    fore_aft_pitch_deg: float | None = 0.5,
    load_jerk_rms_gs: float = 2.0,
) -> TurnMetrics:
    return TurnMetrics(
        turn_index=idx,
        direction=direction,
        t_start_s=idx * 2.0,
        t_apex_s=idx * 2.0 + 1.0,
        t_end_s=(idx + 1) * 2.0,
        duration_s=2.0,
        max_edge_angle_deg=max_edge_deg,
        peak_edge_rate_degs=210.0,
        mean_load_g=1.6,
        mean_vib_rms_g=0.05,
        carving_index=carving_index,
        t_flat_s=t_flat_s,
        t_engage_rel=t_engage_rel,
        measured_radius_m=14.0,
        skid_ratio=skid_ratio,
        fore_aft_pitch_deg=fore_aft_pitch_deg,
        load_rise_time_s=0.85,
        load_jerk_rms_gs=load_jerk_rms_gs,
        mean_speed_mps=13.0,
        mean_slope_deg=20.0,
        vib_norm_speed_g=0.04,
    )


class TestPisteAndDisciplines(unittest.TestCase):
    def test_enriched_turn_features_and_level_cap_in_pipeline(self) -> None:
        sim = simulate_ski_run(duration_ski_s=20.0, mode="carving", seed=11)
        out_lvl2 = run_offline_pipeline(
            sim.imu_104, sim.gps_1hz, ski_sidecut_radius_m=15.0, skier_level=2
        )
        out_lvl4 = run_offline_pipeline(
            sim.imu_104, sim.gps_1hz, ski_sidecut_radius_m=15.0, skier_level=4
        )
        self.assertGreaterEqual(len(out_lvl2.summary.turns), 8)
        t0 = out_lvl2.summary.turns[2]
        self.assertIsNotNone(t0.t_engage_rel)
        self.assertIsNotNone(t0.measured_radius_m)
        self.assertIsNotNone(t0.skid_ratio)
        self.assertIsNotNone(t0.fore_aft_pitch_deg)
        self.assertIsNotNone(t0.mean_speed_mps)
        self.assertIsNotNone(t0.mean_slope_deg)
        # Plafond niveau 2 (38°) saturé à 1.0 plus tôt que niveau 4 (65°)
        self.assertGreaterEqual(out_lvl2.summary.subscore_angle, out_lvl4.summary.subscore_angle)
        self.assertEqual(out_lvl2.summary.applied_level_cap, 2)

    def test_piste_diagnostic_quality_gate_suppresses_when_low(self) -> None:
        turns = [_make_turn(i, t_engage_rel=0.20) for i in range(1, 4)]
        summary = SessionSummary(turns, 40.0, 0.85, 0.95, 0.90, 82.0)
        diag = diagnose_piste_run(summary, declared_level=3)
        self.assertIsNone(diag.focus)
        self.assertIsNotNone(diag.suppressed_reason)

    def test_piste_diagnostic_beginner_never_gets_edge_angle_focus(self) -> None:
        # Débutant (niveau 1) avec fort dérapage + position reculée => doit cibler position_reculee, jamais derapage
        turns = [
            _make_turn(
                i,
                direction="right" if i % 2 else "left",
                max_edge_deg=18.0,
                carving_index=0.20,
                skid_ratio=2.8,
                t_engage_rel=0.25,
                fore_aft_pitch_deg=-9.0,
            )
            for i in range(1, 11)
        ]
        summary = SessionSummary(turns, 18.0, 0.20, 0.92, 0.85, 55.0)
        diag = diagnose_piste_run(
            summary,
            declared_level=1,
            quality=compute_piste_quality(len(turns), gps_quality=1.0, slope_source="dem"),
            baseline=SkierBaseline(fore_aft_pitch_mean_deg=0.0, fore_aft_pitch_std_deg=2.5),
        )
        self.assertEqual(diag.estimated_level, 1)
        self.assertIsNotNone(diag.focus)
        assert diag.focus is not None
        self.assertEqual(diag.focus.rule_id, "position_reculee")
        self.assertNotIn("derapage", [s.rule_id for s in diag.rule_scores])

    def test_piste_diagnostic_late_engagement_with_run_numbers(self) -> None:
        turns = [
            _make_turn(
                i,
                direction="right" if i % 2 else "left",
                t_engage_rel=0.18 if i <= 8 else -0.04,
            )
            for i in range(1, 11)
        ]
        summary = SessionSummary(turns, 44.0, 0.86, 0.94, 0.90, 84.0)
        diag = diagnose_piste_run(
            summary,
            declared_level=3,
            quality=compute_piste_quality(len(turns), gps_quality=0.95, slope_source="dem"),
        )
        self.assertIsNotNone(diag.focus)
        assert diag.focus is not None
        self.assertEqual(diag.focus.rule_id, "engagement_tardif")
        self.assertIn("Sur 10 virages, 8", diag.focus.message)
        self.assertIsNotNone(diag.strength)

    def test_piste_diagnostic_dual_flat_inside_ski_respects_sync_quality(self) -> None:
        turns = [_make_turn(i, direction="right" if i % 2 else "left") for i in range(1, 11)]
        dual_turns = [
            DualTurnMetrics(
                turn_index=i,
                direction="right" if i % 2 else "left",
                outside_edge_max_deg=48.0,
                inside_edge_max_deg=25.0,
                edge_similarity_pct=55.0,
                a_frame_deg=-23.0,
                parallel_score_pct=75.0,
                outside_ski_balance_pct=70.0,
                early_edging_pct=75.0,
            )
            for i in range(1, 11)
        ]
        summary = SessionSummary(turns, 48.0, 0.88, 0.95, 0.92, 86.0)
        q_good = DataQuality(gps_quality=1.0, slope_quality=1.0, sync_quality=0.98, turn_count_quality=1.0)
        diag_good = diagnose_piste_run(summary, dual_turns=dual_turns, declared_level=3, quality=q_good)
        self.assertIsNotNone(diag_good.focus)
        assert diag_good.focus is not None
        self.assertEqual(diag_good.focus.rule_id, "ski_int_plat")

        q_bad_sync = DataQuality(gps_quality=1.0, slope_quality=1.0, sync_quality=0.0, turn_count_quality=1.0)
        diag_bad = diagnose_piste_run(summary, dual_turns=dual_turns, declared_level=3, quality=q_bad_sync)
        self.assertIsNone(diag_bad.focus)

    def test_live_audio_cue_gate(self) -> None:
        self.assertFalse(should_emit_live_audio_cue([0.8, 0.8, 0.8], 40.0, 0.9))
        self.assertFalse(should_emit_live_audio_cue([0.8, 0.8, 0.8, 0.8], 20.0, 0.9))
        self.assertFalse(should_emit_live_audio_cue([0.8, 0.8, 0.8, 0.8], 40.0, 0.4))
        self.assertTrue(should_emit_live_audio_cue([0.2, 0.7, 0.8, 0.9, 0.85], 35.0, 0.85))

    def test_rotation_robust_jump_detector_and_16g_saturation(self) -> None:
        fs = 104.0
        t = np.arange(0.0, 8.0, 1.0 / fs)
        acc = np.tile(np.array([0.0, 0.0, GRAVITY_MPS2]), (len(t), 1))
        gyro = np.zeros((len(t), 3))
        vib = np.full(len(t), 0.12 * GRAVITY_MPS2)  # Glisse normale sur neige

        # Saut en 360° où l'accélération centripète à la boot vaut 2.1 g (masque ||a|| ≈ 0 !)
        # mais E_vib s'effondre à 0.005 g (plus de contact neige) + réception saturée à 16 g
        m_air = (t >= 2.0) & (t < 2.70)
        acc[m_air, 0] = 2.1 * GRAVITY_MPS2
        acc[m_air, 2] = 0.0
        gyro[m_air, 2] = np.deg2rad(360.0 / 0.70)
        vib[m_air] = 0.005 * GRAVITY_MPS2
        acc[(t >= 2.70) & (t < 2.76), 2] = 16.0 * GRAVITY_MPS2

        jumps = detect_jumps_and_tricks(t, acc, gyro, vib_rms_mps2=vib)
        self.assertEqual(len(jumps), 1)
        self.assertEqual(jumps[0].trick_label, "360")
        self.assertEqual(jumps[0].detection_mode, "vib_collapse")
        self.assertTrue(jumps[0].impact_saturated_16g)

        fs_sum = analyze_freestyle_session(jumps, t_s=t, accel_b_mps2=acc, gyro_b_rads=gyro)
        self.assertEqual(fs_sum.saturated_landings_count, 1)
        self.assertTrue(fs_sum.repeated_high_impact_warning)
        self.assertAlmostEqual(fs_sum.completed_rotations_pct, 100.0, delta=1.0)

    def test_discipline_autosuggest_and_modules(self) -> None:
        # 1. Rando : montée +250 m en 1200 s avec 1 conversion 180°
        fs_r = 10.0
        t_r = np.arange(0.0, 600.0, 1.0 / fs_r)
        alt_r = 1800.0 + (150.0 / 600.0) * t_r  # VAM = 900 m/h
        gyro_r = np.zeros((len(t_r), 3))
        gyro_r[:, 1] = 0.9 * np.sin(2.0 * np.pi * 0.85 * t_r)  # ~51 pas/min
        # Conversion 180° entre t=300 et t=304 s
        m_kt = (t_r >= 300.0) & (t_r < 304.0)
        gyro_r[m_kt, 2] = np.deg2rad(180.0 / 4.0)
        spd_r = np.full(len(t_r), 0.7)
        spd_r[m_kt] = 0.1

        disc_r, _, _ = suggest_discipline(t_r, alt_r, gyro_r)
        self.assertEqual(disc_r, Discipline.RANDO)
        rando_sum = analyze_rando_ascent(t_r, alt_r, gyro_r, speed_mps=spd_r, mean_hr_bpm=150.0)
        self.assertAlmostEqual(rando_sum.mean_vam_mph, 900.0, delta=15.0)
        self.assertGreaterEqual(len(rando_sum.kick_turns), 1)
        self.assertEqual(rando_sum.recommended_imu_odr_hz, 52)
        self.assertAlmostEqual(rando_sum.vam_per_bpm or 0.0, 6.0, delta=0.2)

        # 2. Freeride hors OSM en poudreuse
        t_f = np.arange(0.0, 20.0, 0.05)
        alt_f = 2400.0 - 5.0 * t_f
        gyro_f = np.zeros((len(t_f), 3))
        disc_f, _, _ = suggest_discipline(t_f, alt_f, gyro_f, is_on_osm_piste=False)
        self.assertEqual(disc_f, Discipline.FREERIDE)
        fr_sum = analyze_freeride_run(
            t_f,
            np.deg2rad(25.0 * np.sin(0.8 * t_f)),
            np.full(len(t_f), 0.03 * GRAVITY_MPS2),
            SessionSummary([_make_turn(i) for i in range(1, 7)], 25.0, 0.9, 0.9, 0.9, 80.0),
            speed_mps=np.full(len(t_f), 11.0),
        )
        self.assertEqual(fr_sum.snow_proxy, SnowTypeProxy.POWDER)

        # 3. Fond classique & skating
        t_n = np.arange(0.0, 20.0, 0.02)
        gyro_n = np.zeros((len(t_n), 3))
        gyro_n[:, 1] = 1.1 * np.sin(2.0 * np.pi * 1.1 * t_n)
        acc_n = np.tile(np.array([0.0, 0.0, GRAVITY_MPS2]), (len(t_n), 1))
        disc_n, _, _ = suggest_discipline(t_n, np.full(len(t_n), 1500.0), gyro_n)
        self.assertEqual(disc_n, Discipline.FOND_CLASSIQUE)
        cl_sum = analyze_classic_nordic(t_n, acc_n, gyro_n, speed_mps=np.full(len(t_n), 4.5))
        self.assertGreater(cl_sum.cadence_cpm, 50.0)
        self.assertGreater(cl_sum.kick_zupt_pct, 5.0)

        edge_sk = np.deg2rad(np.where(np.sin(2.0 * np.pi * 0.7 * t_n) > 0.4, 22.0, 2.0))
        sk_sum = analyze_skating_nordic(t_n, edge_sk, gyro_n, speed_mps=np.full(len(t_n), 5.5))
        self.assertGreater(sk_sum.flat_glide_pct, 80.0)
        self.assertGreater(sk_sum.mean_push_edge_deg, 18.0)

    def test_baseline_json_persistence_and_closed_loop_faults(self) -> None:
        import tempfile
        from pathlib import Path
        from slope.disciplines.piste import update_skier_baseline
        from slope.metrics.dual import analyze_dual_boot
        from slope.simulator import simulate_dual_a_frame_run

        # 1. Baseline JSON roundtrip + EMA multi-runs
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / "baseline.json"
            base = SkierBaseline()
            sim_ok = simulate_ski_run(duration_ski_s=20.0, mode="carving", seed=5)
            out_ok = run_offline_pipeline(sim_ok.imu_104, sim_ok.gps_1hz, ski_sidecut_radius_m=15.0)
            updated = update_skier_baseline(base, out_ok.summary, session_label="day1_run1")
            updated.save_json(p)
            reloaded = SkierBaseline.load_json(p)
            self.assertEqual(reloaded.runs_count, 1)
            self.assertEqual(len(reloaded.history), 1)
            self.assertAlmostEqual(reloaded.mean_edge_deg, updated.mean_edge_deg, places=4)

        # 2. Défaut simulé "slow_transition" -> plateau plat > 0.30 s détecté en boucle fermée
        sim_flat = simulate_ski_run(
            duration_ski_s=28.0, turn_freq_hz=0.22, mode="carving", fault="slow_transition", seed=17
        )
        out_flat = run_offline_pipeline(sim_flat.imu_104, sim_flat.gps_1hz, skier_level=3)
        med_flat = float(np.median([t.t_flat_s for t in out_flat.summary.turns[1:]]))
        self.assertGreater(med_flat, 0.30)

        # 3. Défaut simulé "backseat" -> tangage tibia nettement plus négatif que nominal
        sim_back = simulate_ski_run(duration_ski_s=20.0, mode="carving", fault="backseat", seed=17)
        out_back = run_offline_pipeline(sim_back.imu_104, sim_back.gps_1hz, skier_level=3)
        pitch_ok = float(np.median([t.fore_aft_pitch_deg for t in out_ok.summary.turns if t.fore_aft_pitch_deg is not None]))
        pitch_back = float(np.median([t.fore_aft_pitch_deg for t in out_back.summary.turns if t.fore_aft_pitch_deg is not None]))
        self.assertLess(pitch_back, pitch_ok - 4.0)

        # 4. Défaut simulé "A-frame" bi-capteurs -> a_frame_deg nettement négatif
        left, right, gps = simulate_dual_a_frame_run(duration_ski_s=20.0, inside_attenuation=0.45, seed=33)
        dual = analyze_dual_boot(left, right, gps=gps)
        self.assertGreaterEqual(len(dual.dual_turns), 4)
        self.assertLess(dual.mean_a_frame_deg, -10.0)


if __name__ == "__main__":
    unittest.main()
