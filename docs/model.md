# Modèle Physique, Biomécanique et Algorithmique — Slope

Ce document formalise les équations mathématiques et le pipeline de traitement du signal permettant d'estimer la qualité technique du ski à partir d'un unique IMU 6 axes par chaussure (`SLOPE-L`, `SLOPE-R`) couplé à une trace GPS/barométrique basse fréquence.

---

## 1. Repères géométriques et conventions

Nous définissons quatre repères orthonormés directs (règle de la main droite) :

1. **Repère Capteur $\mathcal{R}_S = (O_S, \vec{x}_S, \vec{y}_S, \vec{z}_S)$** :
   - Lié aux axes physiques de la puce MEMS IMU (LSM6DS3 en V0/V1, ICM-42688-P en V2).
   - Son orientation exacte par rapport à la chaussure dépend de la pose du clip et est **inconnue a priori**.

2. **Repère Chaussure / Ski $\mathcal{R}_B = (O_B, \vec{X}_B, \vec{Y}_B, \vec{Z}_B)$** :
   - $\vec{X}_B$ : axe longitudinal du ski, dirigé **vers l'avant** (spatule).
   - $\vec{Y}_B$ : axe transversal du ski, dirigé **vers la gauche** du skieur.
   - $\vec{Z}_B = \vec{X}_B \times \vec{Y}_B$ : axe quasi-vertical dirigé **vers le haut** (perpendiculaire à la semelle du ski).
   - *Remarque biomécanique* : la tige (collier) de la chaussure possède une inclinaison avant naturelle (*forward lean* $\alpha_{\text{cuff}} \approx 12^\circ\text{–}17^\circ$). Lorsque le skieur est debout à plat au repos, la gravité définit la verticale vraie perpendiculaire à la semelle.

3. **Repère Monde Local $\mathcal{R}_W = (O_W, \vec{E}, \vec{N}, \vec{U})$ (ENU)** :
   - $\vec{E}$ : Est géographique, $\vec{N}$ : Nord géographique, $\vec{U}$ : Haut local (opposé à la gravité $\vec{g} = -g_0 \vec{U}$ avec $g_0 = 9,80665\text{ m/s}^2$).
   - Comme nous n'utilisons **aucun magnétomètre**, le lacet absolu (*yaw*) de l'IMU par rapport au Nord $\vec{N}$ est défini à une constante arbitraire près, puis recalé dynamiquement sur le cap cinématique GPS en descente.

4. **Repère Piste Local $\mathcal{R}_P$** :
   - Défini localement par le vecteur normal sortant à la surface de la neige $\vec{n}_{\text{piste}}$ ($\|\vec{n}_{\text{piste}}\| = 1$, $\vec{n}_{\text{piste}} \cdot \vec{U} > 0$).

---

## 2. Modèle des mesures capteurs et multi-cadencement

À la fréquence interne $f_s = 416\text{ Hz}$ ($\Delta t \approx 2,404\text{ ms}$), l'IMU mesure dans $\mathcal{R}_S$ :

$$
\begin{aligned}
\tilde{\vec{\omega}}_S(t) &= \vec{\omega}_S(t) + \vec{b}_g(T, t) + \vec{\eta}_g(t) \\
\tilde{\vec{a}}_S(t) &= R_{S \leftarrow W}(t)\,\left(\vec{a}_{\text{kin}, W}(t) + g_0 \vec{U}\right) + \vec{b}_a(T) + \vec{\eta}_a(t)
\end{aligned}
$$

où :
- $\vec{a}_{\text{kin}, W} = \dot{\vec{v}}_W$ est l'accélération cinématique réelle dans le repère monde (au repos, $\tilde{\vec{a}}_S$ mesure la réaction du sol $+g_0 \vec{U}$) ;
- $\vec{b}_g(T, t)$ est le biais gyroscopique dépendant de la température $T$ ;
- $\vec{\eta}_g, \vec{\eta}_a$ regroupent le bruit blanc thermique et les vibrations mécaniques ski/neige.

### Séparation spectrale (Architecture $416\text{ Hz} \to 104\text{ Hz}$)
Le signal mécanique d'une chaussure de ski contient deux régimes physiques distincts :
- **Cinématique du skieur ($0\text{–}30\text{ Hz}$)** : mouvements de prise de carre, flexion, allègement et chocs basse fréquence. Un filtre passe-bas d'ordre 2 (Butterworth, $f_c = 30\text{ Hz}$) précède la décimation par $4$ vers **$104\text{ Hz}$** pour le calcul d'orientation.
- **Interaction carre / neige ($50\text{–}190\text{ Hz}$)** : broutement transversal lors du dérapage (*chatter / skidding*) contre glisse propre sur le rail en *carving*. Un filtre passe-bande IIR ($50\text{–}190\text{ Hz}$) extrait l'accélération vibratoire haute fréquence $\vec{a}_{\text{HF}}(t)$, résumée toutes les $N = 40$ mesures ($\approx 96,15\text{ ms}$) ou à chaque trame décimée par son énergie RMS :

$$
E_{\text{vib}}(k) = \sqrt{\frac{1}{N} \sum_{i=0}^{N-1} \left\|\vec{a}_{\text{HF}}(kN - i)\right\|^2}
$$

---

## 3. Auto-calibrage $\mathcal{R}_S \to \mathcal{R}_B$ (Matrice $R_{B \leftarrow S}$)

L'objectif est d'estimer la matrice de rotation constante $R_{B \leftarrow S} \in SO(3)$ sans imposer au skieur un montage parfait sur la chaussure.

### Étape 1 : Axe vertical $\vec{Z}_B$ (Phase statique à plat)
Lors d'une fenêtre immobile **au sol** sur terrain quasi-plat ($\|\tilde{\vec{\omega}}_S\| < \omega_{\text{stat}}$ et variance de $\tilde{\vec{a}}_S$ faible pendant $\ge 2\text{ s}$, en excluant les phases assises en remontée mécanique lorsque le GPS est disponible, car les jambes pendantes ou verticales en télécabine/pause déplacent $\vec{Z}_B$ de $7^\circ\text{ à }19^\circ$) :
1. Le biais gyroscopique initial est estimé : $\hat{\vec{b}}_g = \langle \tilde{\vec{\omega}}_S \rangle$.
2. Le vecteur vertical unitaire exprimé dans $\mathcal{R}_S$ vaut :

$$
\hat{\vec{z}}_B^{(S)} = \frac{\langle \tilde{\vec{a}}_S \rangle}{\|\langle \tilde{\vec{a}}_S \rangle\|}
$$

