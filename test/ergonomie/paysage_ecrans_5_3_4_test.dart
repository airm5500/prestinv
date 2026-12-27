// ERGONOMIE — 5.3.4 : audit des écrans téléphone COUCHÉ (752 × 360 et 640 × 360 dp, barre d'état de 24 dp comprise) et
// debout (360 × 752), texte × 1 et × 1,3, tailles comme dans l'application (RacineTailleEcran, « Automatique » : Compact
// d'office sous 740 dp de long). Avant 5.3.4, couché :
// - saisie guidée : débordement de 72 à 116 px, rangées 7 8 9 et OK du pavé hors de l'écran ;
// - liste des écarts (texte × 1,3) : l'en-tête bleu (titre, chiffres clés), le champ et les filtres remplissaient
//   l'écran, aucune ligne d'écart visible ; « Inventaire choisi » (× 1,3) : la carte de l'inventaire en cours remplissait
//   l'écran, « Saisie guidée » et « Scan continu » hors de l'écran ;
// - saisie d'un restant, feuille de quantité du scan continu : pavé en bas, caché, à faire défiler.
// Désormais : en-tête en PANNEAU LATÉRAL (écrans de liste), pavé ENTIER à droite (saisies), sans défilement.
// Et (debout comme couché, texte × 1,3) : plus de libellés coupés (« Manquants (F) », nom de l'inventaire à l'accueil,
// filtres du récapitulatif, titres de section, libellé du réglage de quantité proposée, choix d'inventaire du scanner).
// Données fictives.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prestinv/interface_version.dart';
import 'package:prestinv/ui/ecrans/accueil_screen.dart';
import 'package:prestinv/ui/ecrans/analyse_screen.dart';
import 'package:prestinv/ui/ecrans/ecarts_screen.dart';
import 'package:prestinv/ui/ecrans/feuille_scanner.dart';
import 'package:prestinv/ui/ecrans/inventaire_screen.dart';
import 'package:prestinv/ui/ecrans/recap_screen.dart';
import 'package:prestinv/ui/ecrans/reglages_scan_screen.dart';
import 'package:prestinv/ui/ecrans/restants_screen.dart';
import 'package:prestinv/ui/ecrans/saisie_guidee_screen.dart';
import 'package:prestinv/ui/ecrans/scan_continu_screen.dart';
import 'package:prestinv/ui/presentation_style.dart';
import 'package:prestinv/ui/taille_ecran.dart';

import '../helpers/banc_essai.dart';
import '../helpers/douchette_essai.dart';
import '../helpers/nouvelle_interface.dart';
import '../support/ergonomie.dart';
import 'catalogue_ecrans.dart';

const _touches = ['1', '2', '3', '4', '5', '6', '7', '8', '9', 'DEL', '0', 'OK'];
const _couches = [Size(752, 360), Size(640, 360)];
const _debout = Size(360, 752);

String _vue(Size s) => '${s.width.toInt()}×${s.height.toInt()}';

/// Monte [ecran] comme main() (RacineTailleEcran, nouvelle interface) sur un téléphone de [dp] (barre d'état 24 dp).
/// Rend le facteur taille réelle / taille logique (Compact à 640 dp).
Future<double> _monter(WidgetTester tester, Size dp, double echelle, Widget Function() ecran, {Future<void> Function()? apres}) async {
  addTearDown(() => reinitialiserVue(tester));
  tester.view.physicalSize = dp * 2;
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
  final b = await preparerBanc(serveur: serveurRealiste());
  b.auth.connecterPourTest(login: 'Essai', prenom: 'Awa');
  InterfaceVersion.useNew.value = true;
  addTearDown(() => InterfaceVersion.useNew.value = false);
  final erreurs = await releverErreursRendu(tester, () async {
    await tester.pumpWidget(RacineTailleEcran(child: monterNv(b, ecran())));
    await tester.pumpAndSettle();
    if (apres != null) await apres();
  });
  expect(erreurs, isEmpty, reason: 'débordement / erreur de rendu');
  return dp.width / MediaQuery.sizeOf(tester.element(find.byType(Scaffold).first)).width;
}

/// [f] est entier à l'écran (sous la barre d'état) et c'est lui qui reçoit un toucher en son centre.
void _visible(WidgetTester tester, Finder f, String quoi, Size ecran) {
  expect(f, findsOneWidget, reason: quoi);
  final r = tester.getRect(f);
  expect(r.top >= 24 - 0.01 && r.bottom <= ecran.height + 0.01 && r.left >= -0.01 && r.right <= ecran.width + 0.01, isTrue,
      reason: '$quoi hors de l\'écran : $r');
  expect(f.hitTestable(), findsOneWidget, reason: '$quoi caché (un toucher ne l\'atteint pas)');
}

