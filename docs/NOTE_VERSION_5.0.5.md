# Prestige Inventaire V3 5.0.5+27 : refus 423 « heure du serveur fausse » — message destiné aux applications (demande 73)

Réponse du serveur à la demande 73 (branche `integration/recette-2026-10-29`, commit `936be80`, lu en lecture seule).
Même application (`com.dici.prestigeinventaire.v3`), même nom, même icône, mêmes écrans.

## 1. Ce que le serveur envoie désormais

Tant que l'heure du serveur est fausse, toute écriture est toujours refusée en **HTTP 423**, avec un champ de plus :

```json
{"success": false, "horlogeBloquee": true,
 "msg": "Opération refusée : l'heure du serveur est fausse. Faites « Mettre à jour » ou appelez l'administrateur pour remettre l'heure dans Windows.",
 "msgAppli": "Opération refusée : l'heure du serveur Prestige est fausse. Demandez à l'administrateur de la remettre à l'heure."}
```

Le bouton « Mettre à jour » n'existe que sur le web : `msg` ne convient pas au terminal.

## 2. Ce qui change (`lib/api/api_service.dart`, `ApiService.horlogeBloquee`)

Partout où le refus 423 est lu (un seul point de lecture) : **`msgAppli` s'il est présent et non vide** ; sinon `msg`
(ou `message`) comme en 5.0.4 ; sinon « Opération refusée par le serveur (code 423). ». Un `msgAppli` vide, fait
d'espaces ou `null` compte comme absent. Les autres codes ne sont pas concernés.

Le message retenu s'affiche aux mêmes endroits qu'en 5.0.4 : motif « En attente (…) » dans « À envoyer », bandeau
« N saisies en attente d'envoi. <message> » (deux interfaces), mode Direct, corrections Écarts / Restants, versement
de la collecte (route avec auteur, versement en lot), création d'inventaire, produits retenus, licence.

## 3. Ce qui ne change pas

Saisies gardées en attente (jamais « refusées »), envoi groupé arrêté au premier refus, relances espacées (15 s → 2 min,
pas de boucle), envoi seul, dans l'ordre et sans doublon quand l'heure est remise, lot gardé avec la même clé, pas de
repli sur `PUT`. Journal : le code 423 seulement, jamais `msg` ni `msgAppli`. Écran de connexion (`horloge/public`)
inchangé. Les saisies classées « refusées » par la 5.0.3 (motif = ancien `msg`) sont toujours remises en attente au
chargement.

## 4. Tests

`test/reseau/horloge_bloquee_test.dart`, groupe « Demande 73 » (vrai serveur HTTP local, données fictives) : `msgAppli`
présent, vide, blanc, `null`, absent, sur chaque écriture déjà couverte (file : motif, bandeau, interruption, relances
espacées, envoi sans doublon ; envoi d'une ligne ; corrections ; `POST inventaire/ligne/quantite` ; versement en lot ;
création d'inventaire ; produits retenus ; licence), journal sans aucun des deux messages ;
`test/e2e/horloge_bloquee_test.dart` (application entière : bandeau avec `msgAppli`, deux interfaces ; `msgAppli`
vide → `msg`) ; non-régression `v3_identite_test`, `version_gradle_test` (5.0.5+27).
