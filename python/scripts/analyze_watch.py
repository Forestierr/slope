#!/usr/bin/env python3
"""Analyse complète d'une journée de ski depuis un fichier montre (.fit ou .gpx)."""

from __future__ import annotations

import argparse
from dataclasses import dataclass
from datetime import datetime, timezone

import numpy as np
from numpy.typing import NDArray

from slope.geometry import estimate_slope_normals_from_gps
from slope.io import GpsTrack, load_gps_file


@dataclass(frozen=True)
class SkiRunSegment:
    """Statistiques d'une descente détectée automatiquement depuis la trace GPS/Baro."""

    run_index: int
    i_start: int
    i_end: int
    t_start_s: float
    duration_s: float
    alt_start_m: float
    alt_end_m: float
    vertical_drop_m: float
    distance_m: float
    avg_speed_kmh: float
    max_speed_kmh: float
    mean_slope_deg: float
    p90_slope_deg: float
    avg_hr_bpm: float
    max_hr_bpm: float


def _smooth_box(x: NDArray[np.float64], win: int) -> NDArray[np.float64]:
    if len(x) < win or win <= 1:
        return x.copy()
    k = np.ones(win, dtype=np.float64) / win
    return np.convolve(x, k, mode="same")


def segment_watch_day(track: GpsTrack) -> tuple[list[SkiRunSegment], dict[str, float]]:
    """Segmente une journée complète en Descentes (SKIING), Remontées (LIFT) et Pauses (IDLE)."""
    t = track.t_s
    n = len(t)
    dt = np.diff(t, prepend=t[0] - 1.0)
    dt = np.where(dt <= 0.0, 1.0, dt)

    # Vitesse horizontale et verticale robustes aux pauses/coupures GPS (dt > 5 s)
    dpos = np.diff(track.pos_enu_m, axis=0, prepend=track.pos_enu_m[0:1])
    gap_mask = dt > 5.0
    dpos[gap_mask] = 0.0

    step_dist_3d = np.linalg.norm(dpos, axis=-1)
    v_horiz_raw = np.hypot(dpos[:, 0], dpos[:, 1]) / np.where(gap_mask, 1.0, dt)
    v_vert_raw = dpos[:, 2] / np.where(gap_mask, 1.0, dt)

    # Lissage sur 7 s pour éliminer le bruit de quantification 1 m de l'altimètre montre
    v_horiz = _smooth_box(v_horiz_raw, 7)
    v_vert = _smooth_box(v_vert_raw, 9)

    # Classification instantanée : SKIING (descente), LIFT (montée), IDLE (pause)
    is_ski = (v_vert < -0.35) & (v_horiz > 2.2) & (~gap_mask)
    is_lift = (v_vert > 0.30) & (v_horiz > 1.0) & (~gap_mask)

    # Remplissage morphologique des micro-trous (ex. court plat < 8 s au milieu d'une piste)
    ski_filled = is_ski.copy()
    i = 0
    while i < n:
        if ski_filled[i]:
            j = i
            while j < n and ski_filled[j]:
                j += 1
            # Regarder s'il y a une reprise de descente dans les 8 s sans remontée
            k = j
            while k < n and not ski_filled[k] and (t[k] - t[j - 1]) <= 8.0 and not is_lift[k] and not gap_mask[k]:
                k += 1
            if k < n and ski_filled[k] and (t[k] - t[j - 1]) <= 8.0:
                ski_filled[j:k] = True
            i = j
        else:
            i += 1

    # Extraction des segments de descente valides (durée >= 20 s et dénivelé >= 30 m)
    runs: list[SkiRunSegment] = []
    alt = track.alt_m if track.alt_m is not None else track.pos_enu_m[:, 2]
    hr = track.hr_bpm if track.hr_bpm is not None else np.full(n, np.nan)
    spd_native = track.speed_watch_mps if track.speed_watch_mps is not None else v_horiz_raw

    i = 0
    while i < n:
        if not ski_filled[i]:
            i += 1
            continue
        j = i
        while j < n and ski_filled[j] and (j == i or not gap_mask[j]):
            j += 1
        dur = float(t[j - 1] - t[i])
        drop = float(alt[i] - alt[j - 1])
        if dur >= 20.0 and drop >= 30.0:
            seg_t = t[i:j]
            seg_pos = track.pos_enu_m[i:j]
            # Estimation 3D de la normale piste n_piste sur la descente
            normals = estimate_slope_normals_from_gps(seg_t, seg_pos, window_s=12.0)
            slopes_deg = np.rad2deg(np.arccos(np.clip(normals[:, 2], -1.0, 1.0)))

            seg_spd_kmh = np.where(np.isfinite(spd_native[i:j]), spd_native[i:j], v_horiz_raw[i:j]) * 3.6
            seg_dist = float(np.sum(step_dist_3d[i + 1 : j]))
            seg_hr = hr[i:j]

            runs.append(
                SkiRunSegment(
                    run_index=len(runs) + 1,
                    i_start=i,
                    i_end=j - 1,
                    t_start_s=float(t[i]),
                    duration_s=dur,
                    alt_start_m=float(alt[i]),
                    alt_end_m=float(alt[j - 1]),
                    vertical_drop_m=drop,
                    distance_m=seg_dist,
                    avg_speed_kmh=float((seg_dist / max(dur, 1.0)) * 3.6),
                    max_speed_kmh=float(np.percentile(seg_spd_kmh, 99.0)),
                    mean_slope_deg=float(np.mean(slopes_deg)),
                    p90_slope_deg=float(np.percentile(slopes_deg, 90.0)),
                    avg_hr_bpm=float(np.nanmean(seg_hr)) if np.any(np.isfinite(seg_hr)) else 0.0,
                    max_hr_bpm=float(np.nanmax(seg_hr)) if np.any(np.isfinite(seg_hr)) else 0.0,
                )
            )
        i = j

    # Statistiques globales de temps (hors gros trous d'auto-pause)
    active_dt = np.where(gap_mask, 0.0, dt)
    stats = {
        "total_recorded_s": float(np.sum(active_dt)),
        "total_elapsed_s": float(t[-1] - t[0]),
        "ski_time_s": float(np.sum(active_dt[ski_filled])),
        "lift_time_s": float(np.sum(active_dt[is_lift & (~ski_filled)])),
        "idle_time_s": float(np.sum(active_dt[(~ski_filled) & (~is_lift)])),
        "num_gaps": float(np.sum(gap_mask)),
        "total_drop_m": float(sum(r.vertical_drop_m for r in runs)),
        "total_ski_dist_km": float(sum(r.distance_m for r in runs) / 1000.0),
    }
    return runs, stats


