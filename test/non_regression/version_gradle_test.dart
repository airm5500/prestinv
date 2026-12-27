// NON-RÉGRESSION — Prestige Inventaire V3 5.0.1 : version de l'APK lue DIRECTEMENT dans pubspec.yaml par Gradle.
// Un build lancé depuis Android Studio sans commande flutter prend flutter.versionName / flutter.versionCode dans un
// android/local.properties périmé (même défaut constaté sur Prestige Mobile : APK 4.10.0+36 au lieu de 5.0.0+49).
//  - android/app/build.gradle.kts : versionPubspec = expression appliquée à ../../pubspec.yaml ; l'expression est
//    reprise ici telle qu'écrite dans Gradle et appliquée au vrai pubspec.yaml (même résultat que l'APK) ;
//  - repli sur les valeurs de Flutter seulement si pubspec.yaml est absent ou sans « version: X.Y.Z+N » ;
//  - nom du fichier APK : PrestigeInventaireV3-release-<versionName>.apk ; la CI le vérifie.
// L'APK lui-même est contrôlé par la CI (ci.yml : version de l'APK = pubspec.yaml, badging).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _lire(String p) => File(p).readAsStringSync();

/// Gradle sans commentaires de ligne (les expressions régulières de Gradle ne contiennent pas « // »).
String _sansCommentaires(String s) => s.replaceAll(RegExp(r'/\*.*?\*/', dotAll: true), '').replaceAll(RegExp(r'//.*'), '');

/// Expression régulière de versionPubspec, telle qu'écrite dans build.gradle.kts (chaîne brute Kotlin """…""").
RegExp _expressionGradle(String gradle) {
  final m = RegExp(r'Regex\("""(.*?)""", RegexOption\.MULTILINE\)').firstMatch(gradle);
  expect(m, isNotNull, reason: 'Regex("""…""", RegexOption.MULTILINE) introuvable dans build.gradle.kts');
  return RegExp(m!.group(1)!, multiLine: true);
}

/// Ce que Gradle met dans l'APK : pubspec.yaml s'il donne X.Y.Z+N, sinon les valeurs de Flutter (local.properties).
(String, int) _versionApk(RegExp expression, String? pubspec, Map<String, String> localProperties) {
  final m = pubspec == null ? null : expression.firstMatch(pubspec);
  if (m != null) return (m.group(1)!, int.parse(m.group(2)!));
  return (localProperties['flutter.versionName']!, int.parse(localProperties['flutter.versionCode']!));
}

