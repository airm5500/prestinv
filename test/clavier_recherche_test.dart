// 5.2.0 — retour du pharmacien : « quand on clique dans la zone recherche sur l'écran de saisie, le clavier ne sort
// pas pour saisir des lettres ». Le champ de scan / recherche (ChampDouchette, deux interfaces) n'a pas de clavier
// à l'écran par défaut (TextInputType.none : la douchette tape dedans, le pavé numérique reste visible) ; seule
// l'icône clavier l'affichait — un toucher dans le champ ne faisait rien.
// Correctif : un toucher dans le champ affiche le clavier TEXTE (recherche par nom), comme l'icône. Vérifié ici :
//  - toucher → clavier texte demandé au système, lettres tapées → recherche par nom (deux interfaces) ;
//  - douchette (aucun toucher) : clavier jamais affiché, code traité comme avant ; et même clavier ouvert, un scan
//    terminé par Entrée reste un code ;
//  - quantité : pavé numérique de l'écran revenu dès que le clavier est masqué, la saisie de quantité inchangée.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prestinv/config/app_config.dart';
import 'package:prestinv/models/inventory.dart';
import 'package:prestinv/scan/champ_douchette.dart';
import 'package:prestinv/screens/inventory_entry_screen.dart';
import 'package:prestinv/ui/ecrans/saisie_guidee_screen.dart';
import 'package:prestinv/ui/ecrans/scan_continu_screen.dart';
import 'package:prestinv/ui/clavier.dart';
import 'package:prestinv/ui/ecrans/widgets_saisie.dart';
import 'package:prestinv/widgets/numeric_keyboard.dart';

import 'helpers/banc_essai.dart';
import 'helpers/douchette_essai.dart';
import 'helpers/nouvelle_interface.dart';

final _inv = Inventory(id: 'INV1', libelle: 'Inventaire fictif');

/// Type de clavier demandé au système par le champ de scan.
TextInputType typeClavier(WidgetTester tester) =>
    tester.widget<EditableText>(find.descendant(of: find.byKey(const ValueKey('champ-scan')), matching: find.byType(EditableText))).keyboardType;

/// Appels du canal clavier du système (TextInput.show / hide…) et type de clavier transmis au système
/// (`inputType` de TextInput.setClient / updateConfig) au moment de chaque appel.
List<String> appelsClavier = [];
String? typeTransmis;

/// Le système a reçu « afficher le clavier » alors que le type transmis était le clavier texte.
bool clavierTexteAffiche() => appelsClavier.contains('TextInput.show:TextInputType.text');

void ecouterClavier(WidgetTester tester) {
  appelsClavier = [];
  typeTransmis = null;
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.textInput, (call) async {
    final args = call.arguments;
    final config = call.method == 'TextInput.setClient' && args is List && args.length > 1
        ? args[1]
        : (call.method == 'TextInput.updateConfig' ? args : null);
    if (config is Map && config['inputType'] is Map) typeTransmis = (config['inputType'] as Map)['name'] as String?;
    appelsClavier.add('${call.method}:$typeTransmis');
    return null;
  });
  addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.textInput, null));
}

String produitCourant(WidgetTester tester) => tester.widget<Text>(find.byKey(const ValueKey('nv-produit-courant'))).data!;

