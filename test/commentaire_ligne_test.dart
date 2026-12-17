// 5.3.0 — COMMENTAIRE PAR LIGNE D'INVENTAIRE (demande du pharmacien du 15/12 ; transmission du serveur
// docs/serveur/TRANSMISSION_MOBILE_2026-12-15_commentaire-ligne-inventaire.md ; serveur V8.5.9, commit 66ddec54b).
// Tests demandés par la transmission, données fictives :
//  - saisie, modification, effacement ; retours à la ligne, emojis, 300 caractères (coupé à 255) ; le texte
//    affiché est celui RENVOYÉ par le serveur ;
//  - le commentaire ne change ni la quantité ni l'état « Compté » (relu par GET v1/inventaire/detail) ;
//  - inventaire clôturé : 409 affiché, rien d'enregistré, lecture seule ; ligne supprimée : 404 affiché ;
//  - hors ligne / mode Collecte : même file que les quantités, rejeu : 409 / 404 sur la ligne sans bloquer les autres ;
//  - serveur ancien (champ absent) : icône masquée, aucune requête nouvelle ; filtre « Commentées » ;
//  - même nombre d'appuis dans le parcours de comptage (saisie guidée et scan), petit et grand écran ;
//  - le texte n'est jamais écrit dans le journal.
// 5.3.1 — demande 83 livrée (« demande 85 » côté serveur ; transmission
// docs/serveur/TRANSMISSION_MOBILE_2026-12-16_demande85-commentaire-ligne.md) : 400 sur un texte d'emojis seuls
// (message du serveur sur la ligne, ancien commentaire gardé, file non bloquée), filtre des emojis à la saisie,
// jamais d'effacement accidentel, capacité `commentaireLigne`.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:prestinv/api/api_service.dart';
import 'package:prestinv/config/app_config.dart';
import 'package:prestinv/inventaire/commentaires.dart';
import 'package:prestinv/models/inventory.dart';
import 'package:prestinv/models/product.dart';
import 'package:prestinv/ui/ecrans/commentaire_ligne.dart';
import 'package:prestinv/ui/ecrans/recap_screen.dart';
import 'package:prestinv/ui/ecrans/restants_screen.dart';
import 'package:prestinv/ui/ecrans/saisie_guidee_screen.dart';
import 'package:prestinv/ui/ecrans/scan_continu_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/banc_essai.dart';
import 'helpers/douchette_essai.dart';
import 'helpers/faux_prestige_http.dart';
import 'helpers/nouvelle_interface.dart';

final _inv = Inventory(id: 'INV1', libelle: 'Inventaire fictif');

/// Serveur fictif : commentaire de ligne présent (V8.5.9) ; [dansLignes] : champ aussi dans les routes
/// ws/inventaires/details* (demande 83).
FauxPrestige serveurCommentaires({bool commentaires = true, bool dansLignes = true}) => serveurRealiste()
  ..commentaires = commentaires
  ..commentaireDansLignes = dansLignes;

ApiService apiDe(Banc b) => ApiService(baseUrl: b.config.currentApiUrl, cookie: () => b.auth.sessionCookie);

Finder icone(int id) => find.byKey(ValueKey('nv-commentaire-$id'));
Finder pleine(int id) => find.byKey(ValueKey('nv-commentaire-plein-$id'));
Finder contour(int id) => find.byKey(ValueKey('nv-commentaire-contour-$id'));
Finder apercu(int id) => find.byKey(ValueKey('nv-apercu-commentaire-$id'));
const champ = ValueKey('nv-commentaire-texte');
String texteApercu(WidgetTester tester, int id) => tester.widget<Text>(apercu(id)).data!;

Future<Banc> guidee(WidgetTester tester, FauxPrestige s, {SendMode mode = SendMode.direct, Size taille = telephone360, String rayon = 'S2B2'}) async {
  tailleEcran(tester, taille);
  final b = await preparerBanc(serveur: s, mode: mode);
  await tester.pumpWidget(monterNv(b, NvSaisieGuideeScreen(inventaire: _inv, rayonId: rayon)));
  await tester.pumpAndSettle();
  return b;
}

