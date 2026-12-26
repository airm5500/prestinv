// SAISIE GUIDÉE — 5.3.3 (demandes du pharmacien), produits et prix fictifs :
// 2. Toucher la zone de recherche (« Clavier : recherche… ») ouvre le clavier SYSTÈME. Cause du bug : le type de
//    clavier (« aucun » → « texte ») n'était transmis que par `TextInput.updateConfig`, que le moteur Android ne traite
//    pas ; le pavé disparaissait, le clavier ne venait pas (grande zone vide). Désormais `TextInput.setClient` porte le
//    type « texte », suivi de `TextInput.show`. Retour au pavé : type « aucun » de nouveau, pavé affiché, douchette
//    inchangée.
// 3. Bouton « Aller à » (icône et fonction de « Aller au produit… » du menu ⋮) entre Précédent et Suivant ; le bouton
//    rond du récapitulatif reste ; la rangée tient à 360 dp avec le texte × 1,3.
// 4. « Suivant » grisé tant que « Quantité comptée » est vide, sauf produit déjà compté ; même règle pour OK et
//    pour la touche Entrée (douchette / clavier physique).
// 5. En-tête : code et nom de l'emplacement en 16 dp (20 avant), deux lignes au plus, « … » ; progression et nuage
//    gardés.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prestinv/interface_version.dart';
import 'package:prestinv/ui/ecrans/saisie_guidee_screen.dart';
import 'package:prestinv/ui/presentation_style.dart';
import 'package:prestinv/ui/taille_ecran.dart';

import 'ergonomie/catalogue_ecrans.dart';
import 'helpers/banc_essai.dart';
import 'helpers/douchette_essai.dart';
import 'helpers/faux_prestige_http.dart';
import 'helpers/nouvelle_interface.dart';
import 'support/ergonomie.dart';

/// Saisie guidée montée comme main() (RacineTailleEcran, taille « Automatique »).
Future<Banc> _guidee(WidgetTester tester, {String rayon = 'S2B2', Size dp = telephone360, double echelle = 1, FauxPrestige? serveur}) async {
  addTearDown(() => reinitialiserVue(tester));
  tester.view.physicalSize = dp * 2;
  tester.view.devicePixelRatio = 2;
  tester.platformDispatcher.textScaleFactorTestValue = echelle;
  TailleEcranReglage.enregistree = TailleEcran.automatique;
  TailleEcranReglage.appliquerMaintenant();
  addTearDown(TailleEcranReglage.reinitialiser);
  final b = await preparerBanc(serveur: serveur ?? serveurRealiste());
  b.auth.connecterPourTest(login: 'Essai');
  InterfaceVersion.useNew.value = true;
  await tester.pumpWidget(RacineTailleEcran(child: monterNv(b, NvSaisieGuideeScreen(inventaire: inventaireEssai, rayonId: rayon))));
  await tester.pumpAndSettle();
  return b;
}

String _produit(WidgetTester tester) => tester.widget<Text>(find.byKey(const ValueKey('nv-produit-courant'))).data!;

bool _suivantActif(WidgetTester tester) => tester.widget<OutlinedButton>(find.byKey(const ValueKey('nv-suivant'))).onPressed != null;

/// Types de clavier transmis par `TextInput.setClient` (ce que le moteur Android applique vraiment), dans l'ordre.
List<String> _typesTransmis(WidgetTester tester) => [
      for (final c in tester.testTextInput.log)
        if (c.method == 'TextInput.setClient') (((c.arguments as List)[1] as Map)['inputType'] as Map)['name'] as String,
    ];

/// Vrai si un `TextInput.show` suit le dernier `TextInput.setClient` (clavier demandé avec le type transmis).
bool _showApresDernierSetClient(WidgetTester tester) {
  final m = tester.testTextInput.log.map((c) => c.method).toList();
  final i = m.lastIndexOf('TextInput.setClient');
  return i != -1 && m.sublist(i + 1).contains('TextInput.show');
}

bool _paveVisible() => find.byKey(const ValueKey('touche-5')).evaluate().isNotEmpty;