### Étape 2 : Axe longitudinal $\vec{X}_B$ par PCA (Premiers virages)
Durant les phases de glisse (`SKIING`), le mouvement angulaire dominant de la chaussure est le basculement d'une carre à l'autre (**roulis** autour de $\vec{X}_B$), combiné à du lacet autour de $\vec{Z}_B$, tandis que le tangage relatif reste faible. Lorsque la trace GPS est disponible, la PCA est **restreinte au masque `SKIING`** afin d'exclure les phases de marche (fort tangage autour de $\vec{Y}_B$) et de télésiège : sur données terrain, ce filtrage fait passer le ratio de variance expliquée $\lambda_1 / (\lambda_1 + \lambda_2)$ de $0{,}62$ à **$0{,}74\text{–}0{,}78$**.

> **Port inversé G/D en mono-capteur :** le flag `SLOPE-R` / `SLOPE-L` n'affecte pas la calibration $R_{B \leftarrow S}$ ni le signe de $\theta_{\text{carre}}$ en mode mono-capteur (validé sur neige à Gryon avec `SLOPE-R` porté sur la chaussure gauche : corrélation positive entre $\theta_{\text{carre}}$ et $-\dot{\psi}_{\text{GPS}}$). Le côté n'intervient que pour l'attribution ski extérieur / intérieur en mode bi-capteurs.

1. On projette les vitesses angulaires corrigées $\vec{\omega}_S(k) = \tilde{\vec{\omega}}_S(k) - \hat{\vec{b}}_g$ orthogonalement à $\hat{\vec{z}}_B^{(S)}$ :

$$
\vec{\omega}_{\perp}^{(S)}(k) = \vec{\omega}_S(k) - \left(\vec{\omega}_S(k) \cdot \hat{\vec{z}}_B^{(S)}\right) \hat{\vec{z}}_B^{(S)}
$$

2. On sélectionne les instants actifs de transition de carre ($\|\vec{\omega}_{\perp}^{(S)}(k)\| > 0,5\text{ rad/s}$) et on calcule la matrice de covariance $3 \times 3$ :

$$
C_{\omega} = \frac{1}{M} \sum_{k=1}^{M} \vec{\omega}_{\perp}^{(S)}(k) \left(\vec{\omega}_{\perp}^{(S)}(k)\right)^\top
$$

3. Le vecteur propre unitaire $\vec{u}_1$ associé à la plus grande valeur propre $\lambda_1$ de $C_{\omega}$ donne la direction de l'axe longitudinal : $\hat{\vec{x}}_B^{(S)} = \pm \vec{u}_1$.

### Étape 3 : Levée d'ambiguïté de signe ($180^\circ$)
La PCA détermine une droite non orientée ($\pm \vec{u}_1$). On fixe le signe positif vers l'avant par deux critères concordants :
- **Critère dynamique** : lors de la mise en mouvement depuis l'arrêt en haut de piste, l'accélération initiale projetée sur $\hat{\vec{x}}_B^{(S)}$ est positive.
- **Critère géométrique (secours)** : si l'orientation approximative du boîtier sur le collier est connue (LED vers le haut/extérieur), ou par corrélation du signe de vitesse de lacet $\omega_{Z_B}$ avec le taux de changement de cap GPS $\dot{\psi}_{\text{GPS}}$ : en virage à gauche ($\dot{\psi}_{\text{GPS}} > 0$ en convention ENU), le ski roule sur sa carre gauche ($\phi_{\text{roll}} < 0$ ou $> 0$ selon convention) — plus directement, la cinématique d'un virage coupé impose $\omega_{\text{yaw}} \text{ et } \theta_{\text{carre}}$ cohérents avec la courbure GPS $\kappa = \dot{\psi}_{\text{GPS}} / v$.

Enfin, $\hat{\vec{y}}_B^{(S)} = \hat{\vec{z}}_B^{(S)} \times \hat{\vec{x}}_B^{(S)}$, et :

$$
R_{B \leftarrow S} = \begin{bmatrix} \left(\hat{\vec{x}}_B^{(S)}\right)^\top \\ \left(\hat{\vec{y}}_B^{(S)}\right)^\top \\ \left(\hat{\vec{z}}_B^{(S)}\right)^\top \end{bmatrix}
$$

Toutes les mesures sont désormais exprimées dans $\mathcal{R}_B$ : $\vec{\omega}_B = R_{B \leftarrow S}(\tilde{\vec{\omega}}_S - \hat{\vec{b}}_g)$ et $\vec{a}_B = R_{B \leftarrow S}\tilde{\vec{a}}_S$.

---

## 4. Estimation d'attitude 3D sous accélération centripète

En virage coupé de rayon $R = 12\text{ m}$ à $v = 15\text{ m/s}$ ($54\text{ km/h}$), l'accélération centripète vaut $a_c = v^2 / R = 18,75\text{ m/s}^2 \approx 1,91\,g$. La norme mesurée par l'accéléromètre atteint $\sqrt{g_0^2 + a_c^2} \approx 2,15\,g$ et pointe dans l'axe de la jambe fléchie (**pendule inversé équilibré**) ! Un filtre naïf conclurait que l'angle de carre est de $0^\circ$.

### Filtre de Mahony / Madgwick à gain adaptatif
L'orientation de la chaussure dans $\mathcal{R}_W$ est représentée par le quaternion unitaire $q_{W \leftarrow B} = [q_w, q_x, q_y, q_z]$.

1. **Propagation gyroscopique pure ($104\text{ Hz}$ ou $416\text{ Hz}$)** :

$$
\dot{q} = \frac{1}{2} q \otimes [0, \omega_{X_B}, \omega_{Y_B}, \omega_{Z_B}]
$$

2. **Pondération dynamique du rappel gravitaire** :
   On définit l'écart relatif à la gravité :

$$
\epsilon_a(t) = \frac{\left|\|\vec{a}_B(t)\| - g_0\right|}{g_0}
$$

   Le gain de correction accélérométrique $\beta(t)$ décroît exponentiellement dès que $\|\vec{a}_B\|$ s'écarte de $1\,g$ ou que la vitesse angulaire est élevée :

