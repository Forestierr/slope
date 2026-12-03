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

| Composant | Choix MVP (V0/V1) | Choix V2 (PCB custom) |
| :--- | :--- | :--- |
| **MCU + Radio** | Seeed XIAO nRF52840 Sense | Nordic nRF52840 (ou nRF52833) |
| **IMU 6 axes** | LSM6DS3 (intégré XIAO) | TDK ICM-42688-P ou Bosch BMI270 |
| **Mémoire locale** | Flash QSPI 2 Mo intégrée (XIAO) | Flash SPI NOR 16 Mo (ex. W25Q128) |
| **Batterie** | LiPo 350–500 mAh avec PCM | LiPo 350–400 mAh + PCM + thermistance NTC |
| **Recharge** | USB-C (au chaud uniquement) | Pogo pins magnétiques 2 ou 4 contacts |
| **Communication** | BLE 5 (1M / 2M PHY) | BLE 5 (2M PHY + Coded PHY en secours) |
| **Boîtier** | Impression 3D (PETG/PA12 + patin TPU) | Injection PC/ABS + joint silicone IP67 |
| **Écosystème Mobile** | App de log + Python hors-ligne | App iOS/Android + API Strava + HealthKit |

---

## 3. Architecture Hardware

### 3.1 Microcontrôleur et radio
- **Famille Nordic nRF52 :** très faible consommation en BLE actif, excellente pile radio (SoftDevice / Zephyr), support natif du mode arrière-plan iOS.
- **Exclusion des ESP32** pour le capteur final en raison de la surconsommation en streaming BLE continu.

### 3.2 Capteurs et fréquences d'échantillonnage

| Capteur / Composant | Rôle | Configuration recommandée |
| :--- | :--- | :--- |
| **IMU 6 axes** *(obligatoire)* | Orientation 3D, angle de carre, accélérations, vibrations | Accel $\pm 16\,g$, Gyro $\pm 2000\,^\circ/\text{s}$, **échantillonnage interne à $416\text{ Hz}$** ($3,3\text{ V}$) |
| **Baromètre** *(recommandé V1/V2, `BMP390` ou `DPS310`)* | Dénivelé fin ($\approx 3\text{ cm}$), **auto-pause Flash sur télésiège**, hauteur de saut | $10\text{–}25\text{ Hz}$, même bus I²C $3,3\text{ V}$ que l'IMU, conso $< 0,05\text{ mA}$ |
| **LED RGB ou bicolore** *(recommandée dès P1)* | Retour visuel avec gants (*Vert* = prêt, *Rouge* = REC, *Bleu* = BLE, *Orange* = batterie faible) | **Basse tension $3,3\text{ V}$** (même rail que le MCU/IMU : LED RGB cathode/anode commune + résistances série $150\text{–}330\,\Omega$ ou LED bicolore R/V $V_f \approx 2,0\text{–}3,1\text{ V}$ pilotée par GPIO $3,3\text{ V}$, flash court $< 0,2\text{ mA}$ moy.) |
| **Thermistance NTC** *(V2)* | Sécurité de charge batterie | Coupure stricte sous $0\,^\circ\text{C}$ et au-dessus de $45\,^\circ\text{C}$ |
| ~~Magnétomètre~~ | **Exclu** : trop perturbé par les boucles métalliques et fixations | — |
| ~~GPS embarqué~~ | **Exclu** : conso trop élevée ($25\text{–}45\text{ mA}$), mauvaise réception sous le pantalon ; le GPS vient de la montre (COROS/Garmin/Apple Watch) ou du smartphone | — |

**Note critique sur la fréquence ($416\text{ Hz}$) :** pour analyser les vibrations de piste dans la bande $50\text{–}200\text{ Hz}$ (distinction carving vs dérapage) sans repliement spectral (théorème de Nyquist), l'IMU doit tourner à **au moins $416\text{ Hz}$**. Le firmware peut ensuite :
1. Décimer à **$104\text{ Hz}$** pour le flux d'orientation transmis en BLE ;
2. Calculer sur le MCU l'énergie vibratoire (RMS passe-bande $50\text{–}200\text{ Hz}$) sur des fenêtres de $100\text{ ms}$ et l'envoyer comme une métrique légère.

