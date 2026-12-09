"""Analyse spécifique Ski de fond — Classique et Skating (`docs/model.md` § 9.4–9.5).

Rappels physiques :
- Classique : talon libre sur la boot ; détection de la poussée par ZUPT
  (`||omega||` et variance d'accélération faibles) et comparaison intra-skieur uniquement.
- Skating : carre intérieure à la poussée, glisse à plat (`|theta| ≈ 0°`) ; détection
  de gear (`V1` / `V2` / `V2A`) sur fenêtres 4–6 s (modèle à entraîner sur données étiquetées).
"""

from __future__ import annotations

from dataclasses import dataclass
from enum import StrEnum

import numpy as np
from numpy.typing import NDArray

from slope import GRAVITY_MPS2


class ClassicStridePhase(StrEnum):
    """Phases d'un cycle de ski de fond classique par pied."""

    KICK_ZUPT = "kick_zupt"
    GLIDE = "glide"
    RECOVERY = "recovery"


@dataclass(frozen=True)
class ClassicSummary:
    """Synthèse d'une session de ski de fond classique (comparaison intra-skieur)."""

    cadence_cpm: float               # Cycles complets par minute
    glide_ratio_pct: float           # % du temps en phase de glisse
    kick_zupt_pct: float             # % du temps en appui immobile ZUPT
    cycle_length_m: float | None     # v * T_cycle
    slip_events_count: int           # Violations ZUPT pendant la poussée (proxy patinage)


class SkatingGear(StrEnum):
    """Allures (gears) de ski de fond skating."""

    V1 = "V1"
    V2 = "V2"
    V2A = "V2A"
    UNKNOWN = "unknown"


@dataclass(frozen=True)
class SkatingSummary:
    """Synthèse d'une session de ski de fond skating."""

    cycle_freq_hz: float
    cycle_length_m: float | None
    mean_push_edge_deg: float        # Inclinaison moyenne sur carre intérieure en poussée
    flat_glide_pct: float            # % du temps de glisse maintenu à plat (|theta| < 5°)
    estimated_gear: SkatingGear


def analyze_classic_nordic(
    t_s: NDArray[np.float64],
    accel_mps2: NDArray[np.float64],
    gyro_rads: NDArray[np.float64],
    *,
    speed_mps: NDArray[np.float64] | None = None,
) -> ClassicSummary:
    """Segmente les phases poussée (ZUPT) / glisse / retour en fond classique."""
    n = len(t_s)
    if n < 20:
        return ClassicSummary(0.0, 0.0, 0.0, None, 0)

    dt = float(np.median(np.diff(t_s)))
    omega_norm = np.linalg.norm(gyro_rads, axis=-1)
    acc_norm_g = np.linalg.norm(accel_mps2, axis=-1) / GRAVITY_MPS2

    # Fenêtre courte (~80 ms) pour variance d'accélération (critère ZUPT)
    win = max(3, int(round(0.08 / max(dt, 1e-4))))
    kernel = np.ones(win, dtype=np.float64) / win
    acc_mean = np.convolve(acc_norm_g, kernel, mode="same")
    acc_var = np.convolve((acc_norm_g - acc_mean) ** 2, kernel, mode="same")

    # ZUPT : ski quasi immobile dans la trace (poussée accrocheuse)
    is_zupt = (omega_norm < 0.35) & (acc_var < 0.03)
    # Retour (recovery) : fort mouvement angulaire de la chaussure/cheville
    is_recovery = (~is_zupt) & (omega_norm > 1.2)
    is_glide = (~is_zupt) & (~is_recovery)

    # Fréquence de cycle par FFT dans [0.4, 2.0] Hz
    sig = omega_norm - float(np.mean(omega_norm))
    spec = np.abs(np.fft.rfft(sig))
    freqs = np.fft.rfftfreq(n, d=dt)
    band = (freqs >= 0.4) & (freqs <= 2.0)
    f_cycle = float(freqs[band][int(np.argmax(spec[band]))]) if np.any(band) else 0.0
    cadence_cpm = f_cycle * 60.0

    cycle_len: float | None = None
    if speed_mps is not None and f_cycle > 0.2:
        cycle_len = float(np.mean(speed_mps) / f_cycle)

    # Proxy patinage : transitions brèves avec pic d'accélération arrière sans vrai ZUPT
    slip_mask = (~is_zupt) & (acc_var > 0.12) & (omega_norm < 0.8)
    slip_edges = np.diff(slip_mask.astype(np.int8), prepend=0)
    slip_count = int(np.sum(slip_edges == 1))

    return ClassicSummary(
        cadence_cpm=float(cadence_cpm),
        glide_ratio_pct=float(100.0 * np.mean(is_glide)),
        kick_zupt_pct=float(100.0 * np.mean(is_zupt)),
        cycle_length_m=cycle_len,
        slip_events_count=slip_count,
    )


def analyze_skating_nordic(
    t_s: NDArray[np.float64],
    edge_angle_rad: NDArray[np.float64],
    gyro_rads: NDArray[np.float64],
    *,
    speed_mps: NDArray[np.float64] | None = None,
) -> SkatingSummary:
    """Calcule la glisse à plat, la carre de poussée et la fréquence de cycle en skating."""
    n = len(t_s)
    if n < 20:
        return SkatingSummary(0.0, None, 0.0, 0.0, SkatingGear.UNKNOWN)

    dt = float(np.median(np.diff(t_s)))
    abs_edge_deg = np.abs(np.rad2deg(edge_angle_rad))

    # Poussée : carre engagée >= 12° ; Glisse : < 12° (dont glisse à plat idéale < 5°)
    push_mask = abs_edge_deg >= 12.0
    glide_mask = ~push_mask
    mean_push_edge = float(np.mean(abs_edge_deg[push_mask])) if np.any(push_mask) else 0.0
    flat_glide_pct = (
        float(100.0 * np.mean(abs_edge_deg[glide_mask] < 5.0)) if np.any(glide_mask) else 0.0
    )

    sig = abs_edge_deg - float(np.mean(abs_edge_deg))
    spec = np.abs(np.fft.rfft(sig))
    freqs = np.fft.rfftfreq(n, d=dt)
    band = (freqs >= 0.35) & (freqs <= 1.8)
    f_cycle = float(freqs[band][int(np.argmax(spec[band]))]) if np.any(band) else 0.0

    cycle_len: float | None = None
    if speed_mps is not None and f_cycle > 0.2:
        cycle_len = float(np.mean(speed_mps) / f_cycle)

    return SkatingSummary(
        cycle_freq_hz=float(f_cycle),
        cycle_length_m=cycle_len,
        mean_push_edge_deg=mean_push_edge,
        flat_glide_pct=flat_glide_pct,
        estimated_gear=SkatingGear.UNKNOWN,
    )
