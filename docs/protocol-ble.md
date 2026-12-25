# Protocole Bluetooth Low Energy (GATT) & Format Binaire Flash

Ce document spécifie le contrat d'interface binaire entre le firmware des capteurs (`SLOPE-L` / `SLOPE-R`), les scripts d'acquisition Python (`python/src/slope/io/`) et la future application mobile (`app/`).

> **Règle d'or :** tous les entiers multi-octets sont encodés en **Little-Endian** (natif ARM Cortex-M4F nRF52840) et toutes les structures C utilisent `__attribute__((packed))`.

---

## 1. Identification et Advertising BLE

- **Nom d'advertising** : `SLOPE-L` (chaussure gauche), `SLOPE-R` (chaussure droite), ou `SLOPE-U` (non configuré).
- **Intervalle d'advertising** :
  - Mode actif / prêt : $100\text{ ms}$
  - Mode basse consommation (attente sur piste) : $500\text{ ms}$
- **Paramètres de connexion négociés** :
  - *Connection Interval* : $15\text{ ms}$ à $30\text{ ms}$ (compatible iOS CoreBluetooth arrière-plan)
  - *PHY* : BLE 5 `2M PHY` préféré (repli automatique `1M PHY`)
  - *ATT MTU* : $247\text{ octets}$ (payload utile notification $\le 244\text{ octets}$)

---

## 2. Service GATT Slope

**Base UUID 128-bit :** `534C4F50-4500-4000-8000-00805F9B34FB` *(ASCII `"SLOPE\0"` en tête)*

| Caractéristique | UUID (court / offset) | Propriétés | Rôle |
| :--- | :--- | :--- | :--- |
| **Service Slope** | `534C0001-4500-4000-8000-00805F9B34FB` | Primary Service | Service principal du capteur |
| `Config` | `534C0002-4500-4000-8000-00805F9B34FB` | Read, Write | Côté (L/R), ODR décimé, commandes Start/Stop/Erase |
| `LiveData` | `534C0003-4500-4000-8000-00805F9B34FB` | Notify | Flux temps réel décimé ($104\text{ Hz}$) + énergie vibration |
| `Sync` | `534C0004-4500-4000-8000-00805F9B34FB` | Write Without Resp, Notify | Ping-pong d'horodatage pour alignement $< 5\text{ ms}$ |
| `FlashDump` | `534C0005-4500-4000-8000-00805F9B34FB` | Write, Notify | Lecture des sessions enregistrées en mémoire QSPI |
| `Status` | `534C0006-4500-4000-8000-00805F9B34FB` | Read, Notify | Batterie, température, pression BMP390, octets flash utilisés, état |
| `OtaControl` | `534C0007-4500-4000-8000-00805F9B34FB` | Write, Notify | Contrôle OTA firmware BLE-only (`START`, `COMMIT`, `ABORT` + `ACK_WINDOW`) |
| `OtaData` | `534C0008-4500-4000-8000-00805F9B34FB` | Write Without Resp, Write | Paquets binaires firmware (`[offset(u32), payload(<=240 o)]`) |

---

## 3. Structures binaires des trames

### 3.1 Échantillon IMU décimé (`SlopeSample` — $14\text{ octets}$)

L'IMU tourne en interne à **$416\text{ Hz}$** ($\pm 16\,g$, $\pm 2000\,^\circ/\text{s}$). Tous les $4$ échantillons ($104\text{ Hz}$, soit $9,615\text{ ms}$), le firmware produit un échantillon consolidé :

