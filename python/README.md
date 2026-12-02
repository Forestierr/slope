# Slope Python — Analyse, Calibration & Algorithmes Biomécaniques

Ce sous-projet regroupe l'ensemble du pipeline scientifique hors-ligne (Phases P1 & P2) permettant de :
1. **Décoder** les fichiers binaires `.slp` issus de la Flash QSPI des capteurs, capturer les flux BLE en direct (`bleak`) et importer les traces GPS/montre (`.fit`, `.gpx`).
2. **Synchroniser et calibrer** automatiquement le repère chaussure $\mathcal{R}_B$ (gravité à l'arrêt + PCA sur $\vec{\omega}$ + levée d'ambiguïté $180^\circ$).
3. **Filtrer** les signaux inertiels (filtre d'attitude 6 axes adaptatif résistant à la force centrifuge, séparation $30\text{ Hz}$ / $50\text{–}200\text{ Hz}$).
4. **Calculer la géométrie 3D exacte** de l'angle de carre $\theta_{\text{carre}}$ sur piste inclinée (voir [`../docs/model.md`](../docs/model.md)).
5. **Segmenter les virages** et évaluer les métriques (Indice de Carving, vitesse de prise de carre, symétrie G/D, Score Slope).

## Installation (Développement)

```bash
# Depuis la racine du dépôt
uv venv python/.venv
uv pip install --python python/.venv -e "python[dev]"

# Exécuter la suite de tests
python/.venv/bin/pytest python/tests
```

## Organisation du package `slope`

- `slope.io` : Lecteurs binaires `.slp` (CRC-16, `SlopeFlashBlock`), `.fit` et `.gpx`.
- `slope.calibration` : Recalage d'horloge NTP/chocs et estimation $R_{B \leftarrow S}$ par PCA.
- `slope.filters` : Mahony/Madgwick adaptatif, Butterworth passe-bas / passe-bande.
- `slope.geometry` : Normale locale à la piste $\vec{n}_{\text{piste}}$ et angle de carre 3D signé $\theta_{\text{carre}}$.
- `slope.metrics` : Machine à états (`IDLE`/`LIFT`/`SKIING`), découpage des virages et Score Slope.
