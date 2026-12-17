# Transmission à Prestige Inventaire V3 — 16/12/2026 : demande 85 (commentaire de ligne dans les routes de lecture)

À joindre aux transmissions du dépôt `prestinv` (`docs/serveur/`), en réponse à la transmission serveur du 15/12
« demande 85 » (`docs/DEMANDE_SERVEUR_COMPTAGE.md`, § 5). Émetteur : serveur Prestige, branche
`PRES-/demande85-commentaire-ligne-inventaire` (tirée de `integration/recette-2026-10-29`, pas encore fusionnée).
Aucune migration de base.

## Ce qui est fait

### 1. Le commentaire part avec chaque ligne, dans les routes que l'application lit

Les sept routes

```
GET v1/ws/inventaires/details?idInventaire=…&idRayon=…&query=…&page=…&maxResult=…
GET v1/ws/inventaires/detailsUntouchedRayon   (mêmes paramètres)
GET v1/ws/inventaires/detailsTouchedRayon     (mêmes paramètres)
GET v1/ws/inventaires/detailsAll?idInventaire=…&query=…&page=…&maxResult=…
GET v1/ws/inventaires/detailsAllUntouched     (mêmes paramètres)
GET v1/ws/inventaires/detailsAllTouched       (mêmes paramètres)
GET v1/ws/inventaires/detailsAllEcarts        (mêmes paramètres)
```

portent sur **chaque ligne** la clé `str_COMMENTAIRE` :

```json
{ "id": 118468, "produitName": "…", "produitCip": "…", "produitPrixAchat": 1200, "produitPrixUni": 1850,
  "quantiteInitiale": 12, "quantiteSaisie": 10, "dtUpdated": "…", "boolInventaire": true,
  "auteurId": "…", "auteurLogin": "…", "auteurNom": "…",
  "str_COMMENTAIRE": "Carton abîmé" }
```

- Chaîne, **`""` sans commentaire**, jamais `null`, jamais absente, une seule fois par ligne.
- **Jamais masquée par les droits** : sans `P_INVENTAIRE_VOIR_STOCK_THEORIQUE` / `P_INVENTAIRE_VOIR_DEJA_COMPTE`,
  `quantiteInitiale` / `quantiteSaisie` restent absentes comme avant ; `str_COMMENTAIRE` est toujours là.
- Même valeur que `v1/inventaire/detail` (écran web) et que la base pour la même ligne, avec ou sans `page` /
  `maxResult`, inventaire ouvert ou clôturé (lecture seule).
- Lue dans la même requête que la ligne : **aucune requête de plus**. Mesuré : 2 requêtes SQL sur les lignes et
  5 en tout par page, avant comme après (page vide : 1 et 4).
- Les autres clés ne changent pas. La clé `commentaire` n'est pas envoyée : seule `str_COMMENTAIRE` l'est.
- Une ligne commentée et non comptée reste non comptée (`detailsAllUntouched`, pas de `dtUpdated`).

### 2. Capacité annoncée à la connexion

`POST v1/user/auth` rend `capacites.commentaireLigne: true`. Elle s'ajoute à `capacites.cumulServeur` (demande 82) ;
quand les deux branches seront fusionnées : `"capacites": {"cumulServeur": true, "commentaireLigne": true}` (vérifié
sur l'arbre combiné). Recommandation : afficher l'icône « note » dès que `str_COMMENTAIRE` est présent sur les lignes ;
la capacité sert seulement à savoir, avant toute lecture, que le serveur gère les commentaires.

### 3. Changement à l'écriture : les emojis

Constat en préparant le jeu d'essai : la base de Prestige stocke le texte en utf8 sur 3 octets. Un commentaire qui
contenait **un seul emoji** faisait répondre `POST v1/inventaire/ligne/commentaire` en **500** (rien n'était
enregistré). Corrigé :

| Envoi | Statut | Réponse |
|---|---|---|
| Texte avec emojis | 200 | emojis retirés (remplacés par une espace, espaces réduites) ; `str_COMMENTAIRE` = texte enregistré |
| Texte fait d'emojis seuls (y compris composés : `👨‍👩‍👧‍👦`, drapeaux) | 400 | `{"success": false, "errors": "Les émojis et symboles spéciaux ne sont pas acceptés dans le commentaire."}` ; le commentaire existant est **gardé** |

Les caractères invisibles qui composent les emojis (liant U+200D, sélecteurs U+FE00 à U+FE0F, U+20E3) et les autres
caractères de format invisibles sont retirés aussi : un emoji composé ne laisse jamais un commentaire « vide à
l'écran ». Les symboles sur 3 octets restent (`❤️` devient `❤`, `1️⃣` devient `1`).

Les accents, `«` `»`, `—`, `✓`, `n°`, `Œ` sont gardés tels quels. Le reste ne change pas (vide = commentaire retiré,
255 caractères au plus, 404 ligne inconnue, 409 inventaire clôturé).

À prévoir dans l'application : afficher le texte renvoyé (déjà demandé le 15/12) ; traiter le 400 comme le 409
(message sur la ligne, sans bloquer les autres envois de la file hors ligne) ; idéalement, ne pas proposer le clavier
emoji dans le champ.

## Ce qui a été vérifié côté serveur

- Test `src/test/e2e/mobile/test-demande85-1512.js` (vraie session `v1/user/auth`), qui échoue sur l'ancien code et
  passe sur le nouveau : sept routes, entières et par pages de 3 recollées ; lignes attendues par route ; jeu varié
  (sans commentaire, court, 300 → 255, accents et emojis, 255 caractères dont 127 emojis, emojis seuls, retours à la
  ligne, commentaire effacé, lignes comptées à 0, 1, 7 et non comptées, avec et sans écart, inventaire clôturé) ;
  rapprochement avec `v1/inventaire/detail`, son filtre « Commentées » et la base ; trois combinaisons de droits ;
  JSON brut ; nombre de requêtes SQL ; bilan : base remise à l'identique.
- Test de cohérence `Demande85CoherenceTest` (milliers de cas tirés au hasard, graine fixe).
- Non-régression : tests des demandes 72, 75 et 82, état des rayons, lecture en panne, saisie et clôture, commentaire
  de ligne de l'écran web (13/12) ; contre-vérification Codex.

## Point connu, non traité ici

Les sept routes trient par libellé seul (`ORDER BY strNAME`, inchangé) : deux produits de même libellé à cheval sur
deux pages peuvent, en théorie, apparaître deux fois ou pas du tout d'une page à l'autre. Défaut antérieur, signalé
au serveur pour une correction à part (tri complété par l'identifiant de ligne).
