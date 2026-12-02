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
- **Interaction carre / neige ($50\text{–}200\text{ Hz}$)** : broutement transversal lors du dérapage (*chatter / skidding*) contre glisse propre sur le rail en *carving*. Un filtre passe-bande IIR ($50\text{–}200\text{ Hz}$) extrait l'accélération vibratoire haute fréquence $\vec{a}_{\text{HF}}(t)$, résumée toutes les $N = 40$ mesures ($\approx 96,15\text{ ms}$) ou à chaque trame décimée par son énergie RMS :

$$
E_{\text{vib}}(k) = \sqrt{\frac{1}{N} \sum_{i=0}^{N-1} \left\|\vec{a}_{\text{HF}}(kN - i)\right\|^2}
$$

---

## 3. Auto-calibrage $\mathcal{R}_S \to \mathcal{R}_B$ (Matrice $R_{B \leftarrow S}$)

L'objectif est d'estimer la matrice de rotation constante $R_{B \leftarrow S} \in SO(3)$ sans imposer au skieur un montage parfait sur la chaussure.

### Étape 1 : Axe vertical $\vec{Z}_B$ (Phase statique à plat)
Lors d'une fenêtre immobile sur terrain quasi-plat ($\|\tilde{\vec{\omega}}_S\| < \omega_{\text{stat}}$ et variance de $\tilde{\vec{a}}_S$ faible pendant $\ge 2\text{ s}$) :
1. Le biais gyroscopique initial est estimé : $\hat{\vec{b}}_g = \langle \tilde{\vec{\omega}}_S \rangle$.
2. Le vecteur vertical unitaire exprimé dans $\mathcal{R}_S$ vaut :

$$
\hat{\vec{z}}_B^{(S)} = \frac{\langle \tilde{\vec{a}}_S \rangle}{\|\langle \tilde{\vec{a}}_S \rangle\|}
$$

