// NON-RÉGRESSION (écrans) — 5.1.0 (demande 75, partie B ; serveur du 30/11) : quantités ABSENTES des lignes
// (masquées par le serveur) jamais lues comme 0 dans les écrans des deux interfaces : écarts (cartes, panneau,
// « Garder », bilan), récapitulatif (colonnes, totaux), analyse, restants, écarts / récapitulatif d'origine.
// Données fictives (serveurRealiste).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prestinv/collecte/collecte_store.dart';
import 'package:prestinv/models/collected_item.dart';
import 'package:prestinv/screens/collection_screen.dart';
import 'package:prestinv/ui/ecrans/collecte_screen.dart';
import 'package:prestinv/models/inventory.dart';
import 'package:prestinv/models/product.dart';
import 'package:prestinv/models/rayon.dart';
import 'package:prestinv/models/user.dart';
import 'package:prestinv/screens/global_variance_screen.dart';
import 'package:prestinv/screens/inventory_entry_screen.dart';
import 'package:prestinv/screens/recap_screen.dart';
import 'package:prestinv/screens/variance_screen.dart';
import 'package:prestinv/ui/ecrans/analyse_screen.dart';
import 'package:prestinv/ui/ecrans/ecarts_screen.dart';
import 'package:prestinv/ui/ecrans/recap_screen.dart';
import 'package:prestinv/ui/ecrans/restants_screen.dart';
import 'package:prestinv/ui/ecrans/scan_continu_screen.dart';

import 'helpers/banc_essai.dart';
import 'helpers/douchette_essai.dart';
import 'helpers/nouvelle_interface.dart';

final _inv = Inventory(id: 'INV1', libelle: 'Inventaire annuel 2026');

/// Banc « serveur du 30/11 » : lignes masquées par le serveur ET réglages appliqués comme à la connexion.
Future<Banc> _banc({required bool stock, required bool dejaCompte, bool cumul = false}) async {
  final s = serveurRealiste()..droitsServeur(stock: stock, dejaCompte: dejaCompte, cumul: cumul);
  final b = await preparerBanc(serveur: s, prefsEnPlus: const {'scanQuantiteDefaut': -1});
  b.config.appliquerDroitsServeur(DroitsInventaire(voirStockTheorique: stock, voirDejaCompte: dejaCompte, cumulQuantite: cumul));
  return b;
}

List<String> _textes(WidgetTester tester) => [
      for (final t in tester.widgetList<Text>(find.byType(Text))) t.data ?? t.textSpan?.toPlainText() ?? '',
      for (final t in tester.widgetList<RichText>(find.byType(RichText))) t.text.toPlainText(),
    ];

void _sansNull(WidgetTester tester, String ecran) {
  for (final t in _textes(tester)) {
    expect(t, isNot(contains('null')), reason: '$ecran : « $t »');
  }
}

