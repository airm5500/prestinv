# Prestige Inventaire V3 5.1.1+29 : versement « Ajouter » et quantité déjà comptée non communiquée

Correctif de la 5.1.0+28 (commit `efa7336`). Même application (`com.dici.prestigeinventaire.v3`), mêmes écrans.

## 1. Le risque corrigé

Un compte sans le privilège P_INVENTAIRE_VOIR_DEJA_COMPTE ne reçoit pas le champ `quantiteSaisie` des lignes
d'inventaire. En 5.1.0, la reprise d'un versement de la collecte commencé en mode « Ajouter » (par exemple avant la
connexion avec ce compte) calculait « 0 + quantité collectée » pour une ligne déjà comptée : le PUT (qui REMPLACE)
effaçait le comptage existant.

## 2. Ce qui change (`lib/collecte/versement.dart`, moteur du versement)

En mode « Ajouter », une ligne déjà comptée dont la quantité n'est pas communiquée par le serveur (champ absent) et
sans saisie en attente sur l'appareil n'est JAMAIS envoyée (ni PUT, ni route avec auteur, rien dans la file) :

- elle reste « à verser » (rapport de versement, PDF / CSV) avec le motif :
  « Quantité déjà comptée non communiquée par le serveur : à verser en « Remplacer » ou par un compte autorisé. » ;
- les autres lignes sont versées normalement ; le versement reste à reprendre ;
- un total déjà calculé sans quantité connue (5.1.0) est abandonné et recalculé à la reprise.

À la reprise (deux interfaces), le bouton « Reprendre en « Remplacer » » bascule ce versement en « Remplacer » : ces
lignes sont alors versées avec la quantité collectée ; les lignes déjà versées ne sont jamais renvoyées. Bascule
refusée pendant un lot resté sans réponse (renvoyé à l'identique, même clé).

## 3. Ce qui ne change pas

Quantité déjà comptée connue (champ présent, saisie en attente sur l'appareil, ou total déjà calculé sur une quantité
connue) : comportement inchangé (Ajouter = existante + collecte). Versement en lot (le serveur additionne lui-même),
mode « Remplacer », saisie, file des saisies.

## 4. Tests

`test/versement_quantite_masquee_test.dart` : reprise d'un versement « Ajouter » avec un compte sans
`voirDejaCompte` → aucune pose pour ces lignes, comptage existant intact, motif, autres lignes versées (échoue sur
`efa7336` : 4 posé à la place de 6) ; nouveau versement ; bascule en « Remplacer » (moteur et écrans des deux
interfaces) ; bascule refusée pendant un lot ; quantité connue inchangée (6 + 4 = 10).
