# Feuille de route – Slope (Capteur de ski open source)

Projet personnel · version 2.0 · décembre 2026

## 1. Objectif et périmètre

**Objectif :** concevoir **Slope**, un capteur de mouvement open source qui se clipse sur la boot de ski, transmet ses données en Bluetooth Low Energy (BLE) à un smartphone (iOS / Android) et analyse la technique de ski (virages, angle de carre, fluidité, carving vs dérapage) avec feedback audio et export vers Strava / Apple Santé.

**Principe (architecture type Carv 2) :** un IMU 6 axes (accéléromètre + gyroscope) par boot, sans semelle de pression. L'intelligence repose sur la fusion de capteurs, la biomécanique du virage et le couplage avec les données GPS/montre.

**Livrables par version :**

| Version | Contenu | Critère de réussite |
| :--- | :--- | :--- |
| **MVP (V0)** | 1 à 2 dev-boards, enregistrement haute fréquence (flash + BLE), analyse hors-ligne en Python | Détection fiable des virages et validation de la signature vibratoire sur piste damée |
| **V1** | 2 capteurs synchronisés, app iOS/Android (arrière-plan), métriques temps réel, feedback audio, sync Strava | Utilisable une journée complète sans intervention ni perte de données |
| **V2** | PCB custom, boîtier étanche IP67, charge magnétique, score global et modèle ML | Résiste au froid (−20 °C), à l'eau et aux chocs répétés |

**Hors périmètre :** mesure de pression plantaire, mesure directe de l'angle du tibia, dispositif de détection de chute certifié à vocation de secours / sécurité vitale *(la détection de chute reste prévue en V2+ à titre purement informatif/télémétrique)*.

---

## 2. Décisions clés

### 2.1 Un capteur par pied ou un seul ?

| Critère | 1 capteur (une jambe) | 2 capteurs (un par pied) |
| :--- | :--- | :--- |
| Angle de carre | Oui, pour une seule jambe | Oui, pour les deux jambes |
| Symétrie gauche/droite | Non | Oui |
| Coordination ski intérieur/extérieur | Non | Estimable |
| Détection de virage | Possible mais sensible au bruit | Robuste (recoupement des deux flux) |
| Coût / complexité | Faible | ×2, plus synchronisation d'horloge |

**Stratégie :** valider toute la chaîne (acquisition, algorithmes, géométrie) avec **1 capteur** en P1/P2, puis passer à **2 capteurs synchronisés** dès P3.

### 2.2 Où fixer le capteur sur la boot ?

La fixation détermine la qualité du signal :

- **Boucle supérieure ou ancrage mixte collier/sangle (recommandé) :** plus rigide et solidaire de la coque de la chaussure, limite les mouvements parasites.
- **Sangle Velcro seule :** risque d'élasticité, de glissement en flexion avant et d'amortissement des vibrations haute fréquence.

**Action P2 :** tester deux emplacements simultanément sur la même boot (collier rigide vs sangle) et comparer la pureté du signal IMU et des vibrations.

### 2.3 Choix techniques consolidés

| Composant | Prototype P1 immédiat | Cible V1 (Autonomie 4 j) | Cible V2 (PCB custom) |
| :--- | :--- | :--- | :--- |
| **MCU + Radio** | Seeed XIAO ESP32C3 (+ antenne U.FL) | Seeed XIAO nRF52840 Sense | Nordic nRF52840 (ou nRF52833) |
| **IMU 6 axes** | Module externe `GY-LSM6DS3` (I²C `0x6A`) | LSM6DS3TR-C (intégré XIAO) | TDK ICM-42688-P ou Bosch BMI270 |
| **Baromètre** | Module externe `BMP390` (I²C `0x77`) | `BMP390` / `CMAltimeter` iPhone | `BMP390` ou `DPS310` intégré |
| **Mémoire locale** | Flash interne 4 Mo (LittleFS) | Flash QSPI 2 Mo intégrée (pages 256 o) | Flash SPI NOR 16 Mo (ex. W25Q128) |
| **Batterie** | LiPo `502535` (400–500 mAh) avec PCM | LiPo `502535` avec PCM | LiPo 350–400 mAh + PCM + thermistance NTC |
| **Recharge** | USB-C panneau étanche 2 fils (au chaud, OTA BLE) | USB-C (au chaud uniquement) | Pogo pins magnétiques 2 ou 4 contacts |
| **Communication** | BLE 5 (1M / 2M PHY) | BLE 5 (1M / 2M PHY) | BLE 5 (2M PHY + Coded PHY en secours) |
| **Boîtier** | PA12 MJF / PETG + surmoulage silicone RTV-2 (`build123d`) | PA12 MJF + surmoulage silicone RTV-2 | Injection PC/ABS + joint silicone IP67 |
| **Écosystème Mobile** | App native Flutter (iOS/Android/Linux) + Python | App native Flutter + audio + OpenSnowMap + Strava | App iOS/Android + API Strava + HealthKit |

