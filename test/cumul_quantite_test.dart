// 5.2.0 — retour du pharmacien : « cumul quantité : est-il cumulé ? pas même quand on active le paramètre sur le
// serveur ? ».
// Paramètre : KEY_INVENTAIRE_CUMUL_QUANTITE (t_parameters de l'officine, « 0 » non / « 1 » oui), envoyé par le serveur
// (demande 75 B) dans `droits.cumulQuantite` de `POST v1/user/auth` — lu à CHAQUE connexion, jamais gardé sur
// l'appareil. Le cumul est fait par l'application : produit déjà compté → « Remplacer » ou « Ajouter » (total =
// déjà compté + saisie, envoyé au serveur).
// Défaut corrigé : en saisie guidée (deux interfaces), une saisie déjà ENVOYÉE et confirmée (mode Direct, réglage
// par défaut) n'était plus vue comme « déjà comptée » : la saisie suivante du même produit la REMPLAÇAIT sans
// question, même paramètre actif. En mode Collecte (saisie encore en attente) la question était bien posée.
// Vérifié ici : paramètre actif → cumul (Direct et Collecte) ; inactif → remplacement ; formats de la valeur ; lecture
// à chaque connexion (aucune valeur périmée) ; priorité sur le réglage de l'appareil.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prestinv/api/api_service.dart';
import 'package:prestinv/config/app_config.dart';
import 'package:prestinv/models/inventory.dart';
import 'package:prestinv/models/product.dart';
import 'package:prestinv/models/user.dart';
import 'package:prestinv/providers/entry_provider.dart';
import 'package:prestinv/services/identifiants_securises.dart';
import 'package:prestinv/ui/ecrans/saisie_guidee_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/banc_essai.dart';
import 'helpers/coffre_memoire.dart';
import 'helpers/douchette_essai.dart';
import 'helpers/faux_prestige_http.dart';
import 'helpers/nouvelle_interface.dart';

final _inv = Inventory(id: 'INV1', libelle: 'Inventaire fictif');

Map<String, dynamic> auth(Object? cumul) => {
      'success': true,
      'str_LOGIN': 'essai',
      'droits': {'creerInventaire': false, 'voirStockTheorique': true, 'voirDejaCompte': true, 'cumulQuantite': cumul},
    };

String produitCourant(WidgetTester tester) => tester.widget<Text>(find.byKey(const ValueKey('nv-produit-courant'))).data!;

/// Banc connecté par la VRAIE connexion (POST user/auth du faux serveur) : droits du serveur appliqués.
Future<Banc> connecte({required bool? cumulServeur, bool cumulAppareil = false, SendMode mode = SendMode.direct}) async {
  final s = FauxPrestige();
  if (cumulServeur != null) s.droitsServeur(stock: true, dejaCompte: true, cumul: cumulServeur);
  final b = await preparerBanc(serveur: s, mode: mode, cumul: cumulAppareil);
  ApiService.oublierRoutesAbsentes();
  expect(await b.auth.login('essai', 'fictif', b.config), isTrue);
  return b;
}

