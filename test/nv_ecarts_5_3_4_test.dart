// 5.3.4 — Retour du pharmacien (téléphone) : « parfois, quand on touche pour saisir la valeur d'un écart, rien ne se
// passe ; il faut sortir de l'inventaire et rouvrir les écarts ».
//
// Cause : l'indicateur « envoi en cours » de la correction des écarts était UN SEUL pour tout l'écran. Un envoi lent
// (vérification de l'inventaire puis envoi de la quantité, jusqu'à 20 s chacun sur un Wi-Fi faible) laissait la feuille
// verrouillée (« Fermer » grisé) ; la touche Retour d'Android la fermait quand même, l'envoi continuait, et TOUTE
// correction rouverte restait verrouillée (sablier sur « Corriger », chiffres ignorés) jusqu'à la fin de cet envoi ;
// puis la feuille sautait au produit suivant de l'ancienne ligne, ou se fermait en fin de liste.
// Reproduit ici : envoi lent (faux serveur), Retour, autre écart (ou le même) → les chiffres s'affichent, « Corriger »
// envoie ; l'ancien envoi aboutit sans toucher à la correction affichée ; refus réseau après Retour ; fin de liste ;
// plusieurs écarts à la suite ; rotation de l'écran ; tablette : la ligne choisie suit son produit quand la liste change.
// Produits fictifs.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prestinv/models/inventory.dart';
import 'package:prestinv/ui/ecrans/ecarts_screen.dart';

import 'helpers/banc_essai.dart';
import 'helpers/douchette_essai.dart';
import 'helpers/nouvelle_interface.dart';

final _inv = Inventory(id: 'INV1', libelle: 'Inventaire annuel 2026');

/// Ordre (par valeur) : INSULINE (7), AUGMENTIN (6), VOLTARENE (8), DAFALGAN (9), SMECTA (11), AMOXICILLINE (2),
/// EFFERALGAN (3).
Future<Banc> _ouvrir(WidgetTester tester, {Size taille = telephone360}) async {
  tailleEcran(tester, taille, densite: taille == tablette ? 1.5 : 2);
  final b = await preparerBanc(serveur: serveurRealiste());
  await tester.pumpWidget(monterNv(
      b,
      Builder(
          builder: (context) => Scaffold(
                body: Center(
                  child: TextButton(
                    onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => NvEcartsScreen(inventaire: _inv))),
                    child: const Text('ouvrir'),
                  ),
                ),
              ))));
  await tester.tap(find.text('ouvrir'));
  await tester.pumpAndSettle();
  return b;
}

String _produit(WidgetTester tester) => tester.widget<Text>(find.byKey(const ValueKey('nv-ecart-produit')).last).data!;
String _quantite(WidgetTester tester) => tester.widget<Text>(find.byKey(const ValueKey('nv-quantite')).last).data!;
bool _sablier(WidgetTester tester) =>
    find.descendant(of: find.byKey(const ValueKey('touche-OK')).last, matching: find.byType(CircularProgressIndicator)).evaluate().isNotEmpty;

/// Avance le temps sans attendre la fin des animations (le sablier tourne sans fin pendant un envoi).
Future<void> _avancer(WidgetTester tester, [int ms = 1000]) async {
  for (var t = 0; t < ms; t += 100) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _toucheVisible(WidgetTester tester, String k) async {
  final f = find.byKey(ValueKey('touche-$k')).last;
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f);
  await tester.pump();
}

/// Corrige [chiffres] sur la feuille ouverte, envoi LENT (8 s), puis Retour d'Android pendant l'envoi.
Future<void> _corrigerPuisRetour(WidgetTester tester, Banc b, String chiffres) async {
  b.serveur.delais['details'] = const Duration(seconds: 8);
  for (final c in chiffres.split('')) {
    await _toucheVisible(tester, c);
  }
  await _toucheVisible(tester, 'OK');
  await _avancer(tester, 300);
  expect(_sablier(tester), isTrue, reason: 'envoi en cours : « Corriger » verrouillé sur CETTE correction');
  expect(await tester.binding.handlePopRoute(), isTrue, reason: 'Retour d\'Android : la feuille se ferme');
  await _avancer(tester, 600);
}

