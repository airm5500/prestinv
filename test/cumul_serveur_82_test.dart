// 5.3.0 — DEMANDE 82 livrée par le serveur (branche PRES-/demande82-cumul-inventaire, commits 838e4ddc, 217dbe4f,
// 6bef70f3 du 15/12 ; pas encore fusionnée dans integration/recette-2026-10-29) :
//  A. `POST v1/inventaire/ligne/quantite` {mode:"ajouter", cle} : addition faite par le serveur, sans doublon ;
//     `capacites.cumulServeur: true` dans la réponse de connexion ;
//  C. `GET v1/user/droits` → `droitsInventaire`, relu sans reconnexion.
// L'application l'utilise SEULEMENT quand le serveur l'annonce (un serveur plus ancien ignore `mode` et REMPLACERAIT
// par la saisie) ; sinon, et si le serveur refuse le mode (400 MODE_INVALIDE), le total est envoyé comme en 5.2.0.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prestinv/api/api_service.dart';
import 'package:prestinv/config/app_config.dart';
import 'package:prestinv/models/inventory.dart';
import 'package:prestinv/models/user.dart';
import 'package:prestinv/saisie/saisie_queue.dart';
import 'package:prestinv/services/identifiants_securises.dart';
import 'package:prestinv/ui/ecrans/saisie_guidee_screen.dart';

import 'helpers/banc_essai.dart';
import 'helpers/coffre_memoire.dart';
import 'helpers/douchette_essai.dart';
import 'helpers/faux_prestige_http.dart';
import 'helpers/nouvelle_interface.dart';

final _inv = Inventory(id: 'INV1', libelle: 'Inventaire fictif');

String produitCourant(WidgetTester tester) => tester.widget<Text>(find.byKey(const ValueKey('nv-produit-courant'))).data!;

/// Banc connecté par la vraie connexion du faux serveur (cumul actif sur le serveur).
Future<Banc> connecte({bool demande82 = true, bool modeInvalide = false, SendMode mode = SendMode.direct}) async {
  final s = FauxPrestige()
    ..droitsServeur(stock: true, dejaCompte: true, cumul: true)
    ..cumulServeur82 = demande82
    ..modeInvalide82 = modeInvalide;
  final b = await preparerBanc(serveur: s, mode: mode);
  ApiService.oublierRoutesAbsentes();
  expect(await b.auth.login('essai', 'fictif', b.config), isTrue);
  return b;
}

ApiService apiDe(Banc b) => ApiService(baseUrl: b.config.currentApiUrl, cookie: () => b.auth.sessionCookie);

/// Saisie guidée (RAYON UN) : 5 sur le 2e produit, retour, puis 3 et « Ajouter ».
Future<int> cinqPuisAjouterTrois(WidgetTester tester, Banc b) async {
  tailleEcran(tester, telephone360);
  await tester.pumpWidget(monterNv(b, NvSaisieGuideeScreen(inventaire: _inv, rayonId: 'R1')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('nv-suivant')));
  await tester.pumpAndSettle();
  final id = b.entry.currentProduct!.id;
  await taperNv(tester, '5');
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('nv-precedent')));
  await tester.pumpAndSettle();
  await taperNv(tester, '3');
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('nv-ajouter')));
  await tester.pumpAndSettle();
  return id;
}

