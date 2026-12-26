// PERFORMANCE — 5.2.0, retour du pharmacien : « chargement lent au clic sur un inventaire de 6 800 produits ».
// Inventaire FICTIF de 6 800 produits (CIP 34009…), contre le faux serveur. Causes mesurées (5.1.1) :
//  - état des emplacements (serveur ancien) : « vide ou non ? » demandé en téléchargeant TOUTES les lignes comptées
//    et restantes de chaque emplacement → un inventaire d'un emplacement de 6 800 produits téléchargeait 13 600
//    lignes (≈ 3,6 Mo) au lieu de 6 800 ; 20 emplacements : 6 800 lignes pour le seul choix de l'emplacement ;
//  - avancement (« Voir les inventaires », « Actualiser ») : 1 + 2 requêtes PAR emplacement, toutes les lignes
//    téléchargées, même sur un serveur à jour qui donne l'état de tous les emplacements en une requête — et ces
//    calculs continuaient pendant l'ouverture de l'inventaire choisi ;
//  - liste reçue (≈ 1,8 Mo) décodée sur le fil de l'interface (écran figé sur un terminal lent).
// Plafonds : requêtes et lignes téléchargées (fonctionnement voulu, sans marge) ; durées (mode test, seuils de
// test/support/performance.dart) ; absence de travail quadratique (rapport des durées 6 800 / 1 700 lignes).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prestinv/api/api_service.dart';
import 'package:prestinv/models/inventory.dart';
import 'package:prestinv/providers/entry_provider.dart';
import 'package:prestinv/saisie/saisie_queue.dart';
import 'package:prestinv/ui/avancement.dart';
import 'package:prestinv/ui/ecrans/choix_rayon_screen.dart';
import 'package:prestinv/ui/ecrans/saisie_guidee_screen.dart';

import '../helpers/banc_essai.dart';
import '../helpers/douchette_essai.dart';
import '../helpers/faux_prestige_http.dart';
import '../helpers/nouvelle_interface.dart';
import '../support/performance.dart';

final _inv = Inventory(id: 'INV1', libelle: 'Inventaire fictif 6 800 produits');

const _base = 'http://perf.invalid/prestige';

/// API sur le faux serveur [s] ; [recent] : serveur à jour (réponse de connexion avec `droits`).
ApiService api(FauxPrestige s, {bool recent = false}) {
  ApiService.oublierRoutesAbsentes();
  ApiService.clientParDefaut = s.client;
  s.routesRecentes = recent;
  ApiService.noterServeur(_base, recent: recent);
  return ApiService(baseUrl: _base, sessionCookie: 'JSESSIONID=perf');
}

Future<Banc> banc(FauxPrestige s, {bool recent = false}) async {
  final b = await preparerBanc(serveur: s);
  b.auth.connecterPourTest(login: 'essai');
  s.routesRecentes = recent;
  ApiService.oublierRoutesAbsentes();
  ApiService.noterServeur(b.config.currentApiUrl, recent: recent);
  return b;
}

Future<double> ouvrir(WidgetTester tester, Banc b, Widget ecran) async {
  await tester.pumpWidget(monterNv(
      b,
      Builder(
          builder: (context) => Scaffold(
                body: Center(
                  child: TextButton(onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ecran)), child: const Text('ouvrir')),
                ),
              ))));
  final sw = Stopwatch()..start();
  await tester.tap(find.text('ouvrir'));
  await tester.pumpAndSettle();
  return sw.elapsedMicroseconds / 1000;
}

String detail(FauxPrestige s) => '${s.appels.join(', ')} ; ${s.lignesEnvoyees} lignes, ${(s.octetsEnvoyes / 1024).round()} Ko';