### 3.3 Énergie, froid et autonomie réaliste
- **Batterie :** LiPo $350\text{ mAh}$ minimum.
- **Consommation réelle estimée :** IMU à $416\text{ Hz}$ ($\approx 1,2\text{ mA}$) + MCU/Flash ($\approx 1,5\text{ mA}$) + Radio BLE à $+4\text{ dBm}$ pour traverser les vêtements ($\approx 4\text{–}6\text{ mA}$) = **$7\text{ à }9\text{ mA}$ en continu**.
- **Impact du froid :** à $-10\,^\circ\text{C}$, la capacité utile chute d'environ $40\,\%$ ($\approx 210\text{ mAh}$ exploitables), offrant **22 à 28 heures d'autonomie réelle** (soit 4 journées complètes de ski).
- **Gestion d'énergie :** réveil sur interruption mouvement de l'IMU (*Wake-on-Motion*), mise en veille profonde après 3 minutes d'immobilité.

### 3.4 Mémoire embarquée (Tampon anti-coupure)
- Indispensable dès le MVP : le corps humain absorbe le signal $2,4\text{ GHz}$ (surtout si le téléphone est dans la poche arrière ou un sac à dos).
- À $104\text{ Hz}$ (12 octets/échantillon = $1,25\text{ ko/s}$), les **2 Mo** de la XIAO stockent **~26 minutes** de ski brut, et une flash de **16 Mo** (V2) stocke **plus de 3,5 heures**. Les paquets manqués en temps réel sont re-synchronisés automatiquement dès le retour de la liaison BLE.

---

## 4. Connectivité, iOS et écosystème Strava / Montres

### 4.1 Architecture d'intégration (iPhone, Montre, Strava)
Les applications tierces (Strava, Apple Exercice) n'acceptent pas les profils Bluetooth propriétaires. L'architecture retenue repose sur **trois modes complémentaires** :

1. **Mode Temps Réel (App Slope sur iPhone + Capteurs BLE) :**
   - L'iPhone maintient la connexion BLE avec `SLOPE-L` et `SLOPE-R`, enregistre le GPS haute précision et délivre le feedback audio dans les écouteurs.
   - **Maintien en arrière-plan iOS :** déclaration obligatoire des clés `UIBackgroundModes` (`bluetooth-central` et `location`) et activation de la restauration d'état CoreBluetooth (`CBCentralManagerOptionRestoreIdentifierKey`).
2. **Mode Autonome / Montre (Apple Watch / Garmin) :**
   - Le skieur enregistre sa sortie avec sa montre (Apple Exercice, WorkOutDoors, Garmin) pendant que les capteurs Slope loggent en local sur leur mémoire flash.
   - Après la session, l'app Slope importe l'entraînement via **Apple Santé (HealthKit : `HKWorkout` + `HKWorkoutRoute`)** ou fichier **`.fit`/`.gpx`**, recale les horloges et fusionne les données IMU avec la trace GPS et la fréquence cardiaque de la montre.
   - *Évolution optionnelle :* mini-app compagnon sur Apple Watch agissant comme télécommande (start/stop, affichage du score du dernier virage) sans saturer la bande passante BLE de la montre.
3. **Export vers Strava :**
   - Génération d'un fichier **`.fit`** (standard binaire) incluant la trace GPS, l'altitude, la vitesse et des champs développeur personnalisés (angle de carre max, score Slope, symétrie), puis envoi direct via l'**API Strava (`POST /api/v3/uploads`)**.

### 4.2 Service GATT Bluetooth

| Caractéristique | Propriétés | Contenu |
| :--- | :--- | :--- |
| `Config` | Write | Fréquence ($104/208/416\text{ Hz}$), côté L/R, seuils de veille |
| `LiveData` | Notify | Timestamp local ($\mu\text{s}$) + lot d'échantillons IMU + énergie vibration |
| `Sync` | Write / Notify | Ping-pong d'horodatage pour mesurer la dérive thermique d'horloge |
| `FlashDump` | Write / Notify | Téléchargement des blocs enregistrés hors-ligne |
| `Status` | Read / Notify | Niveau batterie, température NTC, état mémoire, version firmware |