void main() {
  setUpAll(chargerPolicesReelles);
  setUp(() {
    reinitialiserDouchette();
    installerFauxRetour();
    IdentifiantsSecurises.instance = IdentifiantsSecurises(coffre: CoffreMemoire());
  });
  tearDown(() {
    ApiService.clientParDefaut = null;
    ApiService.oublierRoutesAbsentes();
  });

  group('annonce du serveur', () {
    test('capacites.cumulServeur à la connexion → mode « ajouter » ; serveur sans la demande 82 → non', () async {
      var b = await connecte();
      expect(apiDe(b).cumulServeur, isTrue);
      b = await connecte(demande82: false);
      expect(apiDe(b).cumulServeur, isFalse);
    });

    test('C : droitsInventaire relu par GET v1/user/droits (paramètre changé sans reconnexion) ; aucune requête sans la demande 82', () async {
      var b = await connecte();
      b.serveur.cumulQuantite = false;
      final d = DroitsInventaire.depuis(await apiDe(b).relireDroitsInventaire());
      expect(d!.cumulQuantite, isFalse);
      b.config.appliquerDroitsServeur(d);
      expect(b.config.isCumulEnabled, isFalse);
      b = await connecte(demande82: false);
      final avant = b.serveur.appels.length;
      expect(await apiDe(b).relireDroitsInventaire(), isNull);
      expect(b.serveur.appels.length, avant, reason: 'aucune requête nouvelle sur un serveur sans la demande 82');
    });
  });

  group('A : addition faite par le serveur', () {
    test('ligne jamais comptée → saisie ; deux terminaux (3 et 4) sur une ligne à 5 → 12 ; même clé renvoyée → pas de doublon', () async {
      final b = await connecte();
      final api = apiDe(b);
      final p = b.serveur.produits.first;
      expect(p.dtUpdated, isNull);
      var r = await api.ajouterQuantite(p.id, 5, SaisieQueue.nouvelleCleAjout());
      expect((r.reponse.estOk, r.quantiteFinale), (true, 5));
      final cle = SaisieQueue.nouvelleCleAjout();
      r = await api.ajouterQuantite(p.id, 3, cle);
      final r2 = await apiDe(b).ajouterQuantite(p.id, 4, SaisieQueue.nouvelleCleAjout());
      expect(r2.quantiteFinale, 12);
      r = await api.ajouterQuantite(p.id, 3, cle);
      expect(r.dejaTraite, isTrue);
      expect(p.saisi, 12, reason: 'clé déjà reçue : pas de seconde addition');
      expect(SaisieQueue.nouvelleCleAjout().length, inInclusiveRange(16, 64));
    });

    testWidgets('saisie guidée, « Ajouter » : la saisie (3) est envoyée en mode ajouter, le serveur rend 8', (tester) async {
      final b = await connecte();
      final id = await cinqPuisAjouterTrois(tester, b);
      expect(b.serveur.puts.map((p) => p.$2), [5], reason: 'le total n\'est plus envoyé');
      expect(b.serveur.ajoutsRecus.single.$2, 3);
      final s = b.disque.saisies.single;
      expect((s.quantite, s.envoyee), (8, true));
      expect(b.serveur.produits.firstWhere((p) => p.id == id).saisi, 8);
      await demonter(tester);
    });

    testWidgets('réponse perdue (Wi-Fi coupé après l\'addition) : renvoi avec la MÊME clé, total 8 (jamais 11)', (tester) async {
      final b = await connecte();
      b.serveur.ajoutsReponsePerdue = 1;
      final id = await cinqPuisAjouterTrois(tester, b);
      expect(b.disque.saisies.single.envoyee, isFalse, reason: 'réponse perdue : en attente');
      await b.queue.relancer();
      await tester.pumpAndSettle();
      final s = b.disque.saisies.single;
      expect(s.envoyee, isTrue);
      expect(b.serveur.ajoutsRecus.length, 1, reason: 'une seule addition');
      expect(b.serveur.produits.firstWhere((p) => p.id == id).saisi, 8);
      await demonter(tester);
    });

    testWidgets('serveur qui refuse le mode (400 MODE_INVALIDE) : repli sur le total (8 posé), comme en 5.2.0', (tester) async {
      final b = await connecte(demande82: false, modeInvalide: true);
      final id = await cinqPuisAjouterTrois(tester, b);
      expect(b.serveur.puts.map((p) => p.$2), [5, 8]);
      expect(b.serveur.produits.firstWhere((p) => p.id == id).saisi, 8);
      expect(apiDe(b).cumulServeur, isFalse, reason: 'serveur oublié : plus d\'essai du mode');
      await demonter(tester);
    });

    testWidgets('serveur sans la demande 82 : aucun « mode » envoyé, total posé (5.2.0 inchangé)', (tester) async {
      final b = await connecte(demande82: false);
      await cinqPuisAjouterTrois(tester, b);
      expect(b.serveur.puts.map((p) => p.$2), [5, 8]);
      expect(b.serveur.ajoutsRecus, isEmpty);
      await demonter(tester);
    });

    testWidgets('mode Collecte : 5 puis Ajouter 3 encore en attente → total (8) en une saisie, jamais deux ajouts mêlés', (tester) async {
      final b = await connecte(mode: SendMode.collect);
      final id = await cinqPuisAjouterTrois(tester, b);
      await b.queue.envoyer();
      expect(b.serveur.ajoutsRecus, isEmpty);
      expect(b.serveur.produits.firstWhere((p) => p.id == id).saisi, 8);
      await demonter(tester);
    });
  });
}
