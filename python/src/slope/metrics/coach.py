"""Moteur de conseils sportifs personnalisés (Coach Slope) et résumé Strava."""

from __future__ import annotations

from dataclasses import dataclass
from typing import Sequence

import numpy as np

from slope.metrics import SessionSummary
from slope.metrics.falls import FallEvent
from slope.metrics.jumps import JumpEvent


@dataclass(frozen=True)
class CoachTip:
    """Conseil technique chiffré et actionnable issu de la biomécanique de la session."""

    category: str       # "symmetry" | "carving" | "transition" | "jumps" | "falls" | "positive"
    severity: str       # "high" | "medium" | "positive"
    title: str
    detail: str
    metric_badge: str


def generate_coach_tips(
    summary: SessionSummary,
    jumps: Sequence[JumpEvent] = (),
    falls: Sequence[FallEvent] = (),
    mean_slope_deg: float | None = None,
) -> list[CoachTip]:
    """Génère 2 à 4 conseils techniques prioritaires basés sur les écarts mesurés."""
    tips: list[CoachTip] = []
    turns = summary.turns

    # 1. Analyse d'asymétrie Gauche / Droite
    left_edges = [t.max_edge_angle_deg for t in turns if t.direction == "left"]
    right_edges = [t.max_edge_angle_deg for t in turns if t.direction == "right"]
    if left_edges and right_edges:
        ml = float(np.mean(left_edges))
        mr = float(np.mean(right_edges))
        diff = abs(ml - mr)
        if diff >= 5.0:
            weak_side = "gauche" if ml < mr else "droite"
            tips.append(
                CoachTip(
                    category="symmetry",
                    severity="high" if diff >= 9.0 else "medium",
                    title=f"Engagement plus faible à {weak_side}",
                    detail=(
                        f"Ton angle de carre moyen est {diff:.1f}° plus bas en virage à {weak_side} "
                        f"({min(ml, mr):.1f}° vs {max(ml, mr):.1f}°). Sur ta prochaine descente, "
                        f"cherche à rentrer plus tôt le genou intérieur côté {weak_side}."
                    ),
                    metric_badge=f"Δ {diff:.1f}° G/D",
                )
            )
        elif summary.symmetry_score >= 0.92:
            tips.append(
                CoachTip(
                    category="positive",
                    severity="positive",
                    title="Excellente symétrie Gauche / Droite",
                    detail=(
                        f"Tes appuis sont très équilibrés ({ml:.1f}° à gauche vs {mr:.1f}° à droite, "
                        f"symétrie {summary.symmetry_score:.0%})."
                    ),
                    metric_badge=f"Sym. {summary.symmetry_score:.0%}",
                )
            )

    # 2. Pureté du Carving vs Dérapage
    carve_pct = summary.mean_carving_index * 100.0
    slope_ctx = f" sur cette pente moyenne de {mean_slope_deg:.0f}°" if mean_slope_deg else ""
    if turns and carve_pct < 55.0:
        tips.append(
            CoachTip(
                category="carving",
                severity="high",
                title="Trop de dérapage en conduite de virage",
                detail=(
                    f"Indice de carving moyen à {carve_pct:.0f}%{slope_ctx} : les vibrations latérales "
                    f"(50–190 Hz) montrent que les talons chassent en milieu de courbe. "
                    f"Essaie de garder le buste face à la pente et de laisser le ski boucler sur le rail."
                ),
                metric_badge=f"Carving {carve_pct:.0f}%",
            )
        )
    elif turns and carve_pct >= 80.0:
        tips.append(
            CoachTip(
                category="positive",
                severity="positive",
                title="Conduite coupée très propre",
                detail=(
                    f"Indice de carving à {carve_pct:.0f}% avec {summary.mean_max_edge_deg:.1f}° "
                    f"de prise de carre moyenne : tes skis tiennent parfaitement le rail sans brouter."
                ),
                metric_badge=f"Carving {carve_pct:.0f}%",
            )
        )

    # 3. Vitesse de transition (prise de carre en initiation)
    if turns:
        mean_rate = float(np.mean([t.peak_edge_rate_degs for t in turns]))
        if mean_rate < 160.0:
            tips.append(
                CoachTip(
                    category="transition",
                    severity="medium",
                    title="Transition de carre un peu lente",
                    detail=(
                        f"Vitesse moyenne de basculement mesurée à {mean_rate:.0f}°/s. "
                        f"Anticipe le changement de carre par les chevilles avant de passer la ligne de pente."
                    ),
                    metric_badge=f"{mean_rate:.0f}°/s",
                )
            )

    # 4. Analyse des sauts & réceptions
    if jumps:
        best_jump = max(jumps, key=lambda j: j.airtime_s)
        hard_landings = [j for j in jumps if j.landing_impact_g >= 5.0]
        if hard_landings:
            worst = max(hard_landings, key=lambda j: j.landing_impact_g)
            tips.append(
                CoachTip(
                    category="jumps",
                    severity="medium",
                    title=f"Réception lourde sur {worst.trick_label}",
                    detail=(
                        f"Pic de réception mesuré à {worst.landing_impact_g:.1f} g "
                        f"(airtime {worst.airtime_s:.2f} s). Pense à amortir davantage en flexion "
                        f"chevilles/genoux dès le contact neige."
                    ),
                    metric_badge=f"{worst.landing_impact_g:.1f} g",
                )
            )
        else:
            tips.append(
                CoachTip(
                    category="jumps",
                    severity="positive",
                    title=f"{len(jumps)} saut(s) posé(s) proprement",
                    detail=(
                        f"Meilleur saut : {best_jump.trick_label} — airtime {best_jump.airtime_s:.2f} s "
                        f"(hauteur ~{best_jump.est_height_m:.2f} m, longueur ~{best_jump.est_length_m:.1f} m)."
                    ),
                    metric_badge=best_jump.trick_label,
                )
            )

    # 5. Chutes détectées
    if falls:
        f0 = falls[0]
        tips.append(
            CoachTip(
                category="falls",
                severity="high",
                title=f"{len(falls)} chute(s) détectée(s)",
                detail=(
                    f"Impact max {f0.impact_g:.1f} g à t={f0.t_impact_s:.1f} s ({f0.cause_hint}). "
                    f"Vérifie l'accroche des carres sur ce passage."
                ),
                metric_badge=f"{f0.impact_g:.1f} g",
            )
        )

    return tips[:4]


