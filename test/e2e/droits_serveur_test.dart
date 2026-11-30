// DE BOUT EN BOUT — 5.1.0 (demande 75, partie B ; réponse du serveur du 30/11) : application entière, deux
// interfaces, faux serveur Prestige, données fictives.
//  - serveur à jour : « Afficher le stock théorique », « Cumul de quantité », « Masquer la quantité déjà
//    comptée » suivent le serveur, en LECTURE SEULE avec « Défini sur le serveur. Un changement de droits
//    demande une reconnexion. » ; « Autoriser la création d'inventaire aux autres comptes » disparaît ;
//  - saisie sans stock théorique (champ absent) : rien d'affiché, jamais « 0 » ;
//  - quantité déjà comptée absente : « ••• » / « *** », jamais « 0 » ; cumul → « Remplacer » SEUL, avec
//    l'explication ; la quantité saisie remplace (PUT inchangé) ;
//  - création selon `creerInventaire` seul ;
//  - ancien serveur : réglages de l'appareil, modifiables, comme avant.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prestinv/config/app_config.dart';
import 'package:prestinv/models/product.dart';
import 'package:prestinv/screens/config_screen.dart';
import 'package:prestinv/ui/ecrans/config_screen.dart';

import '../helpers/banc_essai.dart';
import '../helpers/nouvelle_interface.dart';
import '../support/application_essai.dart';
import '../support/faux_serveur_prestige.dart';

/// Serveur du 30/11 : droits du compte (et `creerInventaire`).
FauxServeurPrestige _serveur({bool stock = false, bool dejaCompte = false, bool cumul = true, bool creer = true, String typeAccueil = 'dashboard'}) {
  final s = FauxServeurPrestige()
    ..serveurRecent = true
    ..droitCreation = creer
    ..typeAccueil = typeAccueil;
  s.catalogue.droitsServeur(stock: stock, dejaCompte: dejaCompte, cumul: cumul);
  return s;
}

/// Aucun texte de l'écran n'affiche une quantité absente comme « 0 » ou « null ».
void _aucunZeroNiNull(WidgetTester tester, {required String contexte}) {
  final textes = tester.widgetList<Text>(find.byType(Text)).map((t) => t.data ?? t.textSpan?.toPlainText() ?? '').toList();
  for (final t in textes) {
    expect(t, isNot(contains('null')), reason: '$contexte : « $t »');
    expect(RegExp(r'(Stock Théo|Stock théo|Théo|théo\.|Compté|Déjà compté)\s*:?\s*0\b').hasMatch(t), isFalse, reason: '$contexte : « $t »');
  }
}

Future<void> _ouvrirSaisieGuideeNv(WidgetTester tester) async {
  await choisirInventaire(tester, 'INV1');
  await toucher(tester, find.byKey(const ValueKey('nv-saisie-guidee')));
  await tester.pumpAndSettle();
  await toucher(tester, find.text('S2B2 – ANTIBIOTIQUES'));
  await tester.pumpAndSettle();
}