---

## 3. Architecture Hardware

### 3.1 Microcontrôleur et radio
- **Prototype P1 (banc & premiers tests) :** **Seeed XIAO ESP32C3** + modules `GY-LSM6DS3` et `BMP390` + LED RGB WS2812B (schéma complet dans [`hardware/pcb/slope_p1_esp32c3_wiring.svg`](../hardware/pcb/slope_p1_esp32c3_wiring.svg)) pour itérer rapidement sur le DSP, le protocole BLE et `FlashDump` avec la même couche d'abstraction `hal_*`.
- **Cible V1 / V2 (produit terrain) :** **Famille Nordic nRF52** (*Seeed XIAO nRF52840 Sense* en V1, nRF52840/nRF52833 sur PCB custom en V2) — très faible consommation en BLE actif, pile SoftDevice/Bluefruit fiable et support natif du mode arrière-plan iOS. **L'ESP32 reste exclu pour le capteur final** en raison de sa surconsommation en streaming BLE continu.

### 3.2 Capteurs et fréquences d'échantillonnage

| Capteur / Composant | Rôle | Configuration recommandée |
| :--- | :--- | :--- |
| **IMU 6 axes** *(obligatoire)* | Orientation 3D, angle de carre, accélérations, vibrations | Accel $\pm 16\,g$, Gyro $\pm 2000\,^\circ/\text{s}$, **FIFO matériel @ $416\text{ Hz}$**, $BW \ge 200\text{ Hz}$ (`CTRL1_XL = 0x65` sur LSM6DS3 / `0x64` sur LSM6DS3TR-C) |
| **Baromètre** *(actif dès P1 v0.4.0, `BMP390`)* | Dénivelé fin ($\approx 1\text{ cm}$), **auto-pause Flash télésiège débrayable** (piste vs rando/fond), hauteur de saut | Normal $25\text{ Hz}$ (polling $10\text{ Hz}$), I²C `0x77` partagé $3,3\text{ V}$, `OSR_P=×4`, IIR `coef=3`, conso $< 0,06\text{ mA}$ (`< 2 µA` en Sleep) |
| **LED RGB** *(active dès P1 v0.4.0)* | Retour visuel avec gants à travers la pastille ePTFE (*Vert* = prêt, *Bleu* = BLE, *Rouge* = REC, *Ambre* = pause, *Orange* = batterie faible) | WS2812B ronde $\varnothing\,10\text{ mm}$ sur `D2`/`GPIO4` (+ $R_3 = 330\,\Omega$, alim `BAT+`, pilotée via RMT matériel `hal_led.h`) ; LED RGB interne sur nRF52840 |
| **Thermistance NTC** *(V2)* | Sécurité de charge batterie | Coupure stricte sous $0\,^\circ\text{C}$ et au-dessus de $45\,^\circ\text{C}$ |
| ~~Magnétomètre~~ | **Exclu** : trop perturbé par les boucles métalliques et fixations | — |
| ~~GPS embarqué~~ | **Exclu** : conso trop élevée ($25\text{–}45\text{ mA}$), mauvaise réception sous le pantalon ; le GPS vient de la montre (COROS/Garmin/Apple Watch) ou du smartphone | — |

