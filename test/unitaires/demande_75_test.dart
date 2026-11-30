// UNITAIRES — 5.1.0 (demande 75, partie B ; réponse du serveur du 30/11) : droits d'inventaire du serveur.
//  - Forme EXACTE du contrat : `droits` = {creerInventaire, voirStockTheorique, voirDejaCompte, cumulQuantite} ;
//    serveur à jour = `voirStockTheorique` booléen présent ; ancien serveur (champs absents) → réglages de l'appareil.
//  - Lignes d'inventaire : `quantiteInitiale` / `quantiteSaisie` ABSENTS (masqués par le serveur) ≠ 0 : jamais lus
//    comme 0, ni écart, ni total, ni colonne trompeuse dans les PDF / CSV.
//  - Réglages : suivent le serveur (lecture seule), jamais enregistrés sur l'appareil ; création = creerInventaire seul.
// Données fictives seulement.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:prestinv/config/app_config.dart';
import 'package:prestinv/inventaire/autorisation_creation.dart';
import 'package:prestinv/models/product.dart';
import 'package:prestinv/models/user.dart';
import 'package:prestinv/ui/ecrans/analyse_screen.dart';
import 'package:prestinv/ui/ecrans/ecarts_screen.dart';
import 'package:prestinv/ui/ecrans/restants_screen.dart';
import 'package:prestinv/ui/exports.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Ligne telle que l'envoie le serveur ; [stock] / [compte] faux → champ ABSENT (masqué).
Map<String, dynamic> _ligne(int id, {int theo = 10, int saisi = 7, bool stock = true, bool compte = true, bool compteeLe = true}) => {
      'id': id,
      'produitCip': '34009000000$id',
      'produitName': 'PRODUIT FICTIF $id',
      'produitPrixAchat': 1000,
      'produitPrixUni': 1300,
      if (stock) 'quantiteInitiale': theo,
      if (compte) 'quantiteSaisie': saisi,
      'dtUpdated': compteeLe ? '2026-11-30T09:00:00' : null,
    };

Product _p(Map<String, dynamic> j) => Product.fromJson(j);