def main() -> None:
    parser = argparse.ArgumentParser(description="Analyse d'une trace montre ski (.fit / .gpx)")
    parser.add_argument("path", help="Chemin du fichier .fit ou .gpx")
    args = parser.parse_args()

    trk = load_gps_file(args.path)
    runs, stats = segment_watch_day(trk)

    start_dt = datetime.fromtimestamp(trk.start_unix_s, tz=timezone.utc)
    print("=" * 92)
    print(f" Analyse Montre Slope — {args.path}")
    print(f" Début UTC : {start_dt.strftime('%Y-%m-%d %H:%M:%S')} | Points : {len(trk.t_s)} | Alt : {trk.alt_m.min():.0f}m -> {trk.alt_m.max():.0f}m")
    print("=" * 92)
    print(
        f" Durée totale (écoulée / active) : {stats['total_elapsed_s']/60:.1f} min / {stats['total_recorded_s']/60:.1f} min "
        f"(pauses auto/coupures >5s : {int(stats['num_gaps'])})"
    )
    print(
        f" Répartition active : Descente {stats['ski_time_s']/60:.1f} min | "
        f"Remontées {stats['lift_time_s']/60:.1f} min | Pauses {stats['idle_time_s']/60:.1f} min"
    )
    print(
        f" Bilan Ski : {len(runs)} descentes | Dénivelé négatif cumulé : {stats['total_drop_m']:.0f} m | "
        f"Distance skiée : {stats['total_ski_dist_km']:.2f} km\n"
    )

    print(
        f"{'Run':>3} | {'Début':>8} | {'Durée':>6} | {'Alt (m)':>13} | {'D- (m)':>6} | "
        f"{'Dist':>6} | {'Vmoy/Vmax':>13} | {'Pente moy/P90':>13} | {'FC moy/max':>10}"
    )
    print("-" * 92)
    for r in runs:
        t_lbl = datetime.fromtimestamp(trk.start_unix_s + r.t_start_s, tz=timezone.utc).strftime("%H:%M:%S")
        print(
            f"{r.run_index:3d} | {t_lbl} | {r.duration_s:5.0f}s | "
            f"{r.alt_start_m:5.0f}->{r.alt_end_m:5.0f} | {r.vertical_drop_m:6.0f} | "
            f"{r.distance_m/1000:5.2f}k | {r.avg_speed_kmh:4.1f}/{r.max_speed_kmh:4.1f} km/h | "
            f"{r.mean_slope_deg:4.1f}° / {r.p90_slope_deg:4.1f}° | {r.avg_hr_bpm:3.0f}/{r.max_hr_bpm:3.0f} bpm"
        )


if __name__ == "__main__":
    main()
