#!/usr/bin/env python3
"""Générateur de rapports visuels Slope (HTML/SVG autonome zéro dépendance + export PNG Matplotlib optionnel).

Exemples d'utilisation :
  1. Analyser et tracer la simulation 3D (carving vs dérapage) :
       PYTHONPATH=python/src python3 python/scripts/plot_run.py --sim mixed --out data/processed/sim_report.html
  2. Tracer une vraie journée montre (.fit / .gpx, ex. COROS Pace 4) :
       PYTHONPATH=python/src python3 python/scripts/plot_run.py --watch data/raw/test_1.fit --out data/processed/watch_report.html
  3. Fusionner un log capteur .slp avec une trace montre .fit/.gpx :
       PYTHONPATH=python/src python3 python/scripts/plot_run.py --slp data/raw/run01.slp --watch data/raw/test_1.fit --out data/processed/run01.html
"""

from __future__ import annotations

import argparse
import html
from datetime import datetime, timezone
from pathlib import Path

import numpy as np
from numpy.typing import NDArray

from slope import GRAVITY_MPS2
from slope.disciplines.piste import (
    PisteDiagnostic,
    SkierBaseline,
    compute_piste_quality,
    diagnose_piste_run,
    update_skier_baseline,
)
from slope.io import decode_slp_bytes, load_gps_file
from slope.metrics import SessionSummary
from slope.simulator import PipelineOutput, run_offline_pipeline, simulate_ski_run