Future<void> _ouvrirSaisieGuideeAncienne(WidgetTester tester) async {
  await tester.tap(find.text('SAISIE GUIDEE\n(Mode Guidé)'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Inventaire annuel 2026'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Sélectionner un emplacement'));
  await tester.pumpAndSettle();
  await tester.tap(find.textContaining('ANTIBIOTIQUES').last);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(chargerPolicesReelles);

  group('Nouvelle interface', () {
    testWidgets('Réglages : trois réglages « Défini sur le serveur » en lecture seule ; « autres comptes » retiré', (tester) async {
      tailleEcran(tester, sunmiV2s);
      final app = await lancerApplication(tester, serveur: _serveur(stock: false, dejaCompte: false, cumul: true));
      await seConnecter(tester);
      expect(app.config.reglagesServeur, isTrue);
      await toucher(tester, find.text('Réglages'));
      await tester.pumpAndSettle();
      expect(find.byType(NvConfigScreen), findsOneWidget);
      for (final (cle, titre, valeur) in [
        ('nv-serveur-stock', 'Afficher le stock théorique', false),
        ('nv-serveur-cumul', 'Cumul de quantité', true),
        ('nv-masquer-deja-compte', 'Masquer la quantité déjà comptée', true),
      ]) {
        final f = find.byKey(ValueKey(cle));
        await tester.scrollUntilVisible(f, 200, scrollable: find.byType(Scrollable).first);
        final s = tester.widget<SwitchListTile>(f);
        expect(s.onChanged, isNull, reason: '$titre : lecture seule');
        expect(s.value, valeur, reason: titre);
        expect(find.descendant(of: f, matching: find.text(titre)), findsOneWidget);
        expect(find.descendant(of: f, matching: find.text('Défini sur le serveur. Un changement de droits demande une reconnexion.')), findsOneWidget);
        await tester.tap(f);
        await tester.pumpAndSettle();
        expect(find.text('Code administrateur'), findsNothing, reason: 'rien ne se passe');
      }
      expect(find.byKey(const ValueKey('nv-creation-autres')), findsNothing);
      expect(find.text('Autoriser la création d\'inventaire aux autres comptes'), findsNothing);
      // Enregistrer ne copie pas les valeurs du serveur sur l'appareil.
      expect(tester.takeException(), isNull);
      await fermerApplication(tester);
    });

    testWidgets('saisie guidée sans stock théorique ni quantité déjà comptée ; cumul → « Remplacer » seul ; la saisie remplace', (tester) async {
      tailleEcran(tester, sunmiV2s);
      final app = await lancerApplication(tester, serveur: _serveur(stock: false, dejaCompte: false, cumul: true), mode: SendMode.direct);
      await seConnecter(tester);
      await _ouvrirSaisieGuideeNv(tester);
      expect(find.text('Stock théorique'), findsNothing, reason: 'non communiqué : case retirée');
      _aucunZeroNiNull(tester, contexte: 'saisie guidée');
      final nom = tester.widget<Text>(find.byKey(const ValueKey('nv-produit-courant'))).data!;
      final ligne = app.serveur.catalogue.produits.firstWhere((p) => p.nom == nom);
      expect(ligne.dtUpdated, isNotNull, reason: 'premier produit du rayon déjà compté (données fictives)');
      expect(find.descendant(of: find.byKey(const ValueKey('nv-deja-compte')), matching: find.text('•••')), findsOneWidget);
      await taperNv(tester, '5');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('nv-choix-remplacer-seul')), findsOneWidget);
      expect(find.text('Ce produit a déjà été compté. $texteRemplacerSeul'), findsOneWidget);
      expect(find.byKey(const ValueKey('nv-ajouter')), findsNothing, reason: 'ajouter à une quantité inconnue est impossible');
      expect(find.byKey(const ValueKey('nv-choix-deja-compte')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('nv-remplacer')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(app.serveur.catalogue.puts.last, (ligne.id, 5), reason: 'quantité saisie, remplace (PUT inchangé)');
      expect(ligne.saisi, 5);
      expect(tester.takeException(), isNull);
      await fermerApplication(tester);
    });

    testWidgets('« Annuler » dans « Remplacer » seul : rien n\'est enregistré', (tester) async {
      tailleEcran(tester, sunmiV2s);
      final app = await lancerApplication(tester, serveur: _serveur(stock: true, dejaCompte: false, cumul: true), mode: SendMode.direct);
      await seConnecter(tester);
      await _ouvrirSaisieGuideeNv(tester);
      expect(find.text('Stock théorique'), findsOneWidget, reason: 'voirStockTheorique vrai');
      await taperNv(tester, '5');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Annuler').last);
      await tester.pumpAndSettle();
      expect(app.saisies.enAttente(), 0);
      expect(app.serveur.catalogue.puts, isEmpty);
      await fermerApplication(tester);
    });

    testWidgets('quantité déjà comptée communiquée (voirDejaCompte vrai) : Remplacer / Ajouter comme avant', (tester) async {
      tailleEcran(tester, sunmiV2s);
      final app = await lancerApplication(tester, serveur: _serveur(stock: false, dejaCompte: true, cumul: true), mode: SendMode.direct);
      await seConnecter(tester);
      await _ouvrirSaisieGuideeNv(tester);
      await taperNv(tester, '5');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('nv-choix-deja-compte')), findsOneWidget);
      expect(find.byKey(const ValueKey('nv-ajouter')), findsOneWidget);
      expect(find.byKey(const ValueKey('nv-choix-remplacer-seul')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('nv-ajouter')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(app.serveur.catalogue.puts.last.$2, 6 + 5, reason: 'AMOXICILLINE déjà comptée 6 : addition inchangée');
      await fermerApplication(tester);
    });

    testWidgets('création selon creerInventaire seul (profil et réglage de l\'appareil sans effet)', (tester) async {
      tailleEcran(tester, telephone360);
      for (final (creer, profil) in [(false, 'dashboard'), (true, 'mainmenumanager')]) {
        await lancerApplication(tester, serveur: _serveur(creer: creer, typeAccueil: profil), prefs: const {'creationInventaireAutresComptes': true});
        await seConnecter(tester);
        expect(find.byKey(const ValueKey('nouvel-inventaire')), creer ? findsOneWidget : findsNothing, reason: 'creerInventaire=$creer, $profil');
        await fermerApplication(tester);
      }
    });

    testWidgets('ancien serveur : réglages de l\'appareil, modifiables, « autres comptes » présent', (tester) async {
      tailleEcran(tester, telephone360);
      final app = await lancerApplication(tester);
      await seConnecter(tester);
      expect(app.config.reglagesServeur, isFalse);
      await toucher(tester, find.text('Réglages'));
      await tester.pumpAndSettle();
      expect(find.text('Défini sur le serveur. Un changement de droits demande une reconnexion.'), findsNothing);
      expect(find.byKey(const ValueKey('nv-serveur-stock')), findsNothing);
      final creation = find.byKey(const ValueKey('nv-creation-autres'));
      await tester.scrollUntilVisible(creation, 300, scrollable: find.byType(Scrollable).first);
      expect(tester.widget<SwitchListTile>(creation).onChanged, isNotNull);
      expect(tester.widget<SwitchListTile>(find.byKey(const ValueKey('nv-masquer-deja-compte'))).onChanged, isNotNull);
      await fermerApplication(tester);
    });
  });

  group('Ancienne interface', () {
    testWidgets('Configuration : trois réglages « Défini sur le serveur » en lecture seule', (tester) async {
      ecranTerminal(tester);
      await lancerApplication(tester, nouvelleInterface: false, serveur: _serveur(stock: false, dejaCompte: false, cumul: true));
      await seConnecter(tester);
      await tester.tap(find.byTooltip('Configuration'));
      await tester.pumpAndSettle();
      expect(find.byType(ConfigScreen), findsOneWidget);
      for (final (cle, valeur) in [('serveur-stock', false), ('serveur-cumul', true), ('serveur-masquer-deja-compte', true)]) {
        final f = find.byKey(ValueKey(cle));
        await tester.scrollUntilVisible(f, 200, scrollable: find.byType(Scrollable).first);
        expect(tester.widget<SwitchListTile>(f).onChanged, isNull);
        expect(tester.widget<SwitchListTile>(f).value, valeur);
        expect(find.descendant(of: f, matching: find.text('Défini sur le serveur. Un changement de droits demande une reconnexion.')), findsOneWidget);
      }
      await fermerApplication(tester);
    });

    testWidgets('saisie guidée sans stock ni quantité déjà comptée ; cumul → « Remplacer » seul', (tester) async {
      ecranTerminal(tester);
      final app = await lancerApplication(tester, nouvelleInterface: false, serveur: _serveur(stock: false, dejaCompte: false, cumul: true), mode: SendMode.direct);
      await seConnecter(tester);
      await _ouvrirSaisieGuideeAncienne(tester);
      expect(find.textContaining('Stock Théo'), findsNothing);
      expect(find.text('Compté : ***'), findsOneWidget, reason: 'compté, quantité non communiquée');
      _aucunZeroNiNull(tester, contexte: 'saisie guidée d\'origine');
      await taperQuantite(tester, '5');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('choix-remplacer-seul')), findsOneWidget);
      expect(find.textContaining(texteRemplacerSeul), findsOneWidget);
      expect(find.text('OUI (Additionner)'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('remplacer-seul')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(app.serveur.catalogue.puts.last.$2, 5);
      await fermerApplication(tester);
    });

    testWidgets('quantité communiquée : fenêtre d\'origine OUI (Additionner) / NON (Écraser) inchangée', (tester) async {
      ecranTerminal(tester);
      await lancerApplication(tester, nouvelleInterface: false, serveur: _serveur(stock: true, dejaCompte: true, cumul: true), mode: SendMode.direct);
      await seConnecter(tester);
      await _ouvrirSaisieGuideeAncienne(tester);
      expect(find.textContaining('Stock Théo: '), findsOneWidget);
      await taperQuantite(tester, '5');
      await tester.pumpAndSettle();
      expect(find.text('OUI (Additionner)'), findsOneWidget);
      expect(find.byKey(const ValueKey('choix-remplacer-seul')), findsNothing);
      await fermerApplication(tester);
    });
  });
}
