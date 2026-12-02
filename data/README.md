# Données Terrain Slope (`data/`)

Ce dossier stocke localement les enregistrements capteurs, traces GPS et métadonnées de sessions sur neige. **Son contenu est ignoré par Git** (voir `.gitignore`) afin de ne pas alourdir le dépôt avec des fichiers binaires ou vidéos volumineux.

## Organisation

- `raw/` : Fichiers bruts non modifiés extraits des capteurs (`.slp`), montres/smartphones (`.fit`, `.gpx`) et annotations vidéo (`_labels.csv`).
- `processed/` : Jeux de données alignés, calibrés et exportés par le pipeline Python (`.parquet` / `.csv` / rapports graphiques).

## Convention de nommage recommandée

```text
data/raw/YYYY-MM-DD_<station>/
├── metadata.json               # Skieur, chaussure, position clip, météo/neige
├── run01_slope_R.slp           # Dump Flash capteur droit
├── run01_slope_L.slp           # Dump Flash capteur gauche (P3+)
├── run01_gps.fit               # Trace montre / téléphone
└── run01_video_labels.csv      # Vérité terrain vidéo (optionnel)
```

Voir [`../docs/validation-protocol.md`](../docs/validation-protocol.md) pour le protocole complet de prise de mesure sur piste.