### Étape 2 : Axe longitudinal $\vec{X}_B$ par PCA (Premiers virages)
Durant les premiers virages de la descente, le mouvement angulaire dominant de la chaussure est le basculement d'une carre à l'autre (**roulis** autour de $\vec{X}_B$), combiné à du lacet autour de $\vec{Z}_B$, tandis que le tangage relatif reste faible.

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
À partir du modèle local de pente (estimé par lissage de la trajectoire 3D GPS/baromètre sur les virages successifs d'un tronçon de piste, ou via un MNT / gradient local $(\nabla_E z, \nabla_N z)$) :
Si la ligne de plus grande pente descend vers l'azimut $\psi_{\text{pente}}$ avec une inclinaison $\alpha \ge 0$ :

$$
\vec{n}_{\text{piste}} = \begin{bmatrix}
\sin\alpha \, \sin\psi_{\text{pente}} \\
\sin\alpha \, \cos\psi_{\text{pente}} \\
\cos\alpha
\end{bmatrix}_{\text{ENU}}
$$

*(Vérification : si la pente descend plein Nord ($\psi_{\text{pente}} = 0$), l'altitude décroît vers $+N$, donc la normale sortante penche vers $+N$ : $[\,0, \sin\alpha, \cos\alpha\,]^\top$.)*

Si seul le couple $(v_{\text{horiz}}, \dot{z})$ instantané est connu sans MNT, on estime le plan moyen de la piste par régression linéaire $z(E, N) = z_0 + p_E E + p_N N$ sur une fenêtre glissante de $8\text{ à }15\text{ s}$ couvrant au moins deux virages complets (gauche + droite), ce qui rend la matrice $(E, N)$ bien conditionnée transversalement ! Alors :

$$
\vec{n}_{\text{piste}} = \frac{[-p_E,\; -p_N,\; 1]^\top}{\sqrt{p_E^2 + p_N^2 + 1}}
$$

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

### 6.1 Classification d'activité (Machine à états)
Sur fenêtres glissantes de $2\text{ s}$ :
1. **Immobile (`IDLE`)** : $\|\vec{\omega}_B\|_{\text{RMS}} < 0,08\text{ rad/s}$ et $v_{\text{GPS}} < 0,8\text{ m/s}$.
2. **Remontée mécanique (`LIFT`)** : $\Delta z / \Delta t > +0,4\text{ m/s}$, vitesse régulière $2\text{–}7\text{ m/s}$, faible variance angulaire et faible $E_{\text{vib}}$.
3. **Marche (`WALK`)** : chocs périodiques à $1,5\text{–}2,5\text{ Hz}$ sur $a_{Z_B}$, $v_{\text{GPS}} < 2\text{ m/s}$.
4. **Descente (`SKIING`)** : $\Delta z / \Delta t < -0,3\text{ m/s}$ ou $v_{\text{GPS}} > 2,5\text{ m/s}$ avec activité angulaire significative.

### 6.2 Détection et phases d'un virage
En état `SKIING`, $\theta_{\text{carre}}(t)$ est filtré à $8\text{ Hz}$ pour la segmentation :
- Une **transition (changement de carre)** est validée lorsque $\theta_{\text{carre}}(t)$ franchit une bande d'hystérésis $\pm \theta_{\text{hyst}}$ ($\theta_{\text{hyst}} = 5^\circ$) et que la demi-arche dure au moins $T_{\min} = 0,35\text{ s}$ avec $|\theta_{\text{carre}}|_{\max} \ge 12^\circ$.
- Chaque virage $j$ sur $[t_{\text{start}}, t_{\text{end}}]$ est découpé en 3 phases :
  1. **Initiation** ($t_{\text{start}} \to t_{50\%\uparrow}$) : engagement précoce sur la nouvelle carre.
  2. **Apex / Conduite** ($t_{50\%\uparrow} \to t_{50\%\downarrow}$) : zone autour de $|\theta_{\text{carre}}|_{\max}$ où la charge centrifuge est maximale.
  3. **Finition / Relâchement** ($t_{50\%\downarrow} \to t_{\text{end}}$) : transfert progressif vers la transition suivante.

---

## 7. Métriques biomécaniques et Score Slope

Pour chaque virage $j$ (et en fusionnant `SLOPE-L` + `SLOPE-R` en mode 2 capteurs) :

| Métrique | Symbole / Formule | Interprétation technique |
| :--- | :--- | :--- |
| **Angle de carre max** | $\theta_{\max} = \max_{t \in \text{virage}} |\theta_{\text{carre}}(t)|$ | Engagement géométrique ($25^\circ$ loisir, $45^\circ\text{–}60^\circ$ bon skieur, $> 65^\circ$ expert/géant). |
| **Vitesse de prise de carre** | $\dot{\theta}_{\text{init}} = \max_{t \in \text{init}} \left|\frac{d\theta_{\text{carre}}}{dt}\right|$ | Rapidité et netteté du basculement d'une carre à l'autre ($^\circ/\text{s}$). |
| **Parallélisme des skis** *(2 capteurs)* | $\Delta\theta_{L/R} = \langle |\theta_{\text{carre}, L}(t) - \theta_{\text{carre}, R}(t)| \rangle$ | Écart d'angle entre ski extérieur et ski intérieur (détecte le chasse-neige ou l'intérieur à plat). |
| **Indice de Carving (Pureté)** | $I_{\text{carve}} = \operatorname{clip}\!\left(1 - \frac{E_{\text{vib}, Y_B}}{\gamma \cdot \|\vec{a}_{\text{norm}}\|},\; 0, 1\right)$ | En virage coupé, la charge normale $\|\vec{a}\|$ est forte mais le broutement latéral $E_{\text{vib}, Y_B}$ ($50\text{–}200\text{ Hz}$) reste bas. En dérapage appuyé, $E_{\text{vib}, Y_B}$ explose. |
| **Fluidité de transition** | Continuité de $\dot{\theta}_{\text{carre}}(t_0)$ à $\theta_{\text{carre}} = 0$ | Un expert enchaîne sans plateau mort à ski plat ($0^\circ$) entre deux virages. |
| **Symétrie Gauche / Droite** | $S_{G/D} = 1 - \frac{\left|\bar{\theta}_{\max, G} - \bar{\theta}_{\max, D}\right|}{\max(\bar{\theta}_{\max, G}, \bar{\theta}_{\max, D})}$ | Équilibre technique entre virages côté gauche et côté droit ($100\,\%$ = symétrie parfaite). |

### Score Slope global (échelle $0\text{–}100+$)
Pour une piste donnée, le **Score Slope** agrège quatre piliers pondérés (calibrables empiriquement en Phase 2 sur les runs étalons) :

$$
\text{Score}_{\text{Slope}} = 100 \times \left(0,30 \, \tilde{S}_{\text{angle}} + 0,30 \, \tilde{S}_{\text{carve}} + 0,20 \, \tilde{S}_{\text{transition}} + 0,20 \, \tilde{S}_{\text{symétrie}}\right)
$$

où chaque sous-score $\tilde{S}_i \in [0, 1]$ est normalisé par difficulté de pente $\alpha$ (ex. tenir $I_{\text{carve}} > 0,8$ sur une pente à $30^\circ$ est valorisé davantage que sur un boulevard vert à $8^\circ$).