| Offset | Champ | Type | Unité / Facteur d'échelle | Description |
| :--- | :--- | :--- | :--- | :--- |
| `0` | `ax` | `int16` | $1\text{ LSB} = \frac{16\,g}{32768} \approx 0,488\text{ mg}$ | Accélération filtrée passe-bas ($30\text{ Hz}$) axe X |
| `2` | `ay` | `int16` | idem | Accélération filtrée passe-bas ($30\text{ Hz}$) axe Y |
| `4` | `az` | `int16` | idem | Accélération filtrée passe-bas ($30\text{ Hz}$) axe Z |
| `6` | `gx` | `int16` | $1\text{ LSB} = \frac{2000\,^\circ/\text{s}}{32768} \approx 0,061035\,^\circ/\text{s}$ | Vitesse angulaire filtrée axe X |
| `8` | `gy` | `int16` | idem | Vitesse angulaire filtrée axe Y |
| `10` | `gz` | `int16` | idem | Vitesse angulaire filtrée axe Z |
| `12` | `vib_rms` | `uint16` | $1\text{ LSB} = 1\text{ mg}$ ($0\text{ à }65,5\,g$) | Énergie RMS bande $50\text{–}190\text{ Hz}$ (fenêtre glissante $40$ éch. $\approx 96\text{ ms}$) |

> **Configuration matérielle IMU (v0.3.0+)** : pour ne pas atténuer la bande $50\text{–}190\text{ Hz}$, `CTRL1_XL` (`0x10`) est adapté au `WHO_AM_I` : `0x65` (+ `CTRL4_C = 0x80`) sur **LSM6DS3** (`0x69`, $BW = 200\text{ Hz}$), et `0x64` sur **LSM6DS3TR-C** (`0x6A`, $LPF1 = \text{ODR}/2 = 208\text{ Hz}$). Le FIFO matériel tourne en mode *Continuous* à $416\text{ Hz}$ (`FIFO_CTRL3 = 0x09`, `FIFO_CTRL5 = 0x36`, watermark $24$ mots sur `INT1`).

### 3.2 Paquet BLE `LiveData` ($150\text{ octets}$ pour 10 échantillons)

Pour minimiser l'overhead radio et la consommation BLE, les notifications `LiveData` regroupent **$K = 10$ échantillons** (soit $\approx 10,4$ paquets/s, compatible avec n'importe quel intervalle de connexion BLE iOS/Android) :

| Offset | Champ | Type | Taille | Description |
| :--- | :--- | :--- | :--- | :--- |
| `0` | `seq` | `uint16` | 2 o | Numéro de séquence monotone (détection de perte BLE) |
| `2` | `t0_us` | `uint32` | 4 o | Timestamp local MCU ($\mu\text{s}$) du 1ᵉʳ échantillon du lot |
| `6` | `dt_us` | `uint16` | 2 o | Pas temporel nominal entre échantillons ($\approx 9615\,\mu\text{s}$) |
| `8` | `count` | `uint8` | 1 o | Nombre d'échantillons valides dans le paquet ($1\text{ à }15$, défaut $10$) |
| `9` | `flags` | `uint8` | 1 o | Bit 0 : côté (`0`=L, `1`=R), Bit 1 : Flash actif, Bit 2 : saturation IMU, Bit 3 : IMU simulé, Bit 4 : auto-pause (arrêt ou télésiège), Bit 5 : baromètre BMP390 présent, Bit 6 : mise à jour OTA BLE active |
| `10` | `samples` | `SlopeSample[K]` | $14 \times K$ | Tableau des échantillons décimés |

**Commandes `Config` (1er octet écrit sur `534C0002-...`) :**
- `0x00` : Stop Flash · `0x01` : Start Flash · `0x02` : Erase Flash
- `0x10` : Set Boot Left (`SLOPE-L`) · `0x11` : Set Boot Right (`SLOPE-R`)
- `0x20` : Auto-pause OFF *(ski de rando / ski de fond : enregistre aussi les montées)* · `0x21` : Auto-pause ON *(ski alpin de piste : arrêt 30 s + télésiège baro, défaut)*
- `0x30` : Enter Deep Sleep *(veille profonde immédiate : réveil par **Double-Tap matériel** hors enregistrement, ou **mouvement passe-haut `±2g` + reprise auto REC** si un enregistrement est actif)*

