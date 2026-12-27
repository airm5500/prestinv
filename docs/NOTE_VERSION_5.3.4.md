# Prestige Inventaire V3 5.3.4+35 : correction des écarts — toucher sans effet corrigé, téléphone couché ; audit des écrans couchés

Même application (`com.dici.prestigeinventaire.v3`), mêmes enchaînements, aucun changement côté serveur.

## Retours du pharmacien

1. Bug : « parfois, toucher pour saisir la valeur d'un écart ne fait rien ; il faut sortir de l'inventaire et rouvrir
   les écarts ».
2. Téléphone couché (paysage), la correction des écarts n'est pas ergonomique : libellé du produit petit à gauche, pavé
   numérique en bas à droite, caché (il faut faire défiler).
3. Vérifier tous les écrans couchés et debout, texte normal et agrandi.

## 1. Toucher sans effet dans la correction des écarts (`lib/ui/ecrans/ecarts_screen.dart`)

**Cause.** L'indicateur « envoi en cours » (`_envoi`) était UN SEUL pour tout l'écran des écarts. « Corriger » envoie la
quantité (vérification que l'inventaire est ouvert puis envoi : jusqu'à 20 s chacun sur un serveur lent ou un Wi-Fi
faible). Pendant cet envoi, « Fermer » est grisé mais la touche **retour** d'Android ferme quand même la feuille
(`isDismissible: false` ne bloque que le toucher à côté). L'envoi continue en arrière-plan, et :

- toute correction rouverte (autre écart ou le même) restait **verrouillée** : sablier sur « Corriger », chiffres
  ignorés (`_touche` ne faisait rien tant que `_envoi` était vrai) — c'est le « toucher ne fait rien » ;
- au retour de l'ancien envoi, la feuille ouverte sautait au produit suivant de l'ANCIENNE ligne (ou se fermait si
  c'était la dernière), et un refus du serveur s'affichait sur le mauvais produit ;
- seul moyen d'en sortir avant : quitter l'écran (l'état de l'écran est recréé).

Second défaut, même famille : la ligne choisie était repérée par sa position (`_index`) ; après un filtre, une
recherche ou un changement d'emplacement, la position pouvait désigner un autre produit.

**Reproduction** (`test/nv_ecarts_5_3_4_test.dart`, faux serveur Prestige, envoi retardé de 8 s) : correction d'un écart,
« Corriger », retour Android pendant l'envoi, ouverture d'un autre écart, chiffres tapés → rien ne s'affichait
(5.3.3), le chiffre s'affiche (5.3.4). Sans le correctif : 6 des 7 tests échouent.

**Correctif.** L'envoi ne verrouille QUE la correction qui l'a lancé (numéro de sélection `_selection`, envoi
`_envoiSelection`). À son retour il marque sa ligne vérifiée sans toucher à la correction affichée ; s'il est refusé
alors qu'une autre correction est ouverte, le message nomme le produit (« AUGMENTIN 1 G SACHETS : Non enregistrée sur
le serveur »). La ligne choisie suit son produit (identifiant) quand la liste change ; une feuille rouverte pendant la
fermeture de la précédente n'est plus fermée par celle-ci (numéro de feuille). Comportements inchangés : chaîne
« Corriger » → écart suivant, « Garder », Précédent / Suivant, fin de liste, refus réseau sur la correction ouverte.

Cas couverts par `nv_ecarts_5_3_4_test` : envoi lent + retour + autre écart ; même écart rouvert (la dernière valeur
gagne) ; refus du réseau après retour ; dernière ligne + autre écart (la feuille reste ouverte) ; plusieurs écarts à la
suite (garde-fou, passait déjà) ; rotation debout → couché → debout (chiffres tapés gardés, envoyés) ; tablette,
liste filtrée (la ligne choisie suit son produit).

## 2. Correction des écarts téléphone couché (`MiseEnPageSaisie`, `lib/ui/clavier.dart`)

Téléphone couché (largeur > hauteur, hauteur < 500 dp : `Responsive.paysageSerre`), la feuille de correction prend toute
la largeur et se partage en deux, **sans défilement** :

