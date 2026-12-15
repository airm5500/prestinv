# Prestige Inventaire V3 5.3.0+31 : commentaire par ligne d'inventaire, cumul fait par le serveur

Même application (`com.dici.prestigeinventaire.v3`), mêmes écrans. Aucune nouvelle route serveur exigée : un serveur
ancien fonctionne exactement comme en 5.2.0.

## 1. Commentaire par ligne d'inventaire

Demande du pharmacien (15/12) : « Intégrer sur les inventaires le commentaire par ligne. Pas de régression souhaitée.
Ajouter de façon ergonomique le bouton sur les produits. » Le serveur l'a livré le 13/12 (branche
`integration/recette-2026-10-29`, commit `66ddec54b`, migration `V8.5.9`, colonne `t_inventaire_famille.str_COMMENTAIRE`)
et l'a transmis le 15/12 : `docs/serveur/TRANSMISSION_MOBILE_2026-12-15_commentaire-ligne-inventaire.md`. Adressée à
Prestige Mobile, la transmission est mise en œuvre ici : c'est dans Prestige Inventaire que se fait le comptage.

### Ce que voit l'agent (nouvelle interface ; les écrans d'origine restent strictement inchangés)

- **Icône « note »** à droite de la ligne du produit : saisie guidée (à droite du nom, loin du pavé), fiche du produit
  scanné (feuille de quantité après lecture du code : noter sans revenir à la liste), récapitulatif du rayon (cartes
  et tableau sur tablette, colonne « Note »), restants. Zone de toucher de 48 × 48 qui lui est propre : un appui sur
  l'icône n'ouvre ni ne valide jamais la quantité, et un appui sur la ligne ou le pavé n'ouvre jamais le commentaire.
- **Deux états** : contour gris (pas de commentaire) ; icône pleine et colorée + première ligne du texte en petit sous
  le libellé (commentaire présent). Pastille ambre : modification en attente d'envoi ; rouge : refus du serveur.
- **Feuille du bas** : texte prérempli et **présélectionné** (une frappe le remplace), clavier ouvert, compteur
  `n / 255` (la saisie s'arrête à 255 caractères : 300 caractères collés sont coupés à 255), boutons « Enregistrer » et
  « Effacer le commentaire ». Pas de fenêtre de confirmation : « ✓ Enregistré » dans le bouton, puis la feuille se ferme
  (mode Collecte ou serveur injoignable : « ✓ Enregistré sur l'appareil »).
- **Texte affiché = texte renvoyé par le serveur**, jamais celui saisi (le serveur ramène à une ligne : retours à la
  ligne et caractères de contrôle remplacés par une espace, espaces réduites, 255 caractères ; emojis gardés).
- **Inventaire clôturé** (409) : message dans la feuille, rien d'enregistré ; la feuille passe en lecture seule (texte
  du serveur, bouton « Fermer »), et le reste pour cet inventaire.
- **Ligne supprimée sur le poste** (404) : message dans la feuille et sur la ligne.
- **Filtre « Commentées »** dans la fenêtre « Filtrer le rayon » (saisie guidée), à côté du raccourci « oublis » :
  `GET v1/inventaire/detail?str_TYPE=COMMENTE` (une requête, à la demande), seules les lignes commentées restent ; ligne
  réservée « Filtre : lignes commentées · n produits ». Serveur sans commentaires : « Ce serveur Prestige ne gère pas
  encore les commentaires de ligne », filtre inchangé. Comme les oublis, ce filtre n'est pas enregistré.

### Règles

- Routes du serveur : écriture `POST v1/inventaire/ligne/commentaire` {`lg_INVENTAIRE_FAMILLE_ID`, `str_COMMENTAIRE`}
  → `{success:true, str_COMMENTAIRE:<texte enregistré>}` (vide = retiré) ; lecture `str_COMMENTAIRE` des lignes.
- **Même file que les quantités** (`SaisieQueue.commentaires`, `lib/inventaire/commentaires.dart`) : le commentaire est
  écrit sur l'appareil avant tout envoi. Mode Direct : envoyé tout de suite ; serveur injoignable, erreur du serveur,
  heure fausse (423) ou session expirée : gardé, rejoué par la reprise automatique, à la reconnexion et par
  « Envoyer ». Mode Collecte : gardé jusqu'à « Envoyer ». La dernière saisie d'une ligne remplace la précédente (texte
  entier : un renvoi ne change rien). Au rejeu, un 409 ou un 404 est noté **sur la ligne concernée** et n'arrête pas
  les autres ; serveur injoignable : arrêt, tout reste en attente. Redémarrage : relu sans perte.
- **Le commentaire ne compte pas la ligne** : rien n'est écrit dans la file des quantités ; ni la quantité, ni la
  pastille « Compté », ni la quantité tapée, ni le produit affiché ne changent (vérifié en relisant
  `GET v1/inventaire/detail`).
- **Aucune requête nouvelle** tant que l'agent ne touche ni l'icône ni le filtre « Commentées » : la reprise
  automatique n'envoie rien s'il n'y a pas de commentaire en attente.
- **Serveur ancien** (champ absent des lignes) : icône masquée, cartes identiques à la 5.2.0.
- **Le texte n'est jamais écrit dans le journal** de l'application, ni repris dans un message d'erreur (comme le
  serveur, qui ne le journalise pas). Il est gardé dans les préférences de l'appareil seulement tant qu'il attend
  d'être envoyé.

