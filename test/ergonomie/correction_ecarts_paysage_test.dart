// ERGONOMIE — 5.3.4 (retour du pharmacien, téléphone) : en paysage, la correction des écarts n'était pas ergonomique —
// libellé du produit petit à gauche, pavé numérique en bas à droite, CACHÉ : il fallait faire défiler pour l'atteindre,
// si bien que le pharmacien repassait en portrait.
//
// Désormais (téléphone couché, MiseEnPageSaisie) : informations du produit et de l'écart à GAUCHE (nom en 19 dp sur trois
// lignes au plus, chiffres, quantité recomptée, Précédent · Garder · Suivant), pavé ENTIER à DROITE sur toute la hauteur
// (touches de 48 à 64 dp), « Corriger » et « Fermer » visibles, SANS défilement. Tailles comme dans l'application
// (RacineTailleEcran, « Automatique ») : 752 × 360 et 640 × 360 dp barre d'état (24 dp) comprise (640 : Compact appliqué
// d'office, petit écran), texte × 1 et × 1,3 ; portrait 360 × 752 inchangé (pavé entier sous les informations).
// Produit fictif au nom long.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prestinv/interface_version.dart';
import 'package:prestinv/ui/ecrans/ecarts_screen.dart';
import 'package:prestinv/ui/taille_ecran.dart';

import '../helpers/banc_essai.dart';
import '../helpers/douchette_essai.dart';
import '../helpers/nouvelle_interface.dart';
import '../support/ergonomie.dart';
import 'catalogue_ecrans.dart';

const _nom = 'COLLYRE FICTIF BRIMO 0,2% FL 5ML SOLUTION OPHTALMIQUE (ESSAI)';
const _touches = ['1', '2', '3', '4', '5', '6', '7', '8', '9', 'DEL', '0', 'OK'];

class _Vue {
  final Size dp;
  final bool couche;
  const _Vue(this.dp, {required this.couche});
  @override
  String toString() => '${dp.width.toInt()}×${dp.height.toInt()} (barre d\'état 24 dp comprise)';
}

const _vues = [_Vue(Size(752, 360), couche: true), _Vue(Size(640, 360), couche: true), _Vue(Size(360, 752), couche: false)];

/// Monte les écarts comme main() et ouvre la correction du produit au nom long (premier par valeur).
Future<({Banc b, double facteur})> _monter(WidgetTester tester, _Vue v, double echelle) async {
  addTearDown(() => reinitialiserVue(tester));
  tester.view.physicalSize = v.dp * 2;
  tester.view.devicePixelRatio = 2;
  tester.view.padding = const FakeViewPadding(top: 48);
  tester.view.viewPadding = const FakeViewPadding(top: 48);
  tester.platformDispatcher.textScaleFactorTestValue = echelle;
  addTearDown(() {
    tester.view.resetPadding();
    tester.view.resetViewPadding();
  });
  TailleEcranReglage.enregistree = TailleEcran.automatique;
  TailleEcranReglage.appliquerMaintenant();
  addTearDown(TailleEcranReglage.reinitialiser);
  final s = serveurRealiste()..produits.add(FauxProduitPrix(20, '3400930000020', _nom, 'S2B2', 12, saisi: 5, prixAchat: 99999)..dtUpdated = '2026-10-13T10:30:00');
  final b = await preparerBanc(serveur: s);
  b.auth.connecterPourTest(login: 'Essai');
  InterfaceVersion.useNew.value = true;
  addTearDown(() => InterfaceVersion.useNew.value = false);
  await tester.pumpWidget(RacineTailleEcran(child: monterNv(b, NvEcartsScreen(inventaire: inventaireEssai))));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('nv-ecart-20')));
  await tester.pumpAndSettle();
  final facteur = v.dp.width / MediaQuery.sizeOf(tester.element(find.byType(NvEcartsScreen))).width;
  return (b: b, facteur: facteur);
}

/// [f] est entier à l'écran (sous la barre d'état) et c'est lui qui reçoit un toucher en son centre.
void _visible(WidgetTester tester, Finder f, String quoi, Size ecran) {
  expect(f, findsOneWidget, reason: quoi);
  final r = tester.getRect(f);
  expect(r.top >= 24 - 0.01 && r.bottom <= ecran.height + 0.01 && r.left >= -0.01 && r.right <= ecran.width + 0.01, isTrue,
      reason: '$quoi hors de l\'écran : $r');
  expect(f.hitTestable(), findsOneWidget, reason: '$quoi caché (un toucher ne l\'atteint pas)');
}

