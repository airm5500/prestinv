// lib/ui/exports.dart
// Exports de la nouvelle interface (CSV, impression PDF) : MÊMES contenus et mêmes emplacements que
// les écrans d'origine (fichiers CSV dans Téléchargements, sinon partage ; PDF par l'impression
// Android). Les documents sont décrits ici une seule fois pour les nouveaux écrans ; les écrans
// d'origine gardent leur propre code, inchangé.
import 'dart:io';
import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:permission_handler/permission_handler.dart';
import 'package:prestinv/models/collected_item.dart';
import 'package:prestinv/models/product.dart';
import 'package:prestinv/utils/journal.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

/// Résultat d'un export CSV.
class ExportCsv {
  /// Chemin du fichier écrit dans Téléchargements (null : partagé depuis le dossier temporaire).
  final String? cheminTelechargements;
  const ExportCsv(this.cheminTelechargements);
}

class NvExports {
  NvExports._();

  static final _monnaie = NumberFormat.currency(locale: 'fr_FR', symbol: 'F', decimalDigits: 0);

  /// Impression (remplaçable dans les tests).
  static Future<void> Function(Future<Uint8List> Function() document, String nom) imprimer =
      (document, nom) => Printing.layoutPdf(onLayout: (_) => document(), name: nom);

  /// Partage de fichiers (remplaçable dans les tests).
  static Future<void> Function(List<XFile> fichiers, String texte) partager = (f, t) async {
    await Share.shareXFiles(f, text: t);
  };

  /// Écriture d'un CSV (remplaçable dans les tests) : Téléchargements sur Android, sinon partage.
  static Future<ExportCsv> Function(String contenu, String nomFichier, String texte) ecrireCsv = _ecrireCsv;

  static Future<ExportCsv> _ecrireCsv(String contenu, String nomFichier, String texte) async {
    if (Platform.isAndroid) {
      final dossier = Directory('/storage/emulated/0/Download');
      if (!await dossier.exists()) {
        try {
          await dossier.create(recursive: true);
        } catch (e) {
          journal('Dossier Téléchargements : $e');
        }
      }
      final f = File('${dossier.path}/$nomFichier');
      var ok = false;
      try {
        await f.writeAsString(contenu);
        ok = true;
      } catch (_) {
        var statut = await Permission.storage.status;
        if (!statut.isGranted) statut = await Permission.storage.request();
        if (statut.isGranted) {
          try {
            await f.writeAsString(contenu);
            ok = true;
          } catch (e) {
            journal('Écriture CSV : $e');
          }
        }
      }
      if (ok) return ExportCsv(f.path);
    }
    final tmp = await getTemporaryDirectory();
    final f = File('${tmp.path}/$nomFichier');
    await f.writeAsString(contenu);
    await partager([XFile(f.path)], texte);
    return const ExportCsv(null);
  }

  static String horodatage([DateTime? d]) => DateFormat('ddMMyyyy_HHmm').format(d ?? DateTime.now());

  static String nomPropre(String s) => s.replaceAll(RegExp(r'[^\w\s]+'), '');

  // ---------- Contenus CSV (identiques aux écrans d'origine) ----------

  /// Saisie guidée / rapide : « code_cip;quantite ».
  static String csvSaisies(List<Product> ps) {
    final b = StringBuffer()..writeln('code_cip;quantite');
    for (final p in ps) {
      // Quantité non communiquée (5.1.0) : ligne non exportée plutôt qu'un « 0 » ou « null ».
      if (p.quantiteSaisie == null) continue;
      b.writeln('${p.produitCip};${p.quantiteSaisie}');
    }
    return b.toString();
  }

  /// Récapitulatif : « CIP,Quantité ».
  static String csvRecap(List<Product> ps) {
    final b = StringBuffer();
    for (final p in ps) {
      if (p.quantiteSaisie == null) continue; // non communiquée (5.1.0) : jamais « 0 »
      b.writeln('${p.produitCip},${p.quantiteSaisie}');
    }
    return b.toString();
  }

  /// Collecte hors ligne : « Code;Quantite;Date ».
  static String csvCollecte(List<CollectedItem> items) {
    final b = StringBuffer()..writeln('Code;Quantite;Date');
    for (final i in items) {
      b.writeln('${i.code};${i.quantity};${i.dateScan}');
    }
    return b.toString();
  }

