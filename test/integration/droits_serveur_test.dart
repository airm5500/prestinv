// INTÉGRATION — 5.1.0 (demande 75, partie B ; réponse du serveur du 30/11), contre le faux serveur Prestige
// servi en VRAI HTTP (127.0.0.1), données fictives :
//  - POST v1/user/auth : `droits` = {creerInventaire, voirStockTheorique, voirDejaCompte, cumulQuantite} lus et
//    appliqués aux réglages (lecture seule) ; déconnexion / ancien serveur → réglages de l'appareil ;
//  - lignes d'inventaire (details, detailsUntouchedRayon, detailsTouchedRayon, detailsAll, detailsAllUntouched,
//    detailsAllTouched, detailsAllEcarts) : champ masqué ABSENT → null, jamais 0 ;
//  - « déjà compté ? » (cumul) : compté mais quantité absente → `compte: true, quantite: null` (jamais « jamais
//    compté », jamais 0) ; avancement : nombre d'écarts inconnu (null), pas 0 ;
//  - PUT v1/ws/inventaires/details inchangé (remplace, réponse {success, id, quantite}).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:prestinv/api/api_service.dart';
import 'package:prestinv/config/app_config.dart';
import 'package:prestinv/models/product.dart';
import 'package:prestinv/providers/auth_provider.dart';
import 'package:prestinv/services/identifiants_securises.dart';
import 'package:prestinv/ui/avancement.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/coffre_memoire.dart';
import '../support/donnees_fictives.dart';
import '../support/faux_serveur_prestige.dart';

late FauxServeurPrestige serveur;

Future<(AuthProvider, ApiService, AppConfig)> connecte({Map<String, Object> prefs = const {}}) async {
  SharedPreferences.setMockInitialValues(
      {'localApiAddress': '127.0.0.1', 'localApiPort': '${serveur.port}', 'appName': 'prestige', ...prefs});
  final config = AppConfig();
  await config.load();
  final auth = AuthProvider();
  expect(await auth.login(CompteFictif.login, CompteFictif.motDePasse, config), isTrue, reason: auth.errorMessage);
  return (auth, ApiService(baseUrl: config.currentApiUrl, cookie: () => auth.sessionCookie), config);
}

