# Prestige Inventaire V3 5.3.2+33 : saisie guidée — tuiles de la carte produit entières, cadre « Quantité comptée »

Même application (`com.dici.prestigeinventaire.v3`), mêmes écrans, mêmes enchaînements, mêmes touches. Seul
l'affichage de la saisie guidée (nouvelle interface) change. Aucun changement côté serveur.

## Retour du pharmacien

Capture d'un téléphone Android 720 × 1600 px (densité 2 : 360 × 800 dp, fenêtre de 752 dp avec la barre de navigation
à boutons) : dans la carte produit, les tuiles **Stock théorique**, **Déjà compté**, **Prix achat** étaient coupées à
mi-hauteur par la zone basse (« Quantité comptée », Précédent / Suivant, pavé) ; seul le haut des chiffres se voyait.
À droite de « Quantité comptée », l'état du produit précédent était tronqué (« précédent en atte… »).

## Ce qui change à l'écran

### 1. Carte produit compactée (rien de retiré)

- **Nom** : toujours deux lignes réservées (l'écran ne bouge pas d'un produit à l'autre), en 16 dp × 1,15 au lieu de
  19 dp × 1,2.
- **Icône « note »** (commentaire de ligne) : posée dans le coin haut droit de la carte, sur le nom et la ligne
  CIP / PV, au lieu d'imposer 48 dp de haut à la ligne du nom ; zone de toucher 48 × 48 dp inchangée.
- **Ligne CIP · PV** : 13 dp ; ligne du commentaire inchangée (réservée si le serveur donne les commentaires).
- **Marges** de la carte 8 dp (12 avant), 6 dp avant les tuiles (10 avant).
- **Tuiles** (`Chiffre(compact: true)`, `lib/ui/presentation_style.dart`) : mêmes libellés et mêmes chiffres, marges
  de 4 dp, chiffre en 18 dp. Les autres écrans gardent la tuile d'avant.

### 2. Zone basse resserrée

- Pavé (`NvPave(serre: true)`, `lib/ui/clavier.dart`) : **touches de même hauteur qu'avant** (48 / 52 / 56 dp selon
  l'écran), espace de 6 dp entre les rangées au lieu de 8, marges du pavé réduites. Les autres pavés sont inchangés.
- Zone de quantité et liste : marges de 2 dp.

### 3. Très petit écran avec texte agrandi : les tuiles d'abord

Quand la hauteur manque malgré tout (moins de 760 dp de haut ET texte × 1,3 : 360 × 640 en Compact, 360 × 752 avec la
barre d'état), la liste du haut se **cale en bas d'elle-même**, juste assez pour le bas des tuiles : le haut du champ
de scan glisse sous l'en-tête (il reste visible pour plus de moitié et garde le focus de la douchette ; un geste vers
le bas le montre en entier). Recalée à chaque produit et quand la hauteur change ; **jamais pendant la recherche par
nom** (clavier texte ou clavier système ouvert : liste en haut, sur le champ tapé). Partout ailleurs la liste reste en
haut, comme avant.

### 4. Cadre « Quantité comptée »

- À gauche : **« — »** (en gris) tant que rien n'est tapé, au lieu d'un cadre vide ; dès qu'un chiffre est tapé,
  inchangé. L'accessibilité lit toujours « Quantité comptée : vide ».
- À droite, au lieu de « précédent envoyé / en attente / refusé » :
  - **« Produit précédent : envoyé »**,
  - **« Produit précédent : en attente »**,
  - **« Produit précédent : refusé »**,

  mêmes couleurs, même pastille, même nœud d'accessibilité avec le nouveau texte. Sur une ligne s'il tient ; sinon sur **deux lignes courtes**
  (« Produit précédent » au-dessus, l'état dessous) ; si la place manque encore (texte × 1,3 sur 360 dp), le libellé
  « Quantité comptée » passe aussi sur deux lignes. **Jamais de points de suspension** ; le cadre garde sa hauteur.
- Fonction inchangée. `restants_screen.dart` n'a pas ce libellé : inchangé.

## Mesures (tests de widget, cas le plus chargé : commentaire de ligne, stock théorique, nom long, état du précédent)

Marge entre le bas des tuiles et le haut de la zone de quantité (négatif = tuiles coupées) :

| Écran | Texte | 5.3.1 | 5.3.2 |
|---|---|---|---|
| 360 × 640 (Compact automatique) | × 1 | − 35,5 dp (coupées) | + 31,3 dp |
| 360 × 640 (Compact automatique) | × 1,3 | − 95,7 dp (coupées) | 0 dp, entières (liste calée de 25,6 dp) |
| 360 × 800 | × 1 | + 33,5 dp | + 107,7 dp |
| 360 × 800 | × 1,3 | − 30,1 dp (coupées) | + 47,2 dp |
| 360 × 800 + barre d'état 24 dp | × 1 | + 9,5 dp | + 83,7 dp |
| 360 × 800 + barre d'état 24 dp | × 1,3 | − 54,1 dp (coupées) | + 23,2 dp |
| 360 × 752 + barre d'état 24 dp (la capture) | × 1 | − 22,5 dp (coupées à mi-hauteur) | + 51,7 dp |
| 360 × 752 + barre d'état 24 dp | × 1,3 | − 86,1 dp (coupées) | 0 dp, entières (liste calée de 8,8 dp) |
| 411 × 891 | × 1 | + 108,5 dp | + 182,7 dp |
| 411 × 891 | × 1,3 | + 40,7 dp | + 118,8 dp |

Hauteur de la carte : 185,5 → 137,3 dp (texte × 1), 216,3 → 165,0 dp (texte × 1,3). Cadre « Quantité comptée » : même
hauteur avec l'état du produit précédent sur deux lignes.

Aucun débordement ; touches du pavé ≥ 48 dp de l'interface partout.

## Tests (données fictives)

- **Nouveau** `test/ergonomie/tuiles_carte_visibles_test.dart` (catégorie ergonomie) : `tuiles_carte_visibles_test`
  - tuiles entières (sous le haut de la liste, au-dessus de la zone de quantité), rien de retiré, icône « note »
    48 dp dans la carte, aucun débordement, liste non décalée quand tout tient (décalée juste assez sinon, champ de scan
    visible pour plus de moitié), touches ≥ 48 dp : 360 × 640, 360 × 800, 360 × 800 + barre d'état, 360 × 752 + barre
    d'état, 411 × 891, texte × 1 et × 1,3 ;
  - « — » sans saisie, chiffre tapé, « — » après effacement, accessibilité « vide » ;
  - « Produit précédent : en attente / envoyé / refusé », texte × 1 et × 1,3 : entier (une ou deux lignes), aucun
    texte tronqué ni hors du cadre, couleur de la pastille = couleur du texte.
- Modifiés :
  - `test/nv_saisie_test.dart` : attendait « précédent en attente » ; attend « Produit précédent : en attente »
    (par le libellé d'accessibilité, le texte pouvant être sur deux lignes) et plus l'ancien texte ;
  - `test/ergonomie/stabilite_saisie_test.dart` : hauteur réservée au nom 16 × 1,15 × 2 (au lieu de 19 × 1,2 × 2),
    le reste du test (rien ne bouge) inchangé ;
  - `test/ergonomie/petits_ecrans_test.dart` : « sans Compact, la carte serait coupée » devient « sans Compact, carte
    entière aussi depuis 5.3.2 » (le Compact automatique reste appliqué et vérifié) ;
  - `test/non_regression/v3_identite_test.dart`, `test/non_regression/version_gradle_test.dart` : version 5.3.2+33,
    garde de cette note.