void main() {
  setUpAll(chargerPolicesReelles);
  setUp(() {
    reinitialiserDouchette();
    installerFauxRetour();
  });
  tearDown(() => InterfaceVersion.useNew.value = false);

  group('2. Zone de recherche : clavier système', () {
    testWidgets('toucher la zone de recherche → clavier système de type texte demandé (setClient + show), pavé masqué', (tester) async {
      await _guidee(tester);
      expect(_paveVisible(), isTrue);
      expect(_typesTransmis(tester).last, 'TextInputType.none', reason: 'douchette : aucun clavier au départ');
      tester.testTextInput.log.clear();
      await tester.tap(find.byKey(const ValueKey('champ-scan')));
      await tester.pumpAndSettle();
      expect(_paveVisible(), isFalse, reason: 'pavé masqué pendant la recherche');
      expect(_typesTransmis(tester), contains('TextInputType.text'), reason: 'type « texte » transmis par setClient (updateConfig ignoré par Android)');
      expect(_typesTransmis(tester).last, 'TextInputType.text');
      expect(_showApresDernierSetClient(tester), isTrue, reason: 'clavier affiché après la nouvelle connexion');
      expect(champScanAFocus(tester), isTrue);
      // Recherche par nom au clavier : les résultats s'affichent.
      tester.testTextInput.enterText('spasf');
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      expect(find.textContaining('SPASFON'), findsWidgets);
      await demonter(tester);
    });

    testWidgets('icône clavier : même clavier système ; icône « masquer » : retour au pavé, type « aucun », douchette inchangée', (tester) async {
      final b = await _guidee(tester, rayon: 'S1A0T2');
      tester.testTextInput.log.clear();
      await tester.tap(find.byTooltip('Clavier (chercher par nom)'));
      await tester.pumpAndSettle();
      expect(_paveVisible(), isFalse);
      expect(_typesTransmis(tester).last, 'TextInputType.text');
      expect(_showApresDernierSetClient(tester), isTrue);
      // Retour au pavé numérique.
      tester.testTextInput.log.clear();
      await tester.tap(find.byTooltip('Masquer le clavier (scan)'));
      await tester.pumpAndSettle();
      expect(_paveVisible(), isTrue, reason: 'pavé de retour');
      expect(_typesTransmis(tester), isNotEmpty, reason: 'nouvelle connexion transmise');
      expect(_typesTransmis(tester).last, 'TextInputType.none', reason: 'plus de clavier système en mode douchette');
      expect(champScanAFocus(tester), isTrue, reason: 'focus de la douchette gardé');
      // Douchette (sans clavier) : chiffres + Entrée → quantité enregistrée.
      await douchette(tester, '12');
      await tester.pumpAndSettle();
      expect(b.disque.saisies.single.quantite, 12);
      await demonter(tester);
    });
  });

  group('3. Bouton « Aller à »', () {
    for (final echelle in echellesTexte) {
      testWidgets('360×800, texte ×$echelle : « Aller à » entre Précédent et Suivant, rangée entière, récapitulatif gardé', (tester) async {
        final erreurs = await releverErreursRendu(tester, () => _guidee(tester, echelle: echelle));
        expect(erreurs, isEmpty, reason: 'débordement');
        final aller = find.byKey(const ValueKey('nv-aller-a'));
        expect(aller, findsOneWidget);
        expect(find.descendant(of: aller, matching: find.text('Aller à')), findsOneWidget);
        expect(find.descendant(of: aller, matching: find.byIcon(Icons.find_in_page_outlined)), findsOneWidget, reason: 'icône du menu « Aller au produit… »');
        final prec = tester.getRect(find.byKey(const ValueKey('nv-precedent')));
        final recap = tester.getRect(find.byKey(const ValueKey('nv-recap')));
        final ra = tester.getRect(aller);
        final suiv = tester.getRect(find.byKey(const ValueKey('nv-suivant')));
        expect(prec.right <= recap.left && recap.right <= ra.left && ra.right <= suiv.left, isTrue, reason: 'Précédent · récapitulatif · Aller à · Suivant');
        final zone = tester.getRect(find.byKey(const ValueKey('nv-zone-quantite')));
        for (final r in [prec, recap, ra, suiv]) {
          expect(r.left >= zone.left - 0.01 && r.right <= zone.right + 0.01, isTrue, reason: 'rangée dans l\'écran : $r');
          expect(r.height, greaterThanOrEqualTo(48 - 0.01));
        }
        final p = tester.renderObject<RenderParagraph>(find.descendant(of: find.descendant(of: aller, matching: find.text('Aller à')), matching: find.byType(RichText)));
        expect(p.didExceedMaxLines, isFalse);
        expect(p.size.width, greaterThanOrEqualTo(p.getMaxIntrinsicWidth(double.infinity) - 0.5), reason: '« Aller à » entier');
        // Libellés des voisins : réduits au plus de 35 % (lisibles).
        for (final k in ['nv-precedent', 'nv-suivant']) {
          final t = find.descendant(of: find.byKey(ValueKey(k)), matching: find.byType(FittedBox));
          final fb = tester.getRect(t);
          final texte = tester.renderObject<RenderParagraph>(find.descendant(of: t, matching: find.byType(RichText)));
          final echelleTexte = fb.width / texte.size.width;
          // ignore: avoid_print
          print('RANGÉE ×$echelle $k : libellé à ${(echelleTexte * 100).toStringAsFixed(0)} %');
          expect(echelleTexte, greaterThanOrEqualTo(0.65), reason: '$k trop réduit');
        }
        // ignore: avoid_print
        print('RANGÉE ×$echelle : Précédent ${prec.width.toStringAsFixed(1)}, récap ${recap.width.toStringAsFixed(1)}, Aller à ${ra.width.toStringAsFixed(1)}, Suivant ${suiv.width.toStringAsFixed(1)} dp');
        await demonter(tester);
      });
    }

    testWidgets('« Aller à » ouvre « Aller au produit » (comme le menu ⋮) et saute au produit ; le récapitulatif reste accessible', (tester) async {
      await _guidee(tester);
      expect(find.byTooltip('Récapitulatif du rayon'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('nv-aller-a')));
      await tester.pumpAndSettle();
      expect(find.text('Aller au produit'), findsOneWidget);
      await tester.enterText(find.byType(TextField).last, 'spasfon');
      await tester.tap(find.text('Aller'));
      await tester.pumpAndSettle();
      expect(_produit(tester), 'SPASFON LYOC 80 MG');
      expect(champScanAFocus(tester), isTrue);
      await demonter(tester);
    });
  });

  group('4. Suivant grisé tant que rien n\'est saisi (sauf produit déjà compté)', () {
    testWidgets('produit non compté, rien de saisi : Suivant désactivé ; OK et Entrée refusés, produit inchangé', (tester) async {
      final b = await _guidee(tester, rayon: 'S1A0T2');
      final avant = _produit(tester);
      expect(tester.widget<Text>(find.byKey(const ValueKey('nv-quantite'))).data, '—');
      expect(_suivantActif(tester), isFalse);
      await tester.tap(find.byKey(const ValueKey('nv-suivant')), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(_produit(tester), avant);
      await taperNv(tester, ''); // OK
      await tester.pumpAndSettle();
      expect(_produit(tester), avant);
      expect(find.text('Veuillez saisir une quantité.'), findsOneWidget);
      await touche(tester, LogicalKeyboardKey.enter); // Entrée (douchette / clavier physique)
      await tester.pumpAndSettle();
      expect(_produit(tester), avant);
      expect(b.disque.saisies, isEmpty);
      await demonter(tester);
    });

    testWidgets('valeur saisie : Suivant actif (passe sans enregistrer) ; effacée : de nouveau grisé', (tester) async {
      final b = await _guidee(tester, rayon: 'S1A0T2');
      final avant = _produit(tester);
      await taperNv(tester, '5', ok: false);
      await tester.pump();
      expect(_suivantActif(tester), isTrue);
      await tester.tap(find.byKey(const ValueKey('touche-DEL')));
      await tester.pump();
      expect(_suivantActif(tester), isFalse);
      await taperNv(tester, '5', ok: false);
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('nv-suivant')));
      await tester.pumpAndSettle();
      expect(_produit(tester), isNot(avant));
      expect(b.disque.saisies, isEmpty, reason: 'Suivant n\'enregistre pas (inchangé)');
      await demonter(tester);
    });

    testWidgets('produit déjà compté : Suivant actif sans saisie ; OK et Entrée sans saisie passent au suivant sans rien envoyer', (tester) async {
      final b = await _guidee(tester);
      // S2B2 par ordre alphabétique : AMOXICILLINE, AUGMENTIN, DAFALGAN (déjà comptés), SPASFON (jamais compté).
      expect(_produit(tester), 'AMOXICILLINE 500 GÉL B/12');
      expect(tester.widget<Chiffre>(find.descendant(of: find.byKey(const ValueKey('nv-deja-compte')), matching: find.byType(Chiffre), matchRoot: true)).value,
          isNot('—'));
      expect(_suivantActif(tester), isTrue);
      await tester.tap(find.byKey(const ValueKey('nv-suivant')));
      await tester.pumpAndSettle();
      expect(_produit(tester), 'AUGMENTIN 1 G SACHETS');
      await taperNv(tester, ''); // OK sans saisie
      await tester.pumpAndSettle();
      expect(_produit(tester), 'DAFALGAN CODEINE CPR');
      expect(find.text('Veuillez saisir une quantité.'), findsNothing);
      await touche(tester, LogicalKeyboardKey.enter); // Entrée sans saisie
      await tester.pumpAndSettle();
      expect(_produit(tester), 'SPASFON LYOC 80 MG');
      expect(b.disque.saisies, isEmpty, reason: 'rien n\'est enregistré ni envoyé');
      // Dernier produit, jamais compté : Suivant grisé (et pas de produit suivant).
      expect(_suivantActif(tester), isFalse);
      // Précédent inchangé : actif sans saisie.
      expect(tester.widget<OutlinedButton>(find.byKey(const ValueKey('nv-precedent'))).onPressed, isNotNull);
      await demonter(tester);
    });
  });

  group('5. En-tête : code et nom de l\'emplacement plus petits', () {
    for (final echelle in echellesTexte) {
      testWidgets('360×800, texte ×$echelle : titre 16 dp, deux lignes au plus, « … » ; progression et nuage gardés', (tester) async {
        final s = serveurRealiste();
        s.rayons['10002'] = 'AERO-BUCCAL NEW GAMME FICTIVE ESSAI PRODUITS DE DÉMONSTRATION TRÈS LONG';
        s.produits.add(FauxProduitPrix(30, '3400930000030', 'PRODUIT FICTIF AERO', '10002', 5, prixAchat: 1790));
        s.produits.add(FauxProduitPrix(31, '3400930000031', 'PRODUIT FICTIF BUCCAL', '10002', 5, prixAchat: 900));
        final erreurs = await releverErreursRendu(tester, () => _guidee(tester, rayon: '10002', echelle: echelle, serveur: s));
        expect(erreurs, isEmpty);
        final titre = find.byKey(const ValueKey('nv-titre-entete'));
        final t = tester.widget<Text>(titre);
        expect(t.style!.fontSize, 16, reason: '16 dp (20 avant)');
        expect(t.maxLines, 2);
        expect(t.overflow, TextOverflow.ellipsis);
        final rp = tester.renderObject<RenderParagraph>(find.descendant(of: titre, matching: find.byType(RichText)));
        expect((rp.size.height / rp.preferredLineHeight).round(), lessThanOrEqualTo(2));
        expect(t.data, startsWith('10002 – AERO-BUCCAL'));
        expect(find.byKey(const ValueKey('nv-progression-texte')), findsOneWidget);
        expect(find.text('1 / 2'), findsOneWidget);
        expect(find.byIcon(Icons.cloud_done).evaluate().length + find.byIcon(Icons.cloud_upload).evaluate().length, 1, reason: 'nuage');
        final entete = tester.getRect(find.byType(NavyHeader));
        // ignore: avoid_print
        print('EN-TÊTE ×$echelle : hauteur ${entete.height.toStringAsFixed(1)} dp, titre ${rp.size.height.toStringAsFixed(1)} dp');
        await demonter(tester);
      });
    }
  });
}