**Note critique sur la fréquence ($416\text{ Hz}$) :** pour analyser les vibrations de piste dans la bande $50\text{–}190\text{ Hz}$ (distinction carving vs dérapage) sans repliement spectral (Nyquist $208\text{ Hz}$), l'IMU doit tourner à **au moins $416\text{ Hz}$** avec une bande passante analogique/LPF1 $\ge 200\text{ Hz}$. Le firmware :
1. Décime à **$104\text{ Hz}$** (passe-bas Butterworth $30\text{ Hz}$) pour le flux d'orientation transmis en BLE ;
2. Calcule sur le MCU l'énergie vibratoire (RMS passe-bande $50\text{–}190\text{ Hz}$ sur fenêtre glissante de $\approx 96\text{ ms}$) et l'inclut dans chaque échantillon.

### 3.3 Énergie, froid et autonomie réaliste
- **Batterie :** LiPo $350\text{ mAh}$ minimum.
- **Consommation réelle estimée :** IMU à $416\text{ Hz}$ ($\approx 1,2\text{ mA}$) + MCU/Flash ($\approx 1,5\text{ mA}$) + Radio BLE à $+4\text{ dBm}$ pour traverser les vêtements ($\approx 4\text{–}6\text{ mA}$) = **$7\text{ à }9\text{ mA}$ en continu**.
- **Impact du froid :** à $-10\,^\circ\text{C}$, la capacité utile chute d'environ $40\,\%$ ($\approx 210\text{ mAh}$ exploitables), offrant **22 à 28 heures d'autonomie réelle** (soit 4 journées complètes de ski).
- **Gestion d'énergie :** réveil sur interruption mouvement de l'IMU (*Wake-on-Motion*), mise en veille profonde après 3 minutes d'immobilité.