### Route de lecture des lignes : demande 83

La transmission dit que le champ part avec `GET v1/inventaire/detail` (route de l'écran web). L'application lit les
lignes par les routes `ws/inventaires/details*` (`details`, `detailsAll`, `detailsUntouchedRayon`,
`detailsTouchedRayon`, `detailsAllUntouched`, `detailsAllTouched`, `detailsAllEcarts`), qui rendent
`DetailInventaireDTO` : **sans le commentaire** (vérifié sur `integration/recette-2026-10-29` `be0de489` et sur
`PRES-/demande82-cumul-inventaire` `6bef70f3`). D'où la **demande 83** (`docs/DEMANDE_SERVEUR_COMPTAGE.md` § 5) :
`str_COMMENTAIRE` dans ces sept routes, lu dans la même requête.

En attendant (solution tolérante) :
- le champ est lu sous `str_COMMENTAIRE`, `commentaire` ou `strCOMMENTAIRE` dès qu'une route le donne : rien à
  republier quand la demande 83 sera livrée ;
- sans le champ, l'icône apparaît pour toutes les lignes de l'inventaire après le filtre « Commentées » (sa réponse
  dit aussi quelles lignes n'ont pas de commentaire), ou sur une ligne commentée depuis l'appareil ;
- aucune requête de plus à l'ouverture d'un inventaire ou d'un rayon (règle de la transmission).

## 2. Demande 82 livrée : « Ajouter » fait par le serveur

La demande 82 (5.2.0) est livrée sur la branche serveur `PRES-/demande82-cumul-inventaire` (15/12), pas encore
fusionnée dans `integration/recette-2026-10-29`. Points A, B, C conformes ; D (gzip, ordre total des routes `details*`)
non livré ; ligne inconnue et inventaire clôturé en `200 {success:0}` au lieu de 404 / 409 (forme déjà lue). Détail
point par point : `docs/DEMANDE_SERVEUR_COMPTAGE.md` § 5, « État au 15/12/2026 ».

Adaptations :
- connexion : `capacites.cumulServeur: true` → le serveur fait l'addition ; absent → comportement 5.2.0 ;
- « Ajouter » (saisie guidée, fiche du produit scanné) : la saisie part en `mode: "ajouter"` avec une **clé** de 32
  caractères gardée avec la saisie (deux terminaux sur le même produit s'additionnent ; une réponse perdue est renvoyée
  avec la même clé : jamais compté deux fois) ; la quantité finale rendue par le serveur remplace le total estimé ;
- repli : 400 `MODE_INVALIDE` ou route absente → la saisie repart en quantité totale (comme en 5.2.0) et ce serveur
  n'est plus essayé ; une saisie encore en attente sur la même ligne → total (jamais deux ajouts mêlés) ;
- le mode n'est **jamais** envoyé à un serveur qui ne l'annonce pas : un serveur plus ancien ignore `mode` et
  remplacerait par la seule saisie ;
- `GET v1/user/droits` (`droitsInventaire`, point C) relu à l'ouverture d'un inventaire, seulement sur un serveur qui
  annonce la demande 82 : un changement du paramètre `KEY_INVENTAIRE_CUMUL_QUANTITE` est vu sans reconnexion ;
- inchangé : compte sans `P_INVENTAIRE_VOIR_DEJA_COMPTE` → « Remplacer » seul (le total ne pourrait pas être affiché) ;
  versement de la collecte (déjà additionné par le serveur).

## Tests

- `test/commentaire_ligne_test.dart` (29) : lecture du champ ; écriture (saisie, modification, effacement, retours à la
  ligne, emojis, 300 → 255, texte du serveur) ; 409, 404, route absente, session, injoignable ; quantité et « Compté »
  inchangés (relus par `GET v1/inventaire/detail`) ; file : hors ligne puis rejeu (404 et 409 sur leur ligne sans
  bloquer les autres), mode Collecte, redémarrage, aucune requête sans commentaire en attente ; écrans : saisie guidée
  (feuille, clavier ouvert, compteur, présélection, « ✓ Enregistré », carte de même hauteur), 300 caractères, texte du serveur, clôturé (lecture
  seule), ligne supprimée, Collecte, serveur ancien (icône masquée, aucune requête), filtre « Commentées » (une requête
  à la demande) et serveur sans commentaires, fiche du produit scanné (la quantité n'est ni ouverte ni validée),
  récapitulatif et restants, journal sans le texte ; parcours de comptage : même nombre d'appuis (saisie guidée : 2 par
  produit ; scan : un OK), serveur avec et sans commentaires, 360 × 640 et tablette.
- `test/cumul_serveur_82_test.dart` (8) : annonce, `GET user/droits` (aucune requête sans la demande 82), addition
  (ligne jamais comptée, deux terminaux 5 + 3 + 4 = 12, même clé sans doublon), saisie guidée « Ajouter » en mode
  ajouter, réponse perdue (8, jamais 11), `MODE_INVALIDE` → total, serveur sans 82 inchangé, Collecte (pas d'ajouts
  mêlés).
- Faux serveur (`test/helpers/faux_prestige_http.dart`) : `ligne/commentaire` (normalisation du serveur, 404, 409),
  `inventaire/detail` (`COMMENTE`, pagination), champ dans les lignes (demande 83), mode « ajouter » avec clés,
  `capacites`, `user/droits`.