void main() {
  setUpAll(chargerPolicesReelles);
  setUp(() {
    reinitialiserDouchette();
    installerFauxRetour();
  });

  group('Scan (fenêtre de quantité), cumul et quantité déjà comptée non communiquée', () {
    testWidgets('nouvelle interface : bandeau « Déjà compté » + explication, bouton « Remplacer » seul, la saisie remplace', (tester) async {
      tailleEcran(tester, sunmiV2s);
      final b = await _banc(stock: false, dejaCompte: false, cumul: true);
      await tester.pumpWidget(monterNv(b, NvScanContinuScreen(inventaire: _inv)));
      await tester.pumpAndSettle();
      await douchette(tester, '3400935959001'); // AMOXICILLINE, déjà comptée (fictif)
      await tester.pumpAndSettle();
      expect(find.text('Déjà compté. $texteRemplacerSeul'), findsOneWidget);
      expect(find.textContaining('Stock théo.'), findsNothing);
      expect(find.byKey(const ValueKey('nv-feuille-ajouter')), findsNothing);
      expect(find.byKey(const ValueKey('nv-feuille-remplacer')), findsOneWidget);
      _sansNull(tester, 'fenêtre de quantité');
      await taperNv(tester, '4', ok: false);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('nv-feuille-remplacer')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('nv-choix-remplacer-seul')), findsNothing, reason: 'choix déjà fait sur la fenêtre');
      expect(b.disque.saisies.single.quantite, 4, reason: 'remplace, jamais additionnée à 0');
      expect(b.entry.cumulLogs, isEmpty);
      await demonter(tester);
    });

    testWidgets('nouvelle interface : OK sans choisir → fenêtre « Remplacer » seul ; Annuler n\'enregistre rien', (tester) async {
      tailleEcran(tester, sunmiV2s);
      final b = await _banc(stock: true, dejaCompte: false, cumul: true);
      await tester.pumpWidget(monterNv(b, NvScanContinuScreen(inventaire: _inv)));
      await tester.pumpAndSettle();
      await douchette(tester, '3400935959001');
      await tester.pumpAndSettle();
      await taperNv(tester, '4');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('nv-choix-remplacer-seul')), findsOneWidget);
      expect(find.byKey(const ValueKey('nv-ajouter')), findsNothing);
      await tester.tap(find.text('Annuler').last);
      await tester.pumpAndSettle();
      expect(b.disque.saisies, isEmpty);
      await demonter(tester);
    });

    testWidgets('nouvelle interface sans cumul : « votre saisie remplacera la quantité », aucune question', (tester) async {
      tailleEcran(tester, sunmiV2s);
      final b = await _banc(stock: true, dejaCompte: false);
      await tester.pumpWidget(monterNv(b, NvScanContinuScreen(inventaire: _inv)));
      await tester.pumpAndSettle();
      await douchette(tester, '3400935959001');
      await tester.pumpAndSettle();
      expect(find.text('Déjà compté — votre saisie remplacera la quantité.'), findsOneWidget);
      await taperNv(tester, '4');
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(b.disque.saisies.single.quantite, 4);
      await demonter(tester);
    });

    testWidgets('ancienne interface (saisie rapide) : bandeau, puis « Remplacer » seul', (tester) async {
      ecranTerminal(tester);
      final b = await _banc(stock: false, dejaCompte: false, cumul: true);
      await tester.pumpWidget(monter(b, const InventoryEntryScreen(inventoryId: 'INV1', isQuickMode: true)));
      await tester.pumpAndSettle();
      await douchette(tester, '3400935959001');
      await tester.pumpAndSettle();
      expect(find.text('Déjà compté — $texteRemplacerSeul'), findsOneWidget);
      expect(find.textContaining('Stock Théo'), findsNothing);
      await taperQuantite(tester, '4');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('choix-remplacer-seul')), findsOneWidget);
      expect(find.text('OUI (Additionner)'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('remplacer-seul')));
      await tester.pumpAndSettle();
      expect(b.disque.saisies.single.quantite, 4);
      await demonter(tester);
    });
  });

  group('Versement de la collecte, cumul et quantité déjà comptée non communiquée : « Remplacer » seul', () {
    for (final nouvelle in [true, false]) {
      testWidgets(nouvelle ? 'nouvelle interface' : 'ancienne interface', (tester) async {
        nouvelle ? tailleEcran(tester, telephone360) : ecranTerminal(tester);
        final b = await _banc(stock: true, dejaCompte: false, cumul: true);
        await CollecteStore.ecrire([CollectedItem(code: '3400935959001', quantity: 4, dateScan: DateTime(2026, 11, 30, 9))]);
        await tester.pumpWidget(nouvelle ? monterNv(b, const NvCollecteScreen()) : monter(b, const CollectionScreen()));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('verser-collecte')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('versement-inv-INV1')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('mode-ajouter')), findsNothing, reason: 'ajouter à une quantité inconnue est impossible');
        expect(find.byKey(const ValueKey('mode-remplacer')), findsOneWidget);
        expect(find.byKey(const ValueKey('versement-remplacer-seul')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('confirmer-versement')));
        await tester.pumpAndSettle();
        expect(b.serveur.produit(2).saisi, 4, reason: 'remplace (jamais 0 + 4 présenté comme une addition)');
        await demonter(tester);
      });
    }
  });

  group('Nouvelle interface', () {
    testWidgets('écarts sans quantité déjà comptée : « ••• », « Garder » sans chiffre et sans envoi', (tester) async {
      tailleEcran(tester, sunmiV2s);
      final b = await _banc(stock: true, dejaCompte: false);
      await tester.pumpWidget(monterNv(b, NvEcartsScreen(inventaire: _inv)));
      await tester.pumpAndSettle();
      expect(find.textContaining('compté •••'), findsWidgets);
      expect(find.textContaining('compté 14'), findsNothing);
      expect(find.bySemanticsLabel('Manquants (F) : —'), findsOneWidget, reason: 'jamais « 0 F »');
      expect(find.bySemanticsLabel('Surplus (F) : —'), findsOneWidget);
      _sansNull(tester, 'écarts');
      await tester.tap(find.text('AUGMENTIN 1 G SACHETS'));
      await tester.pumpAndSettle();
      expect(find.text('Garder'), findsOneWidget);
      expect(find.text('Garder 14'), findsNothing);
      expect(find.text('Garder 0'), findsNothing);
      final avant = b.serveur.puts.length;
      await tester.tap(find.byKey(const ValueKey('nv-garder')));
      await tester.pumpAndSettle();
      expect(b.serveur.puts.length, avant, reason: 'quantité inconnue : rien n\'est renvoyé');
      expect(b.queue.enAttente(), 0);
      await demonter(tester);
    });

    testWidgets('écarts (tablette) sans stock théorique : théorique « *** », écart « — », bilan non calculé', (tester) async {
      tailleEcran(tester, tablette, densite: 1.5);
      final b = await _banc(stock: false, dejaCompte: true);
      await tester.pumpWidget(monterNv(b, NvEcartsScreen(inventaire: _inv)));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('nv-tableau-ecarts')), findsOneWidget);
      expect(find.text('—'), findsWidgets, reason: 'écart et valeur non calculés');
      expect(find.text('-8'), findsNothing);
      expect(find.text('−8'), findsNothing);
      expect(find.byKey(const ValueKey('nv-bilan-non-calculable')), findsOneWidget, reason: 'bilan jamais calculé avec un 0');
      expect(find.text(texteEcartsNonCalculables), findsOneWidget);
      _sansNull(tester, 'écarts (tablette)');
      await demonter(tester);
    });

    testWidgets('écarts d\'un rayon sans stock théorique : liste des écarts du serveur (detailsAllEcarts)', (tester) async {
      tailleEcran(tester, sunmiV2s);
      final b = await _banc(stock: false, dejaCompte: true);
      await tester.pumpWidget(monterNv(b, NvEcartsScreen(inventaire: _inv, rayon: Rayon(id: 'S2B2', code: 'S2B2', libelle: 'ANTIBIOTIQUES'))));
      await tester.pumpAndSettle();
      expect(b.serveur.appels, contains('GET detailsAllEcarts'));
      expect(find.text('AUGMENTIN 1 G SACHETS'), findsOneWidget);
      expect(find.text('SPASFON LYOC 80 MG'), findsNothing, reason: 'pas d\'écart sur le serveur');
      await demonter(tester);
    });

    testWidgets('récapitulatif sans stock théorique : pas de « Théo », écart et totaux « — »', (tester) async {
      tailleEcran(tester, sunmiV2s);
      final b = await _banc(stock: false, dejaCompte: true);
      await tester.pumpWidget(monterNv(b, const NvRecapScreen(inventoryId: 'INV1', rayonId: 'S2B2', rayonName: 'ANTIBIOTIQUES')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Théo'), findsNothing);
      expect(find.text('compté 6'), findsOneWidget);
      expect(find.text('pas compté'), findsOneWidget);
      expect(find.bySemanticsLabel('Écart valorisé : —'), findsOneWidget);
      _sansNull(tester, 'récapitulatif');
      await demonter(tester);
    });

    testWidgets('récapitulatif tablette sans quantité déjà comptée : colonnes Compté / Écart / Valeur retirées', (tester) async {
      tailleEcran(tester, tablette, densite: 1.5);
      final b = await _banc(stock: true, dejaCompte: false);
      await tester.pumpWidget(monterNv(b, const NvRecapScreen(inventoryId: 'INV1', rayonId: 'S2B2', rayonName: 'ANTIBIOTIQUES')));
      await tester.pumpAndSettle();
      final table = tester.widget<DataTable>(find.byType(DataTable));
      expect(table.columns.map((c) => (c.label as Text).data), ['N°', 'Désignation', 'Théo.']);
      expect(find.bySemanticsLabel('Total achat : —'), findsOneWidget);
      _sansNull(tester, 'récapitulatif tablette');
      await demonter(tester);
    });

    testWidgets('analyse sans stock théorique : écarts non calculables (message), jamais un écart total', (tester) async {
      tailleEcran(tester, sunmiV2s);
      final b = await _banc(stock: false, dejaCompte: true);
      await tester.pumpWidget(monterNv(b, NvAnalyseScreen(inventaireInitial: _inv)));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('nv-analyse-ecarts-non-calculables')), findsOneWidget);
      expect(find.textContaining('Écarts non calculables'), findsWidgets);
      await tester.tap(find.byKey(const ValueKey('nv-analyse-ligne-S2B2')));
      await tester.pumpAndSettle();
      expect(find.text(texteEcartsNonCalculables), findsOneWidget);
      expect(find.text('Écart total'), findsNothing);
      expect(find.text('•••'), findsOneWidget, reason: 'valeur avant masquée (stock théorique non montré)');
      _sansNull(tester, 'analyse');
      await demonter(tester);
    });

    testWidgets('restants sans stock théorique : « *** », jamais 0', (tester) async {
      tailleEcran(tester, sunmiV2s);
      final b = await _banc(stock: false, dejaCompte: false);
      await tester.pumpWidget(monterNv(b, NvRestantsScreen(inventaire: _inv)));
      await tester.pumpAndSettle();
      expect(find.text('***'), findsWidgets);
      _sansNull(tester, 'restants');
      await demonter(tester);
    });
  });

  group('Ancienne interface', () {
    testWidgets('écarts d\'origine sans quantité déjà comptée : « Saisi: *** », écart « — »', (tester) async {
      ecranTerminal(tester);
      final b = await _banc(stock: true, dejaCompte: false);
      await tester.pumpWidget(monter(b, const GlobalVarianceScreen(inventoryId: 'INV1', inventoryName: 'Inventaire annuel 2026')));
      await tester.pumpAndSettle();
      expect(find.text('Saisi: ***'), findsWidgets);
      expect(find.text('Saisi: 0'), findsNothing);
      expect(find.text('—'), findsWidgets);
      _sansNull(tester, 'écarts d\'origine');
      await demonter(tester);
    });

    testWidgets('écarts d\'un rayon (origine) sans stock théorique : liste du serveur, écart « — »', (tester) async {
      ecranTerminal(tester);
      final b = await _banc(stock: false, dejaCompte: true);
      await tester.pumpWidget(monter(b, const VarianceScreen(inventoryId: 'INV1', rayonId: 'S2B2', rayonName: 'ANTIBIOTIQUES')));
      await tester.pumpAndSettle();
      expect(b.serveur.appels, contains('GET detailsAllEcarts'));
      expect(find.text('Écart: —'), findsOneWidget);
      expect(find.text('Stock Théorique: ***'), findsOneWidget, reason: 'non communiqué : masqué, jamais 0');
      _sansNull(tester, 'écarts du rayon d\'origine');
      await demonter(tester);
    });

    testWidgets('récapitulatif d\'origine sans stock ni quantité : colonnes retirées, totaux « — »', (tester) async {
      ecranTerminal(tester);
      final b = await _banc(stock: false, dejaCompte: false);
      await tester.pumpWidget(monter(b, const RecapScreen(inventoryId: 'INV1', rayonId: 'S2B2', rayonName: 'ANTIBIOTIQUES')));
      await tester.pumpAndSettle();
      final table = tester.widget<DataTable>(find.byType(DataTable));
      expect(table.columns.length, 1, reason: 'désignation seulement');
      expect(find.text('—'), findsNWidgets(3));
      _sansNull(tester, 'récapitulatif d\'origine');
      await demonter(tester);
    });
  });

  test('produits du banc : champs réellement absents (contrôle du faux serveur)', () async {
    final b = await _banc(stock: false, dejaCompte: false);
    final p = b.serveur.produit(2).toJson();
    expect(p.containsKey('quantiteInitiale'), isTrue, reason: 'le catalogue garde les valeurs ; seules les réponses les masquent');
    expect(Product.fromJson({...p}..remove('quantiteInitiale')).quantiteInitiale, isNull);
  });
}
