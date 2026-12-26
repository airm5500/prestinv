// ERGONOMIE — 5.3.2 (retour du pharmacien, capture d'un téléphone 720 × 1600 px, densité 2) : en saisie guidée,
// les tuiles « Stock théorique », « Déjà compté », « Prix achat » de la carte produit étaient coupées à mi-hauteur
// par la zone basse (« Quantité comptée », Précédent / Suivant, pavé) : seul le haut des chiffres se voyait.
//
// 1. Tuiles entières, sans défilement : sous le haut de la liste, au-dessus de la zone de quantité ; aucun
//    débordement ; rien de retiré (nom sur deux lignes réservées, CIP / Acheté à, icône « note » et ligne du commentaire,
//    trois tuiles) ; touches du pavé de 48 dp au moins. Cas le plus chargé : serveur avec le commentaire de ligne,
//    stock théorique affiché, nom long, état du produit précédent affiché. Tailles comme dans l'application :
//    360 × 640 (petit écran : Compact appliqué par « Automatique ») ; 360 × 800 et 411 × 891 (taille normale) ;
//    360 × 800 avec la barre d'état (24 dp) ; 360 × 752 avec la barre d'état (fenêtre d'un téléphone 720 × 1600 px
//    avec barre de navigation à boutons : la capture) ; texte × 1 et × 1,3. Moins de 760 dp de haut ET texte × 1,3 :
//    la hauteur manque, la liste est alors calée en bas d'elle-même (tuiles entières, champ de scan visible pour
//    plus de moitié).
// 2. Cadre « Quantité comptée » : « — » tant que rien n'est tapé ; à droite « Produit précédent : envoyé / en
//    attente / refusé » (pastille de la même couleur), sur une ligne, ou sur deux lignes courtes si la largeur
//    manque — jamais de points de suspension.
// 3. 5.3.3 (demande du pharmacien) : prix intervertis — 3e tuile « Vendu à » (prix de vente, « Prix achat » avant),
//    ligne sous le nom « CIP … · Acheté à : … » (prix d'achat, « PV » avant), sur deux lignes plutôt que tronquée.
// Produits fictifs.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prestinv/interface_version.dart';
import 'package:prestinv/ui/ecrans/saisie_guidee_screen.dart';
import 'package:prestinv/ui/exports.dart' show francs;
import 'package:prestinv/ui/presentation_style.dart';
import 'package:prestinv/ui/taille_ecran.dart';

import '../helpers/banc_essai.dart';
import '../helpers/douchette_essai.dart';
import '../helpers/faux_prestige_http.dart';
import '../helpers/nouvelle_interface.dart';
import '../support/ergonomie.dart';
import 'catalogue_ecrans.dart';

const _nom = 'COLLYRE FICTIF BRIMO 0,2% FL 5ML SOLUTION OPHTALMIQUE (ESSAI)';

class _Ecran {
  final String nom;
  final Size dp;
  final double barreEtat;
  const _Ecran(this.nom, this.dp, {this.barreEtat = 0});

  /// Hauteur insuffisante avec le texte agrandi : la liste est calée en bas (voir plus bas).
  bool serre(double echelle) => echelle > 1 && dp.height < 760;
  @override
  String toString() => nom;
}

const _ecrans = [
  _Ecran('360×640 (Automatique → Compact)', Size(360, 640)),
  _Ecran('360×800', Size(360, 800)),
  _Ecran('360×800 + barre d\'état 24 dp (≈ capture)', Size(360, 800), barreEtat: 24),
  _Ecran('360×752 + barre d\'état 24 dp (téléphone 720 × 1600 px avec barre de navigation à boutons)', Size(360, 752), barreEtat: 24),
  _Ecran('411×891', Size(411, 891)),
];

FauxPrestige _serveur() => serveurRealiste()
  ..commentaires = true
  ..commentaireDansLignes = true
  ..capaciteCommentaireLigne = true
  ..produits.add(FauxProduitPrix(20, '3400930000020', _nom, 'S2B2', 1234, prixAchat: 128450));

