# Prestige Inventaire V3 5.1.0+28 : droits d'inventaire définis sur le serveur (demande 75, partie B)

Réponse du serveur à la demande 75 partie B (réponse du 30/11). Le code serveur n'est pas encore publié : l'application
suit le contrat ci-dessous et reste **tolérante** (ancien serveur : rien ne change). Même application
(`com.dici.prestigeinventaire.v3`), même nom, même icône.

## 1. Ce que le serveur envoie

- Privilèges `P_INVENTAIRE_VOIR_STOCK_THEORIQUE` et `P_INVENTAIRE_VOIR_DEJA_COMPTE` ; paramètre
  `KEY_INVENTAIRE_CUMUL_QUANTITE` (0 non, défaut / 1 oui). Création : `P_CREER_INVENTAIRE`, inchangé.
- `POST v1/user/auth` : `droits` = `{"creerInventaire": bool, "voirStockTheorique": bool, "voirDejaCompte": bool,
  "cumulQuantite": bool}` (le reste de la réponse inchangé).
- Lignes d'inventaire (`details`, `detailsUntouchedRayon`, `detailsTouchedRayon`, `detailsAll`, `detailsAllUntouched`,
  `detailsAllTouched`, `detailsAllEcarts`) : sans `voirStockTheorique`, le champ `quantiteInitiale` est ABSENT ; sans
  `voirDejaCompte`, le champ `quantiteSaisie` est ABSENT.
- `PUT v1/ws/inventaires/details` : inchangé (`{"success":1,"id":…,"quantite":…}`) ; il REMPLACE la quantité.

## 2. Réglages

Serveur à jour (`droits.voirStockTheorique` booléen présent) : « Afficher le stock théorique », « Cumul de quantité »
et « Masquer la quantité déjà comptée » (= inverse de `voirDejaCompte`) suivent le serveur et s'affichent en lecture
seule, avec « Défini sur le serveur. Un changement de droits demande une reconnexion. » (deux interfaces). Ces valeurs
ne sont jamais enregistrées sur l'appareil : à la déconnexion, ou avec un ancien serveur, les réglages de l'appareil
reviennent tels quels. « Autoriser la création d'inventaire aux autres comptes » disparaît : la création suit le seul
droit `creerInventaire` (absent ou illisible sur un serveur à jour : création refusée).

Ancien serveur (sans ces champs) : réglages de l'appareil, modifiables, comme en 5.0.5.

## 3. Quantité absente ≠ 0

Un `quantiteInitiale` / `quantiteSaisie` absent est « non communiqué » ; il n'est jamais lu comme 0 :

- saisie guidée, scan, saisie rapide : stock théorique non affiché ; quantité déjà comptée « ••• » (nouvelle
  interface) ou « *** » (ancienne), jamais « 0 » ;
- écarts : écart et valeur « — » ; « Garder » sans chiffre (n'envoie rien, la ligne est marquée vérifiée) ; bilan non
  calculé ; écarts d'un rayon : liste des écarts du serveur (`detailsAllEcarts`) ;
- récapitulatif, analyse, avancement : totaux et nombre d'écarts « — » / « Écarts non calculables… », jamais 0 ;
- PDF / CSV (écarts, récapitulatif, analyse, export des saisies) : colonnes non communiquées retirées (écart et valeur
  aussi s'il manque l'une des deux quantités), lignes sans quantité non exportées ;
- cache : un champ absent reste absent (jamais réécrit en 0). Un champ présent à `null` (ancien serveur) vaut 0 comme
  avant.

## 4. Cumul : « Remplacer » seul quand la quantité n'est pas communiquée

Décision du pharmacien : le comportement de « Cumul de quantité » (Remplacer / Ajouter, y compris avec « Masquer la
quantité déjà comptée ») est STRICTEMENT inchangé quand l'application connaît la quantité déjà comptée. Seul le cas où
le serveur ne l'envoie pas propose « Remplacer » seul, avec : « La quantité déjà comptée n'est pas communiquée par le
serveur : seul « Remplacer » est possible. » (saisie guidée, scan, saisie rapide, versement de la collecte). Aucune
demande « ajouter » au serveur.

## 5. Ce qui ne change pas

Saisie, file des saisies (`saisie_queue.dart` : 423 / `msgAppli`, relances espacées), envoi, moteur du versement de la
collecte et versement en lot (seul le choix du mode est limité à « Remplacer » dans le cas du § 4).

## 6. Tests

`test/unitaires/demande_75_test.dart` (forme exacte du contrat, ancien serveur, réglages, absent ≠ 0, PDF / CSV),
`test/integration/droits_serveur_test.dart` (vrai HTTP : connexion, toutes les routes de lignes, « déjà compté »,
PUT, avancement), `test/e2e/droits_serveur_test.dart` (application entière, deux interfaces : Réglages en lecture
seule, saisie sans stock théorique, « Remplacer » seul, création, ancien serveur), `test/droits_serveur_ecrans_test.dart`
(écarts, récapitulatif, analyse, restants, scan, versement, deux interfaces).