/// Ouvre la feuille du commentaire, tape [texte] (remplace tout) et appuie sur [bouton].
Future<void> commenter(WidgetTester tester, int id, String? texte, {String bouton = 'nv-commentaire-enregistrer'}) async {
  await tester.tap(icone(id));
  await tester.pumpAndSettle();
  if (texte != null) await tester.enterText(find.byKey(champ), texte);
  await tester.pump();
  await tester.tap(find.byKey(ValueKey(bouton)));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

/// Laisse passer « ✓ Enregistré » puis la fermeture de la feuille.
Future<void> fermeture(WidgetTester tester) async {
  await tester.pump(FeuilleCommentaireDuree.d);
  await tester.pumpAndSettle();
}

class FeuilleCommentaireDuree {
  static const d = Duration(milliseconds: 800);
}

void main() {
  setUpAll(chargerPolicesReelles);
  setUp(() {
    reinitialiserDouchette();
    installerFauxRetour();
    ApiService.oublierRoutesAbsentes();
  });
  tearDown(() {
    ApiService.clientParDefaut = null;
    ApiService.oublierRoutesAbsentes();
  });

  group('lecture du champ (str_COMMENTAIRE)', () {
    test('absent → null (icône masquée) ; vide → « » ; null → « » ; formes tolérées', () {
      Map<String, dynamic> l([Map<String, dynamic> en = const {}]) => {'id': 1, 'produitCip': '1', 'produitName': 'X', ...en};
      expect(Product.fromJson(l()).commentaire, isNull);
      expect(Product.fromJson(l({'str_COMMENTAIRE': ''})).commentaire, '');
      expect(Product.fromJson(l({'str_COMMENTAIRE': null})).commentaire, '');
      expect(Product.fromJson(l({'str_COMMENTAIRE': 'lot périmé'})).commentaire, 'lot périmé');
      expect(Product.fromJson(l({'commentaire': 'à recompter'})).commentaire, 'à recompter');
      expect(Product.fromJson(l({'strCOMMENTAIRE': 'étiquette'})).commentaire, 'étiquette');
      // Cache de l'appareil : relu à l'identique, absent s'il était absent.
      expect(Product.fromJson(Product.fromJson(l({'str_COMMENTAIRE': 'x'})).toJson()).commentaire, 'x');
      expect(Product.fromJson(l()).toJson().containsKey('str_COMMENTAIRE'), isFalse);
    });
  });

  group('écriture (POST v1/inventaire/ligne/commentaire)', () {
    test('saisie, modification, effacement ; retours à la ligne, emojis, 300 caractères → le texte RENVOYÉ par le serveur', () async {
      final b = await preparerBanc(serveur: serveurCommentaires());
      final api = apiDe(b);
      final p = b.serveur.produits.first;
      var r = await api.poserCommentaire(p.id, 'à recompter après le BL de demain');
      expect(r.issue, IssueCommentaire.enregistre);
      expect(r.texte, 'à recompter après le BL de demain');
      r = await api.poserCommentaire(p.id, '  lot périmé\nen réserve\r\n\t📦 ✓  ');
      expect(r.texte, 'lot périmé en réserve ✓', reason: 'normalisé par le serveur : une ligne ; 5.3.1 : emojis retirés, ✓ gardé');
      r = await api.poserCommentaire(p.id, 'é' * 300);
      expect(r.texte!.runes.length, 255, reason: 'coupé à 255 par le serveur');
      r = await api.poserCommentaire(p.id, '   ');
      expect(r.issue, IssueCommentaire.enregistre);
      expect(r.texte, '', reason: 'vide : commentaire retiré');
      expect(p.commentaire, isNull);
    });

    test('409 inventaire clôturé, 404 ligne supprimée, route absente (serveur ancien), session, serveur injoignable', () async {
      final s = serveurCommentaires();
      final b = await preparerBanc(serveur: s);
      final api = apiDe(b);
      s.inventaireCloture = true;
      var r = await api.poserCommentaire(1, 'x');
      expect(r.issue, IssueCommentaire.cloture);
      expect(r.message, contains('clôturé'));
      s.inventaireCloture = false;
      s.lignesSupprimees.add(1);
      r = await api.poserCommentaire(1, 'x');
      expect(r.issue, IssueCommentaire.ligneInconnue);
      expect(r.message, contains('n\'existe plus'));
      s.commentaires = false;
      r = await api.poserCommentaire(2, 'x');
      expect(r.issue, IssueCommentaire.routeAbsente);
      s
        ..commentaires = true
        ..codes['commentaire'] = 401;
      expect((await api.poserCommentaire(2, 'x')).issue, IssueCommentaire.session);
      s
        ..codes.clear()
        ..injoignable = true;
      expect((await api.poserCommentaire(2, 'x')).issue, IssueCommentaire.enAttente);
    });

    test('le commentaire ne change ni la quantité ni l\'état « Compté » (relu par GET v1/inventaire/detail)', () async {
      final s = serveurCommentaires();
      final b = await preparerBanc(serveur: s);
      final api = apiDe(b);
      final compte = s.produits.firstWhere((p) => p.dtUpdated != null), jamais = s.produits.firstWhere((p) => p.dtUpdated == null);
      final avant = [(compte.saisi, compte.dtUpdated), (jamais.saisi, jamais.dtUpdated)];
      await api.poserCommentaire(compte.id, 'étiquette prix fausse');
      await api.poserCommentaire(jamais.id, 'à recompter');
      expect([(compte.saisi, compte.dtUpdated), (jamais.saisi, jamais.dtUpdated)], avant);
      expect(b.disque.saisies, isEmpty, reason: 'rien dans la file des quantités');
      expect(s.puts, isEmpty);
      expect(s.postsQuantite, isEmpty);
      final commentees = await api.lignesCommentees('INV1');
      expect(commentees, {compte.id: 'étiquette prix fausse', jamais.id: 'à recompter'});
    });
  });

  group('file des commentaires (même file que les quantités)', () {
    test('hors ligne : gardé sur l\'appareil ; rejeu : 404 et 409 notés sur LEUR ligne sans bloquer les autres', () async {
      final s = serveurCommentaires();
      final b = await preparerBanc(serveur: s, mode: SendMode.direct);
      final fc = b.queue.commentaires;
      s.injoignable = true;
      for (final id in [1, 3, 4]) {
        final r = await fc.enregistrer(inventaireId: 'INV1', ligneId: id, texte: 'note $id', serveur: b.queue.serveurCommentaires());
        expect(r.issue, IssueCommentaire.enAttente);
      }
      expect(fc.nombreEnAttente, 3);
      // Reconnexion : la ligne 1 a été supprimée sur le poste ; les autres passent.
      s
        ..injoignable = false
        ..lignesSupprimees.add(1);
      await b.queue.relancer();
      expect(fc.nombreEnAttente, 0);
      expect(fc.erreur('INV1', 1), contains('n\'existe plus'));
      expect(fc.erreur('INV1', 3), isNull);
      expect(s.produits.firstWhere((p) => p.id == 3).commentaire, 'note 3');
      expect(s.produits.firstWhere((p) => p.id == 4).commentaire, 'note 4');
      // Clôture pendant l'attente : 409 sur la ligne, lecture seule ensuite.
      s.injoignable = true;
      await fc.enregistrer(inventaireId: 'INV1', ligneId: 5, texte: 'tardif', serveur: b.queue.serveurCommentaires());
      s
        ..injoignable = false
        ..inventaireCloture = true;
      await b.queue.relancer();
      expect(fc.erreur('INV1', 5), contains('clôturé'));
      expect(b.queue.inventaireCloture('INV1'), isTrue);
      expect(s.produits.firstWhere((p) => p.id == 5).commentaire, isNull, reason: 'rien d\'enregistré');
    });

    test('mode Collecte : gardé jusqu\'à « Envoyer » (aucune requête avant) ; la dernière saisie d\'une ligne remplace la précédente', () async {
      final s = serveurCommentaires();
      final b = await preparerBanc(serveur: s, mode: SendMode.collect);
      final fc = b.queue.commentaires;
      await fc.enregistrer(inventaireId: 'INV1', ligneId: 2, texte: 'premier', serveur: b.queue.serveurCommentaires(), differer: true);
      await fc.enregistrer(inventaireId: 'INV1', ligneId: 2, texte: 'second', serveur: b.queue.serveurCommentaires(), differer: true);
      await b.queue.relancer();
      expect(s.commentairesRecus, isEmpty, reason: 'mode Collecte : rien avant « Envoyer »');
      expect(fc.enAttente('INV1', 2), 'second');
      await b.queue.envoyer();
      expect(s.commentairesRecus, [(2, 'second')]);
      expect(fc.nombreEnAttente, 0);
    });

    test('redémarrage : les commentaires en attente sont relus (aucune perte)', () async {
      final s = serveurCommentaires();
      final b = await preparerBanc(serveur: s, mode: SendMode.collect);
      await b.queue.commentaires.enregistrer(inventaireId: 'INV1', ligneId: 4, texte: 'à recompter', differer: true);
      final relue = FileCommentaires();
      await relue.load();
      expect(relue.enAttente('INV1', 4), 'à recompter');
    });

    test('aucune requête tant qu\'aucun commentaire n\'attend (reprise automatique)', () async {
      final s = serveurCommentaires();
      final b = await preparerBanc(serveur: s, mode: SendMode.direct);
      await b.queue.relancer();
      await b.queue.envoyer();
      expect(s.appels.where((a) => a.contains('commentaire') || a.contains('detail ')), isEmpty);
    });
  });

  group('écrans (nouvelle interface)', () {
    testWidgets('saisie, modification, effacement depuis la saisie guidée ; texte du serveur affiché ; quantité et produit inchangés',
        (tester) async {
      final s = serveurCommentaires();
      final b = await guidee(tester, s);
      final p = b.entry.currentProduct!;
      final nom = p.produitName;
      expect(contour(p.id), findsOneWidget, reason: 'pas de commentaire : icône en contour');
      expect(apercu(p.id), findsNothing);
      await taperNv(tester, '4', ok: false);
      await tester.pump();

      // Saisie : feuille, clavier ouvert (focus), compteur, retours à la ligne et emoji (5.3.1 : retiré à la saisie).
      await tester.tap(icone(p.id));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('nv-feuille-commentaire')), findsOneWidget);
      final tf = tester.widget<TextField>(find.byKey(champ));
      expect(tf.focusNode!.hasFocus, isTrue, reason: 'clavier ouvert');
      expect(find.text('0 / 255'), findsOneWidget);
      await tester.enterText(find.byKey(champ), 'lot périmé\nen réserve 📦');
      await tester.pump();
      expect(find.text('${'lot périmé\nen réserve '.characters.length} / 255'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('nv-commentaire-enregistrer')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('✓ Enregistré'), findsOneWidget, reason: 'confirmation dans le bouton, sans fenêtre');
      await fermeture(tester);
      expect(find.byKey(const ValueKey('nv-feuille-commentaire')), findsNothing);
      expect(pleine(p.id), findsOneWidget);
      expect(texteApercu(tester, p.id), 'lot périmé en réserve', reason: 'texte RENVOYÉ par le serveur (une ligne)');
      expect(produitCourant(tester), nom, reason: 'aucun passage au produit suivant');
      expect(find.text('4'), findsWidgets, reason: 'la quantité tapée reste');
      expect(b.disque.saisies, isEmpty, reason: 'aucune quantité enregistrée ni validée');

      // Modification : texte prérempli et présélectionné.
      await tester.tap(icone(p.id));
      await tester.pumpAndSettle();
      final ctrl = tester.widget<TextField>(find.byKey(champ)).controller!;
      expect(ctrl.text, 'lot périmé en réserve');
      expect(ctrl.selection, TextSelection(baseOffset: 0, extentOffset: ctrl.text.length), reason: 'texte présélectionné');
      await tester.enterText(find.byKey(champ), 'à recompter après réception');
      await tester.tap(find.byKey(const ValueKey('nv-commentaire-enregistrer')));
      await tester.pump();
      await fermeture(tester);
      expect(texteApercu(tester, p.id), 'à recompter après réception');

      // Effacement.
      await commenter(tester, p.id, null, bouton: 'nv-commentaire-effacer');
      await fermeture(tester);
      expect(contour(p.id), findsOneWidget);
      expect(apercu(p.id), findsNothing);
      expect(s.produits.firstWhere((x) => x.id == p.id).commentaire, isNull);
      expect(b.disque.saisies, isEmpty);
      await demonter(tester);
    });

    testWidgets('saisie guidée : la carte garde sa hauteur d\'un produit commenté à un produit sans commentaire', (tester) async {
      final s = serveurCommentaires();
      s.produits.firstWhere((p) => p.rayon == 'S2B2').commentaire = 'lot périmé en réserve';
      final b = await guidee(tester, s);
      expect(apercu(b.entry.currentProduct!.id), findsOneWidget);
      final h1 = tester.getSize(find.byKey(const ValueKey('nv-carte-produit'))).height;
      await tester.tap(find.byKey(const ValueKey('nv-suivant')));
      await tester.pumpAndSettle();
      expect(apercu(b.entry.currentProduct!.id), findsNothing);
      expect(tester.getSize(find.byKey(const ValueKey('nv-carte-produit'))).height, closeTo(h1, 0.5));
      await demonter(tester);
    });

    testWidgets('300 caractères : coupés à 255 dans la saisie (compteur 255 / 255), serveur reçoit 255', (tester) async {
      final s = serveurCommentaires();
      final b = await guidee(tester, s);
      final p = b.entry.currentProduct!;
      await tester.tap(icone(p.id));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(champ), 'x' * 300);
      await tester.pump();
      expect(find.text('255 / 255'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('nv-commentaire-enregistrer')));
      await tester.pump();
      await fermeture(tester);
      expect(s.commentairesRecus.single.$2.length, 255);
      expect(texteApercu(tester, p.id), 'x' * 255);
      await demonter(tester);
    });

    testWidgets('texte affiché = celui du serveur, même s\'il diffère de la saisie', (tester) async {
      final s = serveurCommentaires();
      final b = await guidee(tester, s);
      final p = b.entry.currentProduct!;
      await commenter(tester, p.id, '   à   recompter\n\n  demain   ');
      await fermeture(tester);
      expect(texteApercu(tester, p.id), 'à recompter demain');
      await demonter(tester);
    });

    testWidgets('inventaire clôturé : 409 affiché, rien d\'enregistré ; ensuite lecture seule', (tester) async {
      final s = serveurCommentaires()..inventaireCloture = true;
      s.produits.firstWhere((p) => p.rayon == 'S2B2').commentaire = 'commentaire du poste';
      final b = await guidee(tester, s);
      final p = b.entry.currentProduct!;
      await commenter(tester, p.id, 'nouveau');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('nv-commentaire-erreur')), findsOneWidget);
      expect(find.textContaining('clôturé'), findsWidgets);
      expect(find.byKey(const ValueKey('nv-commentaire-lecture-seule')), findsOneWidget);
      expect(find.byKey(const ValueKey('nv-commentaire-enregistrer')), findsNothing);
      expect(s.produits.firstWhere((x) => x.id == p.id).commentaire, 'commentaire du poste', reason: 'rien d\'enregistré');
      await tester.tap(find.byKey(const ValueKey('nv-commentaire-fermer')));
      await tester.pumpAndSettle();
      // Réouverture : texte du serveur, lecture seule, aucune requête.
      final avant = s.commentairesRecus.length;
      await tester.tap(icone(p.id));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(find.byKey(champ)).readOnly, isTrue);
      expect(tester.widget<TextField>(find.byKey(champ)).controller!.text, 'commentaire du poste');
      expect(s.commentairesRecus.length, avant);
      await demonter(tester);
    });

    testWidgets('ligne supprimée sur le poste pendant la saisie : 404 affiché dans la feuille et sur la ligne', (tester) async {
      final s = serveurCommentaires();
      final b = await guidee(tester, s);
      final p = b.entry.currentProduct!;
      s.lignesSupprimees.add(p.id);
      await commenter(tester, p.id, 'à recompter');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('nv-commentaire-erreur')), findsOneWidget);
      await tester.tapAt(const Offset(10, 10)); // fermeture de la feuille (toucher hors de la feuille)
      await tester.pumpAndSettle();
      expect(texteApercu(tester, p.id), contains('n\'existe plus'));
      await demonter(tester);
    });

    testWidgets('mode Collecte : « ✓ Enregistré sur l\'appareil », en attente sur la ligne, envoyé avec les saisies', (tester) async {
      final s = serveurCommentaires();
      final b = await guidee(tester, s, mode: SendMode.collect);
      final p = b.entry.currentProduct!;
      await commenter(tester, p.id, 'à recompter');
      expect(find.text('✓ Enregistré sur l\'appareil'), findsOneWidget);
      await fermeture(tester);
      expect(s.commentairesRecus, isEmpty);
      expect(texteApercu(tester, p.id), contains('en attente d\'envoi'));
      await b.queue.envoyer();
      await tester.pumpAndSettle();
      expect(s.commentairesRecus.single, (p.id, 'à recompter'));
      expect(texteApercu(tester, p.id), 'à recompter');
      await demonter(tester);
    });

    testWidgets('serveur ancien (champ absent, route absente) : icône masquée, aucune requête nouvelle', (tester) async {
      final s = serveurCommentaires(commentaires: false, dansLignes: false);
      final b = await guidee(tester, s);
      final p = b.entry.currentProduct!;
      expect(icone(p.id), findsNothing);
      await taperNv(tester, '3');
      await tester.pumpAndSettle();
      expect(s.appels.where((a) => a.contains('commentaire') || a.startsWith('GET detail ') || a == 'GET detail'), isEmpty);
      await demonter(tester);
    });

    testWidgets('filtre « Commentées » (str_TYPE=COMMENTE) : une requête à la demande, lignes commentées seules, icônes visibles',
        (tester) async {
      // Serveur V8.5.9 sans la demande 83 : le champ n'est pas dans les lignes lues par l'application.
      final s = serveurCommentaires(dansLignes: false);
      final ps = s.produits.where((p) => p.rayon == 'S2B2').toList();
      ps[1].commentaire = 'lot périmé en réserve';
      ps[3].commentaire = 'étiquette prix fausse';
      final b = await guidee(tester, s);
      expect(icone(b.entry.currentProduct!.id), findsNothing, reason: 'champ absent des lignes : masquée');
      expect(s.appels.where((a) => a.endsWith(' detail')), isEmpty, reason: 'aucune requête avant le filtre');
      await tester.tap(find.byKey(const ValueKey('nv-filtre')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('nv-filtre-commentees')));
      await tester.pumpAndSettle();
      expect(s.appels.where((a) => a.endsWith(' detail')).length, 1);
      expect(b.entry.products.map((p) => p.id).toSet(), {ps[1].id, ps[3].id});
      expect(find.textContaining('Filtre : lignes commentées'), findsOneWidget);
      final p = b.entry.currentProduct!;
      expect(pleine(p.id), findsOneWidget);
      expect(apercu(p.id), findsOneWidget);
      await demonter(tester);
    });

    testWidgets('filtre « Commentées » sur un serveur sans commentaires : message, filtre inchangé', (tester) async {
      final s = serveurCommentaires(commentaires: false, dansLignes: false);
      final b = await guidee(tester, s);
      final n = b.entry.products.length;
      await tester.tap(find.byKey(const ValueKey('nv-filtre')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('nv-filtre-commentees')));
      await tester.pumpAndSettle();
      expect(find.textContaining('ne gère pas encore les commentaires'), findsOneWidget);
      expect(b.entry.products.length, n);
      await demonter(tester);
    });

    testWidgets('fiche du produit scanné : le bouton note n\'ouvre ni ne valide la quantité, la feuille de quantité reste', (tester) async {
      tailleEcran(tester, telephone360);
      final s = serveurCommentaires();
      final b = await preparerBanc(serveur: s, mode: SendMode.direct);
      await tester.pumpWidget(monterNv(b, NvScanContinuScreen(inventaire: _inv)));
      await tester.pumpAndSettle();
      final p = s.produits[3];
      await douchette(tester, p.cip);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('nv-feuille-produit')), findsOneWidget);
      await commenter(tester, p.id, 'à recompter après réception');
      await fermeture(tester);
      expect(find.byKey(const ValueKey('nv-feuille-produit')), findsOneWidget, reason: 'la feuille de quantité reste ouverte');
      expect(b.disque.saisies, isEmpty, reason: 'quantité ni ouverte ni validée');
      expect(s.commentairesRecus.single, (p.id, 'à recompter après réception'));
      expect(texteApercu(tester, p.id), 'à recompter après réception');
      await taperNv(tester, '', ok: true);
      await tester.pumpAndSettle();
      expect(b.disque.saisies.single.quantite, 1, reason: 'quantité proposée validée par OK, comme avant');
      await demonter(tester);
    });

    testWidgets('récapitulatif et restants : icône à droite, sa propre zone de toucher (la ligne garde son action)', (tester) async {
      tailleEcran(tester, telephone360);
      final s = serveurCommentaires();
      final b = await preparerBanc(serveur: s, mode: SendMode.direct);
      final produits = await apiDe(b).fetchProducts('INV1', 'S2B2');
      await tester.pumpWidget(monterNv(b, NvRecapScreen(inventoryId: 'INV1', rayonId: 'S2B2', rayonName: 'ANTIBIOTIQUES', produits: produits)));
      await tester.pumpAndSettle();
      final p = produits.first;
      await commenter(tester, p.id, 'à recompter');
      await fermeture(tester);
      expect(find.byType(NvRecapScreen), findsOneWidget, reason: 'la ligne n\'a pas été ouverte');
      expect(texteApercu(tester, p.id), 'à recompter');

      await tester.pumpWidget(monterNv(b, NvRestantsScreen(inventaire: _inv)));
      await tester.pumpAndSettle();
      final r = s.produits.firstWhere((x) => x.dtUpdated == null);
      await commenter(tester, r.id, 'lot périmé');
      await fermeture(tester);
      expect(find.byKey(const ValueKey('nv-feuille-commentaire')), findsNothing);
      expect(find.text('Quantité comptée'), findsNothing, reason: 'la saisie de quantité ne s\'est pas ouverte');
      expect(b.disque.saisies, isEmpty);
      await demonter(tester);
    });

    testWidgets('le texte du commentaire n\'est jamais écrit dans le journal', (tester) async {
      final lignes = <String>[];
      final ancien = debugPrint;
      debugPrint = (String? m, {int? wrapWidth}) => lignes.add(m ?? '');
      try {
        final s = serveurCommentaires();
        final b = await guidee(tester, s);
        final p = b.entry.currentProduct!;
        await commenter(tester, p.id, 'SECRET-COMMENTAIRE-FICTIF');
        await fermeture(tester);
        s.lignesSupprimees.add(p.id);
        await commenter(tester, p.id, 'SECRET-COMMENTAIRE-FICTIF-2');
        await tester.pumpAndSettle();
        s.injoignable = true;
        await b.queue.commentaires.enregistrer(inventaireId: 'INV1', ligneId: p.id, texte: 'SECRET-3', serveur: b.queue.serveurCommentaires());
        await demonter(tester);
      } finally {
        debugPrint = ancien;
      }
      expect(lignes.where((l) => l.contains('SECRET')), isEmpty);
    });
  });

  group('5.3.1 — emojis (base utf8 sur 3 octets) et capacité commentaireLigne', () {
    const messageServeur = 'Les émojis et symboles spéciaux ne sont pas acceptés dans le commentaire.';

    test('faux serveur réaliste : emojis retirés (200), emojis seuls → 400, commentaire existant gardé', () async {
      final s = serveurCommentaires();
      final b = await preparerBanc(serveur: s);
      final api = apiDe(b);
      final p = s.produits.first..commentaire = 'carton abîmé';
      var r = await api.poserCommentaire(p.id, 'lot 📦 périmé ❤️ n° 1️⃣');
      expect(r.issue, IssueCommentaire.enregistre);
      expect(r.texte, 'lot périmé ❤ n° 1');
      r = await api.poserCommentaire(p.id, '👨‍👩‍👧‍👦 🇫🇷 😀');
      expect(r.issue, IssueCommentaire.refus);
      expect(r.message, messageServeur, reason: 'champ `errors` du serveur');
      expect(p.commentaire, 'lot périmé ❤ n° 1', reason: 'commentaire existant gardé par le serveur');
      expect(s.refus400Emojis, 1);
    });

    test('400 sans `errors` : message français équivalent ; 400 page HTML : pas un refus de Prestige (gardé)', () async {
      final s = serveurCommentaires();
      final b = await preparerBanc(serveur: s);
      final api = apiDe(b);
      s.reponsesCommentaire[1] = http.Response(json.encode({'success': false}), 400);
      final r = await api.poserCommentaire(1, 'x');
      expect(r.issue, IssueCommentaire.refus);
      expect(r.message, EmojisCommentaire.messageRefus);
      s.reponsesCommentaire[1] = http.Response('<html>Bad Request</html>', 400, headers: {'content-type': 'text/html'});
      expect((await api.poserCommentaire(1, 'x')).issue, IssueCommentaire.enAttente);
    });

    test('rejeu : 400 (emojis seuls, file d\'une version précédente) noté sur SA ligne, ancien commentaire gardé, les autres partent', () async {
      final s = serveurCommentaires();
      final b = await preparerBanc(serveur: s, mode: SendMode.direct);
      final fc = b.queue.commentaires;
      s.produits.firstWhere((p) => p.id == 3).commentaire = 'à recompter';
      // File enregistrée par la 5.3.0 (avant le filtre) : un texte d'emojis seuls, un texte avec emojis.
      SharedPreferences.setMockInitialValues({
        FileCommentaires.clePreferences: json.encode({
          'attente': [
            {'inv': 'INV1', 'id': 2, 't': 'avant', 'le': '2026-12-16T08:00:00'},
            {'inv': 'INV1', 'id': 3, 't': '😀👍🏽', 'le': '2026-12-16T08:01:00'},
            {'inv': 'INV1', 'id': 4, 't': 'lot ✓ 📦 « réserve » — Œuf', 'le': '2026-12-16T08:02:00'},
          ],
        }),
      });
      fc.reinitialiser();
      await b.queue.relancer();
      expect(fc.nombreEnAttente, 0, reason: 'file non bloquée');
      expect(fc.erreur('INV1', 3), isNotNull);
      expect(fc.erreur('INV1', 2), isNull);
      expect(fc.erreur('INV1', 4), isNull);
      expect(s.produits.firstWhere((p) => p.id == 2).commentaire, 'avant');
      expect(s.produits.firstWhere((p) => p.id == 4).commentaire, 'lot ✓ « réserve » — Œuf');
      expect(s.produits.firstWhere((p) => p.id == 3).commentaire, 'à recompter', reason: 'jamais effacé');
      expect(s.commentairesRecus.where((c) => c.$1 == 3), isEmpty, reason: 'emojis seuls : rien envoyé (pas d\'effacement)');
      expect(s.commentairesRecus.map((c) => c.$2).any(EmojisCommentaire.contient), isFalse, reason: 'normalisé avant l\'envoi');
    });

    test('400 au rejeu (serveur plus strict que le filtre) : message du serveur sur la ligne, les autres continuent', () async {
      final s = serveurCommentaires();
      final b = await preparerBanc(serveur: s, mode: SendMode.direct);
      final fc = b.queue.commentaires;
      s.injoignable = true;
      for (final id in [2, 3, 4]) {
        await fc.enregistrer(inventaireId: 'INV1', ligneId: id, texte: 'note $id', serveur: b.queue.serveurCommentaires());
      }
      s.injoignable = false;
      s.reponsesCommentaire[3] = http.Response.bytes(utf8.encode(json.encode({'success': false, 'errors': messageServeur})), 400,
          headers: {'content-type': 'application/json; charset=utf-8'});
      await b.queue.relancer();
      expect(fc.nombreEnAttente, 0);
      expect(fc.erreur('INV1', 3), messageServeur);
      expect(s.produits.firstWhere((p) => p.id == 2).commentaire, 'note 2');
      expect(s.produits.firstWhere((p) => p.id == 4).commentaire, 'note 4');
    });

    test('pas d\'effacement accidentel : emojis seuls jamais écrits ni envoyés ; l\'effacement voulu (« ») part', () async {
      final s = serveurCommentaires();
      final b = await preparerBanc(serveur: s, mode: SendMode.direct);
      final fc = b.queue.commentaires;
      final p = s.produits.firstWhere((x) => x.id == 2)..commentaire = 'carton abîmé';
      final r = await fc.enregistrer(inventaireId: 'INV1', ligneId: 2, texte: ' 🇫🇷\u200D\uFE0F\u20E3 ', serveur: b.queue.serveurCommentaires());
      expect(r.issue, IssueCommentaire.refus);
      expect(r.message, EmojisCommentaire.messageVide);
      expect(fc.enAttente('INV1', 2), isNull);
      expect(s.commentairesRecus, isEmpty);
      expect(p.commentaire, 'carton abîmé');
      // Effacement voulu (« Effacer le commentaire » envoie « ») : inchangé.
      final e = await fc.enregistrer(inventaireId: 'INV1', ligneId: 2, texte: '', serveur: b.queue.serveurCommentaires());
      expect(e.issue, IssueCommentaire.enregistre);
      expect(p.commentaire, isNull);
    });

    test('EmojisCommentaire.retirer : texte normal identique, emojis retirés, symboles BMP gardés', () {
      const normal = 'Lot périmé — « réserve » n° 12 ✓ ❤ Œuf àéèùç';
      expect(identical(EmojisCommentaire.retirer(normal), normal), isTrue);
      expect(EmojisCommentaire.retirer('a😀b'), 'ab');
      expect(EmojisCommentaire.retirer('❤️'), '❤');
      expect(EmojisCommentaire.retirer('1️⃣'), '1');
      expect(EmojisCommentaire.retirer('👨‍👩‍👧‍👦🇫🇷👍🏽'), '');
      expect(EmojisCommentaire.seuls('   '), isFalse, reason: 'vide : effacement voulu');
      expect(EmojisCommentaire.seuls('😀 '), isTrue);
      expect(EmojisCommentaire.seuls('😀 x'), isFalse);
    });

    group('formatter de la saisie (FiltreEmojis)', () {
      TextEditingValue v(String t, [int? curseur]) => TextEditingValue(text: t, selection: TextSelection.collapsed(offset: curseur ?? t.length));
      TextEditingValue saisir(String avant, String ajout, {FiltreEmojis? f}) =>
          (f ?? FiltreEmojis()).formatEditUpdate(v(avant), v(avant + ajout));

      test('emojis simples, composés, drapeaux, ton de peau : rien n\'est ajouté (texte et sélection inchangés)', () {
        var retraits = 0;
        final f = FiltreEmojis(retire: () => retraits++);
        for (final e in ['😀', '👨‍👩‍👧‍👦', '🇫🇷', '👍🏽', '\u200D', '\uFE0F', '\u20E3', '😀😀 ']) {
          final r = saisir('note', e, f: f);
          expect(r.text, e == '😀😀 ' ? 'note ' : 'note', reason: 'saisie ${e.runes.map((x) => x.toRadixString(16)).join(' ')}');
        }
        expect(retraits, 8);
        final r = saisir('note', '🇫🇷');
        expect(r.selection, const TextSelection.collapsed(offset: 4));
      });

      test('❤️ → ❤, 1️⃣ → 1 ; accents, « », —, ✓, n°, Œ conservés ; curseur recalé', () {
        expect(saisir('', '❤️').text, '❤');
        expect(saisir('', '1️⃣').text, '1');
        expect(saisir('', '1️⃣').selection, const TextSelection.collapsed(offset: 1));
        const normal = 'àéèùçÉ « réserve » — ✓ n° 5 Œuf ❤';
        expect(saisir('', normal).text, normal);
        // Collage au milieu : « ab😀cd » collé entre « x » et « y » → « xabcdy », curseur après « d ».
        final r = FiltreEmojis().formatEditUpdate(v('xy', 1), v('xab😀cdy', 7));
        expect(r.text, 'xabcdy');
        expect(r.selection, const TextSelection.collapsed(offset: 5));
      });

      test('texte présélectionné remplacé par un emoji : rien ne change (pas d\'effacement de la sélection)', () {
        const avant = TextEditingValue(text: 'carton abîmé', selection: TextSelection(baseOffset: 0, extentOffset: 12));
        final r = FiltreEmojis().formatEditUpdate(avant, const TextEditingValue(text: '😀', selection: TextSelection.collapsed(offset: 2)));
        expect(r, avant);
      });
    });

    testWidgets('feuille : emojis retirés à la saisie, « Émojis non acceptés », compteur juste, texte normal envoyé tel quel', (tester) async {
      final s = serveurCommentaires();
      final b = await guidee(tester, s);
      final p = b.entry.currentProduct!;
      await tester.tap(icone(p.id));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(champ), 'lot 😀 périmé ❤️ 1️⃣ 🇫🇷 « ok » — ✓');
      await tester.pump();
      final texte = tester.widget<TextField>(find.byKey(champ)).controller!.text;
      expect(texte, 'lot  périmé ❤ 1  « ok » — ✓');
      expect(find.text('${texte.length} / 255'), findsOneWidget, reason: 'compteur sur le texte filtré');
      expect(find.byKey(const ValueKey('nv-commentaire-emojis')), findsOneWidget);
      expect(find.text('Émojis non acceptés'), findsOneWidget);
      // Frappe normale : l'indication disparaît.
      await tester.enterText(find.byKey(champ), 'à recompter');
      await tester.pump();
      expect(find.byKey(const ValueKey('nv-commentaire-emojis')), findsNothing);
      expect(find.text('11 / 255'), findsOneWidget);
      // 255 caractères plus des emojis : coupé à 255 APRÈS le filtre.
      await tester.enterText(find.byKey(champ), '${'é' * 250}😀😀😀${'x' * 10}');
      await tester.pump();
      expect(tester.widget<TextField>(find.byKey(champ)).controller!.text, '${'é' * 250}${'x' * 5}');
      expect(find.text('255 / 255'), findsOneWidget);
      await tester.enterText(find.byKey(champ), 'à recompter');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('nv-commentaire-enregistrer')));
      await tester.pump();
      await fermeture(tester);
      expect(s.commentairesRecus.single, (p.id, 'à recompter'));
      await demonter(tester);
    });

    testWidgets('feuille : coller des emojis seuls sur un commentaire existant → rien n\'est ajouté ni envoyé', (tester) async {
      final s = serveurCommentaires();
      s.produits.firstWhere((p) => p.rayon == 'S2B2').commentaire = 'carton abîmé';
      final b = await guidee(tester, s);
      final p = b.entry.currentProduct!;
      await tester.tap(icone(p.id));
      await tester.pumpAndSettle();
      final ctrl = tester.widget<TextField>(find.byKey(champ)).controller!;
      // Texte présélectionné ; collage d'emojis seuls : le texte reste.
      tester.testTextInput.updateEditingValue(const TextEditingValue(text: '😀👍🏽', selection: TextSelection.collapsed(offset: 4)));
      await tester.pump();
      expect(ctrl.text, 'carton abîmé');
      expect(find.text('Émojis non acceptés'), findsOneWidget);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(s.commentairesRecus, isEmpty);
      expect(texteApercu(tester, p.id), 'carton abîmé');
      await demonter(tester);
    });

    testWidgets('400 reçu dans la feuille : message du serveur affiché, ligne : message + ancien commentaire gardé', (tester) async {
      final s = serveurCommentaires();
      s.produits.firstWhere((p) => p.rayon == 'S2B2').commentaire = 'carton abîmé';
      final b = await guidee(tester, s);
      final p = b.entry.currentProduct!;
      s.reponsesCommentaire[p.id] = http.Response.bytes(utf8.encode(json.encode({'success': false, 'errors': messageServeur})), 400,
          headers: {'content-type': 'application/json; charset=utf-8'});
      await commenter(tester, p.id, 'nouveau');
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(find.byKey(const ValueKey('nv-commentaire-erreur'))).data, messageServeur);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(texteApercu(tester, p.id), messageServeur);
      expect(tester.widget<Text>(find.byKey(ValueKey('nv-apercu-commentaire-garde-${p.id}'))).data, 'carton abîmé');
      expect(pleine(p.id), findsOneWidget, reason: 'commentaire du serveur toujours présent');
      expect(s.produits.firstWhere((x) => x.id == p.id).commentaire, 'carton abîmé');
      await demonter(tester);
    });

    test('capacites.commentaireLigne à la connexion ; serveur sans la demande → non (repli inchangé)', () async {
      final s = serveurCommentaires(dansLignes: false)..capaciteCommentaireLigne = true;
      final b = await preparerBanc(serveur: s);
      expect(await b.auth.login('essai', 'fictif', b.config), isTrue);
      expect(apiDe(b).commentaireLigne, isTrue);
      expect(b.queue.commentaires.capaciteServeur, isTrue);
      final ligneSansChamp = Product.fromJson({'id': 77, 'produitCip': '1', 'produitName': 'X'});
      expect(ligneSansChamp.commentaire, isNull);
      expect(b.queue.commentaires.disponible('INV1', ligneSansChamp), isTrue);
      s.capaciteCommentaireLigne = false;
      expect(await b.auth.login('essai', 'fictif', b.config), isTrue);
      expect(apiDe(b).commentaireLigne, isFalse);
      expect(b.queue.commentaires.disponible('INV1', ligneSansChamp), isFalse, reason: 'serveur ancien : comme en 5.3.0');
    });

    testWidgets('capacité annoncée : icône dès l\'ouverture sur des lignes sans le champ, aucune requête de plus', (tester) async {
      final s = serveurCommentaires(dansLignes: false)..capaciteCommentaireLigne = true;
      tailleEcran(tester, telephone360);
      final b = await preparerBanc(serveur: s);
      expect(await tester.runAsync(() => b.auth.login('essai', 'fictif', b.config)), isTrue);
      final appelsAvant = s.appels.length;
      await tester.pumpWidget(monterNv(b, NvSaisieGuideeScreen(inventaire: _inv, rayonId: 'S2B2')));
      await tester.pumpAndSettle();
      final p = b.entry.currentProduct!;
      expect(p.commentaire, isNull, reason: 'ligne sans le champ');
      expect(icone(p.id), findsOneWidget);
      expect(contour(p.id), findsOneWidget);
      expect(s.appels.skip(appelsAvant).where((a) => a.contains('commentaire') || a == 'GET detail'), isEmpty,
          reason: 'ni écriture, ni filtre « Commentées » : aucune requête de plus');
      await demonter(tester);
    });
  });

  group('non-régression du parcours de comptage (scan → quantité → suivant)', () {
    for (final (nom, taille) in [('petit écran 360 × 640', sunmiV2s), ('grand écran (tablette)', tablette)]) {
      for (final avecCommentaires in [false, true]) {
        testWidgets('saisie guidée, $nom, serveur ${avecCommentaires ? 'avec' : 'sans'} commentaires : 2 appuis par produit, aucune requête de commentaire',
            (tester) async {
          final s = serveurCommentaires(commentaires: avecCommentaires, dansLignes: avecCommentaires);
          s.produits.where((p) => p.rayon == 'S1A0T2').first.commentaire = avecCommentaires ? 'lot périmé' : null;
          final b = await guidee(tester, s, taille: taille, rayon: 'S1A0T2');
          final vus = <String>[];
          for (var i = 0; i < 3; i++) {
            vus.add(produitCourant(tester));
            await taperNv(tester, '2'); // « 2 » puis « OK » : deux appuis
            await tester.pumpAndSettle();
          }
          vus.add(produitCourant(tester));
          expect(vus.toSet().length, 4, reason: 'chaque OK passe au produit suivant');
          expect(b.disque.saisies.length, 3);
          expect(s.appels.where((a) => a.contains('commentaire') || a.endsWith(' detail')), isEmpty);
          expect(find.byKey(const ValueKey('nv-feuille-commentaire')), findsNothing);
          await demonter(tester);
        });

        testWidgets('scan, $nom, serveur ${avecCommentaires ? 'avec' : 'sans'} commentaires : un scan + OK par produit', (tester) async {
          tailleEcran(tester, taille);
          final s = serveurCommentaires(commentaires: avecCommentaires, dansLignes: avecCommentaires);
          final b = await preparerBanc(serveur: s, mode: SendMode.collect);
          await tester.pumpWidget(monterNv(b, NvScanContinuScreen(inventaire: _inv)));
          await tester.pumpAndSettle();
          for (final p in s.produits.take(3)) {
            await douchette(tester, p.cip);
            await tester.pumpAndSettle();
            await taperNv(tester, '', ok: true); // OK sur la quantité proposée : un appui
            await tester.pumpAndSettle();
          }
          expect(b.disque.saisies.length, 3);
          expect(s.appels.where((a) => a.contains('commentaire') || a.endsWith(' detail')), isEmpty);
          await demonter(tester);
        });
      }
    }
  });
}

String produitCourant(WidgetTester tester) => tester.widget<Text>(find.byKey(const ValueKey('nv-produit-courant'))).data!;