/// Monte la saisie guidée comme main() (RacineTailleEcran, taille « Automatique ») et va au produit au nom long.
Future<Banc> _monter(WidgetTester tester, Size dp, double echelle, {double barreEtat = 0, FauxPrestige? serveur, bool allerAuNomLong = true}) async {
  addTearDown(() => reinitialiserVue(tester));
  tester.view.physicalSize = dp * 2;
  tester.view.devicePixelRatio = 2;
  tester.view.padding = FakeViewPadding(top: barreEtat * 2);
  tester.view.viewPadding = FakeViewPadding(top: barreEtat * 2);
  tester.platformDispatcher.textScaleFactorTestValue = echelle;
  addTearDown(() {
    tester.view.resetPadding();
    tester.view.resetViewPadding();
  });
  TailleEcranReglage.enregistree = TailleEcran.automatique;
  TailleEcranReglage.appliquerMaintenant();
  addTearDown(TailleEcranReglage.reinitialiser);
  final b = await preparerBanc(serveur: serveur ?? _serveur());
  b.auth.connecterPourTest(login: 'Essai');
  InterfaceVersion.useNew.value = true;
  await tester.pumpWidget(RacineTailleEcran(child: monterNv(b, NvSaisieGuideeScreen(inventaire: inventaireEssai, rayonId: 'S2B2'))));
  await tester.pumpAndSettle();
  _facteur = () => dp.width / MediaQuery.sizeOf(tester.element(find.byType(NvSaisieGuideeScreen))).width;
  if (allerAuNomLong) {
    // Une saisie d'abord (OK) : l'état du produit précédent est affiché dans le cadre de quantité (cas réel).
    await taperNv(tester, '7');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('nv-etat-precedent')), findsOneWidget);
    b.entry.jumpToProduct(b.entry.products.firstWhere((p) => p.produitName == _nom), 'INV1');
    await tester.pumpAndSettle();
  }
  return b;
}

/// Facteur de réduction appliqué (Compact : 0,9) : largeur réelle / largeur vue par l'interface.
late double Function() _facteur;

/// Tuiles de la carte produit ; message si l'une est coupée (null = toutes entières).
String? _tuilesCoupees(WidgetTester tester) {
  final carte = find.byKey(const ValueKey('nv-carte-produit'));
  final tuiles = find.descendant(of: carte, matching: find.byType(Chiffre));
  if (tuiles.evaluate().length != 3) return '${tuiles.evaluate().length} tuiles au lieu de 3';
  final quantite = tester.getRect(find.byKey(const ValueKey('nv-zone-quantite')));
  final haut = tester.getRect(find.byType(ListView).first).top;
  for (final t in tuiles.evaluate()) {
    final r = tester.getRect(find.byWidget(t.widget));
    final libelle = (t.widget as Chiffre).label;
    if (r.bottom > quantite.top + 0.01) {
      return '« $libelle » coupée : bas à ${r.bottom.toStringAsFixed(1)} dp, zone de quantité à ${quantite.top.toStringAsFixed(1)} dp';
    }
    if (r.top < haut - 0.01) return '« $libelle » coupée en haut (${r.top.toStringAsFixed(1)} < ${haut.toStringAsFixed(1)})';
  }
  return null;
}

/// Un texte n'est ni tronqué ni replié sur plusieurs lignes.
void _uneLigneEntiere(WidgetTester tester, Finder f, String quoi) {
  final p = tester.renderObject<RenderParagraph>(find.descendant(of: f, matching: find.byType(RichText), matchRoot: true).first);
  expect(p.didExceedMaxLines, isFalse, reason: '$quoi : tronqué');
  // Replié (ou coupé) : la largeur dessinée serait plus petite que la largeur du texte sur une ligne.
  expect(p.size.width, greaterThanOrEqualTo(p.getMaxIntrinsicWidth(double.infinity) - 0.5), reason: '$quoi : replié ou coupé');
}