- **à gauche** : nom du produit (19 dp × échelle du texte, trois lignes au plus, jamais coupé), emplacement et
  position (« 3 / 7 »), tuiles Théorique / Compté / Nouveau / Écart, quantité recomptée, Précédent · Garder · Suivant
  (la colonne défile seulement si un texte très agrandi l'exige) ;
- **à droite** : pavé ENTIER (largeur 42 % de l'écran, 260 à 340 dp), touches de hauteur calculée sur la place
  disponible (48 à 64 dp), « Corriger » (touche OK) et « Fermer » dessous.

Mesures (`test/ergonomie/correction_ecarts_paysage_test.dart`, barre d'état de 24 dp comprise, produit fictif au nom
long) :

| Écran | Texte | Nom du produit | Touches | Pavé (de … à …, dp) |
|---|---|---|---|---|
| 752 × 360 | × 1 | 19,0 dp, 2 lignes | 58,5 dp | (448, 34) → (740, 292) |
| 752 × 360 | × 1,3 | 24,7 dp, 3 lignes | 58,5 dp | (448, 34) → (740, 292) |
| 640 × 360 (Compact d'office) | × 1 | 17,1 dp, 2 lignes | 64 dp logiques (57,6 dp) | (382, 47) → (629, 299) |
| 640 × 360 (Compact d'office) | × 1,3 | 22,2 dp, 3 lignes | 64 dp logiques (57,6 dp) | (382, 47) → (629, 299) |
| 360 × 752 (debout, inchangé) | × 1 et × 1,3 | 19 / 24,7 dp | 48 dp | (12, 468) → (348, 684) |

Debout et tablette : inchangés. Même mise en page pour les autres saisies au pavé : saisie d'un restant
(`restants_screen.dart`), feuille de quantité du scan continu (`feuille_quantite.dart`), quantité de la collecte
(`collecte_screen.dart`, clavier du téléphone toujours géré).

## 3. Audit des écrans (360 × 752 debout, 752 × 360 et 640 × 360 couché, texte × 1 et × 1,3)

Outil d'audit hors dépôt (captures Roboto, relevé des débordements, textes coupés, textes de moins de 11 dp) sur les
écrans de la nouvelle interface : lancement, licence, serveur injoignable, connexion, accueil (liste repliée et
déroulée), choix du rayon, saisie guidée (avec et sans filtre), filtre du rayon, récapitulatif, scan continu (et sa
feuille de quantité), « Scanner pour… », écarts (liste et correction), restants (liste et saisie), collecte, à envoyer,
création d'inventaire (et depuis la collecte), réglages, réglages du scan, inventaire choisi, analyse, historique des
cumuls, versement, rapport de versement, appareil photo.

Corrigé :

- **Saisie guidée couchée** : débordement de 72 à 116 px, rangées 7 8 9 et OK hors de l'écran. Désormais carte produit
  et quantité à gauche, Précédent · Récapitulatif · Aller à · Suivant au-dessus du pavé entier à droite ; ligne « Pas
  encore de filtre appliqué » retirée couché (un filtre posé reste affiché avec « Retirer ») : tuiles Stock théorique /
  Déjà compté / Vendu à entières. Debout : inchangé.
- **Écrans de liste couchés** (écarts, restants, collecte, à envoyer, récapitulatif, inventaire choisi, accueil…) : l'en-tête bleu passe en **panneau latéral** à gauche (320 dp au plus, 42 % de la largeur, défile seul si
  besoin) ; avant, au texte × 1,3, il remplissait l'écran (aucune ligne d'écart, « Saisie guidée » hors de l'écran).
  Chiffres clés l'un sous l'autre dans le panneau (`RangeeKpi`), libellés entiers. Choix du rayon : en-tête gardé en
  haut (il ne contient que la recherche). En-tête couché sans panneau (saisie guidée, scan continu) : réduit (sous-titre
  sur une ligne, progression à côté du titre).
- **Libellés coupés** (texte × 1,3) : « Manquants (F) » / « Surplus (F) » (réduits plutôt que coupés), nom et détail des
  inventaires à l'accueil (pourcentage et bouton passent dessous s'il le faut), « Aucun produit scanné » (deux lignes),
  filtres du récapitulatif dans le panneau (trois lignes), titres de section (deux lignes, « PAR EMPLACEMENT (TOUCHER
  POUR LE DÉTAIL) »), sous-titre de l'en-tête (trois lignes debout), inventaire de « Scanner pour… » (réduit), libellé
  « Quantité proposée après un scan (vide = aucune) » (au-dessus du champ).

Laissés : indications grises de certains champs (« Clavier : recherche par nom », « Scannez le produit suivant » à côté
de l'icône clavier), étiquettes flottantes Material de 10 dp au repos des champs remplis (taille standard).

## Inchangé (comportements validés)

**Suivant grisé** si rien n'est saisi sur un produit jamais compté ; OK vide sur un produit déjà compté passe au
suivant ; bouton « Aller à » ; libellés « Vendu à » / « Acheté à » ; en-tête réduit de la saisie guidée (16 dp).

## Tests

- `nv_ecarts_5_3_4_test` (7) : bug de la correction des écarts (voir § 1).
- `ergonomie/correction_ecarts_paysage_test` (7) : correction couchée 752 × 360 et 640 × 360, debout 360 × 752, texte × 1
  et × 1,3 — pavé entier (12 touches ≥ 48 dp, touchables), Fermer / Précédent / Garder / Suivant visibles, nom entier
  et lisible (≥ 17 dp), tuiles visibles, pavé à droite ; « Corriger » couché.
- `ergonomie/paysage_ecrans_5_3_4_test` (22) : saisie guidée couchée (pavé, boutons, quantité, tuiles, OK → produit
  suivant), écarts et inventaire choisi couchés (panneau latéral), restant et feuille de quantité couchés, libellés
  entiers au texte × 1,3.

Aucun test existant adapté.

## Non vérifiable sans téléphone

Touche retour pendant un vrai envoi lent (simulé par le faux serveur), rotation réelle (simulée par changement de
taille), rendu des polices du téléphone (Roboto en test), barre de navigation Android à droite en paysage (non
simulée : seule la barre d'état de 24 dp l'est).