void main() {
  setUpAll(chargerPolicesReelles);
  setUp(() {
    reinitialiserDouchette();
    installerFauxRetour();
  });

  testWidgets('envoi lent, Retour, AUTRE écart : les chiffres s\'affichent et « Corriger » envoie ; l\'ancien envoi ne fait rien sauter',
      (tester) async {
    final b = await _ouvrir(tester);
    await tester.tap(find.text('AUGMENTIN 1 G SACHETS'));
    await tester.pumpAndSettle();
    await _corrigerPuisRetour(tester, b, '20');

    await tester.tap(find.text('INSULINE LANTUS SOLOSTAR'));
    await _avancer(tester);
    expect(_produit(tester), 'INSULINE LANTUS SOLOSTAR');
    expect(_sablier(tester), isFalse, reason: 'la nouvelle correction n\'est pas verrouillée par l\'envoi précédent');
    await _toucheVisible(tester, '5');
    expect(_quantite(tester), '5', reason: 'le chiffre touché s\'affiche (5.3.3 : rien ne se passait)');

    // L'envoi précédent aboutit : sa ligne est vérifiée, la correction affichée ne bouge pas.
    await _avancer(tester, 20000);
    expect(b.serveur.produit(6).saisi, 20);
    expect(_produit(tester), 'INSULINE LANTUS SOLOSTAR', reason: 'pas de saut au produit suivant de l\'ancienne ligne');
    expect(_quantite(tester), '5', reason: 'saisie en cours gardée');

    b.serveur.delais.clear();
    await _toucheVisible(tester, 'OK');
    await tester.pumpAndSettle();
    expect(b.serveur.produit(7).saisi, 5);
    expect(_produit(tester), 'AUGMENTIN 1 G SACHETS', reason: 'passage au suivant de la ligne corrigée');
    await tester.tap(find.byKey(const ValueKey('nv-fermer-correction')));
    await tester.pumpAndSettle();
    expect(find.text('5 / 7'), findsOneWidget, reason: 'deux lignes vérifiées');
    await demonter(tester);
  });

  testWidgets('envoi lent, Retour, MÊME écart rouvert : modifiable tout de suite', (tester) async {
    final b = await _ouvrir(tester);
    await tester.tap(find.text('AUGMENTIN 1 G SACHETS'));
    await tester.pumpAndSettle();
    await _corrigerPuisRetour(tester, b, '20');
    await tester.tap(find.text('AUGMENTIN 1 G SACHETS'));
    await _avancer(tester);
    expect(_sablier(tester), isFalse);
    await _toucheVisible(tester, '2');
    await _toucheVisible(tester, '1');
    expect(_quantite(tester), '21');
    b.serveur.delais.clear();
    await _toucheVisible(tester, 'OK');
    await _avancer(tester, 20000);
    await tester.pumpAndSettle();
    expect(b.serveur.produit(6).saisi, 21, reason: 'la dernière valeur gagne (file des saisies)');
    expect(b.queue.ligne('INV1', 6)!.envoyee, isTrue);
    await demonter(tester);
  });

  testWidgets('refus réseau APRÈS Retour : message, saisie gardée, la correction affichée reste intacte', (tester) async {
    final b = await _ouvrir(tester);
    await tester.tap(find.text('AUGMENTIN 1 G SACHETS'));
    await tester.pumpAndSettle();
    await _corrigerPuisRetour(tester, b, '20');
    b.serveur.routesInjoignables.add('details');
    await tester.tap(find.text('INSULINE LANTUS SOLOSTAR'));
    await _avancer(tester);
    await _toucheVisible(tester, '3');
    var message = false;
    for (var t = 0; t < 200 && !message; t++) {
      await tester.pump(const Duration(milliseconds: 100));
      message = find.textContaining('AUGMENTIN 1 G SACHETS : Non enregistrée sur le serveur').evaluate().isNotEmpty;
    }
    expect(message, isTrue, reason: 'motif rappelé avec le nom du produit');
    await _avancer(tester, 6000);
    expect(b.queue.ligne('INV1', 6)!.enAttente, isTrue, reason: 'gardée sur l\'appareil');
    expect(_produit(tester), 'INSULINE LANTUS SOLOSTAR');
    expect(_quantite(tester), '3');
    expect(find.descendant(of: find.byType(BottomSheet), matching: find.textContaining('Non enregistrée')), findsNothing,
        reason: 'pas d\'erreur affichée sur une autre correction');
    await demonter(tester);
  });

  testWidgets('dernière ligne envoyée lentement, Retour, autre écart : la fin de l\'envoi ne ferme pas la nouvelle feuille', (tester) async {
    final b = await _ouvrir(tester);
    await toucher(tester, find.text('EFFERALGAN 500 CPR EFF'));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const ValueKey('nv-ecart-details'))).data, endsWith('7 / 7'), reason: 'dernière ligne');
    await _corrigerPuisRetour(tester, b, '40');
    await tester.tap(find.text('AMOXICILLINE 500 GÉL B/12'));
    await _avancer(tester, 20000);
    expect(b.serveur.produit(3).saisi, 40);
    expect(find.byType(BottomSheet), findsOneWidget, reason: 'feuille de l\'AMOXICILLINE toujours ouverte');
    expect(_produit(tester), 'AMOXICILLINE 500 GÉL B/12');
    await _toucheVisible(tester, '9');
    expect(_quantite(tester), '9');
    await demonter(tester);
  });

  testWidgets('plusieurs écarts à la suite (envoi normal) : chaque correction passe à la suivante, pavé toujours actif', (tester) async {
    final b = await _ouvrir(tester);
    await tester.tap(find.text('INSULINE LANTUS SOLOSTAR'));
    await tester.pumpAndSettle();
    for (final (id, q) in [(7, 9), (6, 22), (8, 3), (9, 30)]) {
      expect(_sablier(tester), isFalse);
      await taperNv(tester, '$q');
      await tester.pumpAndSettle();
      expect(b.serveur.produit(id).saisi, q);
    }
    expect(_produit(tester), 'SMECTA SACHETS B/30');
    await tester.tap(find.byKey(const ValueKey('nv-fermer-correction')));
    await tester.pumpAndSettle();
    expect(find.text('3 / 7'), findsOneWidget);
    await demonter(tester);
  });

  testWidgets('rotation pendant la correction (portrait → paysage → portrait) : pavé entier, saisie et envoi', (tester) async {
    final b = await _ouvrir(tester, taille: const Size(360, 752));
    await tester.tap(find.text('AUGMENTIN 1 G SACHETS'));
    await tester.pumpAndSettle();
    await _toucheVisible(tester, '1');
    tailleEcran(tester, const Size(752, 360));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('nv-saisie-paysage')), findsOneWidget, reason: 'mise en page couchée');
    final ecran = tester.getRect(find.byType(NvEcartsScreen));
    for (final k in ['1', '9', 'DEL', '0', 'OK']) {
      final r = tester.getRect(find.byKey(ValueKey('touche-$k')).last);
      expect(ecran.contains(r.topLeft) && ecran.contains(r.bottomRight - const Offset(0.01, 0.01)), isTrue, reason: 'touche $k entière à l\'écran');
    }
    await tester.tap(find.byKey(const ValueKey('touche-9')).last);
    await tester.pump();
    expect(_quantite(tester), '19');
    tailleEcran(tester, const Size(360, 752));
    await tester.pumpAndSettle();
    expect(_quantite(tester), '19', reason: 'saisie gardée après la rotation');
    await taperNv(tester, '');
    await tester.pumpAndSettle();
    expect(b.serveur.produit(6).saisi, 19);
    expect(tester.takeException(), isNull);
    await demonter(tester);
  });

  testWidgets('tablette : la ligne choisie suit son produit quand la recherche réduit la liste', (tester) async {
    final b = await _ouvrir(tester, taille: tablette);
    await tester.tap(find.byKey(const ValueKey('nv-ligne-ecart-6')));
    await tester.pumpAndSettle();
    expect(_produit(tester), 'AUGMENTIN 1 G SACHETS');
    await tester.tap(find.byKey(const ValueKey('champ-scan')));
    await tester.pump();
    await tester.enterText(find.byKey(const ValueKey('champ-scan')), 'augm');
    await tester.pump(); // avant la recherche au serveur (500 ms)
    expect(_produit(tester), 'AUGMENTIN 1 G SACHETS', reason: 'liste réduite à une ligne : toujours l\'AUGMENTIN (avant : ligne périmée)');
    await tester.tap(find.byKey(const ValueKey('touche-7')).last);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('touche-OK')).last);
    await tester.pumpAndSettle();
    expect(b.serveur.produit(6).saisi, 7);
    expect(tester.takeException(), isNull);
    await demonter(tester);
  });
}