void main() {
  group('Connexion : forme exacte de `droits` (POST v1/user/auth)', () {
    Map<String, dynamic> auth(Object? droits) => {
          'success': true,
          'str_USER_ID': 'U1',
          'str_LOGIN': 'compte.fictif',
          'xtypeuser': 'mainmenumanager',
          if (droits != null) 'droits': droits,
        };

    test('serveur à jour : les quatre champs lus', () {
      final u = AppUser.fromJson(auth({'creerInventaire': false, 'voirStockTheorique': false, 'voirDejaCompte': true, 'cumulQuantite': true}));
      expect(u.droitCreation, isFalse);
      expect(u.droitsInventaire, isNotNull);
      expect(u.droitsInventaire!.voirStockTheorique, isFalse);
      expect(u.droitsInventaire!.voirDejaCompte, isTrue);
      expect(u.droitsInventaire!.cumulQuantite, isTrue);
      expect(u.droitCreationServeur, isFalse);
    });

    test('toutes les combinaisons de booléens', () {
      for (final s in [true, false]) {
        for (final d in [true, false]) {
          for (final c in [true, false]) {
            final u = AppUser.fromJson(auth({'creerInventaire': true, 'voirStockTheorique': s, 'voirDejaCompte': d, 'cumulQuantite': c}));
            expect((u.droitsInventaire!.voirStockTheorique, u.droitsInventaire!.voirDejaCompte, u.droitsInventaire!.cumulQuantite), (s, d, c));
          }
        }
      }
    });

    test('ancien serveur : pas de `droits`, ou `droits` avec creerInventaire seul → aucun droit d\'inventaire', () {
      expect(AppUser.fromJson(auth(null)).droitsInventaire, isNull);
      expect(AppUser.fromJson(auth({'creerInventaire': true})).droitsInventaire, isNull);
      expect(AppUser.fromJson(auth({'creerInventaire': true})).droitCreationServeur, isTrue);
      expect(AppUser.fromJson(auth(null)).droitCreationServeur, isNull, reason: 'règles 4.13 (profil, réglage, code administrateur)');
    });

    test('`voirStockTheorique` absent ou illisible → ancien serveur (tolérant) ; autres champs illisibles → null', () {
      expect(AppUser.fromJson(auth({'voirStockTheorique': 'non', 'voirDejaCompte': false})).droitsInventaire, isNull);
      expect(AppUser.fromJson(auth({'voirStockTheorique': 0})).droitsInventaire, isNull);
      expect(AppUser.fromJson(auth('tous')).droitsInventaire, isNull);
      final u = AppUser.fromJson(auth({'voirStockTheorique': true, 'voirDejaCompte': 1, 'cumulQuantite': null}));
      expect(u.droitsInventaire!.voirDejaCompte, isNull);
      expect(u.droitsInventaire!.cumulQuantite, isNull);
    });

    test('serveur à jour sans `creerInventaire` lisible : création refusée (le réglage « autres comptes » n\'existe plus)', () {
      final u = AppUser.fromJson(auth({'voirStockTheorique': true, 'voirDejaCompte': true, 'cumulQuantite': false}));
      expect(u.droitCreation, isNull);
      expect(u.droitCreationServeur, isFalse);
      expect(accesCreation(adminOuPharmacien: true, autresComptesAutorises: true, droitServeur: u.droitCreationServeur), AccesCreation.refuse);
    });

    test('création selon creerInventaire seul, quel que soit le profil ou le réglage de l\'appareil', () {
      for (final admin in [true, false, null]) {
        for (final autres in [true, false]) {
          for (final droit in [true, false]) {
            final u = AppUser.fromJson({
              'xtypeuser': admin == null ? null : (admin ? 'dashboard' : 'mainmenumanager'),
              'droits': {'creerInventaire': droit, 'voirStockTheorique': true, 'voirDejaCompte': true, 'cumulQuantite': false},
            });
            expect(accesCreation(adminOuPharmacien: admin, autresComptesAutorises: autres, droitServeur: u.droitCreationServeur),
                droit ? AccesCreation.autorise : AccesCreation.refuse);
          }
        }
      }
    });
  });

  group('Réglages : suivent le serveur, jamais enregistrés sur l\'appareil', () {
    test('serveur à jour → valeurs du serveur ; déconnexion / ancien serveur → réglages de l\'appareil', () async {
      SharedPreferences.setMockInitialValues({'showTheoreticalStock': true, 'isCumulEnabled': false, 'masquerDejaCompte': false});
      final c = AppConfig();
      await c.load();
      expect(c.reglagesServeur, isFalse);
      c.appliquerDroitsServeur(const DroitsInventaire(voirStockTheorique: false, voirDejaCompte: false, cumulQuantite: true));
      expect(c.reglagesServeur, isTrue);
      expect(c.showTheoreticalStock, isFalse);
      expect(c.masquerDejaCompte, isTrue, reason: 'inverse de voirDejaCompte');
      expect(c.isCumulEnabled, isTrue);
      expect(c.dejaCompteNonCommunique, isTrue);
      // Appareil inchangé.
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('showTheoreticalStock'), isTrue);
      expect(prefs.getBool('isCumulEnabled'), isFalse);
      expect(prefs.getBool('masquerDejaCompte'), isFalse);
      expect(c.showTheoreticalStockAppareil, isTrue);
      expect(c.isCumulEnabledAppareil, isFalse);
      c.appliquerDroitsServeur(null);
      expect(c.reglagesServeur, isFalse);
      expect((c.showTheoreticalStock, c.masquerDejaCompte, c.isCumulEnabled), (true, false, false));
      expect(c.dejaCompteNonCommunique, isFalse);
    });

    test('voirDejaCompte vrai → quantité montrée même si l\'appareil la masquait ; champ manquant → réglage de l\'appareil', () async {
      SharedPreferences.setMockInitialValues({'masquerDejaCompte': true, 'isCumulEnabled': true});
      final c = AppConfig();
      await c.load();
      c.appliquerDroitsServeur(const DroitsInventaire(voirStockTheorique: true, voirDejaCompte: true, cumulQuantite: false));
      expect((c.showTheoreticalStock, c.masquerDejaCompte, c.isCumulEnabled), (true, false, false));
      c.appliquerDroitsServeur(const DroitsInventaire(voirStockTheorique: true));
      expect((c.masquerDejaCompte, c.isCumulEnabled), (true, true));
    });

    test('texte affiché sous un réglage du serveur', () {
      expect(texteDefiniSurServeur, 'Défini sur le serveur. Un changement de droits demande une reconnexion.');
    });
  });

  group('Lignes : champ absent ≠ 0', () {
    test('absent → null ; présent → valeur ; présent à null (ancien serveur) → 0 comme avant', () {
      final masque = _p(_ligne(1, stock: false, compte: false));
      expect(masque.quantiteInitiale, isNull);
      expect(masque.quantiteSaisie, isNull);
      expect(masque.stockTheoriqueConnu, isFalse);
      expect(masque.dejaCompteConnu, isFalse);
      expect(masque.ecart, isNull);
      expect(masque.aUnEcart, isFalse);
      expect(masque.compteQuantiteMasquee, isTrue);
      final complet = _p(_ligne(2, theo: 10, saisi: 7));
      expect((complet.quantiteInitiale, complet.quantiteSaisie, complet.ecart), (10, 7, -3));
      final nul = _p({..._ligne(3), 'quantiteInitiale': null, 'quantiteSaisie': null});
      expect((nul.quantiteInitiale, nul.quantiteSaisie), (0, 0));
      expect(_p(_ligne(4, stock: false)).ecart, isNull);
      expect(_p(_ligne(5, compte: false)).ecart, isNull);
      expect(_p(_ligne(6, compte: false, compteeLe: false)).compteQuantiteMasquee, isFalse, reason: 'jamais compté');
    });

    test('cache (toJson / fromJson) : un champ absent reste absent, jamais réécrit en 0', () {
      final p = _p(_ligne(1, stock: false, compte: false));
      final j = json.decode(json.encode(p.toJson())) as Map<String, dynamic>;
      expect(j.containsKey('quantiteInitiale'), isFalse);
      expect(j.containsKey('quantiteSaisie'), isFalse);
      final relu = Product.fromJson(j);
      expect((relu.quantiteInitiale, relu.quantiteSaisie), (null, null));
      final complet = Product.fromJson(json.decode(json.encode(_p(_ligne(2)).toJson())) as Map<String, dynamic>);
      expect((complet.quantiteInitiale, complet.quantiteSaisie), (10, 7));
    });

    test('qteTexte : jamais « 0 » ni « null » pour une quantité absente', () {
      expect(qteTexte(null), '—');
      expect(qteTexte(null, '***'), '***');
      expect(qteTexte(0), '0');
    });
  });

  group('Écarts, analyse, restants : rien n\'est calculé avec une valeur absente', () {
    final complets = [_p(_ligne(1, theo: 10, saisi: 7)), _p(_ligne(2, theo: 3, saisi: 5))];
    final sansTheo = [_p(_ligne(1, stock: false)), _p(_ligne(2, stock: false, saisi: 5))];
    final sansCompte = [_p(_ligne(1, compte: false)), _p(_ligne(2, compte: false))];

    test('valeurEcart / trierEcarts', () {
      expect(valeurEcart(complets.first), -3000);
      expect(valeurEcart(sansTheo.first), isNull);
      expect(valeurEcart(sansCompte.first), isNull);
      expect(trierEcarts(sansTheo, TriEcarts.valeur).map((p) => p.id), [1, 2], reason: 'ordre du serveur gardé');
      expect(trierEcarts(sansTheo, TriEcarts.manquants), isEmpty, reason: 'jamais classé manquant');
      expect(trierEcarts(sansCompte, TriEcarts.surplus), isEmpty);
      expect(trierEcarts(complets, TriEcarts.manquants).map((p) => p.id), [1]);
    });

    test('BilanEmplacement : comptés connus, écarts non calculables (null), somme non calculable', () {
      final b = BilanEmplacement.de(sansTheo);
      expect(b.produits, 2);
      expect(b.comptes, 2);
      expect(b.enEcart, isNull);
      expect(b.ecartValorise, isNull);
      expect(BilanEmplacement.somme([b, BilanEmplacement.de(complets)]).ecartValorise, isNull);
      final ok = BilanEmplacement.de(complets);
      expect((ok.enEcart, ok.ecartValorise), (2, -1000.0));
      expect(BilanEmplacement.de(sansCompte).enEcart, isNull);
    });

    test('filtre de stock des restants : stock non communiqué ne remplit aucune condition', () {
      for (final f in FiltreStock.values) {
        expect(f.garde(null, 0), f == FiltreStock.aucun, reason: f.name);
      }
      expect(FiltreStock.inferieur.garde(3, 5), isTrue);
    });
  });

  group('PDF / CSV : colonnes masquées, jamais 0 ni écart calculé', () {
    final complets = [_p(_ligne(1, theo: 10, saisi: 7)), _p(_ligne(2, theo: 3, saisi: 5))];
    final sansTheo = [_p(_ligne(1, stock: false, saisi: 7)), _p(_ligne(2, stock: false, saisi: 5))];
    final sansCompte = [_p(_ligne(1, compte: false, theo: 10)), _p(_ligne(2, compte: false, theo: 3))];
    final rien = [_p(_ligne(1, stock: false, compte: false))];

    test('serveur ancien (tout communiqué) : colonnes inchangées', () {
      expect(NvExports.tableauEcarts(complets).first, ['CIP', 'Désignation', 'Stock Théo.', 'Stock Corrigé', 'Écart']);
      expect(NvExports.tableauEcarts(complets)[1], ['340090000001', 'PRODUIT FICTIF 1', '10', '7', '-3']);
      expect(NvExports.csvEcarts(complets).split('\n').first, 'code_cip;designation;theorique;compte;ecart;valeur');
      expect(NvExports.tableauRecap(complets).first, ['CIP', 'Désignation', 'Ecart', 'Rayon', 'Théo', 'Valorisation']);
      expect(NvExports.csvSaisies(complets), 'code_cip;quantite\n340090000001;7\n340090000002;5\n');
      expect(NvExports.csvRecap(complets), '340090000001,7\n340090000002,5\n');
    });

    test('sans stock théorique : colonnes Théo, Écart, Valeur retirées', () {
      expect(NvExports.tableauEcarts(sansTheo).first, ['CIP', 'Désignation', 'Stock Corrigé']);
      expect(NvExports.tableauEcarts(sansTheo)[1], ['340090000001', 'PRODUIT FICTIF 1', '7']);
      final csv = NvExports.csvEcarts(sansTheo);
      expect(csv.split('\n').first, 'code_cip;designation;compte');
      expect(csv.split('\n')[1], '340090000001;PRODUIT FICTIF 1;7');
      expect(NvExports.tableauRecap(sansTheo).first, ['CIP', 'Désignation', 'Rayon']);
      expect(NvExports.csvSaisies(sansTheo), 'code_cip;quantite\n340090000001;7\n340090000002;5\n');
    });

    test('sans quantité déjà comptée : colonnes Compté, Écart, Valeur retirées ; CSV des saisies sans « 0 »', () {
      expect(NvExports.tableauEcarts(sansCompte).first, ['CIP', 'Désignation', 'Stock Théo.']);
      expect(NvExports.csvEcarts(sansCompte).split('\n').first, 'code_cip;designation;theorique');
      expect(NvExports.tableauRecap(sansCompte).first, ['CIP', 'Désignation', 'Théo']);
      expect(NvExports.csvSaisies(sansCompte), 'code_cip;quantite\n');
      expect(NvExports.csvRecap(sansCompte), '');
    });

    test('rien de communiqué : CIP et désignation seulement ; aucun « 0 » ni « null »', () {
      for (final t in [NvExports.tableauEcarts(rien), NvExports.tableauRecap(rien)]) {
        expect(t.first, ['CIP', 'Désignation']);
        expect(t.expand((l) => l), isNot(contains(anyOf('0', 'null', '-0'))));
      }
      expect(NvExports.csvEcarts(rien), 'code_cip;designation\n340090000001;PRODUIT FICTIF 1\n');
      expect(NvExports.csvEcarts(rien), isNot(contains('null')));
    });

    test('réglage de l\'appareil ET champ absent : la colonne reste retirée', () {
      expect(NvExports.tableauEcarts(sansTheo, theoVisible: true, compteVisible: false).first, ['CIP', 'Désignation']);
      expect(NvExports.tableauRecap(complets, theoVisible: false)[1][4], '***', reason: 'réglage de l\'appareil inchangé');
    });

    test('PDF : écarts, récapitulatif (totaux non calculables) et analyse (écarts non calculables) produits sans erreur', () async {
      expect(await NvExports.pdfEcarts('Rayon fictif', sansTheo), isNotEmpty);
      expect(await NvExports.pdfEcarts('Rayon fictif', rien), isNotEmpty);
      expect(await NvExports.pdfRecap('Rayon fictif', sansCompte, achat: null, vente: null, ecart: null), isNotEmpty);
      expect(await NvExports.pdfAnalyse(inventaire: 'I', emplacement: 'E', avant: null, apres: 7000, positifs: 0, negatifs: 0, corrects: 0, ecartsConnus: false),
          isNotEmpty);
    });
  });
}
