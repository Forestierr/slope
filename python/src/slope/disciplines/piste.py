"""Moteur de diagnostic et de coaching pour le ski de piste (`docs/model.md` § 7–8).

Architecture :
- Contexte d'abord : niveau 1–4 auto-ajusté, pente, vitesse, baseline personnelle.
- Diagnostic par règles sigmoïdes avec persistance (`mean(s > 0.5)`), pondération par
  niveau, facilité à corriger et facteur de qualité `Q` (silence si `Q` trop bas).
- Priorisation stricte : **un seul focus + un point fort** par run, formulé avec
  les chiffres du run, un repère externe et un exercice concret (*drill*).
- Niveau 1 (Débutant) : jamais de feedback sur l'angle de carre (priorité équilibre
  avant/arrière, régularité et transition).
"""

from __future__ import annotations

import json
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Any, Sequence

import numpy as np

from slope.disciplines import DataQuality
from slope.metrics import SessionSummary, TurnMetrics
from slope.metrics.dual import DualTurnMetrics


def _sigmoid(x: float | np.ndarray) -> float | np.ndarray:
    return 1.0 / (1.0 + np.exp(-np.clip(x, -30.0, 30.0)))


@dataclass(frozen=True)
class SkierBaseline:
    """Baseline personnelle du skieur pour suivre sa progression multi-jours (persistance JSON)."""

    skid_ratio_clean: float = 1.0           # Ratio de dérapage de référence en virage propre
    fore_aft_pitch_mean_deg: float = 0.0    # Tangage tibia moyen de référence (relatif statique)
    fore_aft_pitch_std_deg: float = 3.0     # Écart-type naturel du tangage tibia
    load_jerk_baseline_gs: float = 2.5      # Jerk de mise en charge de référence (g/s)
    mean_edge_deg: float = 30.0             # Angle de carre moyen historique
    mean_carving_index: float = 0.70        # Indice de carving historique
    runs_count: int = 0                     # Nombre de runs intégrés à la baseline
    history: tuple[dict[str, float | str], ...] = ()  # Tendances multi-jours

    def to_dict(self) -> dict[str, Any]:
        d = asdict(self)
        d["history"] = list(self.history)
        return d

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> SkierBaseline:
        hist_raw = data.get("history", [])
        hist = tuple(dict(item) for item in hist_raw) if isinstance(hist_raw, list) else ()
        return cls(
            skid_ratio_clean=float(data.get("skid_ratio_clean", 1.0)),
            fore_aft_pitch_mean_deg=float(data.get("fore_aft_pitch_mean_deg", 0.0)),
            fore_aft_pitch_std_deg=float(data.get("fore_aft_pitch_std_deg", 3.0)),
            load_jerk_baseline_gs=float(data.get("load_jerk_baseline_gs", 2.5)),
            mean_edge_deg=float(data.get("mean_edge_deg", 30.0)),
            mean_carving_index=float(data.get("mean_carving_index", 0.70)),
            runs_count=int(data.get("runs_count", 0)),
            history=hist,
        )

    def save_json(self, path: str | Path) -> Path:
        p = Path(path)
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(json.dumps(self.to_dict(), indent=2, ensure_ascii=False), encoding="utf-8")
        return p

    @classmethod
    def load_json(cls, path: str | Path) -> SkierBaseline:
        p = Path(path)
        if not p.exists():
            return cls()
        return cls.from_dict(json.loads(p.read_text(encoding="utf-8")))