void main() {
  setUpAll(chargerPolicesReelles);
  setUp(() {
    reinitialiserDouchette();
    installerFauxRetour();
  });
  tearDown(() {
    ApiService.clientParDefaut = null;
    ApiService.oublierRoutesAbsentes();
    ApiService.seuilDecodageHorsInterface = null;
    AvancementCalcul.viderCache();
  });

  group('ouverture de la saisie sur un emplacement de 6 800 produits', () {
    for (final recent in [false, true]) {
      final nom = recent ? 'serveur à jour' : 'serveur ancien';
      testWidgets('$nom : requêtes, lignes téléchargées, durée, « Suivant » fluide', (tester) async {
        tailleEcran(tester, telephone360);
        final s = grandCatalogue(rayons: 1, parRayon: 6800);
        final b = await banc(s, recent: recent);
        final ouverture = await ouvrir(tester, b, NvSaisieGuideeScreen(inventaire: _inv, rayonId: 'E1'));
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pumpAndSettle();
        expect(find.text('1 / 6800'), findsOneWidget);
        // Serveur ancien : emplacements + produits + « compté ? » et « restant ? » (UNE ligne chacune). Serveur à jour :
        // état des emplacements (×2 : liste, puis états) + produits.
        mesurer('Requêtes — saisie, emplacement de 6 800 produits ($nom)', s.appels.length, seuil: recent ? 3 : 4, unite: 'requêtes', detail: detail(s));
        mesurer('Lignes téléchargées — saisie, emplacement de 6 800 produits ($nom)', s.lignesEnvoyees,
            seuil: 6800 + (recent ? 0 : 2), unite: 'lignes', detail: 'avant 5.2.0 : ${recent ? 6800 : 13600} ; ${detail(s)}');
        mesurer('Saisie, emplacement de 6 800 produits — ouverture ($nom)', ouverture, seuil: Seuils.ouverture6800Ms, unite: 'ms');

        // Changer de produit ne dépend pas du nombre de produits (aucune liste parcourue à chaque image).
        final froid = ChronoImages(), chaud = ChronoImages();
        for (var i = 0; i < 40; i++) {
          // 5.3.3 : « Suivant » grisé tant que rien n'est saisi sur un produit non compté → un chiffre tapé d'abord
          // (hors mesure : seule l'image qui suit « Suivant » est chronométrée).
          await tester.tap(find.byKey(const ValueKey('touche-1')).last);
          await tester.pump();
          await tester.tap(find.byKey(const ValueKey('nv-suivant')));
          await (i < 20 ? froid : chaud).pump(tester);
          await tester.pumpAndSettle();
        }
        expect(find.text('41 / 6800'), findsOneWidget);
        mesurer('Saisie, 6 800 produits — image courante (p90) « Suivant » ($nom)', chaud.p90, seuil: Seuils.imageEcranCouranteMs, unite: 'ms', detail: chaud.resume);
        await demonter(tester);
      });
    }
  });

  testWidgets('choix de l\'emplacement (20 × 340 produits, serveur ancien) : état de chaque emplacement sur UNE ligne', (tester) async {
    tailleEcran(tester, telephone360);
    final s = grandCatalogue(rayons: 20, parRayon: 340);
    final b = await banc(s);
    await ouvrir(tester, b, NvChoixRayonScreen(inventaire: _inv));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(b.entry.rayonStatuses.length, 20);
    // Avant 5.2.0 : les 6 800 lignes (comptées + restantes de chaque emplacement) pour afficher 20 états.
    mesurer('Lignes téléchargées — choix de l\'emplacement (20 emplacements, 6 800 produits, serveur ancien)', s.lignesEnvoyees,
        seuil: 40, unite: 'lignes', detail: 'avant 5.2.0 : 6800 ; ${detail(s)}');
    mesurer('Requêtes — choix de l\'emplacement (serveur ancien, 20 emplacements)', s.appels.length, seuil: 1 + 2 * 20, unite: 'requêtes');
    await demonter(tester);
  });

  group('avancement d\'un inventaire de 6 800 produits (20 emplacements, un tiers compté)', () {
    test('serveur à jour : 2 requêtes, seules les lignes comptées téléchargées ; même résultat que le calcul par emplacement', () async {
      final ancien = grandCatalogue(rayons: 20, parRayon: 340);
      final calculAncien = AvancementCalcul();
      expect(await calculAncien.actualiser(api(ancien), 'INV1'), FinAvancement.termine);
      final attendu = calculAncien.resultat('INV1')!;
      expect(ancien.appels, hasLength(1 + 2 * 20), reason: 'serveur ancien : calcul par emplacement, inchangé');
      AvancementCalcul.viderCache();

      final s = grandCatalogue(rayons: 20, parRayon: 340);
      final calcul = AvancementCalcul();
      final sw = Stopwatch()..start();
      expect(await calcul.actualiser(api(s, recent: true), 'INV1'), FinAvancement.termine);
      sw.stop();
      final r = calcul.resultat('INV1')!;
      expect((r.totalProduits, r.ecarts, r.total), (attendu.totalProduits, attendu.ecarts, attendu.total));
      expect(r.comptes, attendu.comptes);
      expect(r.statuts, attendu.statuts);
      expect(r.totalProduits, 6800);
      mesurer('Requêtes — avancement, 6 800 produits / 20 emplacements (serveur à jour)', s.appels.length,
          seuil: 2, unite: 'requêtes', detail: 'avant 5.2.0 : 41 ; ${detail(s)}');
      mesurer('Lignes téléchargées — avancement, 6 800 produits (serveur à jour)', s.lignesEnvoyees,
          seuil: attendu.comptes!.length, unite: 'lignes', detail: 'avant 5.2.0 : ${ancien.lignesEnvoyees} ; ${detail(s)}');
      mesurer('Durée — avancement, 6 800 produits (serveur à jour, instantané)', sw.elapsedMilliseconds, seuil: Seuils.ouverture6800Ms, unite: 'ms');
    });
  });

  group('traitement local', () {
    test('liste de 6 800 lignes décodée HORS du fil de l\'interface (isolate) : même résultat que sur place', () async {
      final s = grandCatalogue(rayons: 1, parRayon: 6800);
      final a = api(s);
      ApiService.seuilDecodageHorsInterface = null;
      final surPlace = await a.fetchProducts('INV1', 'E1');
      ApiService.seuilDecodageHorsInterface = 256 * 1024;
      expect(s.octetsEnvoyes, greaterThan(2 * 256 * 1024), reason: 'la réponse dépasse le seuil : décodée dans un isolate');
      final sw = Stopwatch()..start();
      final isole = await a.fetchProducts('INV1', 'E1');
      sw.stop();
      expect(isole.map((p) => (p.id, p.produitCip, p.produitName, p.quantiteInitiale, p.quantiteSaisie, p.dtUpdated)).toList(),
          surPlace.map((p) => (p.id, p.produitCip, p.produitName, p.quantiteInitiale, p.quantiteSaisie, p.dtUpdated)).toList());
      expect(isole, hasLength(6800));
      mesurer('Durée — 6 800 lignes reçues, décodées dans un isolate', sw.elapsedMilliseconds, seuil: Seuils.ouverture6800Ms, unite: 'ms');
      // Seuil 0 : toute liste passe par l'isolate (petite réponse comprise), résultat identique.
      ApiService.seuilDecodageHorsInterface = 0;
      expect((await a.fetchRayons('INV1')).map((r) => r.id), ['E1']);
    });

    test('aucun travail quadratique : 6 800 produits + 6 800 saisies en attente fusionnés en temps linéaire', () async {
      Future<int> duree(int n) async {
        var meilleur = 1 << 30;
        for (var essai = 0; essai < 3; essai++) {
          final s = grandCatalogue(rayons: 1, parRayon: n);
          final a = api(s);
          final q = SaisieQueue(store: DisqueMemoire());
          await q.load();
          for (final p in s.produits) {
            await q.enregistrer(inventaireId: 'INV1', ligneId: p.id, quantite: 1, cip: p.cip, nom: p.nom);
          }
          final e = EntryProvider(queue: q);
          await e.fetchRayons(a, 'INV1');
          final sw = Stopwatch()..start();
          await e.fetchProducts(a, 'INV1', 'E1');
          e.filtrerOublis();
          final _ = (e.uncountedProductsCount, e.hasUnsyncedData, e.pendingCountInventory);
          await e.checkExistingQuantityLocal(s.produits.last.cip);
          sw.stop();
          expect(e.allProducts, hasLength(n));
          if (sw.elapsedMicroseconds < meilleur) meilleur = sw.elapsedMicroseconds;
        }
        return meilleur;
      }

      final petit = await duree(1700), grand = await duree(6800);
      // Linéaire : ×4 lignes ≈ ×4 ; quadratique : ×16 (5 ms ajoutées à la petite mesure : jamais de division par ~0).
      mesurer('Rapport des durées 6 800 / 1 700 produits (chargement, fusion des saisies, filtres)', grand / (petit + 5000),
          seuil: 8, unite: '×', detail: '1 700 : ${petit ~/ 1000} ms, 6 800 : ${grand ~/ 1000} ms (×4 attendu, ×16 si quadratique)');
    });
  });
}