### 3.4 Mémoire embarquée (Tampon anti-coupure & Auto-pause)
- Indispensable dès le MVP : le corps humain absorbe le signal $2,4\text{ GHz}$ (surtout si le téléphone est dans la poche arrière ou un sac à dos).
- À $104\text{ Hz}$ ($16$ échantillons par page de $256\text{ o}$ $\Rightarrow 6,5\text{ pages/s} \approx 1,66\text{ ko/s}$), les **2 Mo** QSPI de la XIAO stockent **~21 minutes** de ski brut continu, et une flash de **16 Mo** (V2) stocke **~2 h 50 min** de descente pure.
- **Auto-pause embarquée (obligatoire dès P1/V1) :** le firmware suspend l'écriture Flash après $5\text{ s}$ d'immobilité (files d'attente, télésiège calme — complété par le baromètre en V1/V2) afin de réserver la mémoire aux phases de descente réelle. Les paquets manqués en temps réel sont re-synchronisés automatiquement dès le retour de la liaison BLE.

---

## 4. Connectivité, iOS et écosystème Strava / Montres

### 4.1 Architecture d'intégration (iPhone, Montre, Strava)
Les applications tierces (Strava, Apple Exercice) n'acceptent pas les profils Bluetooth propriétaires. L'architecture retenue repose sur **trois modes complémentaires** :

1. **Mode Temps Réel (App Slope sur iPhone + Capteurs BLE — autonome sans montre de sport) :**
   - L'iPhone maintient la connexion BLE avec `SLOPE-L` et `SLOPE-R`, enregistre le **GPS haute précision + baromètre intégré de l'iPhone (`CMAltimeter`)** *(option complète si l'utilisateur n'a pas de montre de sport)*, affiche les descentes sur une **vraie carte des pistes de ski (OpenSkiMap)** et délivre le **feedback vocal dans les écouteurs par-dessus la musique** (*audio ducking*, soit en temps réel, soit en résumé des statistiques automatiquement en fin de piste).
   - **Maintien en arrière-plan iOS :** déclaration obligatoire des clés `UIBackgroundModes` (`bluetooth-central`, `location` et `audio`) et activation de la restauration d'état CoreBluetooth (`CBCentralManagerOptionRestoreIdentifierKey`).
2. **Mode Autonome / Montre (COROS / Garmin / Apple Watch) :**
   - Le skieur enregistre sa sortie avec sa montre (COROS, Garmin, Apple Exercice) pendant que les capteurs Slope loggent en local sur leur mémoire flash.
   - Après la session, l'app Slope importe l'entraînement par **partage direct `.fit`/`.gpx`** depuis l'app montre (*Partager → Slope*, 100 % gratuit) ou via **Apple Santé (HealthKit : `HKWorkout` + `HKWorkoutRoute`)**, recale les horloges et fusionne les données IMU avec la trace GPS et la fréquence cardiaque de la montre.
   - *Évolution optionnelle :* mini-app compagnon sur Apple Watch agissant comme télécommande (start/stop, affichage du score du dernier virage) sans saturer la bande passante BLE de la montre.
3. **Export vers Strava :**
   - Génération d'un fichier **`.fit`** (standard binaire) incluant la trace GPS, l'altitude, la vitesse et des champs développeur personnalisés (angle de carre max, score Slope, symétrie), puis envoi direct via l'**API Strava (`POST /api/v3/uploads`)**.

### 4.2 Service GATT Bluetooth

| Caractéristique | Propriétés | Contenu |
| :--- | :--- | :--- |
| `Config` | Read / Write | Fréquence ($104/208/416\text{ Hz}$), côté L/R, start/stop rec, mode **Auto-Pause piste/rando** (`0x20`/`0x21`) |
| `LiveData` | Read / Notify | Timestamp local ($\mu\text{s}$) + lot d'échantillons IMU ($104\text{ Hz}$) + énergie vibration ($50\text{–}190\text{ Hz}$) |
| `Sync` | WriteNR / Write / Notify | Ping-pong d'horodatage pour mesurer la dérive thermique d'horloge ($< 5\text{ ms}$) |
| `FlashDump` | Write / Notify | Téléchargement sans perte des blocs `.slp` (256 o, CRC-16, pression `BMP390`) par fragments de 134 o |
| `Status` | Read / Notify | Niveau batterie, température interne, pression barométrique (`pressure_dpa`), flags (auto-pause, baro, OTA), état mémoire, version firmware |
| `OtaControl` | Write / Notify | Contrôle de mise à jour firmware **BLE-only** (`START`, `ACK_WINDOW`, `COMMIT`, `ABORT` + vérification SHA-256 & rollback) |
| `OtaData` | WriteNR / Write | Flux binaire du firmware découpé par paquets de $240\text{ o}$ (MTU 247, fenêtres $3\,840\text{ o}$) |

### 4.3 Synchronisation temporelle des deux capteurs
- À $-10\,^\circ\text{C}$, les quartz des deux capteurs dérivent différemment.
- Le téléphone envoie une trame `Sync` **toutes les 10 secondes** (protocole type NTP simplifié) pour calculer en continu l'offset et la dérive d'horloge de chaque capteur et aligner les deux flux à mieux de **$5\text{ ms}$**.

---

## 5. Construction mécanique et environnement

> **Spécification complète (dimensions, matériaux, moulage RTV-2, assemblage, contrôle qualité et guide CAO) :** [`hardware/cad/README.md`](../hardware/cad/README.md).

- **Dimensions cibles :** $\approx 50 \times 30 \times 15\text{ mm}$, poids $< 35\text{ g}$, plage opérationnelle $-10\,^\circ\text{C}$ à $+25\,^\circ\text{C}$.
- **Structure & protection (P1 $\to$ V1) :** coque rigide + plaque arrière en **PETG/ASA** (proto) puis **Nylon PA12 MJF noir** (sans fibre de carbone), surmoulée d'une **enveloppe amortissante silicone RTV-2** (Shore A 45–50, épaisseur $2,5\text{ mm}$, ancrage mécanique par 6 rivets internes et clapet USB-C orienté vers le bas).
- **Fixation rigide :** clip en « U » inversé / crochet rigide ($3,0\text{–}3,5\text{ mm}$ en PA12) pinçant le bord supérieur du collier plastique de la chaussure + tunnel fermé ($3,0\text{ mm}$ min.) pour verrouillage par le strap Velcro par-dessus (zéro jeu mécanique, préservation de la bande $50\text{–}190\text{ Hz}$).
- **Étanchéité (P1 étanche / V2 IP67) :**
  - Boîtier deux coques (4 vis M2.5×8 inox A4 + inserts laiton M2.5×4, couple $0,35\text{ N}\cdot\text{m}$) avec **joint torique silicone $\varnothing\,1,5\text{ mm}$** dans gorge $1,1 \times 1,6\text{ mm}$.
  - Vernis de tropicalisation (*conformal coating*) sur les PCB.
  - **Membrane d'équilibrage de pression ePTFE / Gore-Tex IP67** (sur évent $\varnothing\,2,0\text{ mm}$ en regard du `BMP390`) indispensable pour le baromètre et contre la dépression thermique $+20\,^\circ\text{C} \to -15\,^\circ\text{C}$.
  - En V2 : suppression de l'interrupteur mécanique traversant (réveil par secousse *Wake-on-Motion*, Pogo pins magnétiques et LED RGB visible par transparence).
- **Antenne :** antenne U.FL (XIAO ESP32-C3) ou céramique (nRF52840) placée en zone haute, dégagée de la batterie LiPo et des boucles métalliques ; boîtier en plastique pur (pas de filament chargé carbone).

---

## 6. Pipeline algorithmique et biomécanique

### 6.1 Prétraitement et classification d'activité
1. **Alignement temporel** des flux `SLOPE-L`, `SLOPE-R` et GPS/Montre.
2. **Double filtrage :** filtre passe-bas ($30\text{ Hz}$) pour l'attitude/orientation, conservation de la bande $50\text{–}200\text{ Hz}$ (ou de l'énergie RMS calculée par le MCU) pour l'analyse neige/dérapage.
3. **Segmentation d'état :** distinction automatique *Immobile / Marche / Remontée mécanique (vitesse $3\text{–}6\text{ m/s}$, dénivelé positif, faible vibration) / Descente*. Les algorithmes de virage ne tournent qu'en phase de descente.

