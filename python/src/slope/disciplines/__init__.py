"""Architecture d'analyse séparée par discipline (`docs/model.md` § 9).

Chaque discipline dispose de son propre module dédié (`piste`, `freeride`, `freestyle`,
`rando`, `nordic`) afin de ne jamais mélanger des métriques ou règles incompatibles
(ex. `I_carve` non pertinent en poudre, calibrage `R_{B<-S}` invalide en montée rando).
"""

from __future__ import annotations

from dataclasses import dataclass
from enum import StrEnum

import numpy as np
from numpy.typing import NDArray


class Discipline(StrEnum):
    """Disciplines supportées par le pipeline Slope."""

    PISTE = "piste"
    FREERIDE = "freeride"
    FREESTYLE = "freestyle"
    RANDO = "rando"
    FOND_CLASSIQUE = "fond_classique"
    FOND_SKATING = "fond_skating"


@dataclass(frozen=True)
class DataQuality:
    """Facteurs de qualité des données dans [0, 1] conditionnant l'émission des conseils.

    Voir `docs/model.md` § 8.1 : si la qualité chute (GPS dégradé, < 6 virages,
    synchro L/R > 10 ms, pente mal connue), mieux vaut ne rien dire que dire faux.
    """

    gps_quality: float = 1.0          # [0, 1] Qualité réception / Doppler GPS
    slope_quality: float = 1.0        # [0, 1] MNT ~1.0, régression GPS ~0.65, inconnue ~0.2
    sync_quality: float = 1.0         # [0, 1] Synchro L/R (< 10 ms => 1.0, dégradée => 0.0)
    turn_count_quality: float = 1.0   # [0, 1] < 6 virages => chute rapide vers 0

    @property
    def overall(self) -> float:
        """Score global de qualité combiné dans [0, 1]."""
        return float(
            np.clip(
                self.gps_quality * self.slope_quality * self.turn_count_quality,
                0.0,
                1.0,
            )
        )

    @property
    def dual_overall(self) -> float:
        """Qualité combinée incluant la synchronisation bi-capteurs."""
        return float(np.clip(self.overall * self.sync_quality, 0.0, 1.0))


def suggest_discipline(
    t_s: NDArray[np.float64],
    altitude_m: NDArray[np.float64],
    gyro_b_rads: NDArray[np.float64],
    *,
    is_on_osm_piste: bool | None = None,
    jump_count: int = 0,
    turn_count: int = 0,
) -> tuple[Discipline, float, str]:
    """Suggère automatiquement la discipline à partir des signatures cinématiques et OSM.

    Heuristiques (`docs/model.md` § 9) :
      1. Périodicité régulière 1–2 Hz sans perte nette d'altitude => Ski de fond.
      2. Longue montée continue (Δz > +80 m) suivie d'une descente => Rando.
      3. Descente hors tracés OSM => Freeride.
      4. Forte densité de sauts => Freestyle.
      5. Par défaut en descente => Piste.

    Returns:
        Tuple `(discipline, confidence_0_1, rationale)`.
    """
    n = len(t_s)
    if n < 20 or len(altitude_m) < 2:
        return Discipline.PISTE, 0.3, "Données trop courtes pour suggérer un mode."

    dt = float(np.median(np.diff(t_s)))
    fs = 1.0 / max(dt, 1e-4)

    # 1. Analyse altimétrique (montée / descente)
    dz_total = float(altitude_m[-1] - altitude_m[0])
    alt_max = float(np.max(altitude_m))
    alt_min = float(np.min(altitude_m))
    gain_m = alt_max - float(altitude_m[0])
    loss_m = alt_max - float(altitude_m[-1])

    # Longue montée suivie d'une descente (ou longue montée pure > 120 m)
    if (gain_m >= 80.0 and loss_m >= 60.0) or (dz_total >= 120.0):
        return (
            Discipline.RANDO,
            0.85,
            f"Montée significative (+{gain_m:.0f} m) détectée avant descente.",
        )

    # 2. Périodicité 1–2 Hz sans perte nette d'altitude => Ski de fond
    if abs(dz_total) < 40.0 and (alt_max - alt_min) < 50.0 and n >= 64:
        # Utiliser l'axe gyroscopique d'oscillation principale (évite le doublement de fréquence de |sin|)
        axis_stds = np.std(gyro_b_rads, axis=0)
        dom_axis = int(np.argmax(axis_stds))
        sig_raw = gyro_b_rads[:, dom_axis]
        sig = sig_raw - float(np.mean(sig_raw))
        spec = np.abs(np.fft.rfft(sig)) ** 2
        freqs = np.fft.rfftfreq(len(sig), d=dt)
        band = (freqs >= 0.8) & (freqs <= 2.2)
        total_e = float(np.sum(spec[freqs >= 0.2]))
        band_e = float(np.sum(spec[band])) if np.any(band) else 0.0
        if total_e > 1e-6 and (band_e / total_e) > 0.35 and float(axis_stds[dom_axis]) > 0.25:
            return (
                Discipline.FOND_CLASSIQUE,
                0.75,
                "Mouvement périodique 1–2 Hz sans perte d'altitude (ski de fond).",
            )

    # 3. Position hors tracé OSM en descente => Freeride
    if is_on_osm_piste is False and dz_total < -30.0:
        return (
            Discipline.FREERIDE,
            0.85,
            "Descente détectée hors tracés balisés OpenStreetMap.",
        )

    # 4. Forte proportion de sauts => Freestyle
    if jump_count >= 3 and jump_count >= max(2, turn_count // 3):
        return (
            Discipline.FREESTYLE,
            0.80,
            f"{jump_count} sauts détectés sur le run.",
        )

    return Discipline.PISTE, 0.70, "Descente alpine sur piste."
