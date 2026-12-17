# Prestige Inventaire V3 5.3.1+32 : commentaire de ligne — emojis, refus 400, capacité `commentaireLigne`

Même application (`com.dici.prestigeinventaire.v3`), mêmes écrans. Un serveur ancien fonctionne exactement comme en
5.3.0.

## Numérotation : « demande 85 » côté serveur = demande 83 côté application

La demande serveur « commentaire de ligne dans les routes de lecture » a été émise sous le numéro 85 (5.3.0), puis
renumérotée **83** dans nos documents (les numéros 83 et 84 n'étaient pas utilisés). Le serveur garde l'ancien
numéro : sa **« demande 85 »** est notre **demande 83** (`docs/DEMANDE_SERVEUR_COMPTAGE.md` § 5).

Livrée par le serveur le 16/12 (branche `PRES-/demande85-commentaire-ligne-inventaire`, commit de transmission
`886664ed`), fusionnée depuis dans `integration/recette-2026-10-29`. Sa transmission de retour est copiée telle quelle :
`docs/serveur/TRANSMISSION_MOBILE_2026-12-16_demande85-commentaire-ligne.md`.

## Ce que le serveur a changé

- **Lecture** : `str_COMMENTAIRE` présent sur chaque ligne des sept routes `ws/inventaires/details*` (`""` sans
  commentaire, jamais masqué par les droits, aucune requête SQL de plus). La 5.3.0 le lisait déjà : l'icône « note »
  apparaît sur chaque ligne dès l'ouverture, sans requête de plus.
- **Connexion** : `capacites.commentaireLigne: true` dans la réponse de `POST v1/user/auth`.
- **Écriture** (`POST v1/inventaire/ligne/commentaire`) : la base de Prestige est en utf8 sur 3 octets, les emojis ne
  passent pas (avant : 500, rien d'enregistré).
  - texte avec emojis : **200**, emojis retirés (`str_COMMENTAIRE` = texte enregistré) ;
  - texte fait d'emojis seuls (composés, drapeaux, liant U+200D, sélecteurs U+FE00 à U+FE0F, U+20E3) : **400**
    `{"success": false, "errors": "Les émojis et symboles spéciaux ne sont pas acceptés dans le commentaire."}`, le
    commentaire existant est **gardé** ;
  - les symboles du BMP sur 3 octets restent : ✓, ❤ (sans sélecteur), « », —, n°, Œ, accents.

## Ce que fait l'application

### 1. Refus 400 : traité comme le 409

- Message affiché **sur la ligne** (et dans la feuille si elle est ouverte) : le champ `errors` du serveur, ou à défaut
  « Les émojis et symboles spéciaux ne sont pas acceptés dans le commentaire. ».
- **L'ancien commentaire reste affiché** : c'est celui du serveur, inchangé ; sous le message rouge, l'aperçu de la
  ligne garde la première ligne du commentaire du serveur (icône pleine).
- **File hors ligne non bloquée** : le commentaire refusé quitte la file, les suivants partent (comme 409 et 404).
- Un 400 qui n'est pas une réponse de Prestige (page HTML d'un portail) reste « réponse non reconnue » : commentaire
  gardé en attente, comme avant.

### 2. Emojis retirés à la saisie

- Champ du commentaire : un `TextInputFormatter` (`FiltreEmojis`, `lib/ui/ecrans/commentaire_ligne.dart`) retire à la
  frappe, au collage ou à la dictée les caractères hors BMP (code point > U+FFFF : emojis, drapeaux, tons de peau) et
  U+200D, U+FE00 à U+FE0F, U+20E3. `❤️` devient `❤`, `1️⃣` devient `1`. Accents, « », —, ✓, n°, Œ conservés.
- Placé avant la limite de 255 : le compteur `n / 255` compte le texte filtré.
- Coller ou taper **seulement** des emojis n'ajoute rien : ni le texte ni la sélection ne changent (un texte
  présélectionné n'est pas effacé par un emoji). Indication discrète « Émojis non acceptés » sous le champ, qui
  disparaît à la frappe suivante.
- Texte normal : envoyé exactement comme avant (aucune transformation).

### 3. Même filtre avant l'envoi ; jamais d'effacement par erreur

- `EmojisCommentaire.retirer` (`lib/inventaire/commentaires.dart`) est appliqué à l'enregistrement et avant chaque
  envoi : une file enregistrée par la 5.3.0 (texte avec emojis) part sans emojis.
- Un texte **non vide** qui deviendrait **vide** une fois filtré (emojis seuls) n'est **jamais envoyé** : ce serait un
  effacement du commentaire. Rien n'est écrit ni envoyé, le message « Les émojis et symboles spéciaux ne sont pas
  acceptés : commentaire non envoyé, le commentaire précédent est gardé. » est affiché (dans la feuille, ou sur la ligne
  pour un commentaire de la file). L'effacement voulu (« Effacer le commentaire », texte vide) est inchangé.

### 4. Capacité `commentaireLigne`

- Annoncée à la connexion : l'icône « note » s'affiche dès l'ouverture, même sur une ligne sans le champ (cache de
  l'appareil, ligne lue par une route qui ne le porte pas). Récapitulatif sur tablette : colonne « Note » dès
  l'ouverture (capacité lue une fois, pas pour chaque ligne).
- Absente (serveur ancien) : repli de la 5.3.0 inchangé (icône si le champ est lu, après le filtre « Commentées » ou
  un commentaire de l'appareil).
- **Aucune requête de plus** : la capacité vient de la réponse de connexion.

### Sécurité

Le texte du commentaire n'est toujours **jamais écrit dans le journal** : le refus 400 est journalisé sous la forme
« POST inventaire/ligne/commentaire : refusé (400, emojis ou symboles non acceptés) », sans le texte.

## Tests (données fictives)

`test/commentaire_ligne_test.dart` (29 → 43), groupe « 5.3.1 » :
- faux serveur réaliste : emojis retirés (200), emojis seuls → 400, commentaire existant gardé ;
- 400 sans `errors` → message français ; 400 page HTML → gardé en attente ;
- rejeu d'une file 5.3.0 : emojis seuls jamais envoyés (pas d'effacement), refus sur SA ligne, texte avec emojis
  normalisé avant l'envoi, file non bloquée ;
- 400 au rejeu : message du serveur sur la ligne, les autres partent ;
- pas d'effacement accidentel ; effacement voulu inchangé ;
- `EmojisCommentaire.retirer` : texte normal identique, `❤️` → `❤`, `1️⃣` → `1`, composés et drapeaux retirés ;
- formatter : emojis simples, composés, drapeaux, tons de peau, U+200D / U+FE0F / U+20E3 seuls → rien d'ajouté ;
  collage au milieu (curseur recalé) ; sélection non effacée ;
- feuille : filtre, « Émojis non acceptés », compteur juste (y compris 255 après filtre), texte normal envoyé tel quel ;
  collage d'emojis seuls sur un commentaire existant → rien envoyé ;
- 400 dans la feuille : message du serveur, ligne : message + ancien commentaire ;
- capacité : lue à la connexion, icône sur une ligne sans le champ, aucune requête de plus ; serveur ancien inchangé.

Faux serveur (`test/helpers/faux_prestige_http.dart`) : retrait des emojis comme le serveur (remplacés par une espace,
espaces réduites, caractères de format invisibles compris), 400 sur un texte d'emojis seuls (`emojisRetires`, activé
par défaut), `capaciteCommentaireLigne`, réponse forcée par ligne (`reponsesCommentaire`).
