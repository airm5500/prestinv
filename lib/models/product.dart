// lib/models/product.dart

/// Message quand les écarts ne sont pas calculables (5.1.0).
const texteEcartsNonCalculables =
    'Écarts non calculables : le serveur ne communique pas à ce compte le stock théorique ou la quantité déjà comptée.';

/// 5.1.0 — cumul et quantité déjà comptée non communiquée : explication du choix « Remplacer » seul.
const texteRemplacerSeul = 'La quantité déjà comptée n\'est pas communiquée par le serveur : seul « Remplacer » est possible.';

/// Texte d'une quantité : la valeur, sinon [absent] (quantité non communiquée par le serveur — jamais « 0 »).
String qteTexte(int? q, [String absent = '—']) => q == null ? absent : '$q';

/// 5.1.0 (demande 75) — colonnes d'un document (PDF / CSV / tableau) réellement montrables : une colonne n'est
/// montrée que si le réglage le permet ET que la valeur est communiquée pour CHAQUE ligne (sinon elle serait
/// trompeuse) ; l'écart et sa valeur demandent les deux quantités.
class ColonnesQuantites {
  final bool theo;
  final bool compte;
  final bool ecart;
  const ColonnesQuantites({required this.theo, required this.compte, required this.ecart});

  factory ColonnesQuantites.pour(Iterable<Product> ps, {bool theoVisible = true, bool compteVisible = true}) {
    final theoConnu = ps.every((p) => p.stockTheoriqueConnu);
    final compteConnu = ps.every((p) => p.dejaCompteConnu);
    return ColonnesQuantites(theo: theoVisible && theoConnu, compte: compteVisible && compteConnu, ecart: theoConnu && compteConnu);
  }
}

class Product {
  final int id;
  final String produitCip;
  final String produitName;
  final double produitPrixAchat;
  final double produitPrixUni;
  /// Stock théorique. 5.1.0 (demande 75) : null = NON COMMUNIQUÉ — le serveur n'envoie pas le champ
  /// `quantiteInitiale` à un compte sans le privilège P_INVENTAIRE_VOIR_STOCK_THEORIQUE. Jamais lu comme 0.
  final int? quantiteInitiale;

  /// Quantité déjà comptée. 5.1.0 (demande 75) : null = NON COMMUNIQUÉE — le serveur n'envoie pas le champ
  /// `quantiteSaisie` à un compte sans le privilège P_INVENTAIRE_VOIR_DEJA_COMPTE. Jamais lue comme 0.
  /// Une saisie faite sur l'appareil la remplit (quantité connue de l'opérateur).
  int? quantiteSaisie;
  bool isSynced;
  final String? dtUpdated; // Nouveau champ pour la date de mise à jour
  String? locationLabel;

  /// 4.16.1 (demande serveur 50) — auteur de la dernière saisie (`auteurLogin`, `auteurNom` des routes
  /// ws/inventaires/details*) ; null : serveur plus ancien, ou ligne jamais saisie.
  final String? auteurLogin;
  final String? auteurNom;

  /// 5.3.0 — commentaire de la ligne (`str_COMMENTAIRE`, retour du pharmacien du 13/12, serveur V8.5.9) : texte
  /// ENREGISTRÉ par le serveur (jamais celui saisi), vide = pas de commentaire. null = champ ABSENT de la ligne
  /// (serveur ancien, ou route de lecture sans le champ — demande 83) : l'icône « note » est masquée.
  String? commentaire;

  /// Nom à afficher (« compté par … ») : nom complet, sinon identifiant ; null si inconnu.
  String? get auteur {
    final n = (auteurNom ?? '').trim();
    if (n.isNotEmpty) return n;
    final l = (auteurLogin ?? '').trim();
    return l.isEmpty ? null : l;
  }

  /// Stock théorique communiqué par le serveur ?
  bool get stockTheoriqueConnu => quantiteInitiale != null;