> **Stratégie de réveil Deep Sleep sur `INT1` (LSM6DS3 / LSM6DS3TR-C) :**
> - **Hors enregistrement (veille / transport)** : `enter_double_tap_wakeup()` (`416 Hz`, `±2g`, `TAP_X|Y|Z_EN`, `LIR=1`, `TAP_THS = 10 LSB = 625 mg`, `INT_DUR2 = 0x7F`, routage `MD1/2_CFG = 0x08` Double-Tap uniquement) → empêche tout réveil parasite en sac/voiture ; 2 taps francs sur le capteur/chaussure l'allument.
> - **En mode enregistrement actif (pause > 3 min)** : `enter_wake_on_motion()` (`26 Hz` Low-Power `~35 µA`, `±2g`, filtre passe-haut `SLOPE_FDS=1`, `LIR=1`, `WAKE_UP_THS = 3 LSB = 93,75 mg`, `WAKE_DUR = 1` = `77 ms`, routage `MD1/2_CFG = 0x20`) + drapeau `rec_resume` persisté en NVS/InternalFS → le moindre mouvement naturel réveille le capteur et reprend l'enregistrement Flash automatiquement.

**Payload `Status` (`534C0006-...`, $20\text{ octets}$, rétrocompatible $\ge 16\text{ o}$)** :
- `0..15` : `fw_major (u8)`, `fw_minor (u8)`, `boot_side (u8)`, `state_flags (u8)`, `batt_mv (u16)`, `temp_c_x100 (i16)`, `flash_blocks_used (u32)`, `sample_counter (u32)`
- `16..19` : `pressure_dpa (u32)` — pression BMP390 en $0,1\text{ Pa}$ ($1\text{ LSB} \approx 0,8\text{ cm}$ ; `0` = baromètre absent)

### 3.3 Protocole de synchronisation d'horloge (`Sync` — $16\text{ octets}$)

Pour corriger la dérive différentielle des quartz de `SLOPE-L` et `SLOPE-R` à $-10\,^\circ\text{C}$, le smartphone exécute un échange de type NTP toutes les $10\text{ s}$ :

1. Le téléphone écrit `t1_phone_us` (`uint64`) dans `Sync`.
2. Dès réception dans le callback BLE, le capteur capture `t2_sensor_us` (`uint32` étendu `uint64`), puis notifie immédiatement `[t1_phone_us (8 o), t2_sensor_us (8 o)]`.
3. Le téléphone note l'instant de réception `t3_phone_us`.
   - Temps d'aller-retour : $\text{RTT} = t_3 - t_1$. On rejette les échanges où $\text{RTT} > 60\text{ ms}$ (retransmission BLE).
   - Offset estimé : $\Delta t = t_2 - \frac{t_1 + t_3}{2}$.
   - Une régression linéaire glissante $t_{\text{phone}} = \alpha \, t_{\text{sensor}} + \beta$ maintient l'alignement gauche/droite sous **$5\text{ ms}$**.

> **Invariants d'implémentation client BLE (correctifs post-test terrain Gryon, déc. 2026) :**
> 1. **Débordement 32 bits de `LiveData.t0_us`** : `t0_us` étant sur `uint32_t`, il reboucle à $0$ toutes les **$2^{32}\ \mu\text{s} = 4294{,}967296\text{ s}$ (71 min 35 s)** alors que `Sync.t2_sensor_us` est sur `uint64_t`. Le client **doit** dérouler `t0_us` modulo $4294{,}967296\text{ s}$ par rapport au dernier `t2_sensor_us` 64 bits (`unwrapSensorTimestamp32`) avant d'appliquer `ClockSynchronizer`.
> 2. **Réinitialisation sur redémarrage / réveil Deep Sleep** : si `t2_sensor_us` recule ($t_2 < t_{2,\text{prev}} - 1\text{ s}$) ou si l'offset saute de $> 2\text{ s}$, le `ClockSynchronizer` doit purger son historique pour ne jamais mélanger deux époques dans la régression linéaire (et borner la pente $\alpha \in [0{,}99,\; 1{,}01]$).
> 3. **Protection contre la double souscription / reconnexion BLE** : avant d'attacher un handle reconnecté, annuler strictement les abonnements précédents, ignorer tout callback issu d'une instance obsolète, dédupliquer les paquets `(seq, t0_us)` identiques, et ancrer les échantillons reçus avant le 1ᵉʳ `Sync` sur l'horloge monotone du téléphone (jamais sur l'uptime brut du capteur).
> 4. **Assainissement hors-ligne (`sanitizeImuStream` / `sanitize_imu_stream`)** : à l'ouverture d'un fichier `.slp`, supprimer automatiquement d'éventuels paquets de 10 échantillons dupliqués consécutivement et réparer les sauts/wraps non monotones afin de garantir la compatibilité avec les captures antérieures.
> 5. **Tolérance d'horloge RC LSM6DS3** : l'ODR effectif mesuré sur le terrain est d'environ **$101{,}43\text{ Hz}$** ($-2{,}5\,\%$ vs $104\text{ Hz}$ nominal, conforme à la tolérance interne RC du LSM6DS3). Toujours utiliser les timestamps `t0_us` des blocs/paquets plutôt qu'un pas nominal figé sur plusieurs heures.