### 6.2 Auto-calibrage de l'orientation du capteur (Repère Boot)
1. **Axe vertical ($\vec{Z}_{\text{boot}}$) :** mesuré via le vecteur gravité lorsque le skieur est immobile au départ de la piste.
2. **Axe longitudinal ($\vec{X}_{\text{boot}}$, avant/arrière) :** déterminé par Analyse en Composantes Principales (PCA) sur le vecteur vitesse angulaire $\vec{\omega}$ lors des premiers virages (l'axe principal de rotation correspond au roulis).
3. **Levée d'ambiguïté ($180^\circ$) :** la PCA donne une droite, pas un sens. Le sens « avant » est fixé automatiquement grâce au signe de l'accélération longitudinale lors des phases d'accélération/freinage et à l'inclinaison avant naturelle de la tige de chaussure ($12^\circ\text{–}17^\circ$).

### 6.3 Estimation de l'orientation 3D (gestion de la force centrifuge)
- Utilisation d'un filtre **Madgwick ou Mahony** à 6 axes avec calibration dynamique du biais gyroscopique à chaque arrêt.
- **Correction de l'accélération centripète :** en virage, $\|\vec{a}\| > 1\,g$. Comme le GPS du téléphone ($1\text{ Hz}$) a trop de latence pour corriger instantanément le filtre, on réduit dynamiquement le gain de l'accéléromètre lorsque $\left|\|\vec{a}\| - 1\,g\right|$ dépasse un seuil, et on n'utilise la vitesse GPS lissée que pour borner la dérive à long terme.

### 6.4 Calcul géométrique exact de l'angle de carre
- **Correction de la piège géométrique :** l'angle de carre n'est pas le simple roulis par rapport à l'horizontale, ni le roulis moins la pente de la piste.
  - En trace directe dans la ligne de pente, la pente affecte le **tangage (pitch)** et non le roulis.
  - En traversée perpendiculaire à la pente, la pente s'ajoute ou se retranche au **roulis (roll)**.
- **Formule exacte :** on calcule le vecteur normal à la surface de la piste $\vec{n}_{\text{piste}}$ (à partir du gradient d'altitude GPS/baro et du cap de la trajectoire) et on projette l'axe vertical de la boot $\vec{Z}_{\text{boot}}$ dans le plan normal à la direction d'avancement du ski. L'angle de carre $\theta_{\text{carre}}$ est l'angle entre $\vec{Z}_{\text{boot}}$ et $\vec{n}_{\text{piste}}$ dans ce plan transversal.

### 6.5 Métriques par virage, Parité Carv 2 & Score Slope
- **Segmentation :** passages par zéro de $\theta_{\text{carre}}$ avec hystérésis ($\pm 5^\circ$) et durée minimale ($> 0,35\text{ s}$). Découpage en *Initiation*, *Apex*, *Finition*.
- **Indicateurs 1 capteur (disponibles P2) :**
  - **Angle de carre maximal** à l'apex ($^\circ$) et **prise de carre précoce (*Early Edging*)** : fraction du virage à $50\,\%$ de $\theta_{\max}$ et vitesse $d\theta/dt$ dans le premier tiers ($^\circ/\text{s}$).
  - **Indice de Carving (pureté) :** ratio énergie haute fréquence ($50\text{–}190\text{ Hz}$) / force centrifuge. Avantage compétitif clé sur Carv grâce à l'échantillonnage à $416\text{ Hz}$.
  - **Équilibre avant/arrière (*Fore/Aft*) :** tangage de la tige relatif au *forward lean* statique et accélération longitudinale en initiation.
  - **Transition / Allègement :** minimum de $\|\vec{a}\|$ ($< 0,8\,g$) et temps de bascule entre $+5^\circ$ et $-5^\circ$.
  - **Forme & rayon de virage (*Turn Shape*) :** rayon instantané $R \approx v_{\text{GPS}} / \omega_{\text{lacet,monde}}$ et régularité du « C ».
  - **Symétrie G/D** et **Fluidité / Rythme** (régularité des durées de transition).
- **Indicateurs 2 capteurs — Parité Carv 2 (P3) :**
  - **Similarité des carres (*Edge Similarity*) :** corrélation et écart RMS entre $\theta_L(t)$ et $\theta_R(t)$ + ratio $\theta_{\text{int}} / \theta_{\text{ext}}$ à l'apex.
  - **Skis parallèles / A-frame / Chasse-neige (*Parallel Turn*) :** différence de lacet relatif L/R intégrée sur la durée du virage (dérive gyro négligeable sur $1\text{–}2\text{ s}$) et signe de $\theta_{\text{int}} - \theta_{\text{ext}}$.
  - **Appui ski extérieur (*Outside Ski Balance*) :** rapport des charges normales $\|\vec{a}\|_{\text{ext}} / \|\vec{a}\|_{\text{int}}$ autour de l'apex (proxy physique de la pression plantaire, calibrable terrain).
  - **Classification terrain / neige :** spectre $50\text{–}190\text{ Hz}$ + kurtosis verticale (damée, glace, bosses, poudreuse) pour contextualiser le Score Slope.

---

## 7. Validation et Roadmap opérationnelle

### 7.1 Protocole de validation terrain

| Critère | Méthode de référence | Objectif |
| :--- | :--- | :--- |
| Détection des virages | Vidéo synchronisée (comptage manuel) | Précision et rappel $> 95\,\%$ |
| Synchro G/D | Choc simultané des deux boots avant la descente | Décalage $< 5\text{ ms}$ |
| Signature Carving vs Dérapage | Descente test alternant virages coupés et dérapés filmés | Séparation nette des distributions RMS $50\text{–}190\text{ Hz}$ |
| Autonomie & Froid | Test en chambre froide / congélateur à $-15\,^\circ\text{C}$ | $> 20\text{ h}$ continues sans coupure |

### 7.2 Planning par phases & Avancement

| Phase | Statut | Objectifs et livrables |
| :--- | :--- | :--- |
| **P1 – Prototype & Log Terrain** | 🟢 Logiciel & CAO prêts | **Fait :** Firmware **v0.5.0** (FIFO $416\text{ Hz}$, DSP, FlashDump, Wake-on-Motion/Deep Sleep, `BMP390` + auto-pause télésiège piste/rando, `WS2812B`, **OTA BLE-only anti-brick + rollback** + **CI GitHub Releases**), **CAO 3D `build123d`** (boîtier PA12 + surcouche silicone RTV-2 + moule 3 parties + logo « S ») et **schéma câblage** (`hardware/pcb/`). **Reste :** fabrication physique (impression 3D, moulage silicone, soudure), tests au banc & 3 descentes filmées. |
| **P2 – Algorithmes Python** | 🟡 Cœur prêt | **Fait :** Import `.slp` (`pressure_pa` BMP390) / `.fit` / `.gpx`, PCA, Mahony centripète, carre 3D, virages enrichis (`t_flat`, `t_engage`, `skid_ratio`, `fore_aft_pitch`), architecture séparée par discipline (`slope.disciplines.*`), moteur diagnostic Piste (1 focus + 1 point fort + gate `Q` + baseline JSON), sauts résistants aux rotations (`vib_collapse` + saturation `>= 16 g`), simulateur de défauts, `plot_run.py` (4 sous-scores, frise virages, test-retest) — **18 tests synthétiques OK**. **Reste :** MNT open data + OSM, nettoyage faux positifs montre (Run 8) + regroupement runs identiques, calibration `carving_gamma` & seuils sur runs réels. |
| **P3 – Dual-Sensor & App Native** | 🟡 Bien avancé | App native **Flutter v0.5.0** (`app/mobile/`, **20 tests**, BLE 5 dual-sensor, **OTA BLE + GitHub Releases 1-clic**, switch Piste/Rando, pression `BMP390`, GPS + `CMAltimeter`, moteur 3D `Isolate`, nouveau moteur diagnostic Piste + 4 sous-scores + frise virages dans `session_detail_screen.dart`, gate audio 30 s / $\ge 4$ virages, partage `.fit` COROS, export `.fit`/`.gpx`/`.slp` + CI `.ipa`/`.apk`). **Reste :** 2ᵉ capteur matériel, validation synchro $< 5\text{ ms}$ sur neige, affichage adaptatif par discipline et portage saut `vib_collapse` / `16 g` dans Flutter. |
| **P4 – Coaching Audio, Carte Pistes & Strava** | 🟡 En cours | **Déjà implémenté :** **coaching vocal TTS** (`audio_coach_service.dart`, *audio ducking* + résumé fin de piste) et **carte interactive des pistes OpenSnowMap** (`ski_trail_map.dart`). **Reste :** parcours d'exercices (*drills*), export `.fit` enrichi (champs dev) + upload OAuth Strava, et import Apple Santé / Health Connect *(compte Apple Developer requis pour HealthKit)*. |
| **P5 – PCB Custom (V2)** | ⬜ À faire | Routage KiCad (`nRF52840` + `ICM-42688-P` + Flash $16\text{ Mo}$ + `BMP390` + NTC coupure $0\text{–}45\,^\circ\text{C}$ + Pogo pins), DFU OTA BLE MCUmgr/SMP. |
| **P6 – Boîtier IP67 & ML** | ⬜ Continu | Validation IP67 (joint torique + membrane ePTFE), jeu de données vidéo étiqueté, modèle léger (CNN 1D) de classification technique et type de neige. |

---

## 8. Prochaines actions immédiates

1. **Fabrication & banc P1 (`hardware/`) :** imprimer la coque + les 3 pièces du moule RTV-2, couler le silicone, souder le prototype selon [`hardware/pcb/slope_p1_esp32c3_wiring.svg`](../hardware/pcb/slope_p1_esp32c3_wiring.svg), flasher une première fois par USB (`pio run -d firmware -e xiao_esp32c3 -t upload`), puis valider sur table (bande $50\text{–}190\text{ Hz}$, `BMP390`, LED `WS2812B`, Wake-on-Motion, et 1ʳᵉ mise à jour **OTA BLE depuis GitHub Releases**).
2. **Tests réels sur neige & calibration P2 :** enregistrer 3 descentes filmées (dérapé, carving moyen, carving engagé) selon [`docs/validation-protocol.md`](validation-protocol.md) avec trace montre `.fit`, créer des fixtures anonymisées dans `python/tests/fixtures/` et calibrer `carving_gamma` + les pondérations du Score Slope.
3. **Dual-Sensor P3 :** assembler le 2ᵉ capteur (`SLOPE-L`) et valider la synchro $< 5\text{ ms}$ + les métriques bi-pieds (*Edge Similarity*, *Parallel*, *Outside Ski Balance*) sur neige.
4. **Intégration Strava & Drills P4 (`app/mobile/`) :** ajouter les champs développeur Slope dans l'export `.fit`, l'upload direct OAuth Strava, et un mode d'exercices guidés (*drills* : angle de carre cible, symétrie G/D, carving pur).
5. **Transition matériel V1 (`XIAO nRF52840 Sense`) :** valider la cible `xiao_ble_sense` (autonomie 4 jours) + DFU BLE natif, avant le PCB custom KiCad (P5).

---

## 9. Évolutions futures & Backlog par discipline (P2+ / V2)

> **Spécification physique détaillée de chaque discipline :** [`docs/model.md` (§ 9)](model.md#9-adaptation-multi-disciplines-et-détection-automatique-du-mode). L'architecture Python est séparée par discipline dans `python/src/slope/disciplines/`.

### 9.1 Améliorations prochaines — Ski de piste
- **MNT open data + pistes OSM (`slope/geometry/dem.py`) :** gradient 2D local (*swissALTI3D* / *Copernicus*, tuile station mise en cache $\approx 2\text{–}5\text{ Mo}$) pour une normale $\vec{n}_{\text{piste}}$ sans retard sur les murs/dévers ni effet Bernoulli, + nom et couleur officielle de piste.
- **Segmentation montre & *test-retest* auto :** filtrer les liaisons/télécabines descendantes à vitesse constante sans virage dans `analyze_watch.py` / `metrics.dart`, et regrouper automatiquement les passages répétés sur la même piste.
- **Forme du virage (*Turn Shape* « C » vs « Z ») & `skid_ratio` :** mesurer l'asymétrie intra-virage, croiser $R_{\text{kin}} = v^2 / a_{\text{lat}}$ avec $R_\omega = v / \lvert\vec{\omega}_W \cdot \vec{n}_{\text{piste}}\rvert$, normaliser $E_{\text{vib}}$ par la dureté de neige du jour, et quantifier l'incertitude de cap GPS dans `Q_engagement_tardif`.
- **Calibration terrain & ML :** valider l'écart boot/carre (IMU sur ski + vidéo), calibrer `carving_gamma`, les seuils sigmoïdes et les poids du Score Slope (accord inter-moniteurs), puis classifieur `1–2 s` (*carving / dérapage / pivot*) en validation **leave-one-skier-out (LOSO)**.

### 9.2 Autres disciplines (P3+ / V2)
- **Freeride / Hors-piste :** MNT + détection hors-piste OSM, détecteur de *sauts-virages* ($90^\circ\text{–}180^\circ$) sur IMU brut, vue dédiée dans Flutter (masquer $I_{\text{carve}}$, afficher proxy neige + métriques de contrôle, jamais récompenser vitesse/pente).
- **Freestyle & Bosses :** porter le détecteur `vib_collapse` + saturation **`>= 16 g`** dans Flutter, ajouter la **qualité de réception relative à la pente** (tangage/carre à l'impact vs $\vec{n}_{\text{piste}}$ + répartition L/R), bosses (fréquence + contact), rails/boxes (expérimental sur données étiquetées). *Note : les grabs ne sont pas détectables de façon fiable sur une boot.*
- **Ski de randonnée (Rando) :** segmentation automatique *Montée / Transition (dépeautage) / Descente / Portage*, recalage baro sur GPS/MNT, **profil batterie firmware (`52 Hz` IMU + `1–5 Hz` baro en montée $\to$ retour auto `416 Hz` en descente)**, et support ceinture cardio BLE (HRS) pour l'efficacité $\text{VAM}/\text{FC}$.
- **Ski de fond (*Classique* & *Skating*) :** symétrie G/D (durée de glisse L vs R, transfert de poids en `V2`), classification des techniques classiques (HMM/ML) et des *gears* skating (`V1` / `V2` / `V2A`) sur données étiquetées, baseline intra-skieur uniquement.
- **UI Flutter adaptative :** adapter automatiquement les cartes de `session_detail_screen.dart` selon `session.discipline`.
- **Détection de chute *(télémétrie uniquement)* :** journal et localisation des chutes — *non certifié comme dispositif de secours et ne remplace ni le DVA ni le jugement nivologique*.