void main() {
  setUpAll(chargerPolicesReelles);
  setUp(() {
    reinitialiserDouchette();
    installerFauxRetour();
  });
  tearDown(() => InterfaceVersion.useNew.value = false);

  group('Tuiles de la carte produit entières', () {
    for (final e in _ecrans) {
      for (final echelle in echellesTexte) {
        testWidgets('$e, texte ×$echelle : Stock théorique / Déjà compté / Vendu à entières, sans débordement', (tester) async {
          final erreurs = await releverErreursRendu(tester, () => _monter(tester, e.dp, echelle, barreEtat: e.barreEtat));
          expect(erreurs, isEmpty, reason: 'débordement / erreur de rendu');
          // Rien n'est retiré de la carte.
          final carte = find.byKey(const ValueKey('nv-carte-produit'));
          // 5.3.3 : « Vendu à » (prix de vente) à la place de « Prix achat ».
          for (final t in ['Stock théorique', 'Déjà compté', 'Vendu à']) {
            expect(find.descendant(of: carte, matching: find.byWidgetPredicate((w) => w is Chiffre && w.label == t)), findsOneWidget, reason: t);
          }
          expect(find.descendant(of: carte, matching: find.textContaining('CIP 3400930000020 · Acheté')), findsOneWidget);
          expect(find.descendant(of: carte, matching: find.byKey(const ValueKey('nv-commentaire-20'))), findsOneWidget, reason: 'icône « note »');
          expect(find.descendant(of: carte, matching: find.byKey(const ValueKey('nv-produit-courant'))), findsOneWidget);
          // Icône « note » : zone de toucher de 48 dp de l'interface, entière dans la carte.
          final note = tester.getRect(find.byKey(const ValueKey('nv-commentaire-20')));
          final rc = tester.getRect(carte);
          expect(note.height, greaterThanOrEqualTo(48 * _facteur() - 0.01));
          expect(rc.contains(note.topLeft) && rc.contains(note.bottomRight - const Offset(0.01, 0.01)), isTrue, reason: 'icône dans la carte');
          // Mesures (journal du test : avant / après).
          final rq = tester.getRect(find.byKey(const ValueKey('nv-zone-quantite')));
          final rt = tester.getRect(find.byKey(const ValueKey('touche-5')));
          final tuile = tester.getRect(find.byKey(const ValueKey('nv-deja-compte')));
          // ignore: avoid_print
          print('MESURE $e ×$echelle : carte h ${rc.height.toStringAsFixed(1)}, bas des tuiles ${tuile.bottom.toStringAsFixed(1)}, '
              'zone de quantité ${rq.top.toStringAsFixed(1)}, marge ${(rq.top - tuile.bottom).toStringAsFixed(1)} dp, touche ${rt.height.toStringAsFixed(1)} dp');
          expect(_tuilesCoupees(tester), isNull);
          // Vues sans geste. La liste reste en haut, sauf au plus serré (moins de 760 dp de haut ET texte × 1,3 : la
          // hauteur manque de 10 à 30 dp) : elle est alors calée en bas d'elle-même — les tuiles passent avant le haut
          // du champ de scan, qui reste visible pour plus de moitié.
          final pos = tester.state<ScrollableState>(find.descendant(of: find.byType(ListView).first, matching: find.byType(Scrollable)).first).position;
          final serre = e.serre(echelle);
          // ignore: avoid_print
          print('  liste décalée de ${pos.pixels.toStringAsFixed(1)} dp');
          if (serre) {
            expect(pos.pixels, closeTo(pos.maxScrollExtent - 10, 0.01), reason: 'juste assez pour le bas des tuiles');
            final champ = tester.getRect(find.byKey(const ValueKey('champ-scan')));
            final haut = tester.getRect(find.byType(ListView).first).top;
            expect(champ.bottom - haut, greaterThan(champ.height / 2), reason: 'champ de scan visible pour plus de moitié');
          } else {
            expect(pos.pixels, 0, reason: 'aucun décalage quand tout tient');
          }
          // Pavé : touches de 48 dp de l'interface au moins (saisie non gênée).
          expect(rt.height, greaterThanOrEqualTo(48 * _facteur() - 0.01));
          await demonter(tester);
        });
      }
    }
  });

  // 5.3.3 (demande du pharmacien) : prix intervertis sur la carte — la 3e tuile montre le prix de vente (« Vendu à »),
  // la ligne sous le nom « CIP … · Acheté à : … » (prix d'achat) ; sur deux lignes plutôt que tronquée si la largeur
  // manque (360 dp, texte × 1,3), hauteur réservée identique pour tous les produits. Prix fictifs.
  group('5.3.3 : tuile « Vendu à », ligne « CIP … · Acheté à : … »', () {
    for (final e in [_ecrans[1], _ecrans[3], _ecrans[0]]) {
      for (final echelle in echellesTexte) {
        testWidgets('$e, texte ×$echelle : tuile « Vendu à » = prix de vente, ligne sous le nom = prix d\'achat, entière', (tester) async {
          final b = await _monter(tester, e.dp, echelle, barreEtat: e.barreEtat);
          final p = b.entry.products.firstWhere((p) => p.produitName == _nom);
          expect(p.produitPrixUni, isNot(p.produitPrixAchat), reason: 'prix fictifs distincts');
          final carte = find.byKey(const ValueKey('nv-carte-produit'));
          final tuile = find.descendant(of: carte, matching: find.byWidgetPredicate((w) => w is Chiffre && w.label == 'Vendu à'));
          expect(tuile, findsOneWidget);
          expect(tester.widget<Chiffre>(tuile).value, francs(p.produitPrixUni));
          expect(find.descendant(of: tuile, matching: find.text(francs(p.produitPrixUni))), findsOneWidget);
          for (final ancien in ['Prix achat', 'Prix vente']) {
            expect(find.descendant(of: carte, matching: find.byWidgetPredicate((w) => w is Chiffre && w.label == ancien)), findsNothing, reason: ancien);
          }
          // Ligne sous le nom : « CIP … · Acheté à : <prix d'achat> » (espaces insécables dans « Acheté à : … »).
          final ligne = find.descendant(of: carte, matching: find.byKey(const ValueKey('nv-texte-cip')));
          expect(ligne, findsOneWidget);
          final texte = tester.widget<Text>(ligne).data!;
          expect(texte.replaceAll('\u00A0', ' '), 'CIP ${p.produitCip} · Acheté à : ${francs(p.produitPrixAchat).replaceAll('\u00A0', ' ')}');
          expect(texte, isNot(contains('PV')));
          expect(texte, isNot(contains('PA ')));
          // Jamais tronquée : tout le texte est dessiné (une ou deux lignes), dans la hauteur réservée.
          final rp = tester.renderObject<RenderParagraph>(find.descendant(of: ligne, matching: find.byType(RichText)));
          expect(rp.didExceedMaxLines, isFalse, reason: 'ligne CIP tronquée');
          expect(tester.widget<Text>(ligne).overflow, isNot(TextOverflow.ellipsis));
          final zone = tester.getRect(find.byKey(const ValueKey('nv-ligne-cip')));
          expect(tester.getRect(ligne).bottom, lessThanOrEqualTo(zone.bottom + 0.01));
          final lignes = (rp.size.height / rp.preferredLineHeight).round();
          // ignore: avoid_print
          print('LIGNE CIP $e ×$echelle : $lignes ligne(s), zone ${zone.height.toStringAsFixed(1)} dp');
          expect(_tuilesCoupees(tester), isNull);
          expect(tester.takeException(), isNull);
          await demonter(tester);
        });
      }
    }
  });

  group('Cadre « Quantité comptée »', () {
    testWidgets('rien de tapé : « — » ; un chiffre tapé : le chiffre ; effacé : « — » de nouveau', (tester) async {
      await _monter(tester, const Size(360, 800), 1.0);
      String qte() => tester.widget<Text>(find.byKey(const ValueKey('nv-quantite'))).data!;
      expect(qte(), '—');
      await taperNv(tester, '4', ok: false);
      await tester.pump();
      expect(qte(), '4');
      await tester.tap(find.byKey(const ValueKey('touche-DEL')));
      await tester.pump();
      expect(qte(), '—');
      // L'accessibilité lit « vide », pas le tiret.
      expect(find.bySemanticsLabel(RegExp('Quantité comptée : vide')), findsOneWidget);
      await demonter(tester);
    });

    for (final echelle in echellesTexte) {
      for (final etat in ['en attente', 'envoyé', 'refusé']) {
        testWidgets('360×800, texte ×$echelle : « Produit précédent : $etat » entier (une ou deux lignes, jamais « … »)', (tester) async {
          final s = _serveur();
          final b = await _monter(tester, const Size(360, 800), echelle, serveur: s, allerAuNomLong: false);
          expect(find.textContaining('précédent'), findsNothing, reason: 'aucun produit précédent');
          await taperNv(tester, '7'); // OK : ce produit devient le « produit précédent »
          await tester.pumpAndSettle();
          if (etat == 'envoyé') {
            await b.queue.envoyer();
          } else if (etat == 'refusé') {
            s.inventaires.remove('INV1'); // inventaire clôturé : saisie refusée
            await b.queue.envoyer();
          }
          await tester.pumpAndSettle();
          final cadre = find.byKey(const ValueKey('nv-zone-quantite'));
          final libelle = find.descendant(of: cadre, matching: find.byKey(const ValueKey('nv-etat-precedent')));
          expect(libelle, findsOneWidget);
          expect(find.bySemanticsLabel(RegExp('Produit précédent : $etat')), findsOneWidget);
          final deuxLignes = find.byKey(const ValueKey('nv-etat-precedent-deux-lignes')).evaluate().isNotEmpty;
          if (deuxLignes) {
            final debut = find.descendant(of: cadre, matching: find.text('Produit précédent'));
            expect(debut, findsOneWidget);
            expect(tester.widget<Text>(libelle).data, etat);
            _uneLigneEntiere(tester, debut, 'Produit précédent');
            expect(tester.getRect(debut).bottom, lessThanOrEqualTo(tester.getRect(libelle).top + 0.5), reason: 'état sous « Produit précédent »');
          } else {
            expect(tester.widget<Text>(libelle).data, 'Produit précédent : $etat');
          }
          _uneLigneEntiere(tester, libelle, etat);
          // Rien ne sort du cadre, aucun texte tronqué dans le cadre.
          final r = tester.getRect(cadre);
          for (final t in find.descendant(of: cadre, matching: find.byType(RichText)).evaluate()) {
            final rt = tester.getRect(find.byWidget(t.widget));
            expect(r.contains(rt.topLeft) && r.contains(rt.bottomRight - const Offset(0.01, 0.01)), isTrue, reason: 'texte hors du cadre : $rt');
            expect((t.renderObject! as RenderParagraph).didExceedMaxLines, isFalse);
          }
          // Couleur et pastille : celles de l'état.
          final couleur = tester.widget<Text>(libelle).style!.color;
          final pastille = find.descendant(
              of: cadre,
              matching: find.byWidgetPredicate((w) => w is Container && w.decoration is BoxDecoration && (w.decoration! as BoxDecoration).shape == BoxShape.circle));
          expect((tester.widget<Container>(pastille).decoration! as BoxDecoration).color, couleur);
          // ignore: avoid_print
          print('ÉTAT ×$echelle « $etat » : ${deuxLignes ? 'deux lignes' : 'une ligne'}, cadre h ${r.height.toStringAsFixed(1)}');
          expect(tester.takeException(), isNull);
          await demonter(tester);
        });
      }
    }
  });
}
