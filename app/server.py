#!/usr/bin/env python3
"""Serveur local léger pour la PWA Slope (zéro dépendance hors stdlib + package `slope`).

Usage :
    PYTHONPATH=python/src python3 app/server.py --host 0.0.0.0 --port 8080
Puis ouvrir http://localhost:8080 (Chrome/Edge) ou http://<IP-PC>:8080 (Bluefy/Safari sur iPhone).
"""

from __future__ import annotations

import argparse
import json
import sys
import tempfile
from datetime import datetime, timezone
from http import HTTPStatus
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any
from urllib.parse import parse_qs, urlparse

import numpy as np

REPO_ROOT = Path(__file__).resolve().parent.parent
WEB_DIR = REPO_ROOT / "app" / "web"
DATA_RAW_DIR = REPO_ROOT / "data" / "raw"

# Accès direct au package `slope` et à `analyze_watch`
sys.path.insert(0, str(REPO_ROOT / "python" / "src"))
sys.path.insert(0, str(REPO_ROOT / "python" / "scripts"))

from analyze_watch import segment_watch_day  # noqa: E402
from slope import GRAVITY_MPS2  # noqa: E402
from slope.calibration import (  # noqa: E402
    align_imu_to_gps_by_activity,
    apply_boot_calibration,
)
from slope.io import ImuStream, decode_slp_bytes, load_gps_file  # noqa: E402
from slope.metrics.coach import format_strava_summary, generate_coach_tips  # noqa: E402
from slope.metrics.falls import detect_falls  # noqa: E402
from slope.metrics.jumps import detect_jumps_and_tricks  # noqa: E402
from slope.simulator import run_offline_pipeline, simulate_ski_run  # noqa: E402


