# Prestige Inventaire V3 5.2.0+30 : inventaire de 6 800 produits, cumul de quantité, clavier de la recherche

Trois retours du pharmacien. Même application (`com.dici.prestigeinventaire.v3`), mêmes écrans, aucune nouvelle route
serveur exigée (les serveurs anciens fonctionnent comme avant).

## 1. « Chargement lent au clic sur un inventaire de 6 800 produits »

### Causes mesurées (faux serveur, inventaire fictif de 6 800 produits, `test/performance/inventaire_6800_test.dart`)

| Étape | 5.1.1 | 5.2.0 |
|---|---|---|
| Saisie sur un emplacement de 6 800 produits, serveur ancien : lignes téléchargées | 13 600 (≈ 2,5 Mo) | 6 802 |
| Choix de l'emplacement, 20 emplacements, serveur ancien : lignes téléchargées | 6 800 | 40 (une par question) |
| Avancement (« Voir les inventaires », « Actualiser »), 20 emplacements, serveur à jour | 41 requêtes, 6 800 lignes | 2 requêtes, lignes comptées seules |
| Liste de ≈ 1,8 Mo reçue | décodée sur le fil de l'écran (figé) | décodée dans un isolate |

1. **État des emplacements** (« commencé / terminé », serveur ancien) : pour savoir si un emplacement avait des
   produits comptés ou restants, l'application téléchargeait TOUTES les lignes comptées et restantes de chaque
   emplacement — sur un inventaire d'un seul emplacement de 6 800 produits, deux fois les 6 800 lignes à
   l'ouverture, en même temps que la liste à saisir. Désormais une seule ligne est demandée (`page=0&maxResult=1`,
   pagination déjà présente sur les routes `ws/inventaires/details*` du serveur : InventaireServiceImpl applique
   `setFirstResult(page)` / `setMaxResults(maxResult)` quand les deux sont donnés). Un serveur qui ignorerait ces
   paramètres renvoie la liste entière : même réponse.
2. **Avancement** : 1 requête + 2 par emplacement, toutes les lignes téléchargées, même sur un serveur à jour qui
   donne l'état de tous les emplacements en une requête (demande 30, `GET …/{id}/rayons/etat`). Serveur à jour :
   `rayons/etat` + `GET …/detailsAllTouched` (lignes comptées seulement : identifiants pour les saisies faites
   depuis sur l'appareil, écarts) — même résultat (vérifié contre l'ancien calcul). Serveur ancien : inchangé.
3. **Calculs de la liste pendant l'ouverture** : les calculs d'avancement de « Voir les inventaires » continuaient
   pendant l'ouverture de l'inventaire choisi ; ils s'arrêtent dès qu'un inventaire est ouvert et reprennent au
   retour sur l'accueil.
4. **Décodage** : une liste reçue de plus de 256 Ko est décodée dans un isolate (`ApiService.
   seuilDecodageHorsInterface`) : l'écran reste fluide pendant le décodage. Mêmes données, mêmes messages d'erreur.

Pas en cause (mesuré) : aucune requête par ligne, aucun tri ni filtre quadratique (rapport des durées 6 800 / 1 700
produits ≈ ×3, linéaire), liste des résultats virtualisée (`ListView.builder`), aucun produit écrit dans un cache.
La liste d'un emplacement reste lue en entier (la saisie guidée, « 1 / 6800 », les filtres et les oublis en ont
besoin) : une lecture par pages demanderait un ordre stable côté serveur (voir la demande 82, point D, compression).

## 2. « Cumul quantité : est-il cumulé ? pas même quand on active le paramètre sur le serveur ? »

### Le paramètre

`KEY_INVENTAIRE_CUMUL_QUANTITE` (table `t_parameters` de l'officine, « 0 » non, « 1 » oui, migration
`V7.6.50__demande75_controle_bl_inventaire.sql`). Le serveur l'envoie dans `droits.cumulQuantite` (booléen) de la
réponse de connexion `POST /api/v1/user/auth` (AccountResource, demande 75 B) ; le serveur ne le lit vrai QUE pour la
valeur exacte « 1 » (`ReceptionMobileService.cumulQuantiteInventaire`). L'application le lit à CHAQUE connexion (jamais
gardé sur l'appareil) ; il prime sur le réglage de l'appareil (affiché en lecture seule « Défini sur le serveur »).
Serveur sans demande 75 (aucun `droits.cumulQuantite`) : réglage de l'appareil.