/// Saisie guidée (RAYON UN) : 5 sur le 2e produit, retour au produit, puis 3.
Future<void> deuxSaisiesDuMemeProduit(WidgetTester tester, Banc b, {required bool attendreQuestion, bool ajouter = true}) async {
  await tester.pumpWidget(monterNv(b, NvSaisieGuideeScreen(inventaire: _inv, rayonId: 'R1')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('nv-suivant')));
  await tester.pumpAndSettle();
  final produit = produitCourant(tester);
  await taperNv(tester, '5');
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('nv-ajouter')), findsNothing, reason: 'jamais compté : aucune question');
  await tester.tap(find.byKey(const ValueKey('nv-precedent')));
  await tester.pumpAndSettle();
  expect(produitCourant(tester), produit);
  await taperNv(tester, '3');
  await tester.pumpAndSettle();
  if (attendreQuestion) {
    expect(find.byKey(const ValueKey('nv-ajouter')), findsOneWidget, reason: 'déjà compté sur l\'appareil (5) : Remplacer / Ajouter');
    await tester.tap(find.byKey(ValueKey(ajouter ? 'nv-ajouter' : 'nv-remplacer')));
    await tester.pumpAndSettle();
  } else {
    expect(find.byKey(const ValueKey('nv-ajouter')), findsNothing, reason: 'cumul inactif : la saisie remplace');
  }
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

  group('valeur du paramètre (droits.cumulQuantite)', () {
    test('booléen du serveur du 30/11, et valeur brute du paramètre (« 1 », « true », « O »…) lue aussi', () {
      for (final v in <Object>[true, 1, '1', 'true', 'TRUE', ' vrai ', 'O', 'o', 'oui', 'OUI', 'Y', 'yes']) {
        expect(DroitsInventaire.valeurParametre(v), isTrue, reason: '$v');
        expect(AppUser.fromJson(auth(v)).droitsInventaire!.cumulQuantite, isTrue, reason: '$v');
      }
      for (final v in <Object>[false, 0, '0', 'false', 'Faux', 'N', 'non', 'NO']) {
        expect(DroitsInventaire.valeurParametre(v), isFalse, reason: '$v');
        expect(AppUser.fromJson(auth(v)).droitsInventaire!.cumulQuantite, isFalse, reason: '$v');
      }
      for (final v in <Object?>[null, '', '2', 'peut-être', 2, <String>[]]) {
        expect(DroitsInventaire.valeurParametre(v), isNull, reason: '$v : illisible → réglage de l\'appareil');
      }
    });

    test('le paramètre du serveur prime sur le réglage de l\'appareil ; illisible ou serveur ancien → réglage de l\'appareil', () async {
      for (final appareil in [false, true]) {
        SharedPreferences.setMockInitialValues({'isCumulEnabled': appareil});
        final c = AppConfig();
        await c.load();
        c.appliquerDroitsServeur(AppUser.fromJson(auth('1')).droitsInventaire);
        expect(c.isCumulEnabled, isTrue);
        c.appliquerDroitsServeur(AppUser.fromJson(auth(false)).droitsInventaire);
        expect(c.isCumulEnabled, isFalse);
        c.appliquerDroitsServeur(AppUser.fromJson(auth('illisible')).droitsInventaire);
        expect(c.isCumulEnabled, appareil);
        c.appliquerDroitsServeur(null);
        expect(c.isCumulEnabled, appareil);
      }
    });
  });

  group('lecture à la connexion', () {
    testWidgets('paramètre actif sur le serveur → cumul actif même si l\'appareil ne l\'a pas ; changé → relu à la connexion suivante', (tester) async {
      final b = await connecte(cumulServeur: true, cumulAppareil: false);
      expect(b.config.isCumulEnabled, isTrue);
      expect(b.config.reglagesServeur, isTrue);
      // Le pharmacien désactive le paramètre : pris en compte à la reconnexion (aucune valeur gardée sur l'appareil).
      b.serveur.cumulQuantite = false;
      await b.auth.logout(b.config);
      expect(await b.auth.login('essai', 'fictif', b.config), isTrue);
      expect(b.config.isCumulEnabled, isFalse);
      b.serveur.cumulQuantite = true;
      await b.auth.logout(b.config);
      expect(await b.auth.login('essai', 'fictif', b.config), isTrue);
      expect(b.config.isCumulEnabled, isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('isCumulEnabled'), isFalse, reason: 'réglage de l\'appareil jamais réécrit');
    });
  });

  group('saisie guidée : même produit saisi deux fois', () {
    for (final mode in [SendMode.direct, SendMode.collect]) {
      testWidgets('paramètre ACTIF, mode ${mode.name} : Ajouter → 5 + 3 = 8 (avant, en Direct : 3, sans question)', (tester) async {
        tailleEcran(tester, telephone360);
        final b = await connecte(cumulServeur: true, mode: mode);
        await deuxSaisiesDuMemeProduit(tester, b, attendreQuestion: true);
        final s = b.disque.saisies.single;
        expect(s.quantite, 8);
        if (mode == SendMode.direct) expect(b.serveur.puts.map((p) => p.$2), [5, 8], reason: 'total envoyé au serveur');
        expect(b.entry.cumulLogs.single['newQty'], 8);
        await demonter(tester);
      });
    }

    testWidgets('paramètre ACTIF, Remplacer → 3', (tester) async {
      tailleEcran(tester, telephone360);
      final b = await connecte(cumulServeur: true);
      await deuxSaisiesDuMemeProduit(tester, b, attendreQuestion: true, ajouter: false);
      expect(b.disque.saisies.single.quantite, 3);
      await demonter(tester);
    });

    testWidgets('paramètre INACTIF (même si l\'appareil l\'avait) : la 2e saisie remplace, sans question', (tester) async {
      tailleEcran(tester, telephone360);
      final b = await connecte(cumulServeur: false, cumulAppareil: true);
      await deuxSaisiesDuMemeProduit(tester, b, attendreQuestion: false);
      expect(b.disque.saisies.single.quantite, 3);
      expect(b.serveur.puts.map((p) => p.$2), [5, 3]);
      await demonter(tester);
    });
  });

  group('EntryProvider (deux interfaces) : quantité déjà comptée connue sans requête', () {
    test('saisie confirmée par le serveur → toujours « déjà comptée » ; en attente → sa quantité ; jamais saisie → null', () async {
      final b = await preparerBanc(mode: SendMode.direct, cumul: true);
      final p = EntryProvider(queue: b.queue);
      final api = ApiService(baseUrl: b.config.currentApiUrl, cookie: () => b.auth.sessionCookie);
      await p.fetchRayons(api, 'INV1');
      await p.fetchProducts(api, 'INV1', 'R1');
      final Product premier = p.currentProduct!;
      expect(await p.checkExistingQuantityLocal(premier.produitCip), isNull);
      await p.updateQuantity('5', 'INV1');
      expect(await p.checkExistingQuantityLocal(premier.produitCip), 5, reason: 'en attente');
      await p.envoyerInventaire('INV1');
      expect(b.queue.ligne('INV1', premier.id)!.envoyee, isTrue);
      expect(premier.isSynced, isTrue);
      expect(await p.checkExistingQuantityLocal(premier.produitCip), 5, reason: 'confirmée : toujours déjà comptée (avant : null)');
      // Rayon relu : le serveur la donne comptée.
      await p.fetchProducts(api, 'INV1', 'R1');
      expect(await p.checkExistingQuantityLocal(premier.produitCip), 5);
    });
  });
}
