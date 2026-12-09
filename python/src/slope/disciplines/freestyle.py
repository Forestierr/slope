"""Analyse spécifique Freestyle : sauts, rotations 3D, réceptions et bosses (`docs/model.md` § 9.2).

Principes :
- Le style est subjectif : statistiques descriptives et progression personnelle
  (régularité des réceptions, % de rotations complètes) plutôt qu'un score d'idéal.
- Ne jamais inciter à sauter plus gros ; signaler les impacts répétés et la saturation >= 16 g.
- Les grabs ne sont pas détectables de façon fiable sur boot (non exposés).
"""

from __future__ import annotations

from dataclasses import dataclass

import numpy as np
from numpy.typing import NDArray

from slope import GRAVITY_MPS2
from slope.metrics.jumps import JumpEvent


@dataclass(frozen=True)
class LandingAssessment:
    """Qualité biomécanique de la réception d'un saut."""

    jump_index: int
    landing_impact_g: float
    impact_saturated_16g: bool
    rotation_completion_err_deg: float  # Écart à un multiple de 180° (0° = rotation complète)
    rotation_completed: bool
    axis_type: str                      # "straight" | "flat_spin" | "off_axis"
    pitch_settle_time_s: float | None   # Temps d'amortissement du tangage après impact


@dataclass(frozen=True)
class FreestyleSummary:
    """Synthèse descriptive d'une session Freestyle."""

    jumps: list[JumpEvent]
    landings: list[LandingAssessment]
    max_airtime_s: float
    completed_rotations_pct: float
    saturated_landings_count: int
    repeated_high_impact_warning: bool
    mogul_contact_ratio: float | None
    descriptive_note: str


def _classify_rotation_axis(j: JumpEvent) -> str:
    abs_y = abs(j.yaw_spin_deg)
    abs_pr = float(np.hypot(j.pitch_flip_deg, j.roll_cork_deg))
    if abs_y < 90.0 and abs_pr < 90.0:
        return "straight"
    if abs_pr >= 120.0 or (abs_y > 0.0 and (abs_pr / max(abs_y, 1.0)) >= 0.45):
        return "off_axis"
    return "flat_spin"


def analyze_freestyle_session(
    jumps: list[JumpEvent],
    *,
    t_s: NDArray[np.float64] | None = None,
    accel_b_mps2: NDArray[np.float64] | None = None,
    gyro_b_rads: NDArray[np.float64] | None = None,
    high_impact_threshold_g: float = 6.0,
) -> FreestyleSummary:
    """Évalue les réceptions, la complétion des rotations et les impacts répétés."""
    landings: list[LandingAssessment] = []
    high_impact_count = 0

    for j in jumps:
        nearest_180 = round(abs(j.yaw_spin_deg) / 180.0) * 180.0
        comp_err = abs(abs(j.yaw_spin_deg) - nearest_180)
        completed = comp_err <= 30.0
        axis_type = _classify_rotation_axis(j)
        if j.landing_impact_g >= high_impact_threshold_g:
            high_impact_count += 1

        settle_s: float | None = None
        if t_s is not None and gyro_b_rads is not None and len(t_s) > 5:
            post_mask = (t_s >= j.t_landing_s) & (t_s <= j.t_landing_s + 1.5)
            post_t = t_s[post_mask]
            post_pitch_rate = np.abs(gyro_b_rads[post_mask, 1])
            if len(post_t) >= 5:
                settled = np.flatnonzero(post_pitch_rate < 0.8)
                settle_s = float(post_t[settled[0]] - j.t_landing_s) if len(settled) > 0 else 1.5

        landings.append(
            LandingAssessment(
                jump_index=j.jump_index,
                landing_impact_g=j.landing_impact_g,
                impact_saturated_16g=j.impact_saturated_16g,
                rotation_completion_err_deg=float(comp_err),
                rotation_completed=completed,
                axis_type=axis_type,
                pitch_settle_time_s=settle_s,
            )
        )

    spin_landings = [la for la in landings if la.axis_type != "straight"]
    completed_pct = (
        100.0 * sum(1 for la in spin_landings if la.rotation_completed) / len(spin_landings)
        if spin_landings
        else 100.0
    )
    sat_count = sum(1 for la in landings if la.impact_saturated_16g)
    max_air = max((j.airtime_s for j in jumps), default=0.0)
    warn_impacts = high_impact_count >= 3 or sat_count >= 1

    mogul_contact: float | None = None
    if accel_b_mps2 is not None and len(accel_b_mps2) >= 20:
        acc_g = np.linalg.norm(accel_b_mps2, axis=-1) / GRAVITY_MPS2
        mogul_contact = float(np.mean(acc_g > 0.65))

    note = f"{len(jumps)} saut(s) analysé(s), airtime max {max_air:.2f} s"
    if spin_landings:
        note += f", {completed_pct:.0f}% de rotations complètes"
    if warn_impacts:
        note += f". Attention : {high_impact_count} réception(s) à forte charge (>= {high_impact_threshold_g:.0f} g)"
        if sat_count > 0:
            note += f" dont {sat_count} saturée(s) >= 16 g"
    note += "."

    return FreestyleSummary(
        jumps=jumps,
        landings=landings,
        max_airtime_s=max_air,
        completed_rotations_pct=float(completed_pct),
        saturated_landings_count=sat_count,
        repeated_high_impact_warning=warn_impacts,
        mogul_contact_ratio=mogul_contact,
        descriptive_note=note,
    )