# =============================================================================
# Primitives SVG légères (zéro dépendance externe, rendu net haute résolution)
# =============================================================================
def _svg_polyline(
    xs: NDArray[np.float64],
    ys: NDArray[np.float64],
    x_min: float,
    x_max: float,
    y_min: float,
    y_max: float,
    w: float,
    h: float,
    pad_l: float = 54.0,
    pad_r: float = 18.0,
    pad_t: float = 16.0,
    pad_b: float = 28.0,
    max_pts: int = 900,
) -> str:
    n = len(xs)
    if n == 0:
        return ""
    step = max(1, n // max_pts)
    x_sub = xs[::step]
    y_sub = ys[::step]
    dx = max(x_max - x_min, 1e-9)
    dy = max(y_max - y_min, 1e-9)
    pw = w - pad_l - pad_r
    ph = h - pad_t - pad_b
    pts = [
        f"{pad_l + (float(x) - x_min) / dx * pw:.1f},{pad_t + (1.0 - (float(y) - y_min) / dy) * ph:.1f}"
        for x, y in zip(x_sub, y_sub)
    ]
    return " ".join(pts)


def _svg_grid_and_axes(
    w: float,
    h: float,
    x_min: float,
    x_max: float,
    y_min: float,
    y_max: float,
    x_unit: str,
    y_unit: str,
    n_y: int = 5,
    n_x: int = 6,
    pad_l: float = 54.0,
    pad_r: float = 18.0,
    pad_t: float = 16.0,
    pad_b: float = 28.0,
) -> str:
    pw = w - pad_l - pad_r
    ph = h - pad_t - pad_b
    parts: list[str] = []

    for k in range(n_y + 1):
        frac = k / n_y
        yy = pad_t + frac * ph
        val = y_max - frac * (y_max - y_min)
        parts.append(
            f'<line x1="{pad_l:.1f}" y1="{yy:.1f}" x2="{w - pad_r:.1f}" y2="{yy:.1f}" '
            f'stroke="#233044" stroke-width="1" stroke-dasharray="3,3"/>'
        )
        parts.append(
            f'<text x="{pad_l - 8:.1f}" y="{yy + 4:.1f}" text-anchor="end" '
            f'fill="#94a3b8" font-size="11">{val:.0f}{y_unit}</text>'
        )

    for k in range(n_x + 1):
        frac = k / n_x
        xx = pad_l + frac * pw
        val = x_min + frac * (x_max - x_min)
        parts.append(
            f'<line x1="{xx:.1f}" y1="{pad_t:.1f}" x2="{xx:.1f}" y2="{h - pad_b:.1f}" '
            f'stroke="#1e293b" stroke-width="1"/>'
        )
        parts.append(
            f'<text x="{xx:.1f}" y="{h - 8:.1f}" text-anchor="middle" '
            f'fill="#94a3b8" font-size="11">{val:.0f}{x_unit}</text>'
        )

    return "\n".join(parts)


_HTML_STYLE = """
:root { --bg:#0b1220; --card:#111a2e; --border:#1e293b; --text:#e2e8f0; --muted:#94a3b8;
        --green:#22c55e; --red:#ef4444; --cyan:#38bdf8; --amber:#f59e0b; --purple:#a855f7; }
* { box-sizing: border-box; }
body { margin:0; padding:24px; background:var(--bg); color:var(--text);
       font-family: Inter, -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif; }
.wrap { max-width: 1180px; margin: 0 auto; }
h1 { margin:0 0 6px 0; font-size: 24px; font-weight: 700; letter-spacing:-0.02em; }
.sub { color:var(--muted); margin:0 0 20px 0; font-size:14px; }
.kpis { display:grid; grid-template-columns: repeat(auto-fit, minmax(175px, 1fr)); gap:12px; margin-bottom:20px; }
.kpi { background:var(--card); border:1px solid var(--border); border-radius:12px; padding:14px 16px; }
.kpi .lbl { color:var(--muted); font-size:12px; text-transform:uppercase; letter-spacing:0.05em; }
.kpi .val { font-size:26px; font-weight:700; margin-top:4px; }
.card { background:var(--card); border:1px solid var(--border); border-radius:12px; padding:16px; margin-bottom:16px; }
.card h2 { margin:0 0 10px 0; font-size:15px; font-weight:600; color:#cbd5e1; display:flex; justify-content:space-between; }
.legend { font-size:12px; color:var(--muted); font-weight:400; }
.dot { display:inline-block; width:10px; height:10px; border-radius:50%; margin-right:5px; vertical-align:middle; }
svg { width:100%; height:auto; display:block; }
table { width:100%; border-collapse:collapse; font-size:13px; }
th, td { padding:8px 10px; border-bottom:1px solid var(--border); text-align:right; }
th { color:var(--muted); font-weight:600; font-size:12px; text-transform:uppercase; }
td:first-child, th:first-child, td:nth-child(2), th:nth-child(2) { text-align:left; }
.badge { padding:2px 8px; border-radius:999px; font-weight:600; font-size:12px; }
.b-carve { background:rgba(34,197,94,0.16); color:#4ade80; }
.b-skid  { background:rgba(239,68,68,0.16); color:#f87171; }
.b-mid   { background:rgba(245,158,11,0.16); color:#fbbf24; }
.grid2 { display:grid; grid-template-columns: 1.2fr 1fr; gap:16px; }
.subscores { display:grid; grid-template-columns: repeat(4, 1fr); gap:10px; margin-bottom:16px; }
.subscore { background:var(--card); border:1px solid var(--border); border-radius:10px; padding:10px 12px; }
.subscore .bar { height:6px; background:#1e293b; border-radius:999px; overflow:hidden; margin-top:6px; }
.subscore .fill { height:100%; border-radius:999px; }
.diag-grid { display:grid; grid-template-columns: 1.3fr 1fr; gap:14px; margin-bottom:16px; }
.diag-focus { background:rgba(245,158,11,0.10); border:1px solid rgba(245,158,11,0.45); border-radius:12px; padding:14px 16px; }
.diag-strength { background:rgba(34,197,94,0.10); border:1px solid rgba(34,197,94,0.40); border-radius:12px; padding:14px 16px; }
.strip { display:flex; gap:6px; flex-wrap:wrap; margin-top:8px; }
.strip-cell { min-width:54px; padding:6px 8px; border-radius:8px; font-size:11px; text-align:center; border:1px solid var(--border); }
@media (max-width: 860px) { .grid2, .diag-grid, .subscores { grid-template-columns: 1fr; } }
"""


def _build_turn_strip_html(summary: SessionSummary, diag: PisteDiagnostic | None) -> str:
    """Frise chronologique des virages colorée selon le carving et le focus détecté."""
    focus_id = diag.focus.rule_id if (diag and diag.focus) else None
    cells: list[str] = []
    for trn in summary.turns:
        is_flagged = (
            (focus_id == "derapage" and trn.carving_index < 0.55)
            or (focus_id == "transition_lente" and trn.t_flat_s > 0.30)
            or (focus_id == "engagement_tardif" and trn.t_engage_rel is not None and trn.t_engage_rel > 0.05)
            or (focus_id == "position_reculee" and trn.fore_aft_pitch_deg is not None and trn.fore_aft_pitch_deg < -4.5)
        )
        if is_flagged:
            bg, fg = "rgba(239,68,68,0.22)", "#fca5a5"
        elif trn.carving_index >= 0.70:
            bg, fg = "rgba(34,197,94,0.18)", "#86efac"
        else:
            bg, fg = "rgba(245,158,11,0.16)", "#fde68a"
        arrow = "→" if trn.direction == "right" else "←"
        cells.append(
            f'<div class="strip-cell" style="background:{bg};color:{fg}" '
            f'title="Virage #{trn.turn_index} · t_flat={trn.t_flat_s:.2f}s · carving={trn.carving_index:.0%}">'
            f'<div><strong>#{trn.turn_index} {arrow}</strong></div>'
            f'<div>{trn.max_edge_angle_deg:.0f}° · {trn.carving_index:.0%}</div></div>'
        )
    return f'<div class="strip">{"".join(cells)}</div>'


def render_test_retest_card_html(
    label_a: str,
    sum_a: SessionSummary,
    label_b: str,
    sum_b: SessionSummary,
) -> str:
    """Comparateur test-retest entre deux descentes de la même piste (`docs/model.md` § 10)."""
    metrics = [
        ("Score Slope (/100)", sum_a.slope_score, sum_b.slope_score, 8.0),
        ("Angle de carre moy. (°)", sum_a.mean_max_edge_deg, sum_b.mean_max_edge_deg, 5.0),
        ("Indice Carving (%)", sum_a.mean_carving_index * 100.0, sum_b.mean_carving_index * 100.0, 10.0),
        ("Symétrie G/D (%)", sum_a.symmetry_score * 100.0, sum_b.symmetry_score * 100.0, 8.0),
        ("Rythme (%)", sum_a.rhythm_score * 100.0, sum_b.rhythm_score * 100.0, 10.0),
    ]
    rows = []
    for name, va, vb, tol in metrics:
        diff = vb - va
        stable = abs(diff) <= tol
        badge = '<span class="badge b-carve">Stable</span>' if stable else '<span class="badge b-skid">Instable</span>'
        rows.append(
            f"<tr><td>{name}</td><td>{va:.1f}</td><td>{vb:.1f}</td>"
            f"<td>{diff:+.1f}</td><td>{badge}</td></tr>"
        )
    return f"""
  <div class="card">
    <h2>Comparateur Test-Retest ({html.escape(label_a)} vs {html.escape(label_b)})</h2>
    <table>
      <thead><tr><th>Métrique</th><th>{html.escape(label_a)}</th><th>{html.escape(label_b)}</th><th>Écart Δ</th><th>Fidélité</th></tr></thead>
      <tbody>{"".join(rows)}</tbody>
    </table>
  </div>"""


def render_imu_run_html(
    title: str,
    subtitle: str,
    t_s: NDArray[np.float64],
    accel_b_mps2: NDArray[np.float64],
    vib_rms_mps2: NDArray[np.float64],
    out: PipelineOutput,
    true_edge_rad: NDArray[np.float64] | None = None,
    diagnostic: PisteDiagnostic | None = None,
    retest_html: str = "",
) -> str:
    """Génère le tableau de bord HTML/SVG complet d'une descente IMU + GPS."""
    w, h = 1080.0, 250.0
    pad_l, pad_r, pad_t, pad_b = 54.0, 18.0, 16.0, 28.0
    t_min, t_max = float(t_s[0]), float(t_s[-1])
    edge_deg = np.rad2deg(out.edge_angle_rad)
    y_lim = max(60.0, float(np.ceil(np.max(np.abs(edge_deg)) / 15.0) * 15.0))

    # Bandes colorées par virage (vert = carving >= 65%, rouge = dérapage < 40%, ambre = mixte)
    pw = w - pad_l - pad_r
    ph = h - pad_t - pad_b
    turn_rects: list[str] = []
    for trn in out.summary.turns:
        x0 = pad_l + (trn.t_start_s - t_min) / max(t_max - t_min, 1e-6) * pw
        x1 = pad_l + (trn.t_end_s - t_min) / max(t_max - t_min, 1e-6) * pw
        fill = (
            "rgba(34,197,94,0.14)"
            if trn.carving_index >= 0.65
            else ("rgba(239,68,68,0.15)" if trn.carving_index < 0.40 else "rgba(245,158,11,0.14)")
        )
        turn_rects.append(
            f'<rect x="{x0:.1f}" y="{pad_t:.1f}" width="{max(1.0, x1 - x0):.1f}" height="{ph:.1f}" fill="{fill}"/>'
        )

    y_zero = pad_t + 0.5 * ph
    pts_edge = _svg_polyline(t_s, edge_deg, t_min, t_max, -y_lim, y_lim, w, h)
    true_line = ""
    if true_edge_rad is not None:
        pts_true = _svg_polyline(
            t_s, np.rad2deg(true_edge_rad[: len(t_s)]), t_min, t_max, -y_lim, y_lim, w, h
        )
        true_line = (
            f'<polyline fill="none" stroke="#94a3b8" stroke-width="1.5" '
            f'stroke-dasharray="5,4" points="{pts_true}"/>'
        )

    svg_edge = f"""
    <svg viewBox="0 0 {w:.0f} {h:.0f}">
      {"".join(turn_rects)}
      {_svg_grid_and_axes(w, h, t_min, t_max, -y_lim, y_lim, "s", "°", n_y=6)}
      <line x1="{pad_l:.1f}" y1="{y_zero:.1f}" x2="{w - pad_r:.1f}" y2="{y_zero:.1f}" stroke="#475569" stroke-width="1.2"/>
      {true_line}
      <polyline fill="none" stroke="#38bdf8" stroke-width="2.2" points="{pts_edge}"/>
    </svg>"""

    # Panneau 2 : Charge en g et Vibration RMS 50-190 Hz (mg)
    load_g = np.linalg.norm(accel_b_mps2, axis=-1) / GRAVITY_MPS2
    vib_mg = vib_rms_mps2 / GRAVITY_MPS2 * 1000.0
    v_max = max(450.0, float(np.ceil(np.max(vib_mg) / 100.0) * 100.0))
    pts_vib = _svg_polyline(t_s, vib_mg, t_min, t_max, 0.0, v_max, w, h)
    # Superposition normalisée de la charge g (0..3g -> 0..v_max)
    pts_load = _svg_polyline(t_s, load_g * (v_max / 3.0), t_min, t_max, 0.0, v_max, w, h)

    svg_vib = f"""
    <svg viewBox="0 0 {w:.0f} {h:.0f}">
      {"".join(turn_rects)}
      {_svg_grid_and_axes(w, h, t_min, t_max, 0.0, v_max, "s", "mg", n_y=5)}
      <polyline fill="none" stroke="#a855f7" stroke-width="1.8" opacity="0.85" points="{pts_load}"/>
      <polyline fill="none" stroke="#f59e0b" stroke-width="2.2" points="{pts_vib}"/>
    </svg>"""

    rows: list[str] = []
    for trn in out.summary.turns:
        side = "Droite" if trn.direction == "right" else "Gauche"
        b_cls = "b-carve" if trn.carving_index >= 0.65 else ("b-skid" if trn.carving_index < 0.40 else "b-mid")
        rows.append(
            f"<tr><td>#{trn.turn_index}</td><td>{side}</td><td>{trn.t_start_s:.1f} s</td>"
            f"<td>{trn.duration_s:.2f} s</td><td><strong>{trn.max_edge_angle_deg:.1f}°</strong></td>"
            f"<td>{trn.peak_edge_rate_degs:.0f} °/s</td><td>{trn.mean_load_g:.2f} g</td>"
            f"<td>{trn.mean_vib_rms_g * 1000:.0f} mg</td>"
            f'<td><span class="badge {b_cls}">{trn.carving_index:.0%}</span></td></tr>'
        )

    s = out.summary
    diag = diagnostic or diagnose_piste_run(
        s,
        quality=compute_piste_quality(len(s.turns), gps_quality=0.9, slope_source="gps_regression"),
    )
    cap_lbl = f" (plafond niv. {s.applied_level_cap})" if s.applied_level_cap else ""
    subscores_html = f"""
  <div class="subscores">
    <div class="subscore"><div class="lbl">Angle{cap_lbl}</div><strong>{s.subscore_angle:.0%}</strong><div class="bar"><div class="fill" style="width:{s.subscore_angle*100:.0f}%;background:var(--cyan)"></div></div></div>
    <div class="subscore"><div class="lbl">Carving</div><strong>{s.subscore_carve:.0%}</strong><div class="bar"><div class="fill" style="width:{s.subscore_carve*100:.0f}%;background:var(--green)"></div></div></div>
    <div class="subscore"><div class="lbl">Transition / Rythme</div><strong>{s.subscore_transition:.0%}</strong><div class="bar"><div class="fill" style="width:{s.subscore_transition*100:.0f}%;background:var(--purple)"></div></div></div>
    <div class="subscore"><div class="lbl">Symétrie G/D</div><strong>{s.subscore_symmetry:.0%}</strong><div class="bar"><div class="fill" style="width:{s.subscore_symmetry*100:.0f}%;background:var(--amber)"></div></div></div>
  </div>"""

    if diag.focus:
        focus_block = (
            f'<div class="diag-focus"><div class="lbl">Focus Prioritaire (Niv. {diag.estimated_level} · Q={diag.quality.overall:.0%})</div>'
            f'<h3 style="margin:6px 0">{html.escape(diag.focus.title)}</h3>'
            f'<p style="margin:0 0 8px 0;font-size:13px">{html.escape(diag.focus.message)}</p>'
            f'<p style="margin:0;font-size:12px;color:var(--amber)"><strong>Exercice :</strong> {html.escape(diag.focus.drill)}</p></div>'
        )
    else:
        reason = diag.suppressed_reason or "Aucun défaut persistant détecté sur ce run."
        focus_block = (
            f'<div class="diag-focus"><div class="lbl">Diagnostic (Q={diag.quality.overall:.0%})</div>'
            f'<p style="margin:6px 0 0 0;font-size:13px">{html.escape(reason)}</p></div>'
        )
    if diag.strength:
        str_block = (
            f'<div class="diag-strength"><div class="lbl">Point Fort du Run</div>'
            f'<h3 style="margin:6px 0">{html.escape(diag.strength.title)}</h3>'
            f'<p style="margin:0;font-size:13px">{html.escape(diag.strength.message)}</p></div>'
        )
    else:
        str_block = '<div class="diag-strength"><div class="lbl">Point Fort</div><p style="margin:6px 0 0 0;font-size:13px">Continue d\'enchaîner des virages réguliers pour consolider ta baseline.</p></div>'

    strip_html = _build_turn_strip_html(s, diag)

    return f"""<!DOCTYPE html>
<html lang="fr"><head><meta charset="utf-8"><title>{html.escape(title)}</title>
<style>{_HTML_STYLE}</style></head><body><div class="wrap">
  <h1>{html.escape(title)}</h1>
  <p class="sub">{html.escape(subtitle)}</p>
  <div class="kpis">
    <div class="kpi"><div class="lbl">Score Slope</div><div class="val" style="color:var(--cyan)">{s.slope_score:.1f}<span style="font-size:14px;color:var(--muted)"> /100</span></div></div>
    <div class="kpi"><div class="lbl">Carre Max Moy.</div><div class="val">{s.mean_max_edge_deg:.1f}°</div></div>
    <div class="kpi"><div class="lbl">Indice Carving</div><div class="val" style="color:var(--green)">{s.mean_carving_index:.0%}</div></div>
    <div class="kpi"><div class="lbl">Symétrie G/D</div><div class="val">{s.symmetry_score:.0%}</div></div>
    <div class="kpi"><div class="lbl">Virages</div><div class="val">{len(s.turns)}</div></div>
  </div>
  {subscores_html}
  <div class="diag-grid">{focus_block}{str_block}</div>
  <div class="card">
    <h2>Frise Chronologique des Virages
      <span class="legend"><span class="dot" style="background:#22c55e"></span>Propre &nbsp;
      <span class="dot" style="background:#f59e0b"></span>Moyen &nbsp;
      <span class="dot" style="background:#ef4444"></span>Défaut focus</span>
    </h2>
    {strip_html}
  </div>
  {retest_html}
  <div class="card">
    <h2>Angle de Carre 3D Exact (θ_carre)
      <span class="legend"><span class="dot" style="background:#38bdf8"></span>Estimé &nbsp;
      <span class="dot" style="background:#22c55e"></span>Zone Carving &nbsp;
      <span class="dot" style="background:#ef4444"></span>Zone Dérapage</span>
    </h2>
    {svg_edge}
  </div>
  <div class="card">
    <h2>Signature Vibratoire 50–190 Hz (Carving vs Dérapage) &amp; Charge Centrifuge
      <span class="legend"><span class="dot" style="background:#f59e0b"></span>Vib RMS (mg) &nbsp;
      <span class="dot" style="background:#a855f7"></span>Charge normale (échelle 0–3 g)</span>
    </h2>
    {svg_vib}
  </div>
  <div class="card">
    <h2>Détail Virage par Virage</h2>
    <table>
      <thead><tr><th>#</th><th>Côté</th><th>Début</th><th>Durée</th><th>Carre Max</th><th>Vitesse</th><th>Charge</th><th>Vib HF</th><th>Carving</th></tr></thead>
      <tbody>{"".join(rows)}</tbody>
    </table>
  </div>
</div></body></html>"""


def render_watch_day_html(path: Path) -> str:
    """Génère le tableau de bord HTML/SVG complet d'une journée montre (.fit / .gpx)."""
    from analyze_watch import segment_watch_day

    trk = load_gps_file(path)
    runs, stats = segment_watch_day(trk)
    start_dt = datetime.fromtimestamp(trk.start_unix_s, tz=timezone.utc).strftime("%Y-%m-%d %H:%M UTC")

    # Panneau 1 : Profil d'altitude sur la journée avec surlignage des descentes
    w, h = 1080.0, 250.0
    pad_l, pad_r, pad_t, pad_b = 54.0, 18.0, 16.0, 28.0
    pw, ph = w - pad_l - pad_r, h - pad_t - pad_b
    t_min_m = trk.t_s / 60.0
    x_min, x_max = 0.0, float(t_min_m[-1])
    alt = trk.alt_m if trk.alt_m is not None else trk.pos_enu_m[:, 2]
    y_min = float(np.floor(np.min(alt) / 50.0) * 50.0)
    y_max = float(np.ceil(np.max(alt) / 50.0) * 50.0)

    run_rects = []
    for r in runs:
        x0 = pad_l + (r.t_start_s / 60.0) / max(x_max, 1e-6) * pw
        x1 = pad_l + ((r.t_start_s + r.duration_s) / 60.0) / max(x_max, 1e-6) * pw
        run_rects.append(
            f'<rect x="{x0:.1f}" y="{pad_t:.1f}" width="{max(1.5, x1 - x0):.1f}" height="{ph:.1f}" fill="rgba(56,189,248,0.18)"/>'
        )
    pts_alt = _svg_polyline(t_min_m, alt, x_min, x_max, y_min, y_max, w, h)
    svg_alt = f"""
    <svg viewBox="0 0 {w:.0f} {h:.0f}">
      {"".join(run_rects)}
      {_svg_grid_and_axes(w, h, x_min, x_max, y_min, y_max, "min", "m", n_y=5)}
      <polyline fill="none" stroke="#38bdf8" stroke-width="2.0" points="{pts_alt}"/>
    </svg>"""

    # Panneau 2 : Carte 2D ENU (trace complète en gris, descentes en cyan)
    mw, mh = 520.0, 380.0
    e_all, n_all = trk.pos_enu_m[:, 0], trk.pos_enu_m[:, 1]
    e_min, e_max = float(np.min(e_all)), float(np.max(e_all))
    n_min, n_max = float(np.min(n_all)), float(np.max(n_all))
    span = max(e_max - e_min, n_max - n_min, 10.0) * 1.08
    e_mid, n_mid = 0.5 * (e_min + e_max), 0.5 * (n_min + n_max)
    e0, e1 = e_mid - 0.5 * span, e_mid + 0.5 * span
    n0, n1 = n_mid - 0.5 * span, n_mid + 0.5 * span

    pts_bg = _svg_polyline(e_all, n_all, e0, e1, n0, n1, mw, mh, pad_l=48, max_pts=1200)
    run_paths = []
    for r in runs:
        seg_pts = _svg_polyline(
            e_all[r.i_start : r.i_end + 1],
            n_all[r.i_start : r.i_end + 1],
            e0, e1, n0, n1, mw, mh, pad_l=48, max_pts=300,
        )
        run_paths.append(f'<polyline fill="none" stroke="#22c55e" stroke-width="2.2" opacity="0.85" points="{seg_pts}"/>')

    svg_map = f"""
    <svg viewBox="0 0 {mw:.0f} {mh:.0f}">
      {_svg_grid_and_axes(mw, mh, e0, e1, n0, n1, "m", "m", n_y=4, n_x=4, pad_l=48)}
      <polyline fill="none" stroke="#475569" stroke-width="1.2" points="{pts_bg}"/>
      {"".join(run_paths)}
    </svg>"""

    rows = []
    for r in runs:
        t_lbl = datetime.fromtimestamp(trk.start_unix_s + r.t_start_s, tz=timezone.utc).strftime("%H:%M:%S")
        rows.append(
            f"<tr><td>#{r.run_index}</td><td>{t_lbl}</td><td>{r.duration_s:.0f} s</td>"
            f"<td>{r.alt_start_m:.0f} → {r.alt_end_m:.0f} m</td><td><strong>{r.vertical_drop_m:.0f} m</strong></td>"
            f"<td>{r.distance_m/1000:.2f} km</td><td>{r.avg_speed_kmh:.1f} / {r.max_speed_kmh:.1f}</td>"
            f"<td>{r.mean_slope_deg:.1f}° / {r.p90_slope_deg:.1f}°</td><td>{r.avg_hr_bpm:.0f} / {r.max_hr_bpm:.0f}</td></tr>"
        )

    return f"""<!DOCTYPE html>
<html lang="fr"><head><meta charset="utf-8"><title>Slope — {html.escape(path.name)}</title>
<style>{_HTML_STYLE}</style></head><body><div class="wrap">
  <h1>Rapport Journée Montre — {html.escape(path.name)}</h1>
  <p class="sub">Début : {start_dt} · Altitude : {alt.min():.0f} m → {alt.max():.0f} m · {len(trk.t_s)} points GPS/Baro</p>
  <div class="kpis">
    <div class="kpi"><div class="lbl">Descentes</div><div class="val" style="color:var(--cyan)">{len(runs)}</div></div>
    <div class="kpi"><div class="lbl">Dénivelé D-</div><div class="val" style="color:var(--green)">{stats['total_drop_m']:.0f} m</div></div>
    <div class="kpi"><div class="lbl">Distance Skiée</div><div class="val">{stats['total_ski_dist_km']:.1f} km</div></div>
    <div class="kpi"><div class="lbl">Temps Descente</div><div class="val">{stats['ski_time_s']/60:.1f} min</div></div>
    <div class="kpi"><div class="lbl">Temps Remontées</div><div class="val" style="color:var(--amber)">{stats['lift_time_s']/60:.1f} min</div></div>
  </div>
  <div class="card">
    <h2>Profil Altimétrique &amp; Détection Automatique des Descentes
      <span class="legend"><span class="dot" style="background:#38bdf8"></span>Altitude (m) &nbsp;
      <span class="dot" style="background:rgba(56,189,248,0.5)"></span>Descentes détectées</span>
    </h2>
    {svg_alt}
  </div>
  <div class="grid2">
    <div class="card">
      <h2>Carte 2D ENU (Remontées vs Descentes)
        <span class="legend"><span class="dot" style="background:#22c55e"></span>Descentes &nbsp;
        <span class="dot" style="background:#475569"></span>Remontées/Liaisons</span>
      </h2>
      {svg_map}
    </div>
    <div class="card">
      <h2>Répartition Active de la Journée</h2>
      <table>
        <tbody>
          <tr><td>Descentes actives (SKIING)</td><td><strong>{stats['ski_time_s']/60:.1f} min</strong></td></tr>
          <tr><td>Remontées mécaniques (LIFT)</td><td><strong>{stats['lift_time_s']/60:.1f} min</strong></td></tr>
          <tr><td>Pauses / Attentes (IDLE)</td><td><strong>{stats['idle_time_s']/60:.1f} min</strong></td></tr>
          <tr><td>Pauses auto / Coupures &gt; 5 s</td><td><strong>{int(stats['num_gaps'])}</strong></td></tr>
          <tr><td>Durée totale écoulée</td><td><strong>{stats['total_elapsed_s']/60:.1f} min</strong></td></tr>
        </tbody>
      </table>
    </div>
  </div>
  <div class="card">
    <h2>Détail des {len(runs)} Descentes (avec Pente Locale 3D)</h2>
    <table>
      <thead><tr><th>Run</th><th>Début UTC</th><th>Durée</th><th>Altitude</th><th>D-</th><th>Dist.</th><th>Vmoy/Vmax km/h</th><th>Pente moy/P90</th><th>FC moy/max</th></tr></thead>
      <tbody>{"".join(rows)}</tbody>
    </table>
  </div>
</div></body></html>"""


def main() -> None:
    parser = argparse.ArgumentParser(description="Générateur de rapports visuels HTML/SVG Slope")
    parser.add_argument("--sim", choices=["carving", "skidding", "mixed"], help="Simuler un run 3D")
    parser.add_argument(
        "--fault",
        choices=["none", "slow_transition", "late_engagement", "backseat"],
        default="none",
        help="Défaut technique simulé à injecter (avec --sim)",
    )
    parser.add_argument("--level", type=int, default=3, choices=[1, 2, 3, 4], help="Niveau skieur (1-4)")
    parser.add_argument("--retest", action="store_true", help="Génère un 2e run simulé pour le comparateur test-retest")
    parser.add_argument("--baseline", type=Path, help="Fichier JSON de baseline personnelle à charger/mettre à jour")
    parser.add_argument("--slp", type=Path, help="Fichier binaire capteur .slp")
    parser.add_argument("--watch", type=Path, help="Fichier montre .fit ou .gpx")
    parser.add_argument("--out", type=Path, default=Path("data/processed/slope_report.html"), help="Fichier HTML de sortie")
    args = parser.parse_args()

    # Permet d'importer analyze_watch depuis le même dossier scripts/
    import sys

    sys.path.insert(0, str(Path(__file__).resolve().parent))

    args.out.parent.mkdir(parents=True, exist_ok=True)
    baseline = SkierBaseline.load_json(args.baseline) if args.baseline else SkierBaseline()

    if args.sim:
        sim = simulate_ski_run(mode=args.sim, fault=args.fault, slope_deg=22.0, duration_ski_s=24.0)
        out = run_offline_pipeline(sim.imu_104, sim.gps_1hz, ski_sidecut_radius_m=15.0, skier_level=args.level)
        from slope.calibration import apply_boot_calibration

        accel_b, _ = apply_boot_calibration(sim.imu_104.accel_mps2, sim.imu_104.gyro_rads, out.calibration)
        diag = diagnose_piste_run(
            out.summary,
            declared_level=args.level,
            quality=compute_piste_quality(len(out.summary.turns), gps_quality=0.95, slope_source="dem"),
            baseline=baseline,
        )
        retest_html = ""
        if args.retest:
            sim2 = simulate_ski_run(mode=args.sim, fault=args.fault, slope_deg=22.0, duration_ski_s=24.0, seed=99)
            out2 = run_offline_pipeline(sim2.imu_104, sim2.gps_1hz, ski_sidecut_radius_m=15.0, skier_level=args.level)
            retest_html = render_test_retest_card_html("Run 1", out.summary, "Run 2 (Retest)", out2.summary)
        if args.baseline:
            update_skier_baseline(baseline, out.summary, session_label=f"sim_{args.sim}_{args.fault}").save_json(args.baseline)
        html_doc = render_imu_run_html(
            title=f"Slope — Simulation 3D ({args.sim.upper()} · fault={args.fault})",
            subtitle="Piste 22° · Clip désaligné (18°, -14°, 11°) · Filtre Mahony adaptatif & Diagnostic Piste",
            t_s=sim.imu_104.t_s,
            accel_b_mps2=accel_b,
            vib_rms_mps2=sim.imu_104.vib_rms_mps2,
            out=out,
            true_edge_rad=sim.true_edge_angle_104_rad,
            diagnostic=diag,
            retest_html=retest_html,
        )
    elif args.slp and args.watch:
        imu = decode_slp_bytes(args.slp.read_bytes(), verify_crc=True)
        gps = load_gps_file(args.watch)
        out = run_offline_pipeline(imu, gps)
        from slope.calibration import apply_boot_calibration

        accel_b, _ = apply_boot_calibration(imu.accel_mps2, imu.gyro_rads, out.calibration)
        html_doc = render_imu_run_html(
            title=f"Slope — Session {args.slp.name}",
            subtitle=f"Fusion IMU ({args.slp.name}) + Montre ({args.watch.name})",
            t_s=imu.t_s,
            accel_b_mps2=accel_b,
            vib_rms_mps2=imu.vib_rms_mps2,
            out=out,
        )
    elif args.watch:
        html_doc = render_watch_day_html(args.watch)
    else:
        raise SystemExit("Spécifie --sim <carving|skidding|mixed>, --watch <file.fit>, ou --slp + --watch.")

    args.out.write_text(html_doc, encoding="utf-8")
    print(f"Rapport visuel généré : {args.out} ({len(html_doc) // 1024} Ko)")


if __name__ == "__main__":
    main()