void main() {
  setUpAll(chargerPolicesReelles);
  setUp(() {
    reinitialiserDouchette();
    installerFauxRetour();
  });

  group('Correction des écarts : pavé entier sans défilement', () {
    for (final v in _vues) {
      for (final echelle in echellesTexte) {
        testWidgets('$v, texte ×$echelle : nom lisible, chiffres, pavé entier, Corriger / Fermer / Précédent · Garder · Suivant visibles',
            (tester) async {
          late double facteur;
          final erreurs = await releverErreursRendu(tester, () async => facteur = (await _monter(tester, v, echelle)).facteur);
          expect(erreurs, isEmpty, reason: 'débordement / erreur de rendu');
          final ecran = v.dp;
          expect(find.byKey(const ValueKey('nv-saisie-paysage')), v.couche ? findsOneWidget : findsNothing);

          // Pavé : les 12 touches entières, touchables, 48 dp au moins (taille réelle).
          for (final k in _touches) {
            final f = find.byKey(ValueKey('touche-$k'));
            _visible(tester, f, 'touche $k', ecran);
            expect(tester.getSize(f).height, greaterThanOrEqualTo(48 * facteur - 0.01), reason: 'touche $k : 48 dp au moins');
          }
          for (final (cle, quoi) in [
            ('nv-fermer-correction', 'Fermer'),
            ('nv-ecart-precedent', 'Précédent'),
            ('nv-garder', 'Garder'),
            ('nv-ecart-suivant', 'Suivant'),
          ]) {
            _visible(tester, find.byKey(ValueKey(cle)), quoi, ecran);
          }
          // Nom : entier (jamais « … »), en gros caractères.
          final nom = find.byKey(const ValueKey('nv-ecart-produit'));
          final rp = tester.renderObject<RenderParagraph>(find.descendant(of: nom, matching: find.byType(RichText)));
          if (v.couche) expect(rp.didExceedMaxLines, isFalse, reason: 'nom tronqué');
          final taille = rp.textScaler.scale(19) * facteur;
          expect(taille, greaterThanOrEqualTo(17), reason: 'nom lisible (taille réelle ${taille.toStringAsFixed(1)} dp)');
          _visible(tester, nom, 'nom du produit', ecran);
          _visible(tester, find.byKey(const ValueKey('nv-quantite')), 'quantité recomptée', ecran);
          for (final t in ['Théorique', 'Compté', 'Nouveau', 'Écart']) {
            _visible(tester, find.descendant(of: find.byType(BottomSheet), matching: find.text(t)), 'tuile $t', ecran);
          }
          if (v.couche) {
            final pave = tester.getRect(find.byKey(const ValueKey('touche-1')));
            expect(pave.left, greaterThanOrEqualTo(tester.getRect(nom).right), reason: 'pavé à droite des informations');
            expect(tester.getRect(find.byKey(const ValueKey('nv-ecart-suivant'))).right, lessThanOrEqualTo(pave.left), reason: 'boutons à gauche du pavé');
          }
          // ignore: avoid_print
          print('MESURE correction écarts $v ×$echelle : nom ${taille.toStringAsFixed(1)} dp sur ${(rp.size.height / rp.preferredLineHeight).round()} ligne(s), '
              'touche ${(tester.getSize(find.byKey(const ValueKey('touche-5'))).height).toStringAsFixed(1)} dp, '
              'pavé ${tester.getRect(find.byKey(const ValueKey('touche-1'))).topLeft} → ${tester.getRect(find.byKey(const ValueKey('touche-OK'))).bottomRight}');

          // La saisie fonctionne couchée : chiffre affiché, correction envoyée.
          await tester.tap(find.byKey(const ValueKey('touche-9')));
          await tester.pump();
          expect(tester.widget<Text>(find.byKey(const ValueKey('nv-quantite'))).data, '9');
          await demonter(tester);
        });
      }
    }
  });

  testWidgets('couché, 752 × 360 : Corriger envoie et passe à l\'écart suivant, pavé toujours entier', (tester) async {
    final m = await _monter(tester, const _Vue(Size(752, 360), couche: true), 1.0);
    await tester.tap(find.byKey(const ValueKey('touche-1')));
    await tester.tap(find.byKey(const ValueKey('touche-2')));
    await tester.tap(find.byKey(const ValueKey('touche-OK')));
    await tester.pumpAndSettle();
    expect(m.b.serveur.produit(20).saisi, 12);
    expect(tester.widget<Text>(find.byKey(const ValueKey('nv-ecart-produit'))).data, 'INSULINE LANTUS SOLOSTAR');
    _visible(tester, find.byKey(const ValueKey('touche-OK')), 'Corriger', const Size(752, 360));
    await demonter(tester);
  });
}