### 4.3 Synchronisation temporelle des deux capteurs
- À $-10\,^\circ\text{C}$, les quartz des deux capteurs dérivent différemment.
- Le téléphone envoie une trame `Sync` **toutes les 10 secondes** (protocole type NTP simplifié) pour calculer en continu l'offset et la dérive d'horloge de chaque capteur et aligner les deux flux à mieux de **$5\text{ ms}$**.

---

## 5. Construction mécanique et environnement

- **Dimensions cibles :** $\approx 50 \times 30 \times 15\text{ mm}$, poids $< 35\text{ g}$.
- **Fixation rigide :** clip mécanique avec patin **TPU haute adhérence** prenant appui sur la partie rigide du collier/boucle de la chaussure (zéro jeu mécanique).
- **Étanchéité V2 (IP67) :**
  - Boîtier deux coques avec joint torique silicone.
  - Vernis de tropicalisation (*conformal coating*) sur le PCB.
  - **Membrane d'équilibrage de pression (type Gore)** indispensable : le passage de $+20\,^\circ\text{C}$ à $-15\,^\circ\text{C}$ crée une dépression interne qui aspire l'humidité à travers les joints sans évent.
  - Pas de bouton mécanique traversant : réveil par secousse et LED RGB visible par transparence.
- **Antenne :** dégagée de toute pièce métallique et de la batterie ; boîtier en plastique pur (pas de filament chargé carbone).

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

### 6.5 Métriques par virage et Score Slope
- **Segmentation :** passages par zéro de $\theta_{\text{carre}}$ avec hystérésis ($\pm 5^\circ$) et durée minimale ($> 0,35\text{ s}$). Découpage en *Initiation*, *Apex*, *Finition*.
- **Indicateurs clés :**
  - **Angle de carre maximal** à l'apex ($^\circ$) et **vitesse de prise de carre** ($^\circ/\text{s}$).
  - **Indice de Carving (pureté) :** ratio énergie haute fréquence ($50\text{–}200\text{ Hz}$) / force centrifuge. Un virage coupé génère peu de vibrations transversales à forte charge ; un virage dérapé génère un bruit vibratoire élevé.
  - **Symétrie G/D :** comparaison des angles max et des durées entre virages gauche et droite.
  - **Fluidité / Rythme :** régularité des durées de transition et accélération verticale d'allègement.

---

## 7. Validation et Roadmap opérationnelle

### 7.1 Protocole de validation terrain

| Critère | Méthode de référence | Objectif |
| :--- | :--- | :--- |
| Détection des virages | Vidéo synchronisée (comptage manuel) | Précision et rappel $> 95\,\%$ |
| Synchro G/D | Choc simultané des deux boots avant la descente | Décalage $< 5\text{ ms}$ |
| Signature Carving vs Dérapage | Descente test alternant virages coupés et dérapés filmés | Séparation nette des distributions RMS $50\text{–}200\text{ Hz}$ |
| Autonomie & Froid | Test en chambre froide / congélateur à $-15\,^\circ\text{C}$ | $> 20\text{ h}$ continues sans coupure |

### 7.2 Planning par phases

| Phase | Durée | Objectifs et livrables |
| :--- | :--- | :--- |
| **P1 – Prototype & Log Terrain** | 2–3 semaines | XIAO nRF52840 Sense à $416\text{ Hz}$, log local sur flash 2 Mo + BLE, fixation rigide sur boot. Collecte des premières descentes couplées au GPS d'une montre/iPhone + vidéo. |
| **P2 – Algorithmes Python** | 3–4 semaines | Scripts d'import (IMU + `.fit`/`.gpx`), auto-alignement PCA, calcul géométrique de l'angle de carre sur pente, validation du détecteur de carving. |
| **P3 – Dual-Sensor & App iOS** | 4–6 semaines | 2ᵉ capteur, synchronisation d'horloge continue, app iOS (Swift ou Flutter) avec mode arrière-plan (`bluetooth-central` + `location`). |
| **P4 – Audio, HealthKit & Strava** | 3–4 semaines | Coaching vocal en direct dans les écouteurs, import Apple Santé, génération de fichiers `.fit` et upload automatique vers Strava. |
| **P5 – PCB Custom (V2)** | 6–8 semaines | Routage KiCad (nRF52840 + ICM-42688-P + Flash 16 Mo + NTC + Pogo pins), assemblage petite série. |
| **P6 – Boîtier IP67 & ML** | Continu | Boîtier étanche avec évent Gore, étiquetage vidéo des virages, entraînement d'un modèle léger (CNN 1D) de classification technique. |