void main() {
  setUpAll(chargerPolicesReelles);
  setUp(() {
    reinitialiserDouchette();
    installerFauxRetour();
  });

  group('ChampDouchette seul', () {
    Future<(List<String>, List<bool>)> monterChamp(WidgetTester tester) async {
      final codes = <String>[], claviers = <bool>[];
      final ctrl = TextEditingController(), focus = FocusNode();
      addTearDown(() {
        ctrl.dispose();
        focus.dispose();
      });
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: ChampDouchette(key: const ValueKey('champ-scan'), controller: ctrl, focusNode: focus, onCode: codes.add, onClavier: claviers.add),
        ),
      ));
      await tester.pumpAndSettle();
      return (codes, claviers);
    }

    testWidgets('sans toucher : aucun clavier (TextInputType.none), la douchette remplit le champ → code', (tester) async {
      final (codes, claviers) = await monterChamp(tester);
      expect(typeClavier(tester), TextInputType.none);
      await tester.enterText(find.byKey(const ValueKey('champ-scan')), '3400930000001');
      await tester.pump(ChampDouchetteState.delaiRemplissage + const Duration(milliseconds: 50));
      expect(codes, ['3400930000001'], reason: 'remplissage direct (Sunmi) inchangé');
      expect(claviers, isEmpty);
      expect(typeClavier(tester), TextInputType.none);
    });

    testWidgets('un toucher dans le champ : clavier TEXTE demandé et affiché (TextInput.show)', (tester) async {
      ecouterClavier(tester);
      final (_, claviers) = await monterChamp(tester);
      await tester.tap(find.byKey(const ValueKey('champ-scan')));
      await tester.pumpAndSettle();
      expect(typeClavier(tester), TextInputType.text);
      expect(claviers, [true]);
      expect(clavierTexteAffiche(), isTrue, reason: '\$appelsClavier');
      expect(find.byTooltip('Masquer le clavier (scan)'), findsOneWidget);
      // Un 2e toucher (clavier déjà affiché) ne rebascule pas.
      await tester.tap(find.byKey(const ValueKey('champ-scan')));
      await tester.pumpAndSettle();
      expect(claviers, [true]);
      expect(typeClavier(tester), TextInputType.text);
    });

    testWidgets('clavier ouvert par un toucher : un scan terminé par Entrée reste un code ; l\'icône remet le mode scan', (tester) async {
      final (codes, claviers) = await monterChamp(tester);
      await tester.tap(find.byKey(const ValueKey('champ-scan')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('champ-scan')), '3400930000001');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(codes, ['3400930000001']);
      await tester.tap(find.byTooltip('Masquer le clavier (scan)'));
      await tester.pumpAndSettle();
      expect(claviers, [true, false]);
      expect(typeClavier(tester), TextInputType.none);
    });
  });

  group('nouvelle interface', () {
    testWidgets('saisie guidée : toucher la zone de recherche → clavier texte, lettres → résultats ; masqué → pavé et quantité', (tester) async {
      activerNouvelleInterface();
      ecouterClavier(tester);
      tailleEcran(tester, telephone360);
      final b = await preparerBanc(serveur: serveurRealiste(), mode: SendMode.collect);
      await tester.pumpWidget(monterNv(b, NvSaisieGuideeScreen(inventaire: _inv, rayonId: 'S2B2')));
      await tester.pumpAndSettle();
      expect(typeClavier(tester), TextInputType.none, reason: 'à l\'ouverture : douchette prête, pas de clavier');

      await tester.tap(find.byKey(const ValueKey('champ-scan')));
      await tester.pumpAndSettle();
      expect(typeClavier(tester), TextInputType.text);
      expect(clavierTexteAffiche(), isTrue, reason: '\$appelsClavier');
      expect(find.byType(NvPave), findsNothing, reason: 'pavé masqué derrière le clavier système');

      await tester.enterText(find.byKey(const ValueKey('champ-scan')), 'AUGM');
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      expect(find.byType(ListeResultats), findsOneWidget);
      expect(find.descendant(of: find.byType(ListeResultats), matching: find.textContaining('AUGMENTIN')), findsWidgets);

      // Retour au mode scan : pavé numérique revenu, la quantité se tape comme avant.
      await tester.tap(find.byTooltip('Masquer le clavier (scan)'));
      await tester.pumpAndSettle();
      expect(typeClavier(tester), TextInputType.none);
      expect(find.byType(NvPave), findsOneWidget);
      await taperNv(tester, '7');
      await tester.pumpAndSettle();
      expect(b.disque.saisies.single.quantite, 7);
      await demonter(tester);
    });

    testWidgets('saisie guidée : la douchette (sans toucher) n\'ouvre jamais le clavier ; code du rayon → feuille de quantité', (tester) async {
      activerNouvelleInterface();
      ecouterClavier(tester);
      tailleEcran(tester, telephone360);
      final b = await preparerBanc(serveur: serveurRealiste(), mode: SendMode.collect);
      await tester.pumpWidget(monterNv(b, NvSaisieGuideeScreen(inventaire: _inv, rayonId: 'S2B2')));
      await tester.pumpAndSettle();
      await douchette(tester, '3400936311000'); // AUGMENTIN (S2B2), fictif
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('nv-feuille-produit')), findsOneWidget);
      expect(typeClavier(tester), TextInputType.none);
      expect(clavierTexteAffiche(), isFalse, reason: 'clavier « aucun » seulement : \$appelsClavier');
      await taperNv(tester, '3');
      await tester.pumpAndSettle();
      expect(b.disque.saisies.single.quantite, 3);
      await demonter(tester);
    });

    testWidgets('scan continu : toucher le champ → clavier texte (recherche par nom)', (tester) async {
      activerNouvelleInterface();
      ecouterClavier(tester);
      tailleEcran(tester, telephone360);
      final b = await preparerBanc(serveur: serveurRealiste(), mode: SendMode.collect);
      await tester.pumpWidget(monterNv(b, NvScanContinuScreen(inventaire: _inv)));
      await tester.pumpAndSettle();
      expect(typeClavier(tester), TextInputType.none);
      await tester.tap(find.byKey(const ValueKey('champ-scan')));
      await tester.pumpAndSettle();
      expect(typeClavier(tester), TextInputType.text);
      expect(clavierTexteAffiche(), isTrue, reason: '\$appelsClavier');
      await demonter(tester);
    });
  });

  group('écran d\'origine', () {
    testWidgets('saisie guidée : toucher le champ → clavier texte, pavé numérique masqué ; scan Entrée → produit ; masqué → pavé', (tester) async {
      ecouterClavier(tester);
      ecranTerminal(tester);
      final b = await preparerBanc(mode: SendMode.collect);
      await tester.pumpWidget(monter(b, const InventoryEntryScreen(inventoryId: 'INV1', inventoryName: 'Inventaire fictif')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sélectionner un emplacement'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('RAYON UN'));
      await tester.pumpAndSettle();
      expect(typeClavier(tester), TextInputType.none);
      expect(find.byType(NumericKeyboard), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('champ-scan')));
      await tester.pumpAndSettle();
      expect(typeClavier(tester), TextInputType.text);
      expect(clavierTexteAffiche(), isTrue, reason: '\$appelsClavier');
      expect(find.byType(NumericKeyboard), findsNothing, reason: 'recherche par nom : le pavé laisse la place au clavier');

      await tester.tap(find.byTooltip('Masquer le clavier (scan)'));
      await tester.pumpAndSettle();
      expect(typeClavier(tester), TextInputType.none);
      expect(find.byType(NumericKeyboard), findsOneWidget);
      await taperQuantite(tester, '4');
      await tester.pumpAndSettle();
      expect(b.disque.saisies.single.quantite, 4);
      await demonter(tester);
    });
  });
}