### 3.4 Téléchargement Flash (`FlashDump` — fragments de $134\text{ octets}$)

Un bloc Flash mesure $256\text{ octets}$, ce qui dépasse le payload utile d'une notification BLE (max $244\text{ o}$ pour MTU $247$, ou $182\text{ o}$ sur iOS). Chaque bloc est donc découpé en **2 fragments de $128\text{ octets}$** :

- **Requête client (Write sur `FlashDump`, $8\text{ octets}$)** : `[uint32 start_block, uint32 block_count]` (`block_count = 0` signifie *jusqu'à la fin de la Flash*).
- **Notification capteur (`SlopeDumpChunk`, $134\text{ octets}$)** :
  - `0..3` : `block_idx` (`uint32`)
  - `4` : `chunk_id` (`uint8`, `0` = octets `0..127`, `1` = octets `128..255`)
  - `5` : `total_chunks` (`uint8`, `2`)
  - `6..133` : `payload` (`uint8[128]`)
- **Fin de transfert (Notification sentinelle, $6\text{ octets}$)** : `block_idx = 0xFFFFFFFF`, `chunk_id = 0xFF`, `total_chunks = 0x00`.

### 3.5 Mise à jour Firmware BLE-only (`OtaControl` & `OtaData`, v0.5.0+)

Conçu pour mettre à jour un boîtier P1 scellé (USB-C panneau charge seule 2 fils) sans Wi-Fi, avec protection anti-brick dual-slot (`app0`/`app1` sur `partitions_slope_4mb.csv`) et rollback automatique matériel.

- **Requête `START` (Write sur `OtaControl`, `SlopeOtaStartReq` — $39\text{ octets}$)** :
  - `0` : `opcode = 0x01` (`START`)
  - `1..4` : `total_size` (`uint32`, taille exacte du `.bin` en octets)
  - `5..36` : `sha256` (`uint8[32]`, empreinte SHA-256 attendue de l'image complète)
  - `37..38` : `window_bytes` (`uint16`, fenêtre souhaitée $\le 4096$, `0` $\Rightarrow 3840\text{ o} = 16 \times 240\text{ o}$)
- **Autres commandes (Write sur `OtaControl`, $1\text{ octet}$)** :
  - `0x02` (`COMMIT`) : vérifie SHA-256 + image ESP-IDF (`esp_ota_end`), bascule la partition boot et redémarre après $250\text{ ms}$.
  - `0x03` (`ABORT`) : annule proprement la session OTA et relance l'acquisition IMU.
- **Paquets de données (Write Without Response sur `OtaData`, $\le 244\text{ octets}$)** :
  - `0..3` : `offset` (`uint32` little-endian)
  - `4..(4+N-1)` : `payload` ($1 \le N \le 240\text{ octets}$)
- **Acquittement capteur (Notify sur `OtaControl`, `SlopeOtaAck` — $8\text{ octets}$)** :
  - `0` : `status` (`0x00`=OkReady, `0x01`=AckWindow, `0x02`=CommitOkRebooting, `0x03`=Aborted, `0x10`=ErrUnsupported, `0x11`=ErrLowBattery, `0x12`=ErrRecording, `0x13`=ErrTooLarge, `0x14`=ErrNotActive, `0x15`=ErrFlashWrite, `0x16`=ErrSha256Mismatch, `0x17`=ErrInvalidImage)
  - `1` : `reserved` (`0`)
  - `2..3` : `max_chunk` (`uint16`, `240`)
  - `4..7` : `next_offset` (`uint32`, prochain octet attendu — sert aussi à la resynchronisation automatique en cas de paquet perdu)
- **Anti-brick & Rollback** : pendant l'OTA, le firmware suspend l'IMU/Baro/LiveData (LED violet/cyan) et écrit uniquement dans la partition inactive via `OTA_WITH_SEQUENTIAL_WRITES`. Au premier redémarrage, `esp_ota_mark_app_valid_cancel_rollback()` n'est appelé qu'après $3\text{ s}$ de fonctionnement sain avec BLE initialisé ; en cas de crash avant validation, le bootloader revient automatiquement sur la version précédente.

---

## 4. Organisation de la Flash QSPI locale (Format `.slp`)

La mémoire Flash est découpée en pages/blocs de **$256\text{ octets}$** alignés sur la géométrie QSPI NOR (écriture par page, effacement par secteur de $4\text{ Ko}$) :

| Offset | Champ | Type | Taille | Description |
| :--- | :--- | :--- | :--- | :--- |
| `0` | `magic` | `uint32` | 4 o | `0x504C5331` (`"1SLP"` en little-endian) |
| `4` | `session_id` | `uint16` | 2 o | Identifiant incrémental du run |
| `6` | `block_idx` | `uint32` | 4 o | Index séquentiel du bloc dans la session |
| `10` | `t0_us` | `uint64` | 8 o | Timestamp local ($\mu\text{s}$) du 1ᵉʳ échantillon du bloc |
| `18` | `dt_us` | `uint16` | 2 o | Période d'échantillonnage ($\approx 9615\,\mu\text{s}$ à $104\text{ Hz}$, ou $2404\,\mu\text{s}$ en mode brut $416\text{ Hz}$ P1) |
| `20` | `mode_flags` | `uint8` | 1 o | Mode (`0x01` = $104\text{ Hz}$ + RMS, `0x02` = $416\text{ Hz}$ brut debug P1), côté L/R, baro |
| `21` | `sample_count` | `uint8` | 1 o | Nombre d'échantillons (`max 16` de $14\text{ o}$ = $224\text{ o}$) |
| `22` | `samples` | `SlopeSample[16]` | 224 o | Données utiles |
| `246` | `batt_mv` | `uint16` | 2 o | Tension batterie en mV |
| `248` | `temp_c_x100` | `int16` | 2 o | Température ambiante BMP390 (ou die IMU) en centièmes de $^\circ\text{C}$ |
| `250` | `pressure_dpa` | `uint32` | 4 o | Pression atmosphérique BMP390 en $0,1\text{ Pa}$ ($0$ = absent, rétrocompatible v0.3) |
| `254` | `crc16` | `uint16` | 2 o | CRC-16/CCITT-FALSE sur les octets `0..253` |

**Capacité sur XIAO nRF52840 Sense ($2\text{ Mo}$ = $8192\text{ pages}$ de $256\text{ o}$)** :
- À $104\text{ Hz}$ ($16$ échantillons/page $\Rightarrow 6,5\text{ pages/s}$) : **$\approx 21\text{ minutes}$** de descente pure (hors remontées mécaniques si mise en pause auto).
- Sur Flash $16\text{ Mo}$ (V2) : **$\approx 2\text{ h }50\text{ min}$** de descente pure (soit une journée complète de ski intensif).
