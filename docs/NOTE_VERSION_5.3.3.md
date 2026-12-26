# Prestige Inventaire V3 5.3.3+34 : saisie guidée — prix « Vendu à » / « Acheté à », clavier de recherche, « Aller à », « Suivant » après saisie, en-tête réduit

Même application (`com.dici.prestigeinventaire.v3`), mêmes enchaînements. Seule la saisie guidée (nouvelle interface)
change, plus le champ de la douchette (`lib/scan/champ_douchette.dart`, partagé avec le scan continu : le correctif du
clavier y vaut aussi). Aucun changement côté serveur.

## Demandes du pharmacien

1. Intervertir le prix d'achat et le prix de vente sur la carte produit, avec les libellés « Vendu à » et
   « Acheté à ».
2. Bug : toucher la zone de recherche (« Clavier : recherche… ») cache le pavé numérique, mais le clavier du téléphone
   ne s'affiche pas : grande zone vide entre la carte et Précédent / Suivant.
3. Un bouton « Aller à » entre Précédent et Suivant.
4. « Suivant » grisé tant que rien n'est saisi dans « Quantité comptée », sauf produit déjà compté.
5. En-tête (code et nom de l'emplacement, « 10002 – AERO-BUCCAL NEW ») plus petit.

## Ce qui change à l'écran

### 1. Prix (`lib/ui/ecrans/saisie_guidee_screen.dart`)

Exemple avec des prix fictifs (prix d'achat 2 096 F, prix de vente 2 725 F) :

| Élément | 5.3.2 | 5.3.3 |
|---|---|---|
| Ligne sous le nom | « CIP 9990001 · PV 2 725 F » (`produitPrixUni`) | « CIP 9990001 · Acheté à : 2 096 F » (`produitPrixAchat`) |
| 3e tuile | « Prix achat » — 2 096 F (`produitPrixAchat`) | « Vendu à » — 2 725 F (`produitPrixUni`) |

- Ligne « CIP … · Acheté à : … » : **jamais tronquée**. Si elle ne tient pas sur une ligne (360 dp avec le texte × 1,3),
  elle passe sur deux lignes, coupée après « · » (espaces insécables dans « Acheté à : 1 790 F »). La hauteur réservée
  est la même pour tous les produits du rayon (calculée sur le CIP le plus long et le prix d'achat le plus élevé du
  rayon) : rien ne bouge d'un produit à l'autre.
- Tuiles de la carte (`Chiffre(compact: true)`) : lignes de hauteur fixe ; un prix trop large est réduit sans que la
  tuile rapetisse (sinon la carte changeait de hauteur d'un produit à l'autre : vu par `stabilite_saisie_test`).
- Aucun réglage ne masquait l'un des prix (rien à conserver de ce côté). Libellé d'accessibilité : « Vendu à : … ».
- **Autres écrans inchangés** : `restants_screen.dart` (tuile « Prix achat »), `feuille_quantite.dart` (lignes « PA » et
  « PV »), `widgets_saisie.dart` (« PV »).

### 2. Zone de recherche : le clavier du téléphone s'ouvre (`lib/scan/champ_douchette.dart`)

**Cause.** Le champ de la douchette est ouvert avec le type de clavier « aucun » (`TextInputType.none` : la douchette
tape sans clavier à l'écran). Toucher la zone (ou l'icône clavier) passait le type à « texte » et masquait le pavé ;
Flutter ne transmet alors ce changement que par `TextInput.updateConfig`, **message que le moteur Android de
Flutter 3.32 ne traite pas** (il ne connaît que `setClient`, `show`, `hide`, `setEditingState`…). Android gardait le
type « aucun » et `TextInput.show` n'affichait rien. Ni le focus (déjà sur le champ), ni `readOnly`, ni l'icône n'étaient
en cause.

**Correctif.** À chaque bascule (toucher de la zone, icône clavier, retour au pavé), le champ passe en lecture seule
pendant UNE image, focus gardé : la connexion au clavier est fermée puis rouverte, et `TextInput.setClient` porte le
nouveau type, suivi de `TextInput.show`. Journal du canal clavier après un toucher :
- 5.3.2 : `setClient(none) … show | updateConfig | show` → rien à l'écran ;
- 5.3.3 : `setClient(none) … show | clearClient | hide | setClient(text) … show` → clavier texte.

Inchangés : la douchette (chiffres, Entrée, codes) sans clavier ; l'icône clavier (même correctif) ; le retour au pavé
par l'icône « masquer » (type « aucun » transmis, pavé réaffiché) ; le focus de la douchette repris après le
commentaire (`reprendreFocusScan`) ; le filtre.

### 3. Bouton « Aller à »

Le bouton rond du milieu (icône liste) ouvre le **récapitulatif du rayon** : il reste. « Aller à » existait dans le
menu ⋮ (« Aller au produit… », icône `find_in_page_outlined`) : un bouton **« Aller à »** (même icône au-dessus du
libellé, même fonction : position, nom ou code) est ajouté entre le récapitulatif et Suivant. Rangée :
« ‹ Précédent · [récapitulatif] · [Aller à] · Suivant › ». Précédent / Suivant : marges intérieures de 8 dp. À 360 dp
avec le texte × 1,3, tout tient : Précédent 103 dp, récapitulatif 48 dp, Aller à 56 dp, Suivant 103 dp ; libellé
« Précédent » à 69 % (82 % en 5.3.2), « Suivant » à 95 %, « Aller à » entier ; 48 dp de haut.

### 4. « Suivant » après saisie

- Produit **jamais compté** (« Déjà compté » : « — ») et rien de tapé : **Suivant grisé et sans effet** ; OK et la touche
  Entrée (douchette, clavier physique) : « Veuillez saisir une quantité. », produit inchangé (comme avant).
- Un chiffre tapé : Suivant actif (il passe au produit suivant **sans enregistrer**, comme avant) ; OK / Entrée
  enregistrent puis passent au suivant (inchangé). Effacé jusqu'au bout : de nouveau grisé.
- Produit **déjà compté** (quantité affichée, ou « ••• » si masquée) : Suivant actif sans saisie ; **OK ou Entrée sans
  saisie passent aussi au produit suivant, sans rien enregistrer ni envoyer** (avant : « Veuillez saisir une
  quantité. »).
- Dernier produit : Suivant grisé (pas de produit suivant), comme avant.
- Inchangés : le scan, Précédent, « Aller à », le récapitulatif.

### 5. En-tête

Code et nom de l'emplacement en **16 dp** (20 avant), deux lignes au plus, « … » au-delà (paramètre
`tailleTitre` de `NvScaffold` / `NavyHeader`, 20 dp sur les autres écrans). Barre de progression « n / total » et
nuage gardés. Hauteur de l'en-tête (360 × 752 + barre d'état, texte × 1,3, nom long) : 139,0 → 127,0 dp.