---

## 8. Prochaines actions immédiates (Semaine 1)

1. **Matériel :** commander 2 cartes *Seeed XIAO nRF52840 Sense*, 2 batteries LiPo $350\text{–}400\text{ mAh}$ avec circuit de protection (PCM) et un interrupteur miniature.
2. **Firmware P1 :** développer sous PlatformIO / Zephyr un firmware minimaliste qui échantillonne l'IMU à $416\text{ Hz}$, écrit en continu dans la flash QSPI de 2 Mo (avec bouton/secousse de début et fin de run) et diffuse un flux décimé à $104\text{ Hz}$ en BLE.
3. **Mécanique P1 :** modéliser et imprimer en 3D (PETG + patin TPU) un support rigide venant se bloquer sur la boucle/collier de ta chaussure de ski.
4. **Premier test terrain :** enregistrer 3 descentes filmées (une en virages dérapés, une en carving moyen, une en carving engagé) en parallèle d'un enregistrement GPS sur iPhone ou montre.

---

## 9. Évolutions futures & Nouvelles disciplines (Backlog V2 / P6+)

Ces fonctionnalités exploitent le même matériel IMU 6 axes ($416\text{ Hz}$, $\pm 16\,g$, $\pm 2000\,^\circ/\text{s}$) et viendront enrichir le pipeline algorithmique et l'application mobile après stabilisation du cœur alpin :

- **Détection de chute *(télémétrie / journal de session)* :**
  - *Signature physique :* pic d'impact $> 6\text{–}10\,g$, perte brutale de l'orientation normale du ski, désynchronisation violente G/D (déchaussage) suivie d'une chute de vitesse / immobilité prolongée.
  - *Usage :* comptage et localisation des chutes sur la carte de la journée, analyse de la cause (faute de carre, accrochage) — *non certifié comme dispositif d'appel de secours médical*.
- **Détection de sauts (temps de vol, hauteur, longueur) :**
  - *Signature physique :* phase de micro-gravité ($\|\vec{a}\| < 0,25\,g$) durant $T_{\text{air}} \ge 0,25\text{ s}$ encadrée par l'impulsion d'appel et le pic d'atterrissage.
  - *Estimation métrique :* temps de vol $T_{\text{air}}$ précis à $\pm 10\text{ ms}$, hauteur balistique $h \approx \frac{1}{8} g_0 T_{\text{air}}^2$ (corrigée par la pente de réception $\alpha$) et longueur $L \approx v_{\text{décollage}} \cdot T_{\text{air}}$ via couplage vitesse GPS.
- **Détection des figures freestyle dans les sauts (*180°, 360°, 540°, salto / backflip, grab, etc.*) :**
  - *Rotations aériennes :* intégration du gyroscope 3D ($\pm 2000\,^\circ/\text{s}$ couvre jusqu'à $> 5,5\text{ tours/s}$) sur la fenêtre d'airtime : rotation en lacet ($\Delta\psi \Rightarrow 180^\circ, 360^\circ, 720^\circ\dots$), en tangage/roulis (*frontflip, backflip, cork, misty*), ainsi que détection du sens *regular / switch* au décollage et à la réception.
  - *Grabs & style :* signature de flexion/torsion rapide des chaussures en l'air (ex. *shifty*, *mute / indy / tail / japan grab*), affinable par un modèle ML léger (CNN 1D) entraîné sur clips vidéo étiquetés.
- **Autres types de ski et sports de glisse :**
  - **Ski de randonnée / Peaux de phoque (montée) :** cadence de pas, glisse par foulée, symétrie G/D à la montée, vitesse ascensionnelle ($m/\text{h}$), détection et fluidité des conversions.
  - **Ski de fond (*Classique* & *Skating*) :** temps de glisse sur un ski, angle d'ouverture des skis en *skating* (*V1 / V2 / V2-alterné*), symétrie de poussée, cadence et amplitude en pas alternatif / poussée simultanée.
  - **Freeride / Poudreuse & Bosses :** classification automatique du type de neige (glace, damée, trafollée, poudreuse) via le spectre $50\text{–}200\text{ Hz}$, rythme et absorption verticale en champ de bosses.