Le cumul est fait par l'application : produit déjà compté → « Remplacer » ou « Ajouter » (total = déjà compté +
saisie, envoyé au serveur, qui remplace par ce total).

### Le défaut corrigé

En **saisie guidée** (deux interfaces), une saisie déjà ENVOYÉE et confirmée par le serveur (mode **Direct**, mode par
défaut) n'était plus reconnue comme « déjà comptée » tant que l'emplacement n'était pas relu : la saisie suivante du
même produit la **remplaçait sans question**, paramètre actif ou non. En mode Collecte (saisie encore en attente) la
question était bien posée ; le scan (feuille de quantité) demandait au serveur et cumulait bien.
Désormais (`EntryProvider.checkExistingQuantityLocal`) : toute saisie faite depuis l'ouverture de l'emplacement
(confirmée ou non) et toute saisie encore en attente sur l'appareil comptent comme « déjà comptée » → « Remplacer » /
« Ajouter » (5 puis 3 → Ajouter = 8, envoyé au serveur).

Valeur du paramètre : en plus du booléen du serveur, une valeur brute est lue (« 1 », « true », « vrai », « O »,
« oui », « Y », « yes » → actif ; « 0 », « false », « faux », « N », « non », « no » → inactif ; autre → réglage de
l'appareil).

### À savoir (côté serveur, voir la demande 82)

- Seul « 1 » active le cumul côté serveur : « OUI », « O » ou « true » saisis dans le paramètre sont lus « non » par
  le serveur, qui envoie alors `cumulQuantite: false` (l'application ne voit pas la valeur saisie).
- Un changement du paramètre n'est pris en compte qu'à la connexion suivante (se déconnecter / se reconnecter).
- Le cumul reste calculé par l'appareil : deux terminaux qui comptent le même produit au même moment peuvent se
  remplacer ; un compte sans P_INVENTAIRE_VOIR_DEJA_COMPTE ne peut que « Remplacer ».
  → **demande serveur 82** (`docs/DEMANDE_SERVEUR_COMPTAGE.md`) : addition faite par le serveur, sans doublon,
  lecture tolérante du paramètre, paramètre relisible sans reconnexion.

## 3. « Quand on clique dans la zone recherche sur l'écran de saisie, le clavier ne sort pas pour saisir des lettres »

Cause : le champ de scan / recherche (`ChampDouchette`, saisie guidée, scan continu, écrans d'origine) n'a pas de
clavier à l'écran par défaut (`TextInputType.none` : la douchette tape dedans, le pavé numérique reste visible) ; seule
la petite icône clavier l'affichait — un toucher dans le champ ne faisait rien.

Correctif : un toucher dans le champ affiche le clavier TEXTE (recherche par nom), exactement comme l'icône ; l'icône
« Masquer le clavier (scan) » remet le mode scan et le pavé numérique. La douchette ne touche jamais l'écran : lecture
d'un code inchangée (touches ou remplissage direct), et même clavier ouvert, un scan terminé par Entrée reste un code.
La quantité garde son pavé numérique.

## 4. Tests

- `test/performance/inventaire_6800_test.dart` (6) : saisie sur 6 800 produits (requêtes, lignes, durée, « Suivant »),
  choix de l'emplacement (20 × 340), avancement serveur à jour = calcul par emplacement en 2 requêtes, décodage en
  isolate identique, absence de travail quadratique. Échoue sur 5.1.1 (13 600 lignes, 6 800 lignes, 41 requêtes).
- `test/cumul_quantite_test.dart` (8) : formats de la valeur, priorité sur l'appareil, relu à chaque connexion,
  paramètre actif → cumul (Direct et Collecte), Remplacer, inactif → remplacement. Échoue sur 5.1.1 (mode Direct :
  3 au lieu de 8, sans question).
- `test/clavier_recherche_test.dart` (7) : toucher → clavier texte (deux interfaces, scan continu), lettres →
  résultats, douchette sans clavier, scan Entrée clavier ouvert, retour au pavé numérique. Échoue sur 5.1.1 (5).
- Version 5.2.0+30 : `pubspec.yaml`, `VERSIONS_SUNMI.md`, `test/README.md`, tests de version.