void main() {
  setUpAll(() {
    HttpOverrides.global = null;
    IdentifiantsSecurises.instance = IdentifiantsSecurises(coffre: CoffreMemoire());
  });

  setUp(() async {
    ApiService.clientParDefaut = null;
    ApiService.oublierRoutesAbsentes();
    AvancementCalcul.viderCache();
    serveur = FauxServeurPrestige();
    await serveur.demarrer();
  });

  tearDown(() => serveur.arreter());

  group('Connexion', () {
    test('serveur à jour : droits appliqués aux réglages, appareil inchangé ; déconnexion → réglages de l\'appareil', () async {
      serveur.serveurRecent = true;
      serveur.catalogue.droitsServeur(stock: false, dejaCompte: false, cumul: true);
      final (auth, _, config) = await connecte(prefs: {'showTheoreticalStock': true, 'isCumulEnabled': false, 'masquerDejaCompte': false});
      expect(serveur.recues('user/auth').single.methode, 'POST');
      expect(auth.user!.droitsInventaire, isNotNull);
      expect(auth.user!.droitCreation, isTrue);
      expect(config.reglagesServeur, isTrue);
      expect((config.showTheoreticalStock, config.masquerDejaCompte, config.isCumulEnabled), (false, true, true));
      final prefs = await SharedPreferences.getInstance();
      expect((prefs.getBool('showTheoreticalStock'), prefs.getBool('isCumulEnabled'), prefs.getBool('masquerDejaCompte')), (true, false, false));
      await auth.logout(config);
      expect(config.reglagesServeur, isFalse);
      expect((config.showTheoreticalStock, config.masquerDejaCompte, config.isCumulEnabled), (true, false, false));
    });

    test('ancien serveur (sans les nouveaux champs) : réglages de l\'appareil, aucune requête de plus', () async {
      for (final recent in [false, true]) {
        serveur.serveurRecent = recent; // récent = creerInventaire seul (serveur 4.15)
        final (auth, _, config) = await connecte(prefs: {'showTheoreticalStock': false, 'isCumulEnabled': true, 'masquerDejaCompte': true});
        expect(auth.user!.droitsInventaire, isNull);
        expect(config.reglagesServeur, isFalse);
        expect((config.showTheoreticalStock, config.masquerDejaCompte, config.isCumulEnabled), (false, true, true));
        expect(serveur.requetes.where((r) => r.route == 'user/auth'), isNotEmpty);
        serveur.requetes.clear();
      }
    });

    test('reconnexion avec d\'autres droits : nouveaux droits appliqués', () async {
      serveur.serveurRecent = true;
      serveur.catalogue.droitsServeur(stock: false, dejaCompte: true);
      final (auth, _, config) = await connecte();
      expect(config.showTheoreticalStock, isFalse);
      serveur.catalogue.droitsServeur(stock: true, dejaCompte: false, cumul: true);
      expect(await auth.login(CompteFictif.login, CompteFictif.motDePasse, config), isTrue);
      expect((config.showTheoreticalStock, config.masquerDejaCompte, config.isCumulEnabled), (true, true, true));
    });
  });

  group('Lignes d\'inventaire : champ masqué ABSENT → non communiqué (jamais 0)', () {
    for (final (stock, compte) in [(false, true), (true, false), (false, false), (true, true)]) {
      test('voirStockTheorique=$stock, voirDejaCompte=$compte : toutes les routes de lignes', () async {
        serveur.serveurRecent = true;
        serveur.catalogue.droitsServeur(stock: stock, dejaCompte: compte);
        final (_, api, _) = await connecte();
        final listes = <String, List<Product>>{
          'details': await api.fetchProducts('INV1', 'S2B2'),
          'detailsAll': await api.fetchProducts('INV1', null),
          'detailsAllEcarts': await api.fetchGlobalVariances('INV1'),
          'detailsAllUntouched': await api.fetchUntouchedProducts('INV1'),
          'detailsUntouchedRayon': await api.fetchUntouchedProductsByRayon('INV1', 'S2B2'),
          'detailsTouchedRayon': await api.fetchTouchedProductsByRayon('INV1', 'S2B2'),
        };
        for (final MapEntry(key: route, value: ps) in listes.entries) {
          expect(ps, isNotEmpty, reason: route);
          for (final p in ps) {
            expect(p.quantiteInitiale == null, !stock, reason: '$route : quantiteInitiale');
            expect(p.quantiteSaisie == null, !compte, reason: '$route : quantiteSaisie');
            if (!stock || !compte) expect(p.ecart, isNull, reason: '$route : écart non calculable');
          }
        }
        // Les autres champs sont identiques.
        final ref = listes['detailsAll']!.firstWhere((p) => p.id == 2);
        expect((ref.produitCip, ref.produitName, ref.produitPrixAchat, ref.dtUpdated), ('3400935959001', 'AMOXICILLINE 500 GÉL B/12', 1450.0, '2026-10-13T08:55:00'));
        expect(serveur.catalogue.produit(2).saisi, 6, reason: 'rien n\'a été écrit');
      });
    }
  });

  group('Déjà compté (cumul) et avancement', () {
    test('compté, quantité masquée → compte: true, quantite: null (jamais « jamais compté ») ; jamais compté → false', () async {
      serveur.serveurRecent = true;
      serveur.catalogue.droitsServeur(stock: false, dejaCompte: false, cumul: true);
      final (_, api, _) = await connecte();
      final compte = await api.verifierDejaCompteEtat('INV1', '3400935959001', ligneId: 2);
      expect((compte.compte, compte.quantite), (true, null));
      expect(await api.verifierDejaCompte('INV1', '3400935959001', ligneId: 2), isNull, reason: 'ancienne signature : quantité seulement');
      final jamais = await api.verifierDejaCompteEtat('INV1', '3400937000003', ligneId: 4);
      expect((jamais.compte, jamais.quantite), (false, null));
      final sansLigne = await api.verifierDejaCompteEtat('INV1', '3400935959001');
      expect((sansLigne.compte, sansLigne.quantite), (true, null));
    });

    test('quantité communiquée : inchangé (compte: true, quantité)', () async {
      serveur.serveurRecent = true;
      serveur.catalogue.droitsServeur(stock: false, dejaCompte: true, cumul: true);
      final (_, api, _) = await connecte();
      final r = await api.verifierDejaCompteEtat('INV1', '3400935959001', ligneId: 2);
      expect((r.compte, r.quantite), (true, 6));
    });

    test('PUT details inchangé (remplace) avec les droits masqués', () async {
      serveur.serveurRecent = true;
      serveur.catalogue.droitsServeur(stock: false, dejaCompte: false, cumul: true);
      final (_, api, _) = await connecte();
      final r = await api.poserQuantite(2, 9);
      expect(r.estOk, isTrue, reason: r.message);
      expect(serveur.catalogue.produit(2).saisi, 9, reason: 'la quantité saisie remplace');
    });

    test('avancement : quantités masquées → nombre d\'écarts inconnu (null), comptés et total inchangés', () async {
      for (final masque in [false, true]) {
        AvancementCalcul.viderCache();
        serveur.serveurRecent = true;
        serveur.catalogue.droitsServeur(stock: !masque, dejaCompte: true);
        final (_, api, _) = await connecte();
        final calcul = AvancementCalcul();
        expect(await calcul.actualiser(api, 'INV1'), FinAvancement.termine);
        final r = calcul.resultat('INV1')!;
        expect(r.comptes, isNotNull);
        expect(r.totalProduits, 12);
        expect(r.ecarts == null, masque, reason: masque ? 'inconnu, jamais 0' : 'calculé');
        if (!masque) expect(r.ecarts, greaterThan(0));
      }
    });
  });
}
