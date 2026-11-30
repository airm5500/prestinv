// Captures PNG RÉELLES de la 5.1.0 (demande 75 B, droits d'inventaire du serveur), polices Roboto + icônes Material
// du SDK, Sunmi V2s (720 × 1440 px, densité 2) et tablette (1920 × 1200 px, densité 1,5). Données fictives. Hors CI.
// Pour régénérer (dossier de sortie au choix, chemin absolu) :
//   PRESTINV_CAPTURES=/chemin/absolu flutter test test_apercus/captures_5_1_test.dart --update-goldens
// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prestinv/models/inventory.dart';
import 'package:prestinv/models/user.dart';
import 'package:prestinv/ui/ecrans/config_screen.dart';
import 'package:prestinv/ui/ecrans/ecarts_screen.dart';
import 'package:prestinv/ui/ecrans/saisie_guidee_screen.dart';
import 'package:prestinv/ui/taille_ecran.dart';

import '../test/helpers/banc_essai.dart';
import '../test/helpers/douchette_essai.dart';
import '../test/helpers/nouvelle_interface.dart';

final _dossier = Platform.environment['PRESTINV_CAPTURES'] ?? '../docs/captures_5.1.0';
final _inv = Inventory(id: 'INV1', libelle: 'Inventaire annuel 2026');

const _appareils = <(String, Size, double)>[
  ('sunmi_v2s', Size(720, 1440), 2.0),
  ('tablette', Size(1920, 1200), 1.5),
];

Future<Banc> _banc({required bool stock, required bool dejaCompte, required bool cumul}) async {
  final s = serveurRealiste()..droitsServeur(stock: stock, dejaCompte: dejaCompte, cumul: cumul);
  final b = await preparerBanc(serveur: s, prefsEnPlus: const {'scanQuantiteDefaut': -1});
  b.config.appliquerDroitsServeur(DroitsInventaire(voirStockTheorique: stock, voirDejaCompte: dejaCompte, cumulQuantite: cumul));
  return b;
}

Widget _cadre(Banc b, Widget ecran) => RepaintBoundary(key: const ValueKey('apercu'), child: RacineTailleEcran(child: monterNv(b, ecran)));

Future<void> _photo(WidgetTester tester, String appareil, String nom) =>
    expectLater(find.byKey(const ValueKey('apercu')), matchesGoldenFile('$_dossier/${appareil}_$nom.png'));

void main() {
  setUpAll(() async {
    WidgetsApp.debugAllowBannerOverride = false;
    await chargerPolicesReelles();
  });
  setUp(() {
    reinitialiserDouchette();
    installerFauxRetour();
  });

  for (final (appareil, pixels, densite) in _appareils) {
    void taille(WidgetTester tester) {
      tester.view.physicalSize = pixels;
      tester.view.devicePixelRatio = densite;
    }

    testWidgets('$appareil — Réglages : « Défini sur le serveur »', (tester) async {
      taille(tester);
      final b = await _banc(stock: false, dejaCompte: false, cumul: true);
      await tester.pumpWidget(_cadre(b, const NvConfigScreen()));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.byKey(const ValueKey('nv-masquer-deja-compte')), 300, scrollable: find.byType(Scrollable).first);
      await tester.drag(find.byType(Scrollable).first, const Offset(0, 260));
      await tester.pumpAndSettle();
      await _photo(tester, appareil, '1_reglages_definis_sur_le_serveur');
      await demonter(tester);
    });

    testWidgets('$appareil — saisie guidée sans stock théorique', (tester) async {
      taille(tester);
      final b = await _banc(stock: false, dejaCompte: false, cumul: true);
      await tester.pumpWidget(_cadre(b, NvSaisieGuideeScreen(inventaire: _inv, rayonId: 'S2B2')));
      await tester.pumpAndSettle();
      await _photo(tester, appareil, '2_saisie_sans_stock_theorique');
      // Cumul et quantité déjà comptée non communiquée : « Remplacer » seul.
      await taperNv(tester, '5');
      await tester.pumpAndSettle();
      await _photo(tester, appareil, '4_cumul_remplacer_seul');
      await demonter(tester);
    });

    testWidgets('$appareil — écarts sans quantité déjà comptée', (tester) async {
      taille(tester);
      final b = await _banc(stock: true, dejaCompte: false, cumul: false);
      await tester.pumpWidget(_cadre(b, NvEcartsScreen(inventaire: _inv)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('AUGMENTIN 1 G SACHETS').first);
      await tester.pumpAndSettle();
      await _photo(tester, appareil, '3_ecarts_sans_quantite_deja_comptee');
      await demonter(tester);
    });
  }
}