def update_skier_baseline(
    baseline: SkierBaseline,
    summary: SessionSummary,
    *,
    session_label: str = "",
    ema_alpha: float = 0.25,
    max_history: int = 60,
) -> SkierBaseline:
    """Met à jour la baseline personnelle par moyenne exponentielle et enregistre le point d'historique."""
    turns = summary.turns
    if len(turns) < 4:
        return baseline

    a = 1.0 if baseline.runs_count == 0 else float(np.clip(ema_alpha, 0.05, 0.8))

    # Virages propres (top 50% carving) pour la référence de skid_ratio
    clean_skids = [
        t.skid_ratio for t in turns if t.skid_ratio is not None and t.carving_index >= 0.65
    ]
    new_skid = (
        (1.0 - a) * baseline.skid_ratio_clean + a * float(np.median(clean_skids))
        if clean_skids
        else baseline.skid_ratio_clean
    )

    pitches = [t.fore_aft_pitch_deg for t in turns if t.fore_aft_pitch_deg is not None]
    if pitches:
        p_mean = float(np.mean(pitches))
        p_std = max(1.0, float(np.std(pitches)))
        new_p_mean = (1.0 - a) * baseline.fore_aft_pitch_mean_deg + a * p_mean
        new_p_std = (1.0 - a) * baseline.fore_aft_pitch_std_deg + a * p_std
    else:
        new_p_mean = baseline.fore_aft_pitch_mean_deg
        new_p_std = baseline.fore_aft_pitch_std_deg

    jerks = [t.load_jerk_rms_gs for t in turns if t.load_jerk_rms_gs > 0.0]
    new_jerk = (
        (1.0 - a) * baseline.load_jerk_baseline_gs + a * float(np.median(jerks))
        if jerks
        else baseline.load_jerk_baseline_gs
    )

    new_edge = (1.0 - a) * baseline.mean_edge_deg + a * summary.mean_max_edge_deg
    new_carve = (1.0 - a) * baseline.mean_carving_index + a * summary.mean_carving_index

    entry: dict[str, float | str] = {
        "label": session_label or f"run_{baseline.runs_count + 1}",
        "slope_score": round(summary.slope_score, 1),
        "mean_edge_deg": round(summary.mean_max_edge_deg, 1),
        "mean_carving_index": round(summary.mean_carving_index, 3),
        "symmetry_score": round(summary.symmetry_score, 3),
        "rhythm_score": round(summary.rhythm_score, 3),
    }
    hist = (*baseline.history, entry)[-max_history:]

    return SkierBaseline(
        skid_ratio_clean=float(new_skid),
        fore_aft_pitch_mean_deg=float(new_p_mean),
        fore_aft_pitch_std_deg=float(new_p_std),
        load_jerk_baseline_gs=float(new_jerk),
        mean_edge_deg=float(new_edge),
        mean_carving_index=float(new_carve),
        runs_count=baseline.runs_count + 1,
        history=hist,
    )


@dataclass(frozen=True)
class PisteTurnFeatures:
    """Vue unifiée des features piste d'un virage (mono + bi-capteurs optionnel)."""

    turn: TurnMetrics
    d_theta_apex_deg: float | None = None   # |theta_ext - theta_int| à l'apex (2 capteurs)


@dataclass(frozen=True)
class DiagnosticScore:
    """Score détaillé d'une règle de diagnostic."""

    rule_id: str
    priority: float
    median_severity: float
    persistence: float
    affected_turns: int
    total_turns: int
    rule_quality: float


@dataclass(frozen=True)
class FocusFeedback:
    """Focus unique prioritaire issu du moteur de diagnostic."""

    rule_id: str
    priority: float
    title: str
    message: str        # Formulation chiffrée avec repère externe
    drill: str          # Exercice concret recommandé
    affected_turns: int
    total_turns: int


@dataclass(frozen=True)
class StrengthFeedback:
    """Point fort unique mis en avant sur le run."""

    category: str
    title: str
    message: str


@dataclass(frozen=True)
class PisteDiagnostic:
    """Résultat complet du diagnostic d'un run de ski de piste."""

    declared_level: int
    estimated_level: int
    quality: DataQuality
    focus: FocusFeedback | None
    strength: StrengthFeedback | None
    rule_scores: list[DiagnosticScore]
    suppressed_reason: str | None = None


def build_piste_turn_features(
    turns: Sequence[TurnMetrics],
    dual_turns: Sequence[DualTurnMetrics] = (),
) -> list[PisteTurnFeatures]:
    """Fusionne les virages mono-capteur avec l'écart d'angle bi-pieds `d_theta_apex_deg`."""
    dual_by_idx = {dt.turn_index: dt for dt in dual_turns}
    out: list[PisteTurnFeatures] = []
    for t in turns:
        dt = dual_by_idx.get(t.turn_index)
        d_theta = abs(dt.outside_edge_max_deg - dt.inside_edge_max_deg) if dt is not None else None
        out.append(PisteTurnFeatures(turn=t, d_theta_apex_deg=d_theta))
    return out