def _downsample(arr: np.ndarray, max_points: int = 360) -> list[float]:
    n = len(arr)
    if n == 0:
        return []
    step = max(1, n // max_points)
    return [round(float(x), 3) if np.isfinite(x) else 0.0 for x in arr[::step]]


def _build_watch_payload(path: Path, display_name: str) -> dict[str, Any]:
    trk = load_gps_file(path)
    runs, stats = segment_watch_day(trk)
    alt = trk.alt_m if trk.alt_m is not None else trk.pos_enu_m[:, 2]

    dt = np.diff(trk.t_s, prepend=trk.t_s[0] - 1.0)
    dt = np.where(dt <= 0.0, 1.0, dt)
    dpos = np.diff(trk.pos_enu_m, axis=0, prepend=trk.pos_enu_m[0:1])
    gap = dt > 5.0
    dpos[gap] = 0.0
    v_kmh = np.hypot(dpos[:, 0], dpos[:, 1]) / np.where(gap, 1.0, dt) * 3.6
    if trk.speed_watch_mps is not None:
        v_kmh = np.where(np.isfinite(trk.speed_watch_mps), trk.speed_watch_mps * 3.6, v_kmh)

    hr = trk.hr_bpm if trk.hr_bpm is not None else np.zeros_like(trk.t_s)
    valid_hr = hr[np.isfinite(hr) & (hr > 30)]

    # Coordonnées 2D ENU pour la carte fluo COROS
    step_map = max(1, len(trk.t_s) // 550)
    map_bg = [
        [round(float(e), 1), round(float(n), 1)]
        for e, n in zip(trk.pos_enu_m[::step_map, 0], trk.pos_enu_m[::step_map, 1])
    ]
    map_runs = []
    for r in runs:
        seg_e = trk.pos_enu_m[r.i_start : r.i_end + 1, 0]
        seg_n = trk.pos_enu_m[r.i_start : r.i_end + 1, 1]
        st = max(1, len(seg_e) // 90)
        map_runs.append(
            {
                "index": r.run_index,
                "start": [round(float(seg_e[0]), 1), round(float(seg_n[0]), 1)],
                "pts": [[round(float(e), 1), round(float(n), 1)] for e, n in zip(seg_e[::st], seg_n[::st])],
            }
        )

    ski_v_avg = float(np.mean([r.avg_speed_kmh for r in runs])) if runs else 0.0
    ski_v_max = float(max([r.max_speed_kmh for r in runs])) if runs else 0.0
    mean_slope = float(np.mean([r.mean_slope_deg for r in runs])) if runs else 0.0

    return {
        "kind": "watch",
        "title": display_name,
        "date_utc": datetime.fromtimestamp(trk.start_unix_s, tz=timezone.utc).strftime("%d %b %Y · %H:%M"),
        "hero_value": round(stats["total_ski_dist_km"], 2),
        "hero_unit": "km",
        "hero_label": "Distance de descente",
        "metrics": {
            "runs": len(runs),
            "ski_time_s": round(stats["ski_time_s"]),
            "lift_time_s": round(stats["lift_time_s"]),
            "avg_speed_kmh": round(ski_v_avg, 1),
            "max_speed_kmh": round(ski_v_max, 1),
            "drop_m": round(stats["total_drop_m"]),
            "mean_slope_deg": round(mean_slope, 1),
            "avg_hr": round(float(np.mean(valid_hr))) if len(valid_hr) else 0,
            "max_hr": round(float(np.max(valid_hr))) if len(valid_hr) else 0,
            "alt_min": round(float(np.min(alt))),
            "alt_max": round(float(np.max(alt))),
        },
        "series": {
            "t_min": _downsample(trk.t_s / 60.0, 320),
            "speed_kmh": _downsample(v_kmh, 320),
            "hr_bpm": _downsample(hr, 320),
            "alt_m": _downsample(alt, 320),
        },
        "map": {"bg": map_bg, "runs": map_runs},
        "runs": [
            {
                "index": r.run_index,
                "start_utc": datetime.fromtimestamp(trk.start_unix_s + r.t_start_s, tz=timezone.utc).strftime("%H:%M"),
                "duration_s": round(r.duration_s),
                "drop_m": round(r.vertical_drop_m),
                "dist_km": round(r.distance_m / 1000.0, 2),
                "avg_kmh": round(r.avg_speed_kmh, 1),
                "max_kmh": round(r.max_speed_kmh, 1),
                "slope_deg": round(r.mean_slope_deg, 1),
                "hr_avg": round(r.avg_hr_bpm),
            }
            for r in runs
        ],
    }


def _serialize_imu_analysis(
    title: str,
    subtitle: str,
    imu: ImuStream,
    out: Any,
    speed_104: np.ndarray | None = None,
    mean_slope_deg: float | None = None,
    extra_metrics: dict[str, Any] | None = None,
) -> dict[str, Any]:
    accel_b, gyro_b = apply_boot_calibration(imu.accel_mps2, imu.gyro_rads, out.calibration)
    edge_deg = np.rad2deg(out.edge_angle_rad)
    vib_mg = imu.vib_rms_mps2 / GRAVITY_MPS2 * 1000.0
    load_g = np.linalg.norm(accel_b, axis=-1) / GRAVITY_MPS2
    t_rel = imu.t_s - imu.t_s[0]

    jumps = detect_jumps_and_tricks(t_rel, accel_b, gyro_b, speed_mps=speed_104)
    falls = detect_falls(t_rel, accel_b, gyro_b, vib_rms_mps2=imu.vib_rms_mps2, speed_mps=speed_104)
    tips = generate_coach_tips(out.summary, jumps=jumps, falls=falls, mean_slope_deg=mean_slope_deg)
    strava_txt = format_strava_summary(title, out.summary, jumps=jumps, falls=falls)

    s = out.summary
    metrics: dict[str, Any] = {
        "turns": len(s.turns),
        "mean_edge_deg": round(s.mean_max_edge_deg, 1),
        "carving_pct": round(s.mean_carving_index * 100.0),
        "symmetry_pct": round(s.symmetry_score * 100.0),
        "rhythm_pct": round(s.rhythm_score * 100.0),
        "max_load_g": round(float(np.max(load_g)), 2),
        "jumps": len(jumps),
        "falls": len(falls),
    }
    if extra_metrics:
        metrics.update(extra_metrics)

    return {
        "kind": "imu",
        "title": title,
        "date_utc": subtitle,
        "hero_value": round(s.slope_score, 1),
        "hero_unit": "/100",
        "hero_label": "Score Slope",
        "metrics": metrics,
        "series": {
            "t_s": _downsample(t_rel, 360),
            "edge_deg": _downsample(edge_deg, 360),
            "vib_mg": _downsample(vib_mg, 360),
            "load_g": _downsample(load_g, 360),
        },
        "turns": [
            {
                "index": trn.turn_index,
                "side": "Droite" if trn.direction == "right" else "Gauche",
                "t_start": round(trn.t_start_s - float(imu.t_s[0]), 1),
                "duration_s": round(trn.duration_s, 2),
                "max_edge_deg": round(trn.max_edge_angle_deg, 1),
                "rate_degs": round(trn.peak_edge_rate_degs),
                "load_g": round(trn.mean_load_g, 2),
                "vib_mg": round(trn.mean_vib_rms_g * 1000.0),
                "carving_pct": round(trn.carving_index * 100.0),
            }
            for trn in s.turns
        ],
        "jumps": [
            {
                "index": j.jump_index,
                "t_s": round(j.t_takeoff_s, 1),
                "airtime_s": round(j.airtime_s, 2),
                "height_m": round(j.est_height_m, 2),
                "length_m": round(j.est_length_m, 1),
                "impact_g": round(j.landing_impact_g, 1),
                "trick": j.trick_label,
            }
            for j in jumps
        ],
        "falls": [
            {
                "index": f.fall_index,
                "t_s": round(f.t_impact_s, 1),
                "impact_g": round(f.impact_g, 1),
                "still_s": round(f.post_still_s, 1),
                "cause": f.cause_hint,
            }
            for f in falls
        ],
        "coach_tips": [
            {
                "category": tip.category,
                "severity": tip.severity,
                "title": tip.title,
                "detail": tip.detail,
                "badge": tip.metric_badge,
            }
            for tip in tips
        ],
        "strava_summary": strava_txt,
    }


def _build_sim_payload(mode: str) -> dict[str, Any]:
    sim = simulate_ski_run(mode=mode, slope_deg=22.0, duration_ski_s=24.0)
    out = run_offline_pipeline(sim.imu_104, sim.gps_1hz)
    v_gps = np.hypot(sim.gps_1hz.vel_enu_mps[:, 0], sim.gps_1hz.vel_enu_mps[:, 1])
    speed_104 = np.interp(sim.imu_104.t_s, sim.gps_1hz.t_s, v_gps)
    return _serialize_imu_analysis(
        title=f"Simulation 3D · {mode.upper()}",
        subtitle="Piste 22° · Auto-calibration PCA · 104 Hz",
        imu=sim.imu_104,
        out=out,
        speed_104=speed_104,
        mean_slope_deg=22.0,
    )


def _build_fused_payload(slp_path: Path, watch_path: Path) -> dict[str, Any]:
    imu_raw = decode_slp_bytes(slp_path.read_bytes(), verify_crc=True)
    gps = load_gps_file(watch_path)

    offset_s, corr_score = align_imu_to_gps_by_activity(
        imu_raw.t_s, imu_raw.gyro_rads, gps.t_s, gps.vel_enu_mps
    )
    imu_aligned = ImuStream(
        t_s=imu_raw.t_s + offset_s,
        accel_mps2=imu_raw.accel_mps2,
        gyro_rads=imu_raw.gyro_rads,
        vib_rms_mps2=imu_raw.vib_rms_mps2,
        boot_side=imu_raw.boot_side,
        is_simulated=imu_raw.is_simulated,
    )

    out = run_offline_pipeline(imu_aligned, gps)
    v_gps = np.hypot(gps.vel_enu_mps[:, 0], gps.vel_enu_mps[:, 1])
    speed_104 = np.interp(imu_aligned.t_s, gps.t_s, v_gps)
    slopes_deg = np.rad2deg(np.arccos(np.clip(out.slope_normals_104_enu[:, 2], -1.0, 1.0)))
    mean_slope = float(np.mean(slopes_deg))

    return _serialize_imu_analysis(
        title=f"Fusion · {slp_path.name} + {watch_path.name}",
        subtitle=f"Alignement auto Δt={offset_s:+.1f}s (corr {corr_score:.2f}) · Pente moy {mean_slope:.1f}°",
        imu=imu_aligned,
        out=out,
        speed_104=speed_104,
        mean_slope_deg=mean_slope,
        extra_metrics={"align_corr": round(corr_score, 2), "mean_slope_deg": round(mean_slope, 1)},
    )


def _build_slp_payload(raw_bytes: bytes, title: str) -> dict[str, Any]:
    stream = decode_slp_bytes(raw_bytes, verify_crc=True)
    t_rel = stream.t_s - stream.t_s[0]
    vib_mg = stream.vib_rms_mps2 / GRAVITY_MPS2 * 1000.0
    load_g = np.linalg.norm(stream.accel_mps2, axis=-1) / GRAVITY_MPS2
    gyro_roll_dps = np.rad2deg(stream.gyro_rads[:, 0])
    carve_mask = vib_mg < 120.0
    carve_pct = float(np.mean(carve_mask) * 100.0) if len(vib_mg) else 0.0

    return {
        "kind": "slp",
        "title": title,
        "date_utc": f"{len(stream.t_s)} éch. @ 104 Hz · Côté {stream.boot_side} · {'SIM' if stream.is_simulated else 'LSM6DS3'}",
        "hero_value": round(float(t_rel[-1]), 1) if len(t_rel) else 0.0,
        "hero_unit": "s",
        "hero_label": "Durée enregistrée (.slp CRC-16 OK)",
        "metrics": {
            "samples": len(stream.t_s),
            "blocks": len(raw_bytes) // 256,
            "vib_min_mg": round(float(np.min(vib_mg))),
            "vib_max_mg": round(float(np.max(vib_mg))),
            "max_load_g": round(float(np.max(load_g)), 2),
            "carving_pct": round(carve_pct),
        },
        "series": {
            "t_s": _downsample(t_rel, 360),
            "gyro_roll_dps": _downsample(gyro_roll_dps, 360),
            "vib_mg": _downsample(vib_mg, 360),
            "load_g": _downsample(load_g, 360),
        },
    }


class SlopeHandler(SimpleHTTPRequestHandler):
    def __init__(self, *args: Any, **kwargs: Any) -> None:
        super().__init__(*args, directory=str(WEB_DIR), **kwargs)

    def _send_json(self, data: dict[str, Any], status: int = HTTPStatus.OK) -> None:
        body = json.dumps(data, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self) -> None:  # noqa: N802
        parsed = urlparse(self.path)
        qs = parse_qs(parsed.query)

        if parsed.path == "/api/files":
            DATA_RAW_DIR.mkdir(parents=True, exist_ok=True)
            files = []
            raw_paths = [
                p for p in DATA_RAW_DIR.iterdir()
                if p.is_file() and p.suffix.lower() in {".fit", ".gpx", ".slp"}
            ]
            for p in sorted(raw_paths, key=lambda x: x.stat().st_mtime, reverse=True):
                files.append(
                    {"name": p.name, "ext": p.suffix.lower(), "size_kb": round(p.stat().st_size / 1024.0, 1)}
                )
            self._send_json({"files": files})
            return

        if parsed.path == "/api/analyze/sim":
            mode = qs.get("mode", ["mixed"])[0]
            if mode not in {"carving", "skidding", "mixed"}:
                mode = "mixed"
            self._send_json(_build_sim_payload(mode))
            return

        if parsed.path == "/api/analyze/fuse":
            slp_name = qs.get("slp", [""])[0]
            watch_name = qs.get("watch", [""])[0]
            slp_target = (DATA_RAW_DIR / Path(slp_name).name).resolve()
            watch_target = (DATA_RAW_DIR / Path(watch_name).name).resolve()
            if (
                not slp_target.is_file()
                or not watch_target.is_file()
                or slp_target.parent != DATA_RAW_DIR.resolve()
                or watch_target.parent != DATA_RAW_DIR.resolve()
            ):
                self._send_json({"error": "Fichiers .slp ou montre introuvables dans data/raw/"}, HTTPStatus.NOT_FOUND)
                return
            try:
                self._send_json(_build_fused_payload(slp_target, watch_target))
            except Exception as exc:
                self._send_json({"error": str(exc)}, HTTPStatus.BAD_REQUEST)
            return

        if parsed.path == "/api/analyze/dual":
            r_name = qs.get("r", [""])[0]
            l_name = qs.get("l", [""])[0]
            watch_name = qs.get("watch", [""])[0]
            r_target = (DATA_RAW_DIR / Path(r_name).name).resolve()
            l_target = (DATA_RAW_DIR / Path(l_name).name).resolve()
            if (
                not r_target.is_file()
                or not l_target.is_file()
                or r_target.parent != DATA_RAW_DIR.resolve()
                or l_target.parent != DATA_RAW_DIR.resolve()
            ):
                self._send_json({"error": "Fichiers SLOPE-R ou SLOPE-L introuvables dans data/raw/"}, HTTPStatus.NOT_FOUND)
                return
            try:
                from slope.metrics.dual import analyze_dual_boot

                imu_r = decode_slp_bytes(r_target.read_bytes(), verify_crc=True)
                imu_l = decode_slp_bytes(l_target.read_bytes(), verify_crc=True)
                gps = None
                if watch_name:
                    w_target = (DATA_RAW_DIR / Path(watch_name).name).resolve()
                    if w_target.is_file() and w_target.parent == DATA_RAW_DIR.resolve():
                        gps = load_gps_file(w_target)
                dual = analyze_dual_boot(imu_l, imu_r, gps=gps)
                payload = _build_slp_payload(r_target.read_bytes(), f"Bi-capteur R+L ({r_target.name})")
                payload["dual_metrics"] = {
                    "sync_method": dual.sync_method,
                    "offset_ms": round(dual.offset_l_to_r_s * 1000.0, 1),
                    "edge_similarity_pct": round(dual.mean_edge_similarity_pct, 1),
                    "parallel_score_pct": round(dual.mean_parallel_score_pct, 1),
                    "outside_balance_pct": round(dual.mean_outside_balance_pct, 1),
                    "early_edging_pct": round(dual.mean_early_edging_pct, 1),
                    "a_frame_deg": round(dual.mean_a_frame_deg, 1),
                }
                self._send_json(payload)
            except Exception as exc:
                self._send_json({"error": str(exc)}, HTTPStatus.BAD_REQUEST)
            return

        if parsed.path == "/api/analyze/local":
            name = qs.get("file", [""])[0]
            target = (DATA_RAW_DIR / Path(name).name).resolve()
            if not target.is_file() or target.parent != DATA_RAW_DIR.resolve():
                self._send_json({"error": "Fichier introuvable dans data/raw/"}, HTTPStatus.NOT_FOUND)
                return
            try:
                if target.suffix.lower() == ".slp":
                    self._send_json(_build_slp_payload(target.read_bytes(), target.name))
                else:
                    self._send_json(_build_watch_payload(target, target.name))
            except Exception as exc:
                self._send_json({"error": str(exc)}, HTTPStatus.BAD_REQUEST)
            return

        super().do_GET()

    def do_DELETE(self) -> None:  # noqa: N802
        parsed = urlparse(self.path)
        qs = parse_qs(parsed.query)
        if parsed.path == "/api/files":
            name = qs.get("file", [""])[0]
            target = (DATA_RAW_DIR / Path(name).name).resolve()
            if (
                not name
                or not target.is_file()
                or target.parent != DATA_RAW_DIR.resolve()
                or target.suffix.lower() not in {".fit", ".gpx", ".slp"}
            ):
                self._send_json({"error": "Fichier introuvable dans data/raw/"}, HTTPStatus.NOT_FOUND)
                return
            try:
                target.unlink()
                self._send_json({"deleted": target.name})
            except Exception as exc:
                self._send_json({"error": str(exc)}, HTTPStatus.INTERNAL_SERVER_ERROR)
            return
        self._send_json({"error": "Endpoint inconnu"}, HTTPStatus.NOT_FOUND)

    def do_POST(self) -> None:  # noqa: N802
        parsed = urlparse(self.path)
        qs = parse_qs(parsed.query)
        length = int(self.headers.get("Content-Length", "0"))
        body = self.rfile.read(length) if length > 0 else b""
        filename = qs.get("name", ["upload.bin"])[0]

        if parsed.path == "/api/analyze/upload":
            suffix = Path(filename).suffix.lower()
            try:
                if suffix == ".slp":
                    if qs.get("save", ["0"])[0] == "1":
                        DATA_RAW_DIR.mkdir(parents=True, exist_ok=True)
                        (DATA_RAW_DIR / Path(filename).name).write_bytes(body)
                    self._send_json(_build_slp_payload(body, Path(filename).name))
                elif suffix in {".fit", ".gpx"}:
                    with tempfile.NamedTemporaryFile(suffix=suffix, delete=True) as tmp:
                        tmp.write(body)
                        tmp.flush()
                        self._send_json(_build_watch_payload(Path(tmp.name), Path(filename).name))
                else:
                    self._send_json({"error": f"Extension non supportée : {suffix}"}, HTTPStatus.BAD_REQUEST)
            except Exception as exc:
                self._send_json({"error": str(exc)}, HTTPStatus.BAD_REQUEST)
            return

        self._send_json({"error": "Endpoint inconnu"}, HTTPStatus.NOT_FOUND)


def main() -> None:
    parser = argparse.ArgumentParser(description="Serveur PWA Slope (Design System COROS)")
    parser.add_argument("--host", default="0.0.0.0", help="Adresse d'écoute (0.0.0.0 pour accès Wi-Fi iPhone)")
    parser.add_argument("--port", type=int, default=8080, help="Port HTTP")
    args = parser.parse_args()

    server = ThreadingHTTPServer((args.host, args.port), SlopeHandler)
    print(f"Slope PWA prête : http://localhost:{args.port}")
    print(f"Accès Wi-Fi iPhone (Bluefy / Safari) : http://<IP-DE-TON-PC>:{args.port}")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nArrêt du serveur Slope PWA.")


if __name__ == "__main__":
    main()