def format_strava_summary(
    title: str,
    summary: SessionSummary,
    jumps: Sequence[JumpEvent] = (),
    falls: Sequence[FallEvent] = (),
    drop_m: float | None = None,
    dist_km: float | None = None,
) -> str:
    """Formate un résumé prêt à coller ou pousser via API dans une description Strava."""
    lines = [f"⛷️ Analyse Slope — {title}"]
    lines.append(
        f"• Score Slope : {summary.slope_score:.1f} / 100 · "
        f"Carre max moy. : {summary.mean_max_edge_deg:.1f}° · "
        f"Carving : {summary.mean_carving_index:.0%} · "
        f"Symétrie G/D : {summary.symmetry_score:.0%}"
    )
    extra: list[str] = [f"{len(summary.turns)} virages"]
    if dist_km is not None:
        extra.append(f"{dist_km:.1f} km")
    if drop_m is not None:
        extra.append(f"D- {drop_m:.0f} m")
    if jumps:
        best = max(jumps, key=lambda j: j.airtime_s)
        extra.append(f"{len(jumps)} saut(s) (max {best.airtime_s:.2f}s · {best.trick_label})")
    if falls:
        extra.append(f"{len(falls)} chute(s)")
    lines.append("• " + " · ".join(extra))
    return "\n".join(lines)