  /// Quantité déjà comptée communiquée (ou saisie sur l'appareil) ?
  bool get dejaCompteConnu => quantiteSaisie != null;

  /// Écart (compté − théorique) ; null si l'une des deux quantités n'est pas communiquée.
  int? get ecart {
    final s = quantiteSaisie, i = quantiteInitiale;
    return s == null || i == null ? null : s - i;
  }

  /// Écart connu et non nul.
  bool get aUnEcart {
    final e = ecart;
    return e != null && e != 0;
  }

  /// Compté (date de comptage du serveur) mais quantité non communiquée par le serveur.
  bool get compteQuantiteMasquee => dtUpdated != null && quantiteSaisie == null;

  Product({
    required this.id,
    required this.produitCip,
    required this.produitName,
    required this.produitPrixAchat,
    required this.produitPrixUni,
    required this.quantiteInitiale,
    required this.quantiteSaisie,
    this.isSynced = true,
    this.dtUpdated,
    this.locationLabel,
    this.auteurLogin,
    this.auteurNom,
    this.commentaire,
  });

  factory Product.fromJson(Map<String, dynamic> json) {
    return Product(
      id: (json['id'] as num).toInt(),
      produitCip: '${json['produitCip'] ?? ''}',
      produitName: '${json['produitName'] ?? ''}',
      produitPrixAchat: (json['produitPrixAchat'] as num?)?.toDouble() ?? 0.0,
      produitPrixUni: (json['produitPrixUni'] as num?)?.toDouble() ?? 0.0,
      quantiteInitiale: _quantite(json, 'quantiteInitiale'),
      quantiteSaisie: _quantite(json, 'quantiteSaisie'),
      isSynced: json['isSynced'] is bool ? json['isSynced'] as bool : true,
      dtUpdated: json['dtUpdated']?.toString(), // Récupération de la date
      locationLabel: json['locationLabel']?.toString(),
      auteurLogin: json['auteurLogin'] is String ? json['auteurLogin'] as String : null,
      auteurNom: json['auteurNom'] is String ? json['auteurNom'] as String : null,
      commentaire: commentaireDe(json),
    );
  }

  /// 5.3.0 — commentaire d'une ligne, lu de façon tolérante : `str_COMMENTAIRE` (route `v1/inventaire/detail`),
  /// `commentaire` / `strCOMMENTAIRE` (forme que prendrait le champ ajouté aux routes `ws/inventaires/details*`,
  /// demande 83). Champ absent : null (icône masquée) ; présent mais null : « » (pas de commentaire).
  static String? commentaireDe(Map json) {
    for (final cle in const ['str_COMMENTAIRE', 'commentaire', 'strCOMMENTAIRE', 'strCommentaire']) {
      if (!json.containsKey(cle)) continue;
      final v = json[cle];
      return v is String ? v : '';
    }
    return null;
  }

  /// 5.1.0 (demande 75) : champ ABSENT → null (non communiqué) ; champ présent mais null ou illisible → 0,
  /// comme avant (ancien serveur).
  static int? _quantite(Map<String, dynamic> json, String cle) {
    if (!json.containsKey(cle)) return null;
    final v = json[cle];
    return v is num ? v.toInt() : 0;
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'produitCip': produitCip,
      'produitName': produitName,
      'produitPrixAchat': produitPrixAchat,
      'produitPrixUni': produitPrixUni,
      // Champ non communiqué : absent du cache aussi (jamais réécrit en 0).
      if (quantiteInitiale != null) 'quantiteInitiale': quantiteInitiale,
      if (quantiteSaisie != null) 'quantiteSaisie': quantiteSaisie,
      'isSynced': isSynced,
      'dtUpdated': dtUpdated,
      'locationLabel': locationLabel,
      if (auteurLogin != null) 'auteurLogin': auteurLogin,
      if (auteurNom != null) 'auteurNom': auteurNom,
      if (commentaire != null) 'str_COMMENTAIRE': commentaire,
    };
  }
}