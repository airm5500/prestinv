// NON-RÉGRESSION — 5.1.1 : versement de la collecte en mode « Ajouter » avec un compte sans
// P_INVENTAIRE_VOIR_DEJA_COMPTE (champ `quantiteSaisie` ABSENT des lignes, serveur du 30/11). En 5.1.0 (efa7336),
// la reprise d'un tel versement posait « 0 + collecte » par PUT : le comptage existant était REMPLACÉ (perte).
// Désormais : ces lignes ne sont JAMAIS envoyées, restent « à verser » avec le motif, sans bloquer les autres ;
// bascule en « Remplacer » possible ; quantité connue : strictement inchangé. Données fictives.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prestinv/api/api_service.dart';
import 'package:prestinv/collecte/versement.dart';
import 'package:prestinv/models/collected_item.dart';
import 'package:prestinv/screens/versement_screen.dart';
import 'package:prestinv/ui/ecrans/versement_screen.dart';

import 'helpers/banc_essai.dart';
import 'helpers/faux_prestige_http.dart';
import 'helpers/nouvelle_interface.dart';

/// Quantités posées sur une ligne (PUT details ou route avec auteur `ligne/quantite`).
List<int> _poses(Banc b, int id) => [
      for (final p in [...b.serveur.puts, ...b.serveur.postsQuantite])
        if (p.$1 == id) p.$2,
    ];

CollectedItem _item(String code, int q) => CollectedItem(code: code, quantity: q, dateScan: DateTime(2026, 11, 30, 9));

/// Inventaire : ABZ 400 (ligne 2003) déjà comptée 6 ; DOLIPRANE (2002) jamais comptée. [dejaCompte] faux :
/// le serveur n'envoie pas `quantiteSaisie`.
Future<(Banc, MoteurVersement)> _banc({required bool dejaCompte}) async {
  final b = await preparerBanc(serveur: FauxPrestige(nombre: 0));
  ApiService.oublierRoutesAbsentes();
  b.serveur.produits.addAll([
    FauxProduit(2002, '3595583', 'DOLIPRANE 1000', 'R1', 20),
    FauxProduit(2003, '8438629', 'ABZ 400MG CPR', 'R2', 2, saisi: 6)..dtUpdated = '2026-10-13T08:55:00',
  ]);
  b.serveur.voirDejaCompte = dejaCompte;
  final m = MoteurVersement(api: ApiService(baseUrl: b.config.currentApiUrl, cookie: () => b.auth.sessionCookie), queue: b.queue, auteur: 'admin', enregistrer: (_) async {});
  return (b, m);
}

/// Versement « Ajouter » interrompu (reprise) : les codes sont déjà rapprochés de leurs lignes.
Versement _reprise({int? cibleAbz, int? existanteAbz}) {
  final v = Versement.depuisCollecte([_item('8438629', 4), _item('3595583', 2)],
      inventaireId: 'INV1', inventaireLibelle: 'Inventaire test', mode: ModeDejaCompte.ajouter, maintenant: DateTime(2026, 11, 30, 10));
  final abz = v.lignes.firstWhere((l) => l.code == '8438629');
  abz
    ..ligneId = 2003
    ..cip = '8438629'
    ..nom = 'ABZ 400MG CPR'
    ..quantiteCible = cibleAbz
    ..quantiteExistante = existanteAbz;
  v.statut = StatutVersement.interrompu;
  return Versement.fromJson(json.decode(json.encode(v.toJson())) as Map<String, dynamic>);
}