/// Les 12 touches du pavé : entières, touchables, 48 dp au moins (taille réelle).
void _paveEntier(WidgetTester tester, Size ecran, double facteur) {
  for (final k in _touches) {
    final f = find.byKey(ValueKey('touche-$k'));
    _visible(tester, f, 'touche $k', ecran);
    expect(tester.getSize(f).height, greaterThanOrEqualTo(48 * facteur - 0.01), reason: 'touche $k : 48 dp au moins');
  }
}

/// Aucun texte coupé (« … » ou lignes manquantes) dans [f].
void _entier(WidgetTester tester, Finder f, String quoi) {
  expect(f, findsWidgets, reason: quoi);
  for (final e in find.descendant(of: f, matching: find.byType(RichText), matchRoot: true).evaluate()) {
    final rp = e.renderObject! as RenderParagraph;
    expect(rp.didExceedMaxLines, isFalse, reason: '$quoi : « ${rp.text.toPlainText()} » coupé');
  }
}

Future<void> _toucherDansListe(WidgetTester tester, Finder f) async {
  final listes = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down);
  final liste = listes.evaluate().where((e) => e.findAncestorWidgetOfExactType<NavyHeader>() == null).first.widget;
  if (f.evaluate().isEmpty) await tester.dragUntilVisible(f, find.byWidget(liste), const Offset(0, -120));
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(chargerPolicesReelles);
  setUp(() {
    reinitialiserDouchette();
    installerFauxRetour();
  });

  group('Couché : saisie guidée, pavé entier à droite', () {
    for (final dp in _couches) {
      for (final echelle in echellesTexte) {
        testWidgets('${_vue(dp)}, texte ×$echelle : pavé, Précédent · Récapitulatif · Aller à · Suivant, quantité et tuiles visibles',
            (tester) async {
          final facteur = await _monter(tester, dp, echelle, () => NvSaisieGuideeScreen(inventaire: inventaireEssai, rayonId: 'S2B2'));
          _paveEntier(tester, dp, facteur);
          for (final (cle, quoi) in [('nv-precedent', 'Précédent'), ('nv-recap', 'Récapitulatif'), ('nv-aller-a', 'Aller à'), ('nv-suivant', 'Suivant')]) {
            _visible(tester, find.byKey(ValueKey(cle)), quoi, dp);
          }
          final quantite = find.byKey(const ValueKey('nv-zone-quantite'));
          _visible(tester, quantite, 'quantité comptée', dp);
          _visible(tester, find.byKey(const ValueKey('nv-produit-courant')), 'nom du produit', dp);
          // Tuiles (stock, déjà compté, vendu à) entières au-dessus de la quantité, sans défilement.
          for (final (cle, quoi) in [('nv-deja-compte', 'Déjà compté'), ('nv-vendu-a', 'Vendu à')]) {
            final r = tester.getRect(find.byKey(ValueKey(cle)));
            expect(r.bottom, lessThanOrEqualTo(tester.getRect(quantite).top + 0.5), reason: '$quoi caché sous la quantité : $r');
            expect(r.top, greaterThanOrEqualTo(24), reason: quoi);
          }
          expect(tester.getRect(find.byKey(const ValueKey('touche-1'))).left, greaterThanOrEqualTo(tester.getRect(quantite).right - 0.5),
              reason: 'pavé à droite');
          // La saisie fonctionne couchée : « OK » enregistre et passe au produit suivant.
          await tester.tap(find.byKey(const ValueKey('touche-4')));
          await tester.pump();
          await tester.tap(find.byKey(const ValueKey('touche-OK')));
          await tester.pumpAndSettle();
          expect(find.text('2 / 4'), findsOneWidget);
          await demonter(tester);
        });
      }
    }
  });

  group('Couché : en-tête en panneau latéral (écrans de liste)', () {
    for (final echelle in echellesTexte) {
      testWidgets('752×360, texte ×$echelle : écarts — une ligne d\'écart entière visible, chiffres clés entiers', (tester) async {
        await _monter(tester, _couches.first, echelle, () => NvEcartsScreen(inventaire: inventaireEssai));
        expect(find.byKey(const ValueKey('nv-entete-laterale')), findsOneWidget);
        final premiere = find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('nv-ecart-') && w is! Text).first;
        _visible(tester, premiere, 'première ligne d\'écart', _couches.first);
        _entier(tester, find.byType(KpiTile), 'chiffres clés');
        await tester.tap(premiere);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('nv-ecart-produit')), findsOneWidget, reason: 'la ligne ouvre la correction');
        await demonter(tester);
      });

      testWidgets('752×360, texte ×$echelle : inventaire choisi — Saisie guidée et Scan continu visibles', (tester) async {
        await _monter(tester, _couches.first, echelle, () => NvInventaireScreen(inventaire: inventaireEssai));
        for (final (cle, quoi) in [('nv-saisie-guidee', 'Saisie guidée'), ('nv-scan-continu', 'Scan continu')]) {
          _visible(tester, find.byKey(ValueKey(cle)), quoi, _couches.first);
        }
        await demonter(tester);
      });
    }
  });

  group('Couché : saisie d\'un restant et feuille de quantité, pavé entier', () {
    for (final dp in _couches) {
      for (final echelle in echellesTexte) {
        testWidgets('${_vue(dp)}, texte ×$echelle : restant', (tester) async {
          final facteur = await _monter(tester, dp, echelle, () => NvRestantsScreen(inventaire: inventaireEssai),
              apres: () => _toucherDansListe(tester, find.text('SPASFON LYOC 80 MG')));
          _paveEntier(tester, dp, facteur);
          _visible(tester, find.byKey(const ValueKey('nv-restant-produit')), 'nom du produit', dp);
          _visible(tester, find.byKey(const ValueKey('nv-restant-annuler')), 'Annuler', dp);
          await demonter(tester);
        });

        testWidgets('${_vue(dp)}, texte ×$echelle : feuille de quantité du scan continu', (tester) async {
          final facteur = await _monter(tester, dp, echelle, () => NvScanContinuScreen(inventaire: inventaireEssai), apres: () async {
            await douchette(tester, '3400937000003');
            await tester.pumpAndSettle();
          });
          _paveEntier(tester, dp, facteur);
          _visible(tester, find.byKey(const ValueKey('nv-feuille-produit')), 'nom du produit', dp);
          _visible(tester, find.byKey(const ValueKey('nv-feuille-annuler')), 'Annuler', dp);
          await demonter(tester);
        });
      }
    }
  });

  group('Texte × 1,3 : libellés entiers', () {
    testWidgets('360×752 : écarts, chiffres clés « Manquants (F) », « Surplus (F) »', (tester) async {
      await _monter(tester, _debout, 1.3, () => NvEcartsScreen(inventaire: inventaireEssai));
      _entier(tester, find.byType(KpiTile), 'chiffres clés');
      await demonter(tester);
    });

    testWidgets('360×752 : accueil, nom et détail des inventaires, collecte', (tester) async {
      await _monter(tester, _debout, 1.3, () => const NvAccueilScreen(), apres: () => deroulerInventaires(tester));
      _entier(tester, find.byKey(const ValueKey('nv-ligne-inv-INV1')), 'ligne de l\'inventaire');
      _entier(tester, find.byKey(const ValueKey('nv-collecte-compte')), 'collecte');
      _visible(tester, find.byKey(const ValueKey('nv-ouvrir-INV1')), 'Poursuivre', _debout);
      await demonter(tester);
    });

    testWidgets('752×360 : récapitulatif, filtres « Déjà comptés (2) » / « Pas comptés (3) »', (tester) async {
      await _monter(tester, _couches.first, 1.3,
          () => const NvRecapScreen(inventoryId: 'INV1', rayonId: 'S1A0T2', rayonName: 'S1A0T2 – CANNES', retourSaisie: true));
      for (final cle in ['nv-recap-tous', 'nv-recap-comptes', 'nv-recap-pas-comptes']) {
        _entier(tester, find.byKey(ValueKey(cle)), cle);
      }
      _entier(tester, find.byType(KpiTile), 'totaux');
      await demonter(tester);
    });

    testWidgets('360×752 : analyse, titre de section', (tester) async {
      await _monter(tester, _debout, 1.3, () => NvAnalyseScreen(inventaireInitial: inventaireEssai));
      _entier(tester, find.byType(SectionTitre), 'titres de section');
      await demonter(tester);
    });

    testWidgets('360×752 : réglages du scan, libellé de la quantité proposée', (tester) async {
      await _monter(tester, _debout, 1.3, () => const NvReglagesScanScreen());
      _entier(tester, find.text('Quantité proposée après un scan (vide = aucune)'), 'libellé');
      await demonter(tester);
    });

    testWidgets('360×752 : « Scanner pour… », inventaire choisi avec son avancement', (tester) async {
      await _monter(tester, _debout, 1.3,
          () => Scaffold(body: Align(alignment: Alignment.bottomCenter, child: Material(child: FeuilleScanner(inventaires: [inventaireEssai, inventaireEssai2], courantId: 'INV1')))));
      _entier(tester, find.byKey(const ValueKey('nv-scanner-inventaire')), 'inventaire');
      await demonter(tester);
    });
  });
}