$$
\beta(t) = \beta_0 \cdot \exp\!\left(-\frac{\epsilon_a(t)^2}{2 \sigma_a^2}\right)
$$

   avec typiquement $\beta_0 = 0,05$ et $\sigma_a = 0,08$. Ainsi :
   - **En transition entre deux virages** (phase d'allègement/inflexion où $a_c \to 0$) et **en ligne droite**, l'accéléromètre recale la verticale sans subir la force centrifuge.
   - **À l'apex du virage** ($a_c$ fort), l'intégration gyroscopique assure une précision angulaire $< 0,5^\circ$ sur la durée d'un virage ($1\text{ à }3\text{ s}$).

3. **Recalage continu du biais gyroscopique (ZUPT)** :
   À chaque arrêt en bas de piste ou sur télésiège quasi-stationnaire, $\hat{\vec{b}}_g$ est ré-estimé par filtre exponentiel pour compenser la dérive thermique due au refroidissement du capteur.

4. **Alignement du lacet ($\psi$) sur la trajectoire GPS** :
   En phase de descente ($v_{\text{GPS}} > 2\text{ m/s}$), la projection horizontale moyenne de $\vec{X}_B$ sur une fenêtre glissante de plusieurs virages (ou entre deux inflexions) est alignée lentement sur le vecteur vitesse horizontale GPS $\vec{v}_{\text{horiz}}$ afin d'annuler la dérive de lacet gyroscopique.

---

## 5. Calcul géométrique 3D exact de l'angle de carre ($\theta_{\text{carre}}$)

### Pourquoi la formule naïve échoue
Sur une piste inclinée d'un angle de pente $\alpha$ (ex. $\alpha = 25^\circ$, piste rouge/noire) :
- Si le skieur descend **droit dans la pente** (trace directe) les skis à plat sur la neige : son tangage vaut $-25^\circ$, son roulis horizon vaut $0^\circ$, et son **angle de carre réel vaut $0^\circ$**.
- Si le skieur **traverse horizontalement** la piste les skis à plat sur la neige : son roulis horizon vaut $25^\circ$, mais son **angle de carre réel vaut toujours $0^\circ$**.
- Si le skieur traverse horizontalement en mettant ses skis à l'horizontale pour mordre la pente : son roulis horizon vaut $0^\circ$, mais son **angle de carre réel vaut $25^\circ$**.

### Formulation vectorielle exacte dans $\mathcal{R}_W$ (ENU)

#### 1. Normale locale à la piste $\vec{n}_{\text{piste}}$
La normale locale $\vec{n}_{\text{piste}}$ est déterminée par ordre de priorité de source :
1. **Source prioritaire — MNT open data + pistes OSM** (*swissALTI3D* en Suisse, *Copernicus DEM* ailleurs, idéalement mis en cache local par station $\approx 2\text{–}5\text{ Mo}$) : fournit le gradient topographique 2D local exact $(\nabla_E z, \nabla_N z)$ point par point (sans retard sur les murs ni dévers manqué), ainsi que la difficulté officielle de la piste (verte / bleue / rouge / noire) et le caractère hors-piste via OpenStreetMap.
2. **Source de repli (*fallback*) — Régression GPS + baromètre `BMP390` glissante** : si aucun MNT n'est disponible, on ajuste le plan $z(E, N) = z_0 + p_E E + p_N N$ sur une fenêtre glissante de $8\text{ à }15\text{ s}$ couvrant au moins deux virages complets (gauche + droite) :

$$
\vec{n}_{\text{piste}} = \frac{[-p_E,\; -p_N,\; 1]^\top}{\sqrt{p_E^2 + p_N^2 + 1}}
$$

*(Limites physiques du fallback GPS/baro par rapport au MNT :
- **1D vs 2D (dévers / traversée)** : le `BMP390` offre une précision relative $\approx 1\text{ cm}$ idéale pour nettoyer $\dot{z}$, la VAM rando et l'auto-pause télésiège, mais ne mesure $z(t)$ que sur la trajectoire 1D parcourue ; en traversée à plat ($\dot{z} = 0$), il ne peut pas voir la pente transversale.
- **Lissage spatial** : à $15\text{ m/s}$, une fenêtre de $8\text{–}15\text{ s}$ couvre $120\text{ à }225\text{ m}$ sur lesquels la pente réelle varie.
- **Effet Bernoulli à haute vitesse** : à $20\text{ m/s}$ ($72\text{ km/h}$), la pression dynamique $\frac{1}{2}\rho v^2 \approx 200\text{ Pa}$ ($\approx 18\text{ m}$ d'altitude apparente) peut perturber le baromètre en cas de turbulences autour du collier/pantalon.
L'incertitude de pente du mode fallback doit donc dégrader l'indice de qualité $Q$ du diagnostic.)*

Dans tous les cas, si la ligne de plus grande pente descend vers l'azimut $\psi_{\text{pente}}$ avec une inclinaison $\alpha \ge 0$ :

$$
\vec{n}_{\text{piste}} = \begin{bmatrix}
\sin\alpha \, \sin\psi_{\text{pente}} \\
\sin\alpha \, \cos\psi_{\text{pente}} \\
\cos\alpha
\end{bmatrix}_{\text{ENU}}
$$

*(Vérification : si la pente descend plein Nord ($\psi_{\text{pente}} = 0$), l'altitude décroît vers $+N$, donc la normale sortante penche vers $+N$ : $[\,0, \sin\alpha, \cos\alpha\,]^\top$.)*

> **Limite physique de mesure (boot vs carre) :** le capteur étant fixé sur le collier de la chaussure, $\theta_{\text{carre}}$ mesure l'inclinaison du collier/tibia et non directement celle de la carre du ski (soumise au jeu chausson/coque, au flex latéral et à la torsion du ski). Cet écart systématique doit être quantifié en validation terrain avec un IMU de référence collé directement sur le ski et de la vidéo.

#### 2. Projection dans le plan transversal au ski
Soit $\hat{\vec{u}}_B = R_{W \leftarrow B}\,\vec{X}_B$ la direction longitudinale unitaire du ski dans $\mathcal{R}_W$, et $\hat{\vec{z}}_B = R_{W \leftarrow B}\,\vec{Z}_B$ la normale à la semelle du ski.

On projette la normale à la piste $\vec{n}_{\text{piste}}$ et l'axe haut de la chaussure $\hat{\vec{z}}_B$ dans le **plan $\Pi_\perp$ orthogonal à l'axe longitudinal du ski $\hat{\vec{u}}_B$** :

$$
\vec{n}_{\perp} = \frac{\vec{n}_{\text{piste}} - (\vec{n}_{\text{piste}} \cdot \hat{\vec{u}}_B)\,\hat{\vec{u}}_B}{\left\|\vec{n}_{\text{piste}} - (\vec{n}_{\text{piste}} \cdot \hat{\vec{u}}_B)\,\hat{\vec{u}}_B\right\|}
$$

*(Notons que $\hat{\vec{z}}_B$ appartient déjà à $\Pi_\perp$ car $\hat{\vec{z}}_B \perp \hat{\vec{u}}_B$.)*

#### 3. Angle de carre signé $\theta_{\text{carre}}$
L'angle de carre signé autour de l'axe d'avancement $\hat{\vec{u}}_B$ est donné sans singularité par `atan2` :

$$
\theta_{\text{carre}} = \operatorname{atan2}\!\left(\left(\vec{n}_{\perp} \times \hat{\vec{z}}_B\right) \cdot \hat{\vec{u}}_B,\; \vec{n}_{\perp} \cdot \hat{\vec{z}}_B\right)
$$

**Convention de signe :**
- $\theta_{\text{carre}} = 0^\circ$ : semelle du ski parfaitement à plat sur la surface locale de la piste.
- $\theta_{\text{carre}} > 0$ : basculement vers la droite ($\hat{\vec{z}}_B$ s'incline vers $-\vec{Y}_B$, prise de **carre droite** $\Rightarrow$ virage à droite).
- $\theta_{\text{carre}} < 0$ : basculement vers la gauche ($\hat{\vec{z}}_B$ s'incline vers $+\vec{Y}_B$, prise de **carre gauche** $\Rightarrow$ virage à gauche).

---

## 6. Segmentation d'état et découpage des virages

### 6.1 Classification d'activité (Machine à états) et détection des pas de marche
Sur fenêtres glissantes de $2\text{ s}$ :
1. **Immobile (`IDLE`)** : $\|\vec{\omega}_B\|_{\text{RMS}} < 0,08\text{ rad/s}$ et $v_{\text{GPS}} < 0,8\text{ m/s}$.
2. **Remontée mécanique (`LIFT`)** : $\Delta z / \Delta t > +0,4\text{ m/s}$, vitesse régulière $2\text{–}7\text{ m/s}$, faible variance angulaire et faible $E_{\text{vib}}$ (médiane terrain $\approx 16\text{ mg}$).
3. **Marche (`WALK`)** : chocs périodiques à $1,5\text{–}2,5\text{ Hz}$ sur $a_{Z_B}$, $v_{\text{GPS}} < 2,2\text{ m/s}$.
4. **Descente (`SKIING`)** : $\Delta z / \Delta t < -0,3\text{ m/s}$ ou $v_{\text{GPS}} > 2,5\text{ m/s}$ avec activité angulaire significative.

#### Détection dédiée des pas de marche en chaussures de ski (`detect_walking_steps`)
Validée sur la première sortie terrain complète (Gryon, 25 déc. 2026), la marche en chaussures de ski présente une signature cyclique très nette :
1. **Phase de balancement avant (*swing*)** : rotation négative autour de l'axe transversal $\vec{Y}_B$ ($\omega_{Y_B} \le -1{,}4\text{ rad/s}$, pic typique $-155\text{ à }-270\,^\circ/\text{s}$) sur $0{,}08\text{ à }0{,}70\text{ s}$, alors que la chaussure ne touche plus la neige ($E_{\text{vib}} < 80\text{ mg}$, médiane $\approx 10\text{ mg}$).
2. **Choc talon (*heel strike*)** : pic d'accélération $\|\vec{a}\|/g_0 \ge 1{,}35\,g$ (typiquement $2{,}5\text{–}5\,g$) dans les $0{,}55\text{ s}$ suivant le pic de balancement.
3. **Filtrage en séquences rythmiques** : regroupement en blocs d'au moins $2$ foulées consécutives espacées de $0{,}65\text{ à }2{,}8\text{ s}$ (soit une cadence bipède typique de $75\text{–}105\text{ pas/min}$ ; en mono-capteur, $1\text{ foulée du pied équipé} = 2\text{ pas}$).
4. **Discrimination ski / marche** : la vitesse GPS est bornée ($v \le 2{,}5\text{ m/s}$) et, en mode IMU seul, les fenêtres de glisse continue à forte vibration neige ($E_{\text{vib,moy 1.5s}} \ge 300\text{ mg}$) sont exclues.

### 6.2 Détection et phases d'un virage
En état `SKIING`, $\theta_{\text{carre}}(t)$ est filtré à $8\text{ Hz}$ pour la segmentation :
- Une **transition (changement de carre)** est validée lorsque $\theta_{\text{carre}}(t)$ franchit une bande d'hystérésis $\pm \theta_{\text{hyst}}$ ($\theta_{\text{hyst}} = 5^\circ$) et que la demi-arche dure entre $T_{\min} = 0,35\text{ s}$ et $T_{\max} = 8,0\text{ s}$ (exclusion des longues traversées plates) avec $|\theta_{\text{carre}}|_{\max} \ge 12^\circ$.
- **Score de rythme robuste** : sur une journée complète ($\ge 6$ virages), la régularité des durées utilise un estimateur robuste basé sur l'écart interquartile ($1 - 0{,}7413 \cdot \text{IQR}(T) / \operatorname{median}(T)$) afin qu'une traversée atypique ne fasse pas chuter le score à $0\,\%$.
- Chaque virage $j$ sur $[t_{\text{start}}, t_{\text{end}}]$ est découpé en 3 phases :
  1. **Initiation** ($t_{\text{start}} \to t_{50\%\uparrow}$) : engagement précoce sur la nouvelle carre.
  2. **Apex / Conduite** ($t_{50\%\uparrow} \to t_{50\%\downarrow}$) : zone autour de $|\theta_{\text{carre}}|_{\max}$ où la charge centrifuge est maximale.
  3. **Finition / Relâchement** ($t_{50\%\downarrow} \to t_{\text{end}}$) : transfert progressif vers la transition suivante.

---

## 7. Métriques biomécaniques et Score Slope (Ski de piste)

### 7.1 Features extraites par virage
Pour chaque virage $j$ (et en fusionnant `SLOPE-L` + `SLOPE-R` en mode 2 capteurs avec un décalage d'horloge $< 10\text{ ms}$, idéalement $< 5\text{ ms}$) :

| Métrique | Symbole / Formule | Interprétation technique |
| :--- | :--- | :--- |
| **Angle de carre max** | $\theta_{\max} = \max_{t \in \text{virage}} \lvert\theta_{\text{carre}}(t)\rvert$ | Engagement géométrique, toujours interprété **selon le niveau et la pente** (ex. $40^\circ$ est excellent pour un intermédiaire et moyen pour un expert). |
| **Ski extérieur / intérieur** *(2 capteurs)* | Extérieur = pied ayant le plus grand $\lvert\theta\rvert$ et la plus forte charge $\lVert\vec{a}\rVert$ | Identifie la jambe porteuse et permet l'analyse du parallélisme et de l'appui extérieur. |
| **Vitesse de prise de carre** | $\dot{\theta}_{\text{init}} = \max_{t \in \text{init}} \left\lvert\frac{d\theta_{\text{carre}}}{dt}\right\rvert$ | Rapidité et netteté du basculement d'une carre à l'autre ($^\circ/\text{s}$). |
| **Engagement relatif (ligne de pente)** | $t_{\text{engage}} = \dfrac{t_{\lvert\theta\rvert > 15^\circ} - t_{\text{ligne\_de\_pente}}}{T_{\text{virage}}}$ | $t_{\text{ligne\_de\_pente}}$ est l'instant où le cap du ski égale l'azimut de pente $\psi_{\text{pente}}$. Une valeur $> 0$ indique une carre engagée **après** la ligne de pente (initiation tardive). Pondérée par la qualité GPS (dérive de cap sans magnétomètre). |
| **Ratio de dérapage (géométrique)** | $\rho_{\text{skid}} = \dfrac{R_{\text{mesuré}}}{r_{\text{sidecut}} \cdot \cos\theta}$ avec $R_{\text{mesuré}} = \dfrac{v^2}{a_{\text{lat}}}$ | Complète $I_{\text{carve}}$ (nécessite le rayon du ski $r_{\text{sidecut}}$, corrigible de la flexion). En carving pur, $\rho_{\text{skid}} \approx 1$ ; en dérapage, $\rho_{\text{skid}} \gg 1$. $v$ provient du Doppler GPS et $a_{\text{lat}}$ de l'accélération cinématique dans le plan de la piste (recoupable par $v / \lvert\vec{\omega}_W \cdot \vec{n}_{\text{piste}}\rvert$). |
| **Indice de Carving (vibratoire)** | $I_{\text{carve}} = \operatorname{clip}\!\left(1 - \dfrac{E_{\text{vib}}}{\gamma \cdot \lVert\vec{a}_{\text{norm}}\rVert \cdot f_v},\; 0, 1\right)$ avec $\gamma = 1{,}15$ et $f_v = \operatorname{clip}(v/10, 0{,}6, 1{,}8)$ | Recalibré sur vraie neige hivernale (Gryon : repos $8\text{ mg}$, télésiège $16\text{ mg}$, glisse lente $181\text{ mg}$, moyenne $701\text{ mg}$, rapide $1013\text{ mg}$ ; ratio $E_{\text{vib}}/\|\vec{a}\|$ de $0{,}32$ en carving propre à $>1{,}15$ en dérapage). L'ancien seuil synthétique $\gamma = 0{,}22$ saturait à $0\,\%$ sur vraie neige. |
| **Écart de carres à l'apex** *(2 capteurs)* | $\Delta\theta_{\text{apex}} = \lvert\theta_{\text{ext,apex}} - \theta_{\text{int,apex}}\rvert$ | Détecte le ski intérieur laissé à plat (A-frame) ou le chasse-neige. |
| **Temps à plat (transition)** | $t_{\text{flat}} = \text{durée continue avec } \lvert\theta_{\text{carre}}\rvert < 5^\circ$ | Mesuré à cheval sur la transition entre deux virages consécutifs. Un plateau long signale une transition lente. |
| **Tangage du tibia (Fore/Aft)** | $\Delta\phi_{\text{tibia,apex}} = \phi_{\text{tibia,apex}} - \phi_{\text{tibia,statique}}$ | Tangage à l'apex relatif à la posture statique d'étalonnage ; nettement négatif $\Rightarrow$ position reculée (*backseat*). |
| **Progressivité de charge** | $t_{\text{rise}} = t_{\lVert\vec{a}\rVert_{\max}} - t_{\text{start}}$ et régularité (jerk) de $\lVert\vec{a}\rVert$ | Mesure la progressivité de mise en pression vs appuis saccadés. |
| **Symétrie Gauche / Droite** | $S_{G/D} = 1 - \dfrac{\left\lvert\bar{\theta}_{\max, G} - \bar{\theta}_{\max, D}\right\rvert}{\max(\bar{\theta}_{\max, G}, \bar{\theta}_{\max, D})}$ | Équilibre technique entre virages gauche et droit ($100\,\%$ = symétrie parfaite). |
| **Contexte du virage** | $(v_{\text{moy}},\; \alpha_{\text{pente}},\; T_{\text{virage}},\; \text{neige})$ | Indispensable pour normaliser les seuils et comparer à pente/vitesse comparables. |

### 7.2 Score Slope : transparence, calibration et sécurité
Pour une piste donnée, le **Score Slope** agrège quatre piliers pondérés :

$$
\text{Score}_{\text{Slope}} = 100 \times \left(w_{\text{angle}} \, \tilde{S}_{\text{angle}} + w_{\text{carve}} \, \tilde{S}_{\text{carve}} + w_{\text{transition}} \, \tilde{S}_{\text{transition}} + w_{\text{sym}} \, \tilde{S}_{\text{symétrie}}\right)
$$

avec des poids initiaux $(0{,}30,\; 0{,}30,\; 0{,}20,\; 0{,}20)$ à calibrer empiriquement contre les notes de plusieurs moniteurs (en vérifiant leur accord inter-juges).

**Règles de conception impératives :**
1. **Sous-scores toujours visibles :** un score agrégé unique masque le diagnostic ; les 4 sous-scores $\tilde{S}_i$ sont systématiquement exposés.
2. **Normalisation contextuelle :** chaque sous-score est normalisé par la difficulté de pente $\alpha$ et comparé à la cible du **niveau suivant**, pas à un idéal expert universel.
3. **Sécurité (garde-fou anti-surrégime) :** ne jamais récompenser la vitesse brute ni l'angle de carre brut de manière non bornée. La contribution $\tilde{S}_{\text{angle}}$ est **plafonnée selon le niveau du skieur** (ex. cible plafonnée à $25^\circ$ niveau 1, $38^\circ$ niveau 2, $52^\circ$ niveau 3, $65^\circ$ niveau 4) afin de ne pas inciter à dépasser ses limites.

---

## 8. De la mesure au conseil : Moteur de diagnostic (Ski de piste)

### 8.1 Principes directeurs
- **Contexte d'abord :** discipline, niveau (1 à 4), pente, vitesse, type de neige.
- **Diagnostic par règles avant tout ML :** chaque défaut technique correspond à une signature physique explicable et auditable.
- **Priorisation stricte :** **un seul point à travailler (focus) et un point fort** par run ou par journée.
- **Garde-fou qualité ($Q \in [0, 1]$) :** si le GPS est dégradé, s'il y a moins de $6$ virages valides, si la synchro bi-pieds dépasse $10\text{ ms}$ ou si la pente est mal connue, $Q \to 0$ : **mieux vaut ne rien dire que donner un conseil erroné**.

### 8.2 Niveau du skieur (1 à 4)
Le niveau déclaré initialement ($1 = \text{Débutant}$, $2 = \text{Intermédiaire}$, $3 = \text{Avancé}$, $4 = \text{Expert}$) est ajusté automatiquement au fil des runs à partir de la médiane de $\theta_{\max}$, du ratio de dérapage $\rho_{\text{skid}}$ et de la vitesse à pente égale.
- **Niveau 1 (Débutant) :** ne pas donner de feedback sur l'angle de carre ; privilégier la régularité, l'équilibre avant/arrière et la fluidité de transition.
- **Niveaux 2 à 4 :** activation progressive des règles d'engagement de carre, de parallélisme et de timing par rapport à la ligne de pente.

### 8.3 Règles de départ (hypothèses à calibrer sur terrain)

| Défaut | Feature principale | Seuil initial | Diagnostic probable | Conseil type (repère externe + exercice) |
| :--- | :--- | :--- | :--- | :--- |
| **Dérapage** (`derapage`) | $\rho_{\text{skid}}$ (et $E_{\text{vib}}$ élevé, $\theta_{\max}$ faible) | $> 1{,}3 \times \text{baseline propre}$ | Carre insuffisamment engagée, talons qui chassent | *« Cherche à laisser deux rails fins dans la neige. »* Exercice : virages longs sur pente douce sans bruit de dérapage. |
| **Engagement tardif** (`engagement_tardif`) | $t_{\text{engage}}$ | $> 0{,}05$ | $\theta_{\max}$ correct mais atteint après la ligne de pente | *« Commence à basculer dès que les spatules pointent vers le bas. »* Exercice : virages en C avec mise sur la carre avant la ligne de pente. |
| **Ski intérieur à plat** (`ski_int_plat`) | $\Delta\theta_{\text{apex}}$ *(2 capteurs)* | $> 15^\circ$ *(niveau $\ge 3$)* | A-frame, ski intérieur peu incliné | *« Dessine deux traces parallèles en laissant le genou et le pied intérieurs rentrer vers l'intérieur du virage. »* |
| **Transition lente** (`transition_lente`) | $t_{\text{flat}}$ | $> 0{,}30\text{ s}$ | Plateau long à $\approx 0^\circ$ entre deux virages | *« Enchaîne sans pause à plat d'une carre à l'autre. »* Exercice : virages courts rythmés sur piste bleue. |
| **Position reculée** (`position_reculee`) | $\Delta\phi_{\text{tibia,apex}}$ | $> 1{,}5\,\sigma$ sous la baseline | Appui talons / *backseat* | *« Garde le contact constant des tibias contre la languette de la chaussure. »* |
| **Charge saccadée** (`charge_saccadee`) | Progressivité / jerk de $\|\vec{a}\|$ | Écart élevé vs baseline | Pression brutale, peu progressive | *« Construis la pression doucement jusqu'au bas du C, comme sur un ressort. »* |
| **Asymétrie G/D** (`asymetrie`) | $S_{G/D}$ | $< 0{,}85$ | Engagement déséquilibré gauche vs droite | *« Cherche la même courbe et la même trace du côté le plus faible. »* |

### 8.4 Score de priorité d'un défaut
Pour chaque règle $r$, on calcule sur chaque virage $j$ une sévérité continue $s_r(j) = \sigma\!\left(k_r (x_j - \tau_r)\right) \in (0, 1)$ avec $\sigma(z) = (1 + e^{-z})^{-1}$, puis :

$$
\text{Priorité}(r) = \operatorname{median}_j\big(s_r(j)\big) \times \underbrace{\frac{1}{N}\sum_{j=1}^N \mathbb{1}\!\left[s_r(j) > 0{,}5\right]}_{\text{persistance (défaut récurrent)}} \times w_r(\text{niveau}) \times c_r \times Q_r
$$

où $w_r(\text{niveau}) \in [0, 1]$ est l'importance pédagogique au niveau du skieur, $c_r \in (0, 1]$ la facilité à corriger, et $Q_r \in [0, 1]$ la qualité spécifique des capteurs alimentant la règle $r$ (ex. $Q_{\text{engagement\_tardif}}$ inclut la qualité GPS ; $Q_{\text{ski\_int\_plat}}$ inclut la qualité de synchro L/R). Seul le défaut de priorité maximale (au-dessus d'un seuil minimal d'activation) est retenu comme **focus unique**.

### 8.5 Formulation et rythme du feedback
- **Repère externe + chiffres du run :** privilégier des consignes orientées sur l'effet dans la neige (*« dessine un C »*, *« deux rails fins »*) plutôt que purement anatomiques, ancrées dans les mesures réelles du run (*« Sur 14 virages, 9 engagent la carre après la ligne de pente. Essaie de basculer dès que les skis pointent vers le bas. »*).
- **Pendant le run (audio temps réel) :** au plus **1 message toutes les $30\text{ s}$**, déclenché uniquement si un défaut persiste sur $\ge 4$ virages consécutifs avec une qualité $Q$ élevée.
- **Après le run :** 1 focus prioritaire (avec exercice), 1 point fort, et la frise chronologique des virages.
- **Sur plusieurs jours :** suivi de tendance de chaque métrique par rapport à la **baseline personnelle** du skieur.

---

## 9. Adaptation multi-disciplines et détection automatique du mode

Le mode de discipline peut être choisi manuellement avant la sortie, puis **suggéré automatiquement** à partir des signatures cinématiques et cartographiques :
- Périodicité régulière $1\text{–}2\text{ Hz}$ sans perte nette d'altitude $\Rightarrow$ **Ski de fond** ;
- Longue montée continue ($\Delta z > 0$, cadence régulière) suivie d'une descente $\Rightarrow$ **Rando** ;
- Position hors tracés balisés OpenStreetMap en descente $\Rightarrow$ **Freeride / Hors-piste**.

| Discipline | Métriques clés | Pièges physiques et adaptations requises |
| :--- | :--- | :--- |
| **Piste** *(§ 7–8)* | Carving ($\rho_{\text{skid}}, I_{\text{carve}}$), rythme, $t_{\text{engage}}$ vs ligne de pente, symétrie, parallélisme | Normaliser systématiquement par la pente $\alpha$ et plafonner selon le niveau. |
| **Freeride** *(§ 9.1)* | Contrôle de vitesse, régularité du rythme, proxy neige via $E_{\text{vib}}$, sauts-virages, drops, stabilité | Pas de piste OSM ; $I_{\text{carve}}$ n'a plus de sens en poudre ; ne pas pénaliser dérapage/pivot. |
| **Freestyle** *(§ 9.2)* | $T_{\text{air}}$, $h \approx g_0 T_{\text{air}}^2/8$, rotation 3D (flat spin / off-axis), qualité de réception, bosses | En rotation, $\omega^2 r$ masque l'apesanteur ; saturation $\ge 16\,g$ ; grabs non fiables sur boot. |
| **Rando** *(§ 9.3)* | Montée : VAM ($m/\text{h}$, baro), cadence, conversions, transitions, portage. Descente : freeride/piste | En mode marche le collier bouge $\Rightarrow$ $R_{B \leftarrow S}$ ski invalide ; passer en mode éco ($52\text{ Hz}$). |
| **Fond classique** *(§ 9.4)* | Phases poussée (ZUPT) / glisse / retour, cadence, % glisse, longueur de cycle, symétrie G/D | Talon libre sur la boot ; bâtons non mesurés $\Rightarrow$ comparaison intra-skieur uniquement. |
| **Fond skating** *(§ 9.5)* | *Gear* (`V1`/`V2`/`V2A`), carre de poussée, glisse à plat ($\theta \approx 0^\circ$), transfert de poids | Angle en V peu fiable sans magnétomètre (cap vs trajectoire GPS = expérimental). |

---

### 9.1 Freeride (Hors-piste / Poudre)

- **Topographie et qualité ($Q$) :** aucune piste balisée de référence ; la pente $\alpha$ et l'exposition proviennent **uniquement du MNT**. En forêt dense ou en couloir encaissé, la réception GPS se dégrade fortement : le facteur $Q$ doit chuter en conséquence pour éviter tout diagnostic hasardeux.
- **Adaptation du modèle vibratoire :** en neige poudreuse, le broutement $50\text{–}190\text{ Hz}$ disparaît presque complètement $\Rightarrow$ **$I_{\text{carve}}$ perd toute pertinence**. L'énergie haute fréquence $E_{\text{vib}}$ (normalisée par la vitesse $v$) sert alors de **proxy du type de neige** ($\text{poudre} \ll \text{neige dure / croûtée}$) afin d'adapter les règles. **Ne jamais pénaliser le dérapage ni le pivot**, qui sont des techniques de contrôle légitimes en hors-piste.
- **Métriques de contrôle :**
  - **Régularité du rythme :** coefficient de variation $\text{CV}(T_{\text{virage}})$ de la durée des virages ;
  - **Stabilité de la vitesse** et détection des longs passages en ligne droite (*straight-lining*) ;
  - **Oscillation du tangage** (stabilité avant/arrière en neige changeante) ;
  - **Sauts-virages (*jump turns*) :** détection d'une courte phase aérienne couplée à une rotation en lacet de $90^\circ\text{–}180^\circ$ sur forte pente ($\alpha$ élevée) ;
  - **Drops :** même détecteur de saut que pour le freestyle (§ 9.2), incluant stabilité et amortissement à la réception.
- **Détection de chutes (télémétrie uniquement) :** choc élevé ($\ge 6\,g$) suivi d'une immobilité prolongée ($\ge 3\text{ s}$). **Garde-fou pré-impact obligatoire (retour terrain)** : le skieur doit être en phase active `SKIING` dans les $1{,}5\text{ s}$ précédant l'impact ($\ge 30\,\%$ en `SKIING`, ou $v \ge 2{,}5\text{ m/s}$, ou $\omega_{\text{RMS}} \ge 0{,}35\text{ rad/s}$ en IMU seul) afin d'éliminer les fausses chutes causées par le déchaussage ou le déneigement des chaussures à l'arrêt ($7\text{–}10\,g$ à $< 4\text{ km/h}$). Utile pour le journal de sortie et l'analyse, mais sujet aux fausses alertes : **ne remplace en aucun cas un DVA, une sonde, une pelle ni le jugement nivologique**.
- **Feedback et sécurité :** retours strictement descriptifs et orientés **contrôle / régularité**. **Ne jamais récompenser ni gamifier la vitesse brute ou la raideur de la pente.**

---

### 9.2 Freestyle (Park, Sauts & Bosses)

- **Détection de saut robuste aux rotations :** ne pas se fier au seul critère d'apesanteur $\|\vec{a}\| \approx 0$. Lors d'une rotation aérienne, la chaussure située à une distance $r \approx 0{,}6\text{–}0{,}9\text{ m}$ du centre de masse subit une accélération centripète $\omega^2 r$ de l'ordre de **$1\,g$ en flat spin** et de **plusieurs $g$ en flip**. Le détecteur combine :
  1. Micro-gravité (`freefall`, $\|\vec{a}\| < 0{,}35\,g$) **OU** effondrement brutal de $E_{\text{vib}}$ ($< 25\text{ mg}$) durant une rotation soutenue (`vib_collapse`, $\sqrt{\omega_Y^2 + \omega_Z^2} \ge 2\text{–}3\text{ rad/s}$) ;
  2. Pic d'impact à l'atterrissage ($\ge 1{,}6\,g$ dans les $0{,}35\text{ s}$) ;
  3. **Garde-fous terrain obligatoires** (issus de la sortie Gryon) :
     - Rupture immédiate sur tout trou temporel ($\Delta t > 0{,}15\text{ s}$) et plafond $T_{\text{air}} \le 4{,}0\text{ s}$ (empêche qu'un saut d'horloge BLE ne génère un saut fantôme de plusieurs minutes) ;
     - Filtrage par état `SKIING` (`active_mask`) et vitesse au décollage $v \ge 3{,}0\text{ m/s}$ ($10{,}8\text{ km/h}$) ;
     - En mode `vib_collapse` pur (sans micro-gravité), exigence d'une rotation intégrée $\ge 120^\circ$ sur au moins un axe : élimine **100 % des pas de marche en chaussures de ski** (balancement de jambe de $55^\circ\text{–}75^\circ$ sans vibration neige) même en l'absence de GPS.
- **Mesures aériennes :**
  - **Temps de vol** $T_{\text{air}} = t_{\text{landing}} - t_{\text{takeoff}}$ ;
  - **Hauteur balistique indicative :** $h \approx \frac{1}{8} g_0 T_{\text{air}}^2$ *(hypothèse : décollage et réception à la même altitude ; surestime ou sous-estime en cas de dénivelé entre kicker et pente de réception)* ;
  - **Rotation intégrée :** intégration du lacet $\Delta\psi$ en vol ($180^\circ, 360^\circ, 540^\circ\dots$) ;
  - **Axe de rotation :** distinction *flat spin* vs *off-axis / cork / flip* via le rapport des vitesses angulaires $(\omega_X, \omega_Y, \omega_Z)$ pendant le vol.
- **Qualité de réception (atterrissage) :**
  - Tangage et angle de carre à l'impact **relatifs à la pente de réception** ;
  - Répartition de charge L/R *(en mode 2 capteurs)* ;
  - Complétion de la rotation (écart à un multiple de $180^\circ$ à l'impact) ;
  - Temps d'amortissement du tangage après l'impact (stabilité en sortie).
- **Contraintes matérielles & saturation :** gyroscope configuré à $\pm 2000\,^\circ/\text{s}$ et accéléromètre à $\pm 16\,g$. Les grosses réceptions pouvant saturer l'accéléromètre, toute mesure atteignant la butée doit être étiquetée explicitement **`>= 16 g`** (sans extrapoler le pic).
- **Bosses (*moguls*) :** fréquence des virages, ratio de temps en contact neige (charge $\|\vec{a}\|$ au-dessus d'un seuil), régularité de vitesse et de rythme.
- **Modules (rails / boxes) et grabs :**
  - *Rails / boxes :* signature vibratoire spécifique à apprendre sur données étiquetées (**expérimental**) ;
  - *Grabs :* **non détectables de façon fiable** avec un IMU uniquement sur la chaussure (ne pas exposer de détection de grab en production).
- **Feedback et sécurité :** le style étant subjectif, proposer des **statistiques descriptives et une progression personnelle** (régularité des réceptions, pourcentage de rotations complètes) plutôt qu'un score d'idéal. **Ne jamais inciter à sauter plus haut ou plus loin**, et signaler les **impacts répétés à forte charge**.

---

### 9.3 Ski de randonnée (Rando / Ski-alpinisme)

- **Montée = biomécanique de marche (rupture de calibrage) :** en mode marche, le collier de la chaussure est déverrouillé et pivote librement par rapport au ski. La matrice de calibrage ski $R_{B \leftarrow S}$ (§ 3) **ne s'applique plus** : durant la montée, l'IMU est traité comme un **capteur de tibia** mesurant la cadence (pas/min), l'amplitude angulaire d'oscillation du tibia et un proxy de longueur de foulée (pas de phase d'appui franche lorsque la peau glisse).
- **Baromètre (`BMP390`) comme capteur principal :**
  - **VAM (Vitesse Ascensionnelle Moyenne, en $m/\text{h}$)** lissée sur fenêtre glissante de $\approx 60\text{ s}$ ;
  - Régularité de l'allure, détection et durée des arrêts, profil de VAM en fonction de la pente (MNT) ;
  - La dérive météorologique ($\approx 1\text{ hPa} \approx 8\text{–}10\text{ m}$) est négligeable sur $60\text{ s}$ pour la VAM, mais l'altitude absolue est recalée périodiquement sur GPS/MNT.
- **Événements spécifiques rando :**
  - **Conversions (*kick turns*) :** rotation en lacet $\Delta\psi \approx 180^\circ$ à vitesse d'avancement quasi nulle (comptage et durée moyenne d'exécution) ;
  - **Transitions :** durée mesurée entre la fin de la montée et le début de la descente (dépeautage, verrouillage chaussures) ;
  - **Portage (skis sur le sac) :** détection d'une cadence de marche franche **sans phase de glisse** (chocs talon nets).
- **Descente :** bascule automatique vers les règles **Freeride** (§ 9.1) en hors-piste ou **Piste** (§ 7–8) si la trace suit une piste balisée OSM.
- **Gestion énergie / froid & cardio :** sur sorties longues par grand froid, abaisser automatiquement la cadence en montée à **IMU $\approx 52\text{ Hz}$** (aucune vibration carving à capter) et **baromètre $1\text{–}5\text{ Hz}$** avec intervalle BLE économe, puis **rebasculer automatiquement à $416\text{ Hz}$** dès la transition vers la descente. Support optionnel d'une ceinture cardio BLE standard (profil HRS) pour calculer l'**efficacité physiologique ($\text{VAM} / \text{FC}$)**.

---

### 9.4 Ski de fond — Classique

- **Contrainte de fixation :** en ski de fond classique, le talon se soulève librement de la fixation lors de la poussée. Un capteur fixé sur la chaussure mesure donc l'attitude du pied/cheville et **non celle du ski**. Pour des mesures d'attitude ski rigoureuses, privilégier un capteur collé sur le ski ou deux points de mesure.
- **Segmentation par pied (cycle de foulée) :**
  1. **Poussée (*kick*) :** ski quasi immobile dans la trace, détectable par **ZUPT** (*Zero-Velocity Update* : $\|\vec{\omega}\|$ et variance de $\vec{a}$ faibles) ;
  2. **Glisse (*glide*) :** ski en mouvement rapide et stable dans la trace ;
  3. **Retour (*recovery*) :** oscillation de retour du pied vers l'avant.
- **Métriques :** cadence de cycle, durée de glisse par ski, pourcentage du temps en glisse, symétrie G/D, longueur de cycle ($L_{\text{cycle}} = v \cdot T_{\text{cycle}}$) à vitesse donnée, et **détection de patinage/recul (*slipping*) pendant la poussée** via violation du critère ZUPT *(hypothèse physique à valider sur neige)*.
- **Classification des techniques :** pas alternatif (*diagonal stride*), poussée simultanée / *double poling* (jambes calmes), pas de un, etc., via un **HMM** ou un classifieur entraîné sur données étiquetées prenant en entrée les signaux IMU, la pente $\alpha$ et la vitesse $v$.
- **Limites et référentiel :** les bâtons ne sont pas mesurés alors qu'ils assurent une grande part de la propulsion, et il n'existe pas de norme publique universelle $\Rightarrow$ **comparer le skieur à sa propre baseline**, à vitesse et pente égales.

---

### 9.5 Ski de fond — Skating

- **Détection du *gear* (style de pas) :** classification entre **`V1`** (*offset* / montée), **`V2`** (*one-skate* / temps) et **`V2 alternate` (`V2A`)** (*two-skate* / deux temps — terminologie variable selon les régions) à partir du motif temporel croisé L/R sur des fenêtres glissantes de **$4\text{–}6\text{ s}$**, apprises sur données étiquetées.
- **Métriques biomécaniques :**
  - **Inclinaison du ski de poussée :** prise de carre intérieure franche durant la poussée ;
  - **Glisse à plat :** maintien de $\theta \approx 0^\circ$ sur le ski porteur pendant la glisse (un ski incliné sur la carre pendant la glisse freine et dégrade le rendement) ;
  - **Durée de glisse L/R**, timing du **transfert de poids** d'un ski à l'autre, symétrie du rythme en `V2`, fréquence et longueur de cycle.
- **Angle en V (ouverture des skis) :** sans magnétomètre, le cap relatif entre les deux skis dérive et reste peu fiable sur la durée. Une estimation expérimentale consiste à comparer le cap instantané de chaque ski (intégré sur un cycle court $\approx 1\text{ s}$) à l'azimut de la trajectoire GPS pendant la phase de poussée (**statut : expérimental**).

---

## 10. Protocole de validation algorithmique et évolution ML

Avant d'intégrer une métrique au score ou au coaching de production, trois validations sont obligatoires (en complément de [`docs/validation-protocol.md`](validation-protocol.md)) :
1. **Fidélité test-retest :** répéter la même piste à vitesse similaire et vérifier la stabilité de chaque métrique d'un run à l'autre. Toute métrique instable doit être retirée du score.
2. **Pouvoir discriminant :** vérifier que chaque métrique sépare significativement des niveaux distincts (débutant vs intermédiaire vs expert) à pente comparable.
3. **Vérité terrain :** sessions filmées + notation par plusieurs moniteurs (vérification de l'accord inter-juges) et runs avec un IMU collé directement sur le ski pour quantifier l'écart boot/carre et recalibrer les seuils de § 8.3 et les poids de § 7.2.
4. **Évolution Machine Learning (Phase P6) :** après collecte opt-in étiquetée (vidéo + moniteur), entraîner un classifieur léger (`carving` / `dérapage` / `pivot`) sur fenêtres de $1\text{–}2\text{ s}$, évalué impérativement en validation croisée **leave-one-skier-out (LOSO)** afin d'éviter le surapprentissage sur un skieur ou une paire de skis.