  /// Écarts (nouveau : export du tableau tablette) : « code_cip;designation;theorique;compte;ecart;valeur ».
  /// Réglages appliqués (4.13) : stock théorique masqué ([theoVisible] faux) → colonne « theorique »
  /// retirée ; quantité déjà comptée masquée ([compteVisible] faux) → colonne « compte » retirée.
  /// 5.1.0 (demande 75) : quantité non communiquée par le serveur → colonne retirée (« ecart » et « valeur »
  /// aussi s'il manque l'une des deux quantités) — jamais de 0 ni d'écart calculé sur une valeur absente.
  static String csvEcarts(List<Product> ps, {bool theoVisible = true, bool compteVisible = true}) {
    final c = ColonnesQuantites.pour(ps, theoVisible: theoVisible, compteVisible: compteVisible);
    final b = StringBuffer()
      ..writeln(['code_cip', 'designation', if (c.theo) 'theorique', if (c.compte) 'compte', if (c.ecart) 'ecart', if (c.ecart) 'valeur'].join(';'));
    for (final p in ps) {
      final e = p.ecart;
      b.writeln([
        p.produitCip,
        p.produitName.replaceAll(';', ','),
        if (c.theo) '${p.quantiteInitiale}',
        if (c.compte) '${p.quantiteSaisie}',
        if (c.ecart) '$e',
        if (c.ecart) '${(e! * p.produitPrixAchat).round()}',
      ].join(';'));
    }
    return b.toString();
  }

  // ---------- Documents PDF (mêmes tableaux que les écrans d'origine) ----------

  /// Lignes du tableau des écarts (en-tête compris), réglages de masquage appliqués : sans les colonnes
  /// « Stock Théo. » ([theoVisible] faux) et « Stock Corrigé » ([compteVisible] faux).
  /// 5.1.0 : colonnes dont la quantité n'est pas communiquée retirées (voir [ColonnesQuantites]).
  static List<List<String>> tableauEcarts(List<Product> ps, {bool theoVisible = true, bool compteVisible = true}) {
    final c = ColonnesQuantites.pour(ps, theoVisible: theoVisible, compteVisible: compteVisible);
    return [
      ['CIP', 'Désignation', if (c.theo) 'Stock Théo.', if (c.compte) 'Stock Corrigé', if (c.ecart) 'Écart'],
      ...ps.map((p) => [
            p.produitCip,
            p.produitName,
            if (c.theo) '${p.quantiteInitiale}',
            if (c.compte) '${p.quantiteSaisie}',
            if (c.ecart) '${p.ecart}',
          ]),
    ];
  }

