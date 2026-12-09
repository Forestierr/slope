"""Analyse spécifique Freeride / Hors-piste (`docs/model.md` § 9.1).

Principes physiques :
- `I_carve` n'a plus de sens en poudreuse : `E_vib` normalisé par la vitesse sert de
  proxy du type de neige (`powder`, `soft`, `hardpack`).
- Ne pénalise jamais le dérapage ni le pivot ; ne récompense jamais la vitesse ni la pente.
- Mesure le contrôle : régularité du rythme, stabilité de vitesse, lignes droites,
  oscillations de tangage, sauts-virages (jump turns) et drops.
"""

from __future__ import annotations

from dataclasses import dataclass
from enum import StrEnum

import numpy as np
from numpy.typing import NDArray

from slope import GRAVITY_MPS2
from slope.metrics import SessionSummary
from slope.metrics.falls import FallEvent
from slope.metrics.jumps import JumpEvent


class SnowTypeProxy(StrEnum):
    """Estimation de dureté de neige via `E_vib` normalisé par la vitesse."""

    POWDER = "powder"
    SOFT_VARIABLE = "soft_variable"
    HARDPACK = "hardpack"
    UNKNOWN = "unknown"


@dataclass(frozen=True)
class JumpTurnEvent:
    """Saut-virage détecté sur forte pente (courte phase aérienne + yaw 90–180°)."""

    t_s: float
    airtime_s: float
    yaw_deg: float
    slope_deg: float | None


@dataclass(frozen=True)
class FreerideSummary:
    """Synthèse descriptive orientée contrôle pour une descente Freeride."""

    snow_proxy: SnowTypeProxy
    mean_vib_norm_g: float
    turn_rhythm_cv: float             # Coefficient de variation des durées de virage (plus bas = plus régulier)
    speed_stability_cv: float | None  # CV de la vitesse en descente
    straight_line_pct: float          # % du temps en ligne droite prolongée (> 3 s à |theta| < 8°)
    pitch_oscillation_deg: float      # Écart-type du tangage (stabilité avant/arrière)
    jump_turns: list[JumpTurnEvent]
    drops: list[JumpEvent]
    falls: list[FallEvent]
    quality: float                    # Souvent bas en forêt/couloir si GPS dégradé
    descriptive_note: str


def estimate_snow_type(
    vib_rms_mps2: NDArray[np.float64],
    speed_mps: NDArray[np.float64] | None = None,
) -> tuple[SnowTypeProxy, float]:
    """Estime un proxy de dureté de neige depuis l'énergie HF normalisée à 10 m/s."""
    if len(vib_rms_mps2) == 0:
        return SnowTypeProxy.UNKNOWN, 0.0

    vib_g = vib_rms_mps2 / GRAVITY_MPS2
    if speed_mps is not None and len(speed_mps) == len(vib_rms_mps2):
        moving = speed_mps >= 3.0
        if not np.any(moving):
            return SnowTypeProxy.UNKNOWN, 0.0
        norm_vib = vib_g[moving] / np.maximum(speed_mps[moving] / 10.0, 0.5)
    else:
        norm_vib = vib_g

    med_vib = float(np.median(norm_vib))
    if med_vib < 0.06:
        return SnowTypeProxy.POWDER, med_vib
    if med_vib < 0.16:
        return SnowTypeProxy.SOFT_VARIABLE, med_vib
    return SnowTypeProxy.HARDPACK, med_vib


def detect_jump_turns(
    jumps: list[JumpEvent],
    slope_deg: float | None = None,
) -> list[JumpTurnEvent]:
    """Identifie les sauts-virages : courte phase aérienne (< 0.45 s) avec yaw 70–200°."""
    out: list[JumpTurnEvent] = []
    for j in jumps:
        if 0.15 <= j.airtime_s <= 0.50 and 70.0 <= abs(j.yaw_spin_deg) <= 210.0:
            out.append(
                JumpTurnEvent(
                    t_s=j.t_takeoff_s,
                    airtime_s=j.airtime_s,
                    yaw_deg=j.yaw_spin_deg,
                    slope_deg=slope_deg,
                )
            )
    return out


def analyze_freeride_run(
    t_s: NDArray[np.float64],
    edge_angle_rad: NDArray[np.float64],
    vib_rms_mps2: NDArray[np.float64],
    summary: SessionSummary,
    *,
    speed_mps: NDArray[np.float64] | None = None,
    pitch_deg: NDArray[np.float64] | None = None,
    jumps: list[JumpEvent] | None = None,
    falls: list[FallEvent] | None = None,
    quality: float = 0.7,
) -> FreerideSummary:
    """Produit une synthèse descriptive orientée contrôle pour le Freeride."""
    snow_proxy, med_vib = estimate_snow_type(vib_rms_mps2, speed_mps)

    durations = np.array([t.duration_s for t in summary.turns], dtype=np.float64)
    rhythm_cv = (
        float(np.std(durations) / max(float(np.mean(durations)), 1e-3))
        if len(durations) >= 2
        else 0.0
    )

    speed_cv: float | None = None
    if speed_mps is not None and len(speed_mps) >= 10:
        moving = speed_mps[speed_mps >= 2.5]
        if len(moving) >= 5:
            speed_cv = float(np.std(moving) / max(float(np.mean(moving)), 1e-3))

    # Détection de passages prolongés en ligne droite (> 3 s avec |theta| < 8°)
    straight_pct = 0.0
    if len(t_s) >= 2:
        dt = float(np.median(np.diff(t_s)))
        min_samples = max(1, int(round(3.0 / max(dt, 1e-4))))
        flat = np.abs(np.rad2deg(edge_angle_rad)) < 8.0
        straight_samples = 0
        run_len = 0
        for is_flat in flat:
            if is_flat:
                run_len += 1
            else:
                if run_len >= min_samples:
                    straight_samples += run_len
                run_len = 0
        if run_len >= min_samples:
            straight_samples += run_len
        straight_pct = 100.0 * straight_samples / len(t_s)

    pitch_osc = float(np.std(pitch_deg)) if pitch_deg is not None and len(pitch_deg) > 2 else 0.0

    all_jumps = list(jumps or [])
    jump_turns = detect_jump_turns(all_jumps, slope_deg=summary.mean_slope_deg)
    jt_times = {jt.t_s for jt in jump_turns}
    drops = [j for j in all_jumps if j.t_takeoff_s not in jt_times]

    snow_fr = {
        SnowTypeProxy.POWDER: "neige souple / poudreuse",
        SnowTypeProxy.SOFT_VARIABLE: "neige trafollée / variable",
        SnowTypeProxy.HARDPACK: "neige dure",
        SnowTypeProxy.UNKNOWN: "neige indéterminée",
    }[snow_proxy]

    note = (
        f"Descente hors-piste estimée en {snow_fr} : rythme CV={rhythm_cv:.2f}, "
        f"{len(drops)} drop(s), {len(jump_turns)} saut(s)-virage(s)."
    )
    if quality < 0.5:
        note += " (Qualité GPS/MNT réduite : métriques indicatives uniquement.)"

    return FreerideSummary(
        snow_proxy=snow_proxy,
        mean_vib_norm_g=med_vib,
        turn_rhythm_cv=rhythm_cv,
        speed_stability_cv=speed_cv,
        straight_line_pct=float(straight_pct),
        pitch_oscillation_deg=pitch_osc,
        jump_turns=jump_turns,
        drops=drops,
        falls=list(falls or []),
        quality=float(np.clip(quality, 0.0, 1.0)),
        descriptive_note=note,
    )