def estimate_skier_level(
    turns: Sequence[TurnMetrics],
    declared_level: int = 2,
) -> int:
    """Ajuste automatiquement le niveau (1..4) à partir de θ_max, skid_ratio et vitesse/pente."""
    clamped = int(np.clip(declared_level, 1, 4))
    if len(turns) < 4:
        return clamped

    med_edge = float(np.median([t.max_edge_angle_deg for t in turns]))
    skid_vals = [t.skid_ratio for t in turns if t.skid_ratio is not None]
    med_skid = float(np.median(skid_vals)) if skid_vals else None
    med_carve = float(np.median([t.carving_index for t in turns]))

    # Estimation du niveau observé sur le run
    if med_edge < 22.0 or (med_skid is not None and med_skid > 2.2) or med_carve < 0.35:
        obs_level = 1
    elif med_edge < 36.0 or (med_skid is not None and med_skid > 1.55) or med_carve < 0.58:
        obs_level = 2
    elif med_edge < 50.0 or (med_skid is not None and med_skid > 1.25) or med_carve < 0.78:
        obs_level = 3
    else:
        obs_level = 4

    # Ajustement progressif d'au plus ±1 cran par rapport au niveau déclaré
    if obs_level > clamped:
        return min(4, clamped + 1)
    if obs_level < clamped:
        return max(1, clamped - 1)
    return clamped


def compute_piste_quality(
    n_turns: int,
    *,
    gps_quality: float = 1.0,
    slope_source: str = "dem",          # "dem" | "gps_regression" | "fallback"
    sync_confidence: float | None = None,
) -> DataQuality:
    """Calcule les facteurs de qualité conditionnant la fiabilité du diagnostic."""
    slope_q = {"dem": 1.0, "gps_regression": 0.75, "fallback": 0.35}.get(slope_source, 0.5)
    # < 6 virages : la qualité tombe rapidement vers 0 (docs/model.md § 8.1)
    if n_turns < 4:
        turn_q = 0.0
    elif n_turns < 6:
        turn_q = 0.45
    else:
        turn_q = 1.0

    sync_q = 1.0 if sync_confidence is None else float(np.clip(sync_confidence, 0.0, 1.0))
    return DataQuality(
        gps_quality=float(np.clip(gps_quality, 0.0, 1.0)),
        slope_quality=slope_q,
        sync_quality=sync_q,
        turn_count_quality=turn_q,
    )


# Poids par niveau (1..4) et facilité à corriger (docs/model.md § 8.3-8.4)
# Note : au niveau 1, aucun poids sur les défauts d'angle de carre / ski intérieur.
_RULE_LEVEL_WEIGHTS: dict[str, dict[int, float]] = {
    "derapage":          {1: 0.0, 2: 0.6, 3: 1.0, 4: 1.0},
    "engagement_tardif": {1: 0.0, 2: 0.6, 3: 1.0, 4: 1.0},
    "ski_int_plat":      {1: 0.0, 2: 0.4, 3: 0.8, 4: 1.0},
    "transition_lente":  {1: 0.7, 2: 0.6, 3: 0.8, 4: 1.0},
    "position_reculee":  {1: 1.0, 2: 0.9, 3: 0.8, 4: 0.7},
    "charge_saccadee":   {1: 0.5, 2: 0.7, 3: 0.8, 4: 0.9},
    "asymetrie":         {1: 0.6, 2: 0.7, 3: 0.8, 4: 0.9},
}

_RULE_CORRECTABILITY: dict[str, float] = {
    "derapage":          0.85,
    "engagement_tardif": 0.90,
    "ski_int_plat":      0.80,
    "transition_lente":  0.95,
    "position_reculee":  1.00,
    "charge_saccadee":   0.75,
    "asymetrie":         0.85,
}