  static Future<Uint8List> pdfEcarts(String titre, List<Product> ps, {bool theoVisible = true, bool compteVisible = true}) {
    final data = tableauEcarts(ps, theoVisible: theoVisible, compteVisible: compteVisible);
    final n = data.first.length;
    final c = ColonnesQuantites.pour(ps, theoVisible: theoVisible, compteVisible: compteVisible);
    final largeurs = [2.0, 5.0, if (c.theo) 1.5, if (c.compte) 1.5, if (c.ecart) 1.0];
    final doc = pw.Document();
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      header: (_) => pw.Header(level: 0, text: 'Rapport des Écarts - $titre'),
      build: (ctx) => [
        pw.TableHelper.fromTextArray(
          context: ctx,
          data: data,
          headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 9),
          cellStyle: const pw.TextStyle(fontSize: 9),
          cellAlignments: {for (var i = 0; i < n; i++) i: i < 2 ? pw.Alignment.centerLeft : pw.Alignment.centerRight},
          columnWidths: {for (var i = 0; i < n; i++) i: pw.FlexColumnWidth(largeurs[i])},
        ),
      ],
    ));
    return doc.save();
  }

  /// Lignes du tableau du récapitulatif (en-tête compris) ; « Théo » remplacé par *** si le stock
  /// théorique est masqué (réglage « Afficher le stock théorique »).
  /// 5.1.0 (demande 75) : quantité non communiquée par le serveur pour au moins une ligne → colonnes retirées
  /// (« Rayon » = compté ; « Théo » ; « Ecart » et « Valorisation » s'il manque l'une des deux) — jamais 0.
  static List<List<String>> tableauRecap(List<Product> ps, {bool theoVisible = true}) {
    final c = ColonnesQuantites.pour(ps);
    final theo = ps.every((p) => p.stockTheoriqueConnu);
    return [
      ['CIP', 'Désignation', if (c.ecart) 'Ecart', if (c.compte) 'Rayon', if (theo) 'Théo', if (c.ecart) 'Valorisation'],
      ...ps.map((p) {
        final e = p.ecart;
        return [
          p.produitCip,
          p.produitName,
          if (c.ecart) '$e',
          if (c.compte) '${p.quantiteSaisie}',
          if (theo) theoVisible ? '${p.quantiteInitiale}' : '***',
          if (c.ecart) _monnaie.format(e! * p.produitPrixAchat),
        ];
      }),
    ];
  }

  /// [achat], [vente], [ecart] : null = non calculable (quantité non communiquée) → ligne de total omise.
  static Future<Uint8List> pdfRecap(String rayon, List<Product> ps,
      {required double? achat, required double? vente, required double? ecart, bool theoVisible = true}) {
    final data = tableauRecap(ps, theoVisible: theoVisible);
    final entetes = data.first;
    const largeurs = {'CIP': 1.5, 'Désignation': 6.0, 'Ecart': 0.8, 'Rayon': 0.8, 'Théo': 0.8, 'Valorisation': 1.5};
    final doc = pw.Document();
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(15),
      header: (_) => pw.Header(level: 0, text: 'Récapitulatif - $rayon'),
      footer: (c) => pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text('Page ${c.pageNumber} sur ${c.pagesCount}', style: const pw.TextStyle(fontSize: 10)),
      ),
      build: (_) => [
        pw.TableHelper.fromTextArray(
          data: data,
          headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 9),
          cellStyle: const pw.TextStyle(fontSize: 9),
          cellAlignments: {for (var i = 0; i < entetes.length; i++) i: i < 2 ? pw.Alignment.centerLeft : pw.Alignment.centerRight},
          columnWidths: {for (var i = 0; i < entetes.length; i++) i: pw.FlexColumnWidth(largeurs[entetes[i]] ?? 1.0)},
        ),
        pw.Divider(height: 30),
        if (achat != null) pw.Text('Total Achat: ${_monnaie.format(achat)}'),
        if (vente != null) pw.Text('Total Vente: ${_monnaie.format(vente)}'),
        if (ecart != null)
          pw.Text('Total Écart Valorisé: ${_monnaie.format(ecart)}',
              style: pw.TextStyle(color: ecart >= 0 ? PdfColors.green : PdfColors.red, fontWeight: pw.FontWeight.bold)),
        if (achat == null || ecart == null)
          pw.Text('Quantités non communiquées par le serveur : totaux correspondants non calculés.', style: const pw.TextStyle(fontSize: 10)),
      ],
    ));
    return doc.save();
  }

  static Future<Uint8List> pdfCollecte(List<CollectedItem> items) {
    final doc = pw.Document();
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      header: (_) => pw.Header(level: 0, text: 'Rapport de Collecte (Hors-ligne)'),
      footer: (c) => pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text('Page ${c.pageNumber} sur ${c.pagesCount}', style: const pw.TextStyle(fontSize: 10)),
      ),
      build: (ctx) => [
        pw.TableHelper.fromTextArray(
          context: ctx,
          data: [
            ['Code', 'Quantité', 'Date Scan'],
            ...items.map((i) => [i.code, '${i.quantity}', DateFormat('dd/MM/yyyy HH:mm').format(i.dateScan)]),
          ],
          headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold),
          cellAlignments: {0: pw.Alignment.centerLeft, 1: pw.Alignment.centerRight, 2: pw.Alignment.centerRight},
        ),
      ],
    ));
    return doc.save();
  }

  static String heure(String iso) {
    try {
      return DateFormat('HH:mm:ss').format(DateTime.parse(iso));
    } catch (_) {
      return '';
    }
  }

  /// 4.16.3 (décision du pharmacien) — lignes du rapport des cumuls : colonne « Auteur » = qui avait déjà compté
  /// la quantité « avant » (nom, à défaut identifiant, comme l'historique ; vide si le serveur ne le donne pas).
  /// Utilisées par les PDF des deux interfaces.
  static const enTetesCumuls = ['Heure', 'CIP', 'Produit', 'Avant', 'Ajout', 'Total', 'Rayon', 'Auteur'];

  static List<List<String>> lignesCumuls(List<Map<String, dynamic>> logs) => [
        for (final l in logs)
          [
            heure('${l['date']}'),
            '${l['cip']}',
            '${l['name']}',
            '${l['oldQty']}',
            '${l['addedQty']}',
            '${l['newQty']}',
            '${l['rayon']}',
            l['comptePar'] is String ? l['comptePar'] as String : '',
          ],
      ];

  /// Largeurs des colonnes (A4 portrait) : le produit garde la plus grande part ; rayon et auteur passent à la ligne
  /// si besoin, sans déborder.
  static const largeursCumuls = <int, pw.TableColumnWidth>{
    0: pw.FlexColumnWidth(1.1),
    1: pw.FlexColumnWidth(1.9),
    2: pw.FlexColumnWidth(3.2),
    3: pw.FlexColumnWidth(0.9),
    4: pw.FlexColumnWidth(0.9),
    5: pw.FlexColumnWidth(0.9),
    6: pw.FlexColumnWidth(1.6),
    7: pw.FlexColumnWidth(1.8),
  };

  static Future<Uint8List> pdfCumuls(List<Map<String, dynamic>> logs) {
    final doc = pw.Document();
    // 4.16.3 : plusieurs pages si besoin (le tableau se poursuit, en-têtes répétés) ; avant, une seule page.
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      build: (ctx) => [
        pw.Header(
          level: 0,
          child: pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
            pw.Text('Rapport des Cumuls', style: pw.TextStyle(fontSize: 24, fontWeight: pw.FontWeight.bold)),
            pw.Text('Généré le: ${DateFormat('dd/MM/yyyy HH:mm').format(DateTime.now())}'),
          ]),
        ),
        pw.SizedBox(height: 20),
        pw.TableHelper.fromTextArray(
          context: ctx,
          data: [enTetesCumuls, ...lignesCumuls(logs)],
          columnWidths: largeursCumuls,
          cellStyle: const pw.TextStyle(fontSize: 9),
          headerStyle: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
          headerDecoration: const pw.BoxDecoration(color: PdfColors.blue),
          headerCount: 1,
          rowDecoration: const pw.BoxDecoration(border: pw.Border(bottom: pw.BorderSide(width: 0.5, color: PdfColors.grey))),
          cellAlignment: pw.Alignment.centerLeft,
          cellAlignments: {3: pw.Alignment.centerRight, 4: pw.Alignment.centerRight, 5: pw.Alignment.centerRight},
        ),
        pw.Padding(padding: const pw.EdgeInsets.all(10)),
        pw.Text('Total des lignes cumulées : ${logs.length}'),
      ],
    ));
    return doc.save();
  }

  static Future<Uint8List> pdfAnalyse({
    required String inventaire,
    required String emplacement,
    required double? avant,
    required double? apres,
    required int positifs,
    required int negatifs,
    required int corrects,
    Uint8List? graphique,
    bool avantVisible = true,
    bool ecartsConnus = true,
  }) {
    final total = positifs + negatifs + corrects;
    String pct(int n) => '${(total > 0 ? n / total * 100 : 0).toStringAsFixed(1)}%';
    // 5.1.0 : valeur non calculable (quantité non communiquée par le serveur) → « — » et pas d'écart.
    final ecart = ecartsConnus && avant != null && apres != null ? apres - avant : null;
    final doc = pw.Document();
    doc.addPage(pw.Page(
      pageFormat: PdfPageFormat.a4,
      build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Header(level: 0, text: 'Rapport d\'Analyse d\'Inventaire', textStyle: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 10),
        pw.Text('Inventaire: $inventaire'),
        pw.Text('Emplacement: $emplacement'),
        pw.Divider(height: 20, thickness: 1),
        pw.Header(level: 1, text: 'Valorisation de l\'inventaire'),
        pw.Text('Valeur Avant: ${!avantVisible ? '***' : avant == null ? 'non communiquée' : _monnaie.format(avant)}'),
        pw.Text('Valeur Après: ${apres == null ? 'non communiquée' : _monnaie.format(apres)}'),
        if (ecart != null)
          pw.Text('Écart Total: ${_monnaie.format(ecart)}', style: pw.TextStyle(color: ecart >= 0 ? PdfColors.green : PdfColors.red, fontWeight: pw.FontWeight.bold))
        else
          pw.Text('Écarts non calculables : stock théorique ou quantité déjà comptée non communiqués par le serveur.'),
        pw.SizedBox(height: 20),
        if (ecartsConnus) ...[
        pw.Header(level: 1, text: 'Répartition des Écarts (Quantité d\'articles)'),
        if (graphique != null) pw.Center(child: pw.SizedBox(width: 250, height: 250, child: pw.Image(pw.MemoryImage(graphique)))),
        pw.SizedBox(height: 20),
        pw.TableHelper.fromTextArray(
          headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold),
          cellStyle: const pw.TextStyle(fontSize: 9),
          cellAlignments: {0: pw.Alignment.centerLeft, 1: pw.Alignment.centerRight, 2: pw.Alignment.centerRight},
          columnWidths: {0: const pw.FlexColumnWidth(2.5), 1: const pw.FlexColumnWidth(1), 2: const pw.FlexColumnWidth(1)},
          border: pw.TableBorder.all(color: PdfColors.grey700, width: 0.5),
          headerDecoration: const pw.BoxDecoration(color: PdfColors.grey300),
          data: [
            ['Catégorie', 'Nombre d\'articles', 'Pourcentage'],
            ['Écarts Positifs', '$positifs', pct(positifs)],
            ['Écarts Négatifs', '$negatifs', pct(negatifs)],
            ['Stocks Corrects', '$corrects', pct(corrects)],
          ],
        ),
        ],
      ]),
    ));
    return doc.save();
  }
}

/// Montant en francs CFA (« −142 000 F »), espaces insécables comme fr_FR.
String francs(num v, {bool signeExplicite = false}) {
  final n = NumberFormat.decimalPattern('fr_FR').format(v.abs().round());
  final s = v < 0 ? '−' : (signeExplicite && v > 0 ? '+' : '');
  return '$s$n F';
}