void main() {
  tearDown(() => ApiService.clientParDefaut = null);

  group('Mode « Ajouter », quantité déjà comptée non communiquée : jamais envoyée', () {
    for (final (cas, cible, existante) in [
      ('reprise, total pas encore calculé', null, null),
      ('reprise d\'un total calculé sur une quantité absente (5.1.0 : 0 + 4)', 4, null),
    ]) {
      test(cas, () async {
        final (b, m) = await _banc(dejaCompte: false);
        final v = await m.executer(_reprise(cibleAbz: cible, existanteAbz: existante));
        expect(_poses(b, 2003), isEmpty, reason: 'aucune pose (PUT ni route avec auteur) pour cette ligne');
        expect(b.serveur.produit(2003).saisi, 6, reason: 'comptage existant intact');
        final abz = v.lignes.firstWhere((l) => l.code == '8438629');
        expect(abz.etat, EtatLigneVersement.aVerser);
        expect(abz.raison, 'Quantité déjà comptée non communiquée par le serveur : à verser en « Remplacer » ou par un compte autorisé.');
        expect(abz.quantiteCible, isNull);
        expect(v.quantiteNonCommuniquee, [abz]);
        // Les autres lignes ne sont pas bloquées.
        expect(b.serveur.produit(2002).saisi, 2);
        expect(v.versees.map((l) => l.code), ['3595583']);
        expect(v.statut, StatutVersement.interrompu, reason: 'reste à verser');
        expect(b.queue.ligne('INV1', 2003), isNull, reason: 'rien dans la file non plus');
      });
    }

    test('nouveau versement « Ajouter » (ancien chemin) : même règle', () async {
      final (b, m) = await _banc(dejaCompte: false);
      final v = await m.executer(Versement.depuisCollecte([_item('8438629', 4)],
          inventaireId: 'INV1', inventaireLibelle: 'Inventaire test', mode: ModeDejaCompte.ajouter, maintenant: DateTime(2026, 11, 30, 10)));
      expect([..._poses(b, 2003), ..._poses(b, 2002)], isEmpty);
      expect(v.quantiteNonCommuniquee, hasLength(1));
    });

    test('bascule en « Remplacer » : la ligne est versée (collecte seule), une fois', () async {
      final (b, m) = await _banc(dejaCompte: false);
      var v = await m.executer(_reprise());
      expect(v.passerEnRemplacer(), isTrue);
      expect(v.mode, ModeDejaCompte.remplacer);
      v = await m.executer(Versement.fromJson(json.decode(json.encode(v.toJson())) as Map<String, dynamic>));
      expect(_poses(b, 2003), [4]);
      expect(_poses(b, 2002), hasLength(1), reason: 'déjà versée : jamais renvoyée');
      expect(v.statut, StatutVersement.termine);
    });

    test('bascule refusée pendant un lot sans réponse, ou hors « Ajouter »', () {
      final v = _reprise()..lotEnCours = {'cle': 'x', 'idx': [], 'codes': [], 'q': []};
      expect(v.passerEnRemplacer(), isFalse);
      expect(v.mode, ModeDejaCompte.ajouter);
      final r = Versement.depuisCollecte([_item('1', 1)], inventaireId: 'INV1', inventaireLibelle: 'I', mode: ModeDejaCompte.remplacer);
      expect(r.passerEnRemplacer(), isFalse);
    });
  });

  group('Quantité connue : strictement inchangé', () {
    test('voirDejaCompte vrai : 6 + 4 = 10', () async {
      final (b, m) = await _banc(dejaCompte: true);
      final v = await m.executer(_reprise());
      expect(_poses(b, 2003), [10]);
      expect(v.statut, StatutVersement.termine);
    });

    test('total déjà calculé sur une quantité connue (6) : renvoyé tel quel même si le serveur la masque maintenant', () async {
      final (b, m) = await _banc(dejaCompte: false);
      await m.executer(_reprise(cibleAbz: 10, existanteAbz: 6));
      expect(_poses(b, 2003), [10]);
    });
  });

  for (final nouvelle in [true, false]) {
    testWidgets('${nouvelle ? 'nouvelle' : 'ancienne'} interface — reprise : « Reprendre en « Remplacer » » proposé et appliqué', (tester) async {
      nouvelle ? tailleEcran(tester, telephone360) : ecranTerminal(tester);
      final (b, m) = await _banc(dejaCompte: false);
      final v = await m.executer(_reprise());
      expect(v.quantiteNonCommuniquee, hasLength(1));
      await tester.pumpWidget(nouvelle ? monterNv(b, NvVersementScreen(reprise: v)) : monter(b, VersementScreen(reprise: v)));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(find.textContaining('à verser en « Remplacer » ou par un compte autorisé'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('reprise-remplacer')));
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(_poses(b, 2003), [4]);
      await demonter(tester);
    });
  }
}