void main() {
  final gradle = _lire('android/app/build.gradle.kts');
  final code = _sansCommentaires(gradle);
  final pubspec = _lire('pubspec.yaml');
  final version = RegExp(r'^version:\s*(\S+)\s*$', multiLine: true).firstMatch(pubspec)!.group(1)!;

  group('Version lue dans pubspec.yaml (build Android Studio sans commande flutter)', () {
    test('Gradle lit ../../pubspec.yaml (depuis android/app : le pubspec.yaml du projet)', () {
      expect(code, contains('val versionPubspec: Pair<String, Int>? = file("../../pubspec.yaml")'));
      expect(File('android/app/../../pubspec.yaml').resolveSymbolicLinksSync(), File('pubspec.yaml').resolveSymbolicLinksSync());
      expect(code.indexOf('val versionPubspec'), lessThan(code.indexOf('android {')), reason: 'lue avant defaultConfig');
    });

    test('defaultConfig : pubspec.yaml d\'abord, valeurs de Flutter en repli seulement', () {
      expect(code, contains('versionCode = versionPubspec?.second ?: flutter.versionCode'));
      expect(code, contains('versionName = versionPubspec?.first ?: flutter.versionName'));
      expect(RegExp(r'^\s*versionCode\s*=', multiLine: true).allMatches(code), hasLength(1), reason: 'defaultConfig seulement');
    });

    test('l\'expression de Gradle appliquée au vrai pubspec.yaml donne la version attendue de l\'APK', () {
      final (nom, numero) = _versionApk(_expressionGradle(gradle), pubspec, {});
      expect('$nom+$numero', version);
      expect('$nom+$numero', '5.3.4+35');
    });

    test('local.properties périmé (4.10.0+36) : ignoré, la version vient de pubspec.yaml', () {
      final perime = {'flutter.versionName': '4.10.0', 'flutter.versionCode': '36'};
      expect(_versionApk(_expressionGradle(gradle), pubspec, perime), ('5.3.4', 35));
    });

    test('repli : pubspec.yaml absent ou sans « version: X.Y.Z+N » → valeurs de Flutter', () {
      final e = _expressionGradle(gradle);
      final flutter = {'flutter.versionName': '9.9.9', 'flutter.versionCode': '99'};
      expect(_versionApk(e, null, flutter), ('9.9.9', 99));
      expect(_versionApk(e, 'name: x\nversion: 1.2.3\n', flutter), ('9.9.9', 99), reason: 'sans +N');
      expect(_versionApk(e, 'name: x\n  version: 1.2.3+4\n', flutter), ('9.9.9', 99), reason: 'clé indentée (pas la version)');
      expect(_versionApk(e, 'name: x\nversion: 1.2.3+4\nenvironment:\n', flutter), ('1.2.3', 4));
      expect(_versionApk(e, 'version: 10.20.30+400   \n', flutter), ('10.20.30', 400), reason: 'espaces en fin de ligne');
      expect(_versionApk(e, 'description: "version: 7.7.7+7"\nversion: 1.0.0+2\n', flutter), ('1.0.0', 2));
    });

  });

  group('Nom du fichier APK', () {
    test('Prestige Inventaire V3 : PrestigeInventaireV3-release-<versionName>.apk (plus « prestigeinv-release-… »)', () {
      expect(code, contains(r'outputImpl.outputFileName = "PrestigeInventaireV3-${variant.buildType.name}-${variant.versionName}.apk"'));
      expect(code, isNot(contains('"prestigeinv-')));
    });

    test('CI : fichier nommé vérifié ; icône de l\'APK = PNG (sans cadre)', () {
      final ci = _lire('.github/workflows/ci.yml');
      expect(ci, contains(r'ls build/app/outputs/apk/release/PrestigeInventaireV3-release-${version%+*}.apk'));
      expect(ci, contains(r"""grep -qE "^application: .*icon='[^']*\.png'" badging-inventaire.txt"""),
          reason: '5.0.1 : icône sans cadre (PNG), jamais l\'icône adaptative XML');
    });

    test('note de version 5.0.1', () {
      final n = _lire('docs/NOTE_VERSION_5.0.1.md');
      for (final t in ['5.0.1+23', 'icônes sans cadre, comme les anciennes', 'pubspec.yaml', 'Android Studio',
        'PrestigeInventaireV3-release-5.0.1.apk', 'local.properties']) {
        expect(n, contains(t), reason: t);
      }
      expect(_lire('docs/VERSIONS_SUNMI.md'), contains('5.0.1+23'));
    });

    test('note de version 5.0.2 (titre de connexion sur une ligne ; serveur éteint : saisies gardées)', () {
      final n = _lire('docs/NOTE_VERSION_5.0.2.md');
      for (final t in ['5.0.2+24', 'Prestige Inventaire v3', 'une seule ligne', '360 dp', 'en attente d\'envoi (serveur injoignable)',
        '500', '503', 'refusée', 'sans doublon', 'android:label']) {
        expect(n, contains(t), reason: t);
      }
      expect(_lire('docs/VERSIONS_SUNMI.md'), contains('5.0.2+24'));
    });

    test('note de version 5.0.3 (réponse qui n\'est pas celle de Prestige : saisie gardée)', () {
      final n = _lire('docs/NOTE_VERSION_5.0.3.md');
      for (final t in ['5.0.3+25', 'portail captif', 'HTML', '302', '204', 'en attente d\'envoi (serveur injoignable)',
        'saisies_v1.jsonl', 'sans doublon', 'refusée', 'réponse non reconnue']) {
        expect(n, contains(t), reason: t);
      }
      expect(_lire('docs/VERSIONS_SUNMI.md'), contains('5.0.3+25'));
    });

    test('note de version 5.0.4 (heure du serveur fausse : refus 423, saisie gardée)', () {
      final n = _lire('docs/NOTE_VERSION_5.0.4.md');
      for (final t in ['5.0.4+26', '423', 'horlogeBloquee', 'Opération refusée : l\'heure du serveur est fausse',
        'en attente d\'envoi', 'saisies_v1.jsonl', 'sans doublon', 'même clé', 'horloge/public', 'BLOQUE', 'REGULARISATION',
        '404', 'refusée']) {
        expect(n, contains(t), reason: t);
      }
      expect(_lire('docs/VERSIONS_SUNMI.md'), contains('5.0.4+26'));
    });

    test('note de version 5.0.5 (demande 73 : msgAppli du refus 423)', () {
      final n = _lire('docs/NOTE_VERSION_5.0.5.md');
      for (final t in ['5.0.5+27', '423', 'horlogeBloquee', 'msgAppli', 'msg', 'Mettre à jour', '936be80',
        'Opération refusée : l\'heure du serveur Prestige est fausse', 'en attente d\'envoi', 'sans doublon']) {
        expect(n, contains(t), reason: t);
      }
      expect(_lire('docs/VERSIONS_SUNMI.md'), contains('5.0.5+27'));
    });

    test('note de version 5.1.0 (demande 75 B : droits d\'inventaire du serveur)', () {
      final n = _lire('docs/NOTE_VERSION_5.1.0.md');
      for (final t in ['5.1.0+28', 'voirStockTheorique', 'voirDejaCompte', 'cumulQuantite', 'creerInventaire',
        'P_INVENTAIRE_VOIR_STOCK_THEORIQUE', 'P_INVENTAIRE_VOIR_DEJA_COMPTE', 'KEY_INVENTAIRE_CUMUL_QUANTITE',
        'Défini sur le serveur. Un changement de droits demande une reconnexion.', 'quantiteInitiale', 'quantiteSaisie',
        'Remplacer', 'ancien serveur', 'PDF', 'CSV']) {
        expect(n, contains(t), reason: t);
      }
      expect(_lire('docs/VERSIONS_SUNMI.md'), contains('5.1.0+28'));
    });

    test('note de version 5.1.1 (versement « Ajouter », quantité déjà comptée non communiquée : jamais envoyée)', () {
      final n = _lire('docs/NOTE_VERSION_5.1.1.md');
      for (final t in ['5.1.1+29', 'efa7336', 'Ajouter', 'Remplacer', 'quantiteSaisie',
        'Quantité déjà comptée non communiquée par le serveur : à verser en « Remplacer » ou par un compte autorisé.',
        'Reprendre en « Remplacer »', 'inchangé']) {
        expect(n, contains(t), reason: t);
      }
      expect(_lire('docs/VERSIONS_SUNMI.md'), contains('5.1.1+29'));
    });

    test('note de version 5.2.0 (inventaire de 6 800 produits, cumul de quantité, clavier de la recherche)', () {
      final n = _lire('docs/NOTE_VERSION_5.2.0.md');
      for (final t in ['5.2.0+30', '6 800', 'maxResult', 'rayons/etat', 'detailsAllTouched', 'isolate',
        'KEY_INVENTAIRE_CUMUL_QUANTITE', 'cumulQuantite', 'Direct', 'Ajouter', 'Remplacer', 'clavier', 'douchette', 'demande 82']) {
        expect(n, contains(t), reason: t);
      }
      expect(_lire('docs/VERSIONS_SUNMI.md'), contains('5.2.0+30'));
      expect(_lire('docs/DEMANDE_SERVEUR_COMPTAGE.md'), contains('Demande 82'));
    });

    test('note de version 5.3.0 (commentaire par ligne d\'inventaire, demande 82 livrée, demande 83)', () {
      final n = _lire('docs/NOTE_VERSION_5.3.0.md');
      for (final t in ['5.3.0+31', 'str_COMMENTAIRE', 'ligne/commentaire', 'COMMENTE', '255', '409', '404', 'Collecte',
        'demande 83', 'demande 82', 'cumulServeur', 'MODE_INVALIDE', 'journal']) {
        expect(n, contains(t), reason: t);
      }
      expect(_lire('docs/VERSIONS_SUNMI.md'), contains('5.3.0+31'));
      expect(_lire('docs/DEMANDE_SERVEUR_COMPTAGE.md'), contains('Demande 83'));
      expect(File('docs/serveur/TRANSMISSION_MOBILE_2026-12-15_commentaire-ligne-inventaire.md').existsSync(), isTrue);
    });

    test('note de version 5.3.1 (emojis, refus 400, capacité commentaireLigne ; « demande 85 » du serveur = demande 83)', () {
      final n = _lire('docs/NOTE_VERSION_5.3.1.md');
      for (final t in ['5.3.1+32', 'demande 85', 'demande 83', '400', '409', 'errors', 'TextInputFormatter', 'U+200D', 'U+FE00',
        'U+20E3', '255', 'Émojis non acceptés', 'effacement', 'commentaireLigne', 'journal']) {
        expect(n, contains(t), reason: t);
      }
      expect(_lire('docs/VERSIONS_SUNMI.md'), contains('5.3.1+32'));
      expect(_lire('docs/DEMANDE_SERVEUR_COMPTAGE.md'), contains('« demande 85 »'));
      expect(File('docs/serveur/TRANSMISSION_MOBILE_2026-12-16_demande85-commentaire-ligne.md').existsSync(), isTrue);
    });

    test('note de version 5.3.2 (saisie guidée : tuiles de la carte produit entières, cadre « Quantité comptée »)', () {
      final n = _lire('docs/NOTE_VERSION_5.3.2.md');
      for (final t in ['5.3.2+33', 'Stock théorique', 'Déjà compté', 'Prix achat', '360 × 640', '360 × 800', '411 × 891', '1,3',
        'Produit précédent : envoyé', 'Produit précédent : en attente', 'Produit précédent : refusé', '—', 'points de suspension',
        'tuiles_carte_visibles_test', 'Compact']) {
        expect(n, contains(t), reason: t);
      }
      expect(_lire('docs/VERSIONS_SUNMI.md'), contains('5.3.2+33'));
      expect(_lire('test/README.md'), contains('5.3.2'));
    });

    test('note de version 5.3.3 (saisie guidée : « Vendu à » / « Acheté à », clavier de recherche, « Aller à », Suivant, en-tête)', () {
      final n = _lire('docs/NOTE_VERSION_5.3.3.md');
      for (final t in ['5.3.3+34', 'Vendu à', 'Acheté à', 'Prix achat', '· PV ', 'produitPrixUni', 'produitPrixAchat',
        'restants_screen.dart', 'feuille_quantite.dart', 'widgets_saisie.dart', 'tuiles_carte_visibles_test', '360 × 752', '1,3',
        'TextInput.updateConfig', 'TextInput.setClient', 'TextInputType.none', 'Aller à', 'find_in_page_outlined', 'récapitulatif',
        'Suivant grisé', 'déjà compté', 'Entrée', '16 dp', 'nv_saisie_5_3_3_test', 'reprendreFocusScan']) {
        expect(n, contains(t), reason: t);
      }
      expect(_lire('docs/VERSIONS_SUNMI.md'), contains('5.3.3+34'));
      expect(_lire('test/README.md'), contains('5.3.3'));
    });

    test('note de version 5.3.4 (correction des écarts : toucher sans effet, paysage ; audit des écrans couchés)', () {
      final n = _lire('docs/NOTE_VERSION_5.3.4.md');
      for (final t in ['5.3.4+35', 'Cause', '_envoi', 'retour', 'nv_ecarts_5_3_4_test', 'correction_ecarts_paysage_test',
        'paysage_ecrans_5_3_4_test', '752 × 360', '640 × 360', '360 × 752', '1,3', 'MiseEnPageSaisie', 'panneau latéral',
        'Suivant grisé', 'Aller à', 'Vendu à', 'Acheté à']) {
        expect(n, contains(t), reason: t);
      }
      expect(_lire('docs/VERSIONS_SUNMI.md'), contains('5.3.4+35'));
      expect(_lire('test/README.md'), contains('5.3.4'));
    });
  });
}
