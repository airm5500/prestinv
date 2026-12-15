# Transmission à Prestige Mobile — 15/12/2026 : commentaire par ligne d'inventaire

À joindre aux transmissions du dépôt `prestige_vente_app` (`docs/serveur/`). Émetteur : serveur Prestige (session
principale).

## Demande du pharmacien (15/12/2026)

> « Intégrer sur les inventaires le commentaire par ligne. Pas de régression souhaitée. Ajouter de façon ergonomique le
> bouton sur les produits. »

But : pendant le comptage, l'agent note sur une ligne ce qui reste à faire (« lot périmé en réserve », « à recompter
après réception », « étiquette prix fausse »…), pour que rien ne soit oublié. Le commentaire est ensuite repris sur le
poste : filtre « Lignes commentées » et édition PDF « Commentaires d'inventaire (corrections à faire) ».

## Ce qui existe déjà sur le serveur (rien à attendre)

Livré le 13/12 et présent dans `integration/recette-2026-10-29` (commit `66ddec54b`, migration `V8.5.9`, colonne
`t_inventaire_famille.str_COMMENTAIRE VARCHAR(255) NULL`). L'écran web s'en sert déjà : badge sur la ligne, bulle au
survol, filtre, PDF.

### 1. Lire le commentaire

Il part avec chaque ligne, dans la route de détail des lignes (celle de l'écran web ; si l'application lit les lignes
par une autre route, le signaler au serveur pour qu'il y ajoute le champ) :

```
GET v1/inventaire/detail?lg_INVENTAIRE_ID=…&str_TYPE=…&search_value=…&start=…&limit=…
```

Chaque ligne porte `str_COMMENTAIRE` (chaîne, **vide** `""` quand il n'y en a pas, jamais `null`). Aucune requête de
plus n'est nécessaire.

Filtre des seules lignes commentées : `str_TYPE=COMMENTE` (mêmes paramètres et même pagination que les autres filtres).

### 2. Écrire, modifier ou retirer le commentaire

```
POST v1/inventaire/ligne/commentaire
Content-Type: application/json

{ "lg_INVENTAIRE_FAMILLE_ID": "123456", "str_COMMENTAIRE": "à recompter après le BL de demain" }
```

| Cas | Statut | Réponse |
|---|---|---|
| Enregistré | 200 | `{"success": true, "str_COMMENTAIRE": "<texte enregistré>"}` |
| Texte vide ou fait d'espaces | 200 | le commentaire est **retiré** ; `str_COMMENTAIRE` vaut `""` |
| Ligne inconnue ou supprimée | 404 | `{"success": false, "errors": "Cette ligne d'inventaire n'existe plus."}` |
| Inventaire clôturé | 409 | `{"success": false, "errors": "… le commentaire n'a pas été enregistré …"}` |
| Session expirée | 401 | comme les autres routes |

Règles appliquées par le serveur (l'application n'a pas à les refaire, mais doit **afficher le texte renvoyé**, pas
celui saisi) :

- retours à la ligne et caractères de contrôle remplacés par un espace, espaces multiples réduits, bords coupés ;
- 255 caractères au plus (au-delà, le texte est coupé) : prévoir un compteur `n / 255` dans la saisie ;
- le commentaire **ne compte pas la ligne** : ni la quantité, ni la pastille « Compté », ni la date de comptage ne
  changent ;
- le texte n'est jamais écrit dans les journaux du serveur ; l'application ne doit pas non plus le journaliser.

## Ce qui est demandé à l'application

### Ergonomie du bouton (sur chaque produit de la liste d'inventaire)

- Une petite icône « note » sur la ligne du produit, à droite, **hors de la zone de saisie de la quantité** : un appui
  sur l'icône ne doit jamais ouvrir ni valider la quantité, et un appui sur la quantité ne doit jamais ouvrir le
  commentaire.
- Deux états visibles d'un coup d'œil :
  - pas de commentaire : icône discrète (contour) ;
  - commentaire présent : icône pleine ou pastille colorée, et la première ligne du texte en petit sous le libellé.
- Appui sur l'icône : feuille du bas (bottom sheet) avec le champ texte déjà rempli, **texte présélectionné**, clavier
  ouvert, compteur `n / 255`, boutons « Enregistrer » et « Effacer le commentaire ». Pas de fenêtre de confirmation :
  l'enregistrement se confirme dans le bouton (« ✓ Enregistré »), puis la feuille se ferme.
- Le même bouton depuis la fiche du produit scanné (après lecture du code), pour noter sans revenir à la liste.
- Inventaire clôturé : icône visible en lecture seule (le texte s'affiche, pas de modification).
- Filtre « Commentées » dans les filtres existants de la liste (via `str_TYPE=COMMENTE`).
- Hors ligne : même règle que pour les quantités dans l'application (file d'attente rejouée à la reconnexion) ; au
  rejeu, un 409 ou un 404 s'affiche sur la ligne concernée, sans bloquer les autres.

### Aucune régression

- Le parcours de comptage actuel (scan → quantité → suivant) ne prend **aucun appui de plus**.
- Pas de requête nouvelle tant que l'agent ne touche pas l'icône (le texte arrive déjà avec la ligne).
- Serveur ancien sans le champ : si `str_COMMENTAIRE` est absent des lignes, l'icône est masquée et rien ne change.

## Tests attendus côté application

- Saisie, modification, effacement ; texte avec retours à la ligne, emojis, 300 caractères (coupé à 255) ; le texte
  affiché est celui renvoyé par le serveur.
- Le commentaire ne modifie ni la quantité ni l'état « Compté » de la ligne (relu par `GET v1/inventaire/detail`).
- Inventaire clôturé : 409 affiché, rien d'enregistré.
- Ligne supprimée sur le poste pendant la saisie : 404 affiché.
- Rapprochement : le commentaire saisi sur mobile apparaît à l'identique sur le poste (badge, filtre « Lignes
  commentées », PDF), et inversement.
- Non-régression du parcours de comptage (même nombre d'appuis, même temps), à petit et grand écran.