def _format_focus_feedback(
    score: DiagnosticScore,
    turns: Sequence[PisteTurnFeatures],
    summary: SessionSummary,
) -> FocusFeedback:
    """Formule un conseil chiffré avec repère externe et exercice concret."""
    n = score.total_turns
    k = score.affected_turns

    if score.rule_id == "engagement_tardif":
        return FocusFeedback(
            rule_id=score.rule_id,
            priority=score.priority,
            title="Engagement de carre tardif",
            message=(
                f"Sur {n} virages, {k} engagent la carre après la ligne de pente. "
                f"Essaie de commencer à basculer plus tôt, dès que les spatules pointent vers le bas."
            ),
            drill="Virages en C sur pente bleue en cherchant la prise de carre avant la ligne de pente.",
            affected_turns=k,
            total_turns=n,
        )

    if score.rule_id == "derapage":
        return FocusFeedback(
            rule_id=score.rule_id,
            priority=score.priority,
            title="Conduite dérapée",
            message=(
                f"Sur {n} virages, {k} montrent un dérapage marqué (carving moyen {summary.mean_carving_index:.0%}). "
                f"Cherche à dessiner deux rails fins dans la neige sans laisser chasser les talons."
            ),
            drill="Virages longs sur pente douce en écoutant la glisse : zéro bruit de raclement.",
            affected_turns=k,
            total_turns=n,
        )

    if score.rule_id == "ski_int_plat":
        d_vals = [tf.d_theta_apex_deg for tf in turns if tf.d_theta_apex_deg is not None]
        med_d = float(np.median(d_vals)) if d_vals else 15.0
        return FocusFeedback(
            rule_id=score.rule_id,
            priority=score.priority,
            title="Ski intérieur laissé à plat",
            message=(
                f"Sur {n} virages, {k} présentent un écart médian de {med_d:.0f}° entre ski extérieur et intérieur. "
                f"Laisse le genou et le pied intérieurs rentrer vers l'intérieur du virage pour tracer deux rails parallèles."
            ),
            drill="Traversées et virages moyens en cherchant à sentir le petit orteil du pied intérieur mordre la neige.",
            affected_turns=k,
            total_turns=n,
        )

    if score.rule_id == "transition_lente":
        med_flat = float(np.median([tf.turn.t_flat_s for tf in turns[1:]])) if len(turns) > 1 else 0.3
        return FocusFeedback(
            rule_id=score.rule_id,
            priority=score.priority,
            title="Transition lente entre virages",
            message=(
                f"Sur {n} transitions, {k} marquent un plateau à plat (médiane {med_flat:.2f} s). "
                f"Enchaîne d'une courbe à l'autre sans pause skis à plat."
            ),
            drill="Enchaînement continu de virages rythmés sur piste bleue en comptant « 1-2, 1-2 » sans temps mort.",
            affected_turns=k,
            total_turns=n,
        )

    if score.rule_id == "position_reculee":
        return FocusFeedback(
            rule_id=score.rule_id,
            priority=score.priority,
            title="Position légèrement reculée",
            message=(
                f"Sur {n} virages, {k} montrent un appui en arrière à l'apex. "
                f"Garde un contact constant des tibias contre la languette de la chaussure du début à la fin du C."
            ),
            drill="Virages sur pente douce mains devant soi, en vérifiant le contact tibia-languette à chaque déclenchement.",
            affected_turns=k,
            total_turns=n,
        )

    if score.rule_id == "charge_saccadee":
        return FocusFeedback(
            rule_id=score.rule_id,
            priority=score.priority,
            title="Mise en pression saccadée",
            message=(
                f"Sur {n} virages, {k} présentent une montée de charge brusque. "
                f"Construis la pression progressivement jusqu'au bas du C, comme sur un ressort."
            ),
            drill="Grands virages arrondis en cherchant une pression fluide qui augmente doucement jusqu'à l'apex.",
            affected_turns=k,
            total_turns=n,
        )

    # asymetrie
    left_m = [tf.turn.max_edge_angle_deg for tf in turns if tf.turn.direction == "left"]
    right_m = [tf.turn.max_edge_angle_deg for tf in turns if tf.turn.direction == "right"]
    weak = "gauche" if (left_m and right_m and np.mean(left_m) < np.mean(right_m)) else "droite"
    return FocusFeedback(
        rule_id="asymetrie",
        priority=score.priority,
        title=f"Asymétrie Gauche / Droite (côté {weak})",
        message=(
            f"Ta symétrie G/D est à {summary.symmetry_score:.0%}, avec un engagement plus faible côté {weak}. "
            f"Cherche à dessiner exactement la même forme de C des deux côtés."
        ),
        drill=f"Sur la prochaine descente, concentre-toi uniquement sur la finition de tes virages à {weak}.",
        affected_turns=k,
        total_turns=n,
    )