## Mesures (tests de widget, cas le plus chargé : commentaire de ligne, stock théorique, nom long, CIP de 13 chiffres)

Marge entre le bas des tuiles et le haut de la zone de quantité (0 = liste calée en bas, tuiles entières) :

| Écran | Texte | 5.3.2 | 5.3.3 |
|---|---|---|---|
| 360 × 640 (Compact automatique) | × 1 | + 31,3 dp | + 31,6 dp |
| 360 × 640 (Compact automatique) | × 1,3 | 0 dp (calée) | 0 dp (calée) |
| 360 × 800 | × 1 | + 107,7 dp | + 108,0 dp |
| 360 × 800 | × 1,3 | + 47,2 dp | + 35,5 dp |
| 360 × 800 + barre d'état 24 dp | × 1,3 | + 23,2 dp | + 11,5 dp |
| 360 × 752 + barre d'état 24 dp | × 1 | + 51,7 dp | + 52,0 dp |
| 360 × 752 + barre d'état 24 dp | × 1,3 | 0 dp (calée) | 0 dp (calée) |
| 411 × 891 | × 1,3 | + 118,8 dp | + 112,5 dp |

Texte × 1,3 : la ligne CIP passe sur deux lignes (+ 23,7 dp de carte : 165,0 → 188,7 dp) ; tuiles toujours entières.

## Tests (données fictives)

- **Nouveau** `test/nv_saisie_5_3_3_test.dart` (10 tests, catégorie racine) : zone de recherche → `setClient` de type
  texte puis `show`, pavé masqué, recherche par nom ; icône clavier, retour au pavé (type « aucun », focus, douchette
  « 12 » + Entrée enregistrée) ; « Aller à » (position dans la rangée, icône, libellé entier, 360 dp × 1 et × 1,3,
  saut au produit, récapitulatif gardé) ; Suivant désactivé (rien saisi, non compté ; OK et Entrée refusés), actif
  (valeur saisie), actif (déjà compté ; OK et Entrée sans saisie passent au suivant sans rien enregistrer) ; en-tête
  16 dp, deux lignes au plus, progression et nuage. Tous échouent sur la 5.3.2.
- `test/ergonomie/tuiles_carte_visibles_test.dart` : **nouveau** groupe « 5.3.3 » (6 tests : 360 × 800, 360 × 752 +
  barre d'état, 360 × 640, texte × 1 et × 1,3 : tuile « Vendu à » = prix de vente, ligne exacte « CIP … · Acheté à : … »,
  jamais tronquée, tuiles entières) ; adapté : « rien n'est retiré » attend « Vendu à » au lieu de « Prix achat ».
- Adaptés :
  - `test/nv_saisie_test.dart` (« OK sur champ vide refusé ») : le premier produit de S2B2 est déjà compté (OK sans
    saisie y passe désormais au suivant) ; le refus est vérifié sur le rayon S1A0T2 (produit jamais compté) ;
  - `test/performance/listes_longues_test.dart`, `test/performance/inventaire_6800_test.dart` : « Suivant » ×100 / ×40 sur
    des produits non comptés → un chiffre tapé avant chaque « Suivant » (hors mesure) ;
  - `test/non_regression/v3_identite_test.dart`, `test/non_regression/version_gradle_test.dart` : version 5.3.3+34,
    garde de cette note.