def _select_strength(summary: SessionSummary, level: int) -> StrengthFeedback | None:
    """Sélectionne un point fort unique, adapté au niveau (pas d'angle en niveau 1)."""
    candidates: list[tuple[float, StrengthFeedback]] = []
    if summary.symmetry_score >= 0.88:
        candidates.append(
            (
                summary.symmetry_score,
                StrengthFeedback(
                    category="symmetry",
                    title="Bonne symétrie Gauche / Droite",
                    message=f"Tes courbes sont bien équilibrées entre gauche et droite (symétrie {summary.symmetry_score:.0%}).",
                ),
            )
        )
    if summary.rhythm_score >= 0.82:
        candidates.append(
            (
                summary.rhythm_score,
                StrengthFeedback(
                    category="rhythm",
                    title="Rythme très régulier",
                    message=f"Enchaînement fluide et régulier sur tes {len(summary.turns)} virages (rythme {summary.rhythm_score:.0%}).",
                ),
            )
        )
    if level >= 2 and summary.mean_carving_index >= 0.78:
        candidates.append(
            (
                summary.mean_carving_index + 0.05,
                StrengthFeedback(
                    category="carving",
                    title="Conduite coupée propre",
                    message=(
                        f"Tes skis tiennent bien le rail (carving {summary.mean_carving_index:.0%}, "
                        f"angle moyen {summary.mean_max_edge_deg:.1f}°)."
                    ),
                ),
            )
        )
    if not candidates:
        return None
    candidates.sort(key=lambda item: item[0], reverse=True)
    return candidates[0][1]


def diagnose_piste_run(
    summary: SessionSummary,
    *,
    dual_turns: Sequence[DualTurnMetrics] = (),
    declared_level: int = 2,
    quality: DataQuality | None = None,
    baseline: SkierBaseline | None = None,
    min_activation_priority: float = 0.12,
    min_quality_to_speak: float = 0.35,
) -> PisteDiagnostic:
    """Exécute le moteur de diagnostic piste et retourne au plus 1 focus + 1 point fort."""
    base = baseline or SkierBaseline()
    turns_feat = build_piste_turn_features(summary.turns, dual_turns)
    n_turns = len(turns_feat)
    est_level = estimate_skier_level(summary.turns, declared_level=declared_level)

    q = quality if quality is not None else compute_piste_quality(n_turns)
    if q.overall < min_quality_to_speak or n_turns < 4:
        return PisteDiagnostic(
            declared_level=declared_level,
            estimated_level=est_level,
            quality=q,
            focus=None,
            strength=None,
            rule_scores=[],
            suppressed_reason=(
                f"Qualité de données insuffisante (Q={q.overall:.2f}, {n_turns} virages) : "
                "aucun diagnostic émis pour éviter un faux conseil."
            ),
        )

    scores: list[DiagnosticScore] = []

    def _eval_turn_rule(
        rule_id: str,
        severities: list[float],
        rule_quality: float,
    ) -> None:
        if not severities or rule_quality <= 0.0:
            return
        w_lvl = _RULE_LEVEL_WEIGHTS[rule_id][est_level]
        if w_lvl <= 0.0:
            return
        arr = np.asarray(severities, dtype=np.float64)
        med_s = float(np.median(arr))
        pers = float(np.mean(arr > 0.5))
        affected = int(np.sum(arr > 0.5))
        prio = med_s * pers * w_lvl * _RULE_CORRECTABILITY[rule_id] * rule_quality
        scores.append(
            DiagnosticScore(
                rule_id=rule_id,
                priority=float(prio),
                median_severity=med_s,
                persistence=pers,
                affected_turns=affected,
                total_turns=len(severities),
                rule_quality=rule_quality,
            )
        )

    # 1. Dérapage : skid_ratio > 1.3 * baseline (ou fallback 1 - carving_index)
    skid_sevs: list[float] = []
    for tf in turns_feat:
        if tf.turn.skid_ratio is not None:
            thresh = 1.3 * base.skid_ratio_clean
            skid_sevs.append(float(_sigmoid(4.0 * (tf.turn.skid_ratio - thresh))))
        else:
            # Fallback vibratoire : carving_index < 0.55 => sévérité > 0.5
            skid_sevs.append(float(_sigmoid(8.0 * ((1.0 - tf.turn.carving_index) - 0.45))))
    _eval_turn_rule("derapage", skid_sevs, q.overall)

    # 2. Engagement tardif : t_engage_rel > 0.05 (pondéré par la qualité GPS/cap)
    eng_sevs = [
        float(_sigmoid(10.0 * (tf.turn.t_engage_rel - 0.05)))
        for tf in turns_feat
        if tf.turn.t_engage_rel is not None
    ]
    _eval_turn_rule("engagement_tardif", eng_sevs, q.overall * q.gps_quality)

    # 3. Ski intérieur à plat (2 capteurs) : d_theta_apex_deg > 15°
    int_sevs = [
        float(_sigmoid(0.3 * (tf.d_theta_apex_deg - 15.0)))
        for tf in turns_feat
        if tf.d_theta_apex_deg is not None
    ]
    _eval_turn_rule("ski_int_plat", int_sevs, q.dual_overall)

    # 4. Transition lente : t_flat_s > 0.30 s (à partir du 2e virage)
    flat_sevs = [
        float(_sigmoid(10.0 * (tf.turn.t_flat_s - 0.30)))
        for tf in turns_feat[1:]
    ]
    _eval_turn_rule("transition_lente", flat_sevs, q.overall)

    # 5. Position reculée : fore_aft_pitch_deg > 1.5 sigma sous la baseline
    back_sevs: list[float] = []
    std_p = max(base.fore_aft_pitch_std_deg, 1.0)
    for tf in turns_feat:
        if tf.turn.fore_aft_pitch_deg is not None:
            z_drop = (base.fore_aft_pitch_mean_deg - tf.turn.fore_aft_pitch_deg) / std_p
            back_sevs.append(float(_sigmoid(2.5 * (z_drop - 1.5))))
    _eval_turn_rule("position_reculee", back_sevs, q.overall)

    # 6. Charge saccadée : jerk RMS > 1.5x baseline
    jerk_sevs = [
        float(_sigmoid(2.5 * ((tf.turn.load_jerk_rms_gs / max(base.load_jerk_baseline_gs, 0.5)) - 1.5)))
        for tf in turns_feat
        if tf.turn.load_jerk_rms_gs > 0.0
    ]
    _eval_turn_rule("charge_saccadee", jerk_sevs, q.overall)

    # 7. Asymétrie G/D : S_G/D < 0.85
    if summary.symmetry_score < 0.99:
        asym_sev = float(_sigmoid(18.0 * (0.85 - summary.symmetry_score)))
        w_lvl = _RULE_LEVEL_WEIGHTS["asymetrie"][est_level]
        pers = 1.0 if asym_sev > 0.5 else 0.0
        prio = asym_sev * pers * w_lvl * _RULE_CORRECTABILITY["asymetrie"] * q.overall
        scores.append(
            DiagnosticScore(
                rule_id="asymetrie",
                priority=float(prio),
                median_severity=asym_sev,
                persistence=pers,
                affected_turns=n_turns if pers > 0 else 0,
                total_turns=n_turns,
                rule_quality=q.overall,
            )
        )

    scores.sort(key=lambda s: s.priority, reverse=True)
    focus: FocusFeedback | None = None
    if scores and scores[0].priority >= min_activation_priority:
        focus = _format_focus_feedback(scores[0], turns_feat, summary)

    strength = _select_strength(summary, est_level)
    return PisteDiagnostic(
        declared_level=declared_level,
        estimated_level=est_level,
        quality=q,
        focus=focus,
        strength=strength,
        rule_scores=scores,
    )


def should_emit_live_audio_cue(
    recent_severities: Sequence[float],
    seconds_since_last_cue: float,
    quality_overall: float,
    *,
    min_interval_s: float = 30.0,
    min_consecutive_turns: int = 4,
    min_quality: float = 0.65,
) -> bool:
    """Gate temps réel audio (`docs/model.md` § 8.5) : max 1 message / 30 s si défaut >= 4 virages."""
    if seconds_since_last_cue < min_interval_s or quality_overall < min_quality:
        return False
    if len(recent_severities) < min_consecutive_turns:
        return False
    tail = recent_severities[-min_consecutive_turns:]
    return all(s > 0.5 for s in tail)
