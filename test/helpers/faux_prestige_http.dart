// Faux serveur HTTP Prestige (routes /api/v1/ws/inventaires/*) pour les tests d'écrans :
// mêmes formes de réponse que ErpRessource / InventaireServiceImpl, état des quantités en mémoire.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class FauxProduit {
  final int id;
  final String cip;
  final String nom;
  final String rayon;
  final int theorique;
  int saisi;
  String? dtUpdated;

  /// EAN-13 (reconnu par la recherche du serveur, absent de la réponse comme sur le vrai serveur).
  final String? ean;

  /// Auteur de la dernière quantité posée par la route « avec auteur ».
  String? auteur;

  /// 5.3.0 — commentaire de la ligne en base (`str_COMMENTAIRE`, null = aucun).
  String? commentaire;
  FauxProduit(this.id, this.cip, this.nom, this.rayon, this.theorique, {int? saisi, this.ean}) : saisi = saisi ?? theorique;

  /// Même produit dans un AUTRE inventaire (ligne [nouvelId], jamais comptée).
  FauxProduit copie(int nouvelId) => FauxProduit(nouvelId, cip, nom, rayon, theorique, ean: ean);

  Map<String, dynamic> toJson() => {
        'id': id,
        'produitCip': cip,
        'produitName': nom,
        'produitPrixAchat': 100,
        'produitPrixUni': 150,
        'quantiteInitiale': theorique,
        'quantiteSaisie': saisi,
        'dtUpdated': dtUpdated,
      };
}

/// 4.15 — Inventaire créé pendant le test : ses propres lignes (copies des produits du catalogue, jamais
/// comptées), retenues ou non (bool_INVENTAIRE), comme sur le serveur.
class FauxInventaireCree {
  final List<FauxProduit> lignes;

  /// Ligne d'inventaire → produit du catalogue (lg_FAMILLE_ID « F<id> »).
  final Map<int, int> produitDe;

  /// Lignes retenues (bool_INVENTAIRE = 1).
  final Set<int> retenues;
  FauxInventaireCree(this.lignes, this.produitDe, this.retenues);

  List<FauxProduit> get lignesRetenues => lignes.where((l) => retenues.contains(l.id)).toList();
}

class FauxPrestige {
  final List<FauxProduit> produits = [];
  final Map<String, String> rayons = {'R1': 'RAYON UN', 'R2': 'RAYON DEUX'};

  /// Inventaires ouverts renvoyés par GET /ws/inventaires.
  Map<String, String> inventaires = {'INV1': 'Inventaire test'};

  /// Panne réseau totale (toutes les requêtes échouent comme un serveur injoignable).
  bool injoignable = false;

  /// Routes qui échouent en réseau (fin de chemin, ex. 'detailsAllTouched').
  final Set<String> routesInjoignables = {};

  /// Codes HTTP forcés par fin de chemin (ex. {'detailsAll': 401}).
  final Map<String, int> codes = {};

  /// Délai de réponse de chaque requête (réseau lent).
  Duration delai = Duration.zero;

  /// Délai par fin de chemin (ex. {'detailsAllTouched': 12 s}).
  final Map<String, Duration> delais = {};

  /// Si posé, les PUT attendent ce Completer (pour contrôler l'ordre exact).
  Completer<void>? verrouPut;

  final List<(int, int)> puts = [];
  final List<String> appels = [];

  /// 5.2.0 — volume des listes de lignes renvoyées (routes details*) : lignes et octets (tests de performance).
  int lignesEnvoyees = 0;
  int octetsEnvoyes = 0;

  /// Quantités reçues par POST /inventaire/ligne/quantite (route qui enregistre l'auteur).
  final List<(int, int)> postsQuantite = [];

  /// Demandes de création reçues (libellé, type).
  final List<(String, String)> creations = [];

  /// 4.14.1 : `valeurs` de chaque demande de création (null : absentes = tous les produits).
  final List<List<String>?> creationsValeurs = [];

  /// Emplacements de l'officine (GET /referentiel-article/zones-geographiques) en plus des rayons.
  final Map<String, String> autresEmplacements = {'R3': 'RESERVE'};

  /// Route POST /inventaire/ligne/quantite absente (ancien serveur : 404).
  bool sansRouteLigneQuantite = false;

  // --- 5.3.0 : commentaire par ligne (serveur V8.5.9, commit 66ddec54b) et demande 82 ---

  /// Serveur avec le commentaire de ligne : `POST inventaire/ligne/commentaire`, `GET inventaire/detail`
  /// (`str_COMMENTAIRE` de chaque ligne, filtre `str_TYPE=COMMENTE`). Faux : routes absentes (404 HTML).
  bool commentaires = false;

  /// Demande 83 : `str_COMMENTAIRE` aussi dans les lignes des routes `ws/inventaires/details*`.
  bool commentaireDansLignes = false;

  /// Inventaire clôturé : `ligne/commentaire` répond 409.
  bool inventaireCloture = false;

  /// Lignes supprimées sur le poste : `ligne/commentaire` répond 404 JSON.
  final Set<int> lignesSupprimees = {};

  /// Commentaires reçus (ligne, texte tel qu'envoyé).
  final List<(int, String)> commentairesRecus = [];

  /// 5.3.1 — Demande 83 livrée (« demande 85 » côté serveur) : `capacites.commentaireLigne: true` à la connexion.
  bool capaciteCommentaireLigne = false;

  /// 5.3.1 — Comportement réel du serveur (base utf8 sur 3 octets) : emojis retirés (200), texte fait d'emojis seuls
  /// → 400 {success:false, errors:…}, commentaire existant gardé. Faux : emojis gardés (ancien comportement).
  bool emojisRetires = true;

  /// Refus 400 reçus (emojis seuls).
  int refus400Emojis = 0;

  /// Réponse forcée de `ligne/commentaire` pour une ligne (le texte est quand même noté dans [commentairesRecus]).
  final Map<int, http.Response> reponsesCommentaire = {};

  /// Même filtre que le serveur (demande 85) : hors BMP, demi-codes, liant, sélecteurs, U+20E3 et caractères de
  /// format invisibles remplacés par une espace (les espaces sont ensuite réduites par [normaliserCommentaire]).
  static String retirerEmojisServeur(String t) {
    bool retire(int r) =>
        r > 0xFFFF ||
        (r >= 0xD800 && r <= 0xDFFF) ||
        (r >= 0x200B && r <= 0x200F) ||
        (r >= 0x2060 && r <= 0x2064) ||
        r == 0xFEFF ||
        (r >= 0xFE00 && r <= 0xFE0F) ||
        r == 0x20E3;
    return String.fromCharCodes(t.runes.map((r) => retire(r) ? 0x20 : r));
  }

  /// Demande 82 livrée (branche PRES-/demande82-cumul-inventaire) : `capacites.cumulServeur` à la connexion, mode
  /// « ajouter » + clé sur `ligne/quantite`, `droitsInventaire` dans `GET user/droits`.
  bool cumulServeur82 = false;

  /// Serveur qui a annoncé la demande 82 mais refuse le mode (400 MODE_INVALIDE) : l'application revient au total.
  bool modeInvalide82 = false;

  /// Les N prochaines réponses « ajouter » se perdent APRÈS l'addition (Wi-Fi coupé).
  int ajoutsReponsePerdue = 0;

  /// Saisies « ajouter » reçues (ligne, quantité, clé).
  final List<(int, int, String)> ajoutsRecus = [];
  final Map<String, (String, int)> _clesAjout = {};

  /// Même normalisation que le serveur (CommentairesInventaire.normaliser) : une ligne, espaces réduits, 255
  /// caractères (points de code) au plus ; vide → null.
  static String? normaliserCommentaire(String? t) {
    if (t == null) return null;
    var r = t.replaceAll(RegExp(r'[\x00-\x1F\x7F\u2028\u2029]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (r.isEmpty) return null;
    final points = r.runes.toList();
    if (points.length > 255) r = String.fromCharCodes(points.take(255)).trim();
    return r;
  }

  /// Création : réponse forcée (corps JSON) ; null = succès.
  Map<String, dynamic>? reponseCreation;

  /// Création : la réponse se perd (réseau coupé APRÈS que le serveur a créé l'inventaire).
  bool creationReponsePerdue = false;

  // --- 4.15 : routes récentes et inventaires limités aux produits ---

  /// Serveur à jour (branche des demandes mobiles) : `rayons/etat`, versement en lot, `lgInventaireId`
  /// dans la réponse de création, `droits` / `role` dans la réponse de connexion.
  bool routesRecentes = false;

  /// Ancien serveur sans `POST /inventaire/lignes/retenue` (404).
  bool sansRouteRetenue = false;

  // --- 5.1.0 (demande 75, réponse du serveur du 30/11) ---

  /// Droits d'inventaire du compte envoyés dans `droits` de `POST user/auth` (null partout : serveur ancien,
  /// champs absents). Faux : le serveur MASQUE le champ correspondant des lignes (`quantiteInitiale` sans
  /// `voirStockTheorique`, `quantiteSaisie` sans `voirDejaCompte`) — champ ABSENT, jamais 0.
  bool? voirStockTheorique;
  bool? voirDejaCompte;
  bool? cumulQuantite;

  /// Objet `droits` de la connexion (5.1.0) : vide si serveur ancien.
  Map<String, dynamic> get droitsInventaire => {
        if (voirStockTheorique != null) 'voirStockTheorique': voirStockTheorique,
        if (voirDejaCompte != null) 'voirDejaCompte': voirDejaCompte,
        if (cumulQuantite != null) 'cumulQuantite': cumulQuantite,
      };

  /// Serveur du 30/11 : pose les trois droits d'un coup (et les routes récentes, `creerInventaire` compris).
  void droitsServeur({required bool stock, required bool dejaCompte, bool cumul = false}) {
    routesRecentes = true;
    voirStockTheorique = stock;
    voirDejaCompte = dejaCompte;
    cumulQuantite = cumul;
  }

  /// Inventaires créés pendant le test (identifiant → lignes propres).
  final Map<String, FauxInventaireCree> crees = {};

  /// `bool_INVENTAIRE` de chaque demande de création (null : absent → 1).
  final List<int?> creationsRetenue = [];

  /// Demandes reçues par `POST /inventaire/lignes/retenue` (inventaire, produits).
  final List<(String, List<String>)> retenues = [];

  /// Demandes reçues par `POST /inventaire/{id}/versement` (corps décodé).
  final List<Map<String, dynamic>> versementsLot = [];

  /// Noms complets des auteurs de saisie (demande 50), par identifiant.
  final Map<String, String> nomsAuteurs = {'admin': 'Awa Kouassi'};

  /// Demandes de création reçues avec `produits` (demande 46).
  final List<List<String>> creationsProduits = [];

  /// Versement en lot : les N prochaines réponses se perdent APRÈS l'enregistrement (réseau coupé).
  int versementsReponsePerdue = 0;

  /// Clés de versement déjà vues : (inventaire, empreinte du contenu, rapport).
  final Map<String, (String, String, Map<String, dynamic>)> _cles = {};

  /// Lignes RETENUES d'un inventaire (celles que lisent la saisie, les écarts, la clôture).
  List<FauxProduit> lignesDe(String? inventaire) => crees[inventaire]?.lignesRetenues ?? produits;

  FauxProduit? _ligne(int? id) {
    if (id == null) return null;
    final p = produits.where((p) => p.id == id).firstOrNull;
    if (p != null) return p;
    for (final c in crees.values) {
      final l = c.lignes.where((l) => l.id == id).firstOrNull;
      if (l != null) return l;
    }
    return null;
  }

  FauxPrestige({int nombre = 60}) {
    for (var i = 1; i <= nombre; i++) {
      produits.add(FauxProduit(1000 + i, '3400${i.toString().padLeft(9, '0')}', 'PRODUIT ${i.toString().padLeft(3, '0')}', i.isEven ? 'R2' : 'R1', i % 7));
    }
  }

  FauxProduit produit(int id) => produits.firstWhere((p) => p.id == id);

  MockClient get client => MockClient(_traiter);

  Future<http.Response> _traiter(http.Request req) async {
    final chemin = req.url.path;
    final fin = chemin.split('/').last;
    appels.add('${req.method} $fin');
    if (delai > Duration.zero) await Future<void>.delayed(delai);
    final d = delais[fin];
    if (d != null) await Future<void>.delayed(d);
    // Wi-Fi perdu, serveur hors de portée : cas 1 « Serveur injoignable » (comme une connexion refusée,
    // FauxServeurPrestige.couper). Prestige non déployé (404 de Payara) : FauxServeurPrestige.nonDeploye.
    if (injoignable || routesInjoignables.contains(fin)) throw const SocketException('Network is unreachable');
    final code = codes[fin];
    if (code != null) return http.Response('', code);
    final q = req.url.queryParameters;
    final query = (q['query'] ?? '').toLowerCase();
    bool correspond(FauxProduit p) =>
        query.isEmpty || p.cip.contains(query) || p.nom.toLowerCase().contains(query) || (p.ean != null && p.ean!.startsWith(query));
    final lignes = lignesDe(q['idInventaire']);
    List<FauxProduit> touches() => lignes.where((p) => p.dtUpdated != null).toList();
    // Serveur à jour (demande 50) : auteur de la dernière saisie (identifiant, nom), absent sur une ligne jamais saisie.
    Map<String, dynamic> ligneJson(FauxProduit p) => {
          ...p.toJson(),
          if (routesRecentes && p.auteur != null) ...{'auteurId': 'U-${p.auteur}', 'auteurLogin': p.auteur, 'auteurNom': nomsAuteurs[p.auteur] ?? p.auteur},
          if (commentaireDansLignes) 'str_COMMENTAIRE': p.commentaire ?? '',
        }
          // 5.1.0 : champ masqué par le serveur = ABSENT de la ligne.
          ..removeWhere((k, _) => (k == 'quantiteInitiale' && voirStockTheorique == false) || (k == 'quantiteSaisie' && voirDejaCompte == false));
    // 5.2.0 : pagination des routes details* comme le serveur (InventaireServiceImpl : `page` = première ligne,
    // `maxResult` = nombre de lignes, appliqués seulement si les deux sont donnés).
    final page = int.tryParse(q['page'] ?? ''), maxResult = int.tryParse(q['maxResult'] ?? '');
    http.Response liste(Iterable<FauxProduit> ps) {
      final retenues = page != null && maxResult != null ? ps.skip(page).take(maxResult) : ps;
      final corps = utf8.encode(json.encode(retenues.map(ligneJson).toList()));
      lignesEnvoyees += retenues.length;
      octetsEnvoyes += corps.length;
      return http.Response.bytes(corps, 200, headers: {'content-type': 'application/json; charset=utf-8'});
    }

    if (req.method == 'POST' && fin == 'commentaire' && chemin.endsWith('ligne/commentaire')) {
      if (!commentaires) return http.Response('<html>Not Found</html>', 404, headers: {'content-type': 'text/html'});
      final b = json.decode(req.body) as Map<String, dynamic>;
      final id = int.tryParse('${b['lg_INVENTAIRE_FAMILLE_ID']}');
      final p = _ligne(id);
      if (p == null || lignesSupprimees.contains(id)) {
        return http.Response.bytes(utf8.encode(json.encode({'success': false, 'errors': "Cette ligne d'inventaire n'existe plus."})), 404,
            headers: {'content-type': 'application/json; charset=utf-8'});
      }
      if (inventaireCloture) {
        return http.Response.bytes(
            utf8.encode(json.encode({'success': false, 'errors': "Cet inventaire est clôturé : le commentaire n'a pas été enregistré."})), 409,
            headers: {'content-type': 'application/json; charset=utf-8'});
      }
      final texte = '${b['str_COMMENTAIRE'] ?? ''}';
      commentairesRecus.add((p.id, texte));
      if (reponsesCommentaire[p.id] case final forcee?) return forcee;
      if (emojisRetires && normaliserCommentaire(texte) != null && normaliserCommentaire(retirerEmojisServeur(texte)) == null) {
        refus400Emojis++;
        return http.Response.bytes(
            utf8.encode(json.encode({'success': false, 'errors': 'Les émojis et symboles spéciaux ne sont pas acceptés dans le commentaire.'})), 400,
            headers: {'content-type': 'application/json; charset=utf-8'});
      }
      p.commentaire = normaliserCommentaire(emojisRetires ? retirerEmojisServeur(texte) : texte);
      return http.Response.bytes(utf8.encode(json.encode({'success': true, 'str_COMMENTAIRE': p.commentaire ?? ''})), 200,
          headers: {'content-type': 'application/json; charset=utf-8'});
    }
    if (req.method == 'GET' && fin == 'detail' && chemin.endsWith('inventaire/detail')) {
      if (!commentaires) return http.Response('<html>Not Found</html>', 404, headers: {'content-type': 'text/html'});
      final ls = lignesDe(q['lg_INVENTAIRE_ID']);
      final type = (q['str_TYPE'] ?? '').toUpperCase();
      final choisies = type == 'COMMENTE' ? ls.where((p) => (p.commentaire ?? '').isNotEmpty).toList() : ls;
      final debut = int.tryParse(q['start'] ?? '') ?? 0, limite = int.tryParse(q['limit'] ?? '') ?? 10;
      return http.Response.bytes(
          utf8.encode(json.encode({
            'total': choisies.length,
            'results': [
              for (final p in choisies.skip(debut).take(limite))
                {
                  'lg_INVENTAIRE_FAMILLE_ID': p.id,
                  'lg_INVENTAIRE_ID': q['lg_INVENTAIRE_ID'],
                  'int_CIP': p.cip,
                  'str_COMMENTAIRE': p.commentaire ?? '',
                  'str_NAME': p.nom,
                  'int_NUMBER_AVAILABLE': p.saisi,
                  'bool_COMPTE': p.dtUpdated != null,
                },
            ],
          })),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'});
    }
    if (req.method == 'GET' && fin == 'droits' && chemin.endsWith('user/droits')) {
      if (!cumulServeur82) return http.Response('<html>Not Found</html>', 404, headers: {'content-type': 'text/html'});
      return http.Response(json.encode({'success': true, 'droitsInventaire': {'creerInventaire': true, ...droitsInventaire}}), 200);
    }
    if (req.method == 'POST' && fin == 'quantite') {
      if (sansRouteLigneQuantite) return http.Response('', 404);
      if (verrouPut != null) await verrouPut!.future;
      final b = json.decode(req.body) as Map<String, dynamic>;
      final id = int.tryParse('${b['lg_INVENTAIRE_FAMILLE_ID']}');
      final quantite = (b['int_NUMBER'] as num?)?.toInt();
      // Demande 82 A (serveur à jour) ; un serveur plus ancien IGNORE `mode` (il remplacerait) : l'application ne
      // l'envoie donc qu'à un serveur qui l'annonce.
      final mode = '${b['mode'] ?? ''}'.trim().toLowerCase();
      if ((cumulServeur82 || modeInvalide82) && mode.isNotEmpty && mode != 'remplacer') {
        if (mode != 'ajouter' || modeInvalide82) return http.Response(json.encode({'success': 0, 'code': 'MODE_INVALIDE', 'errors': 'Mode attendu : ajouter ou remplacer.'}), 400);
        final cle = '${b['cle'] ?? ''}'.trim();
        if (cle.length < 16 || cle.length > 64) return http.Response(json.encode({'success': 0, 'code': 'CLE_INVALIDE'}), 400);
        if (quantite == null || quantite < 0) return http.Response(json.encode({'success': 0, 'errors': 'Quantite invalide.'}), 200);
        final p = _ligne(id);
        if (p == null) return http.Response(json.encode({'success': 0, 'errors': "Cette ligne d'inventaire n'existe plus."}), 200);
        final empreinte = 'ligne|${p.id}|$quantite';
        final deja = _clesAjout[cle];
        if (deja != null) {
          if (deja.$1 != empreinte) return http.Response(json.encode({'success': 0, 'code': 'CLE_REUTILISEE'}), 409);
          return http.Response(
              json.encode({'success': 1, 'id': p.id, 'ajoute': quantite, 'dejaTraite': true, if (voirDejaCompte != false) 'quantite': deja.$2}), 200);
        }
        ajoutsRecus.add((p.id, quantite, cle));
        p
          ..saisi = p.dtUpdated == null ? quantite : p.saisi + quantite
          ..dtUpdated = '2026-12-15T10:00:00'
          ..auteur = 'admin';
        _clesAjout[cle] = (empreinte, p.saisi);
        if (ajoutsReponsePerdue > 0) {
          ajoutsReponsePerdue--;
          throw const SocketException('Connection reset');
        }
        return http.Response(json.encode({'success': 1, 'id': p.id, 'ajoute': quantite, 'dejaTraite': false, if (voirDejaCompte != false) 'quantite': p.saisi}), 200);
      }
      if (quantite == null || quantite < 0) return http.Response(json.encode({'success': 0, 'errors': 'Quantite invalide.'}), 200);
      final p = _ligne(id);
      if (p == null) return http.Response(json.encode({'success': 0, 'errors': "Cette ligne d'inventaire n'existe plus."}), 200);
      postsQuantite.add((p.id, quantite));
      p
        ..saisi = quantite
        ..dtUpdated = '2026-10-13T10:00:00'
        ..auteur = 'admin';
      return http.Response(json.encode({'success': 1, 'int_NUMBER': quantite}), 200);
    }
    if (req.method == 'POST' && fin == 'creation') {
      final b = json.decode(req.body) as Map<String, dynamic>;
      final nom = '${b['str_NAME'] ?? ''}'.trim();
      final type = '${b['str_TYPE_TRANSACTION'] ?? ''}'.trim();
      creations.add((nom, type));
      final brut = b['valeurs'];
      final valeurs = brut is List ? [for (final v in brut) '$v'] : null;
      creationsValeurs.add(valeurs);
      final retenue = (b['bool_INVENTAIRE'] as num?)?.toInt();
      creationsRetenue.add(retenue);
      if (reponseCreation != null) return http.Response.bytes(utf8.encode(json.encode(reponseCreation)), 200);
      if (nom.isEmpty) return http.Response(json.encode({'success': 0, 'message': 'Indiquez un libelle pour cet inventaire.'}), 200);
      if (type.isEmpty) return http.Response(json.encode({'success': 0, 'message': "Choisissez un type d'inventaire."}), 200);
      // Comme createInventaireMultiCriteres : sans valeur → tous les produits ; sinon ceux des emplacements.
      final filtre = valeurs?.where((v) => v.isNotEmpty && v != '0' && v != '%%').toSet() ?? const <String>{};
      // Serveur à jour (demande 46) : `produits` → ces produits seulement (dans le critère), lignes retenues, une
      // transaction ; `inconnus` dans la réponse. Serveur plus ancien : le champ est ignoré.
      final demandes = b['produits'] is List ? [for (final e in b['produits'] as List) '$e'] : null;
      if (routesRecentes && demandes != null && demandes.isNotEmpty) {
        creationsProduits.add(demandes);
        if (demandes.length > 500) return http.Response(json.encode({'success': 0, 'message': '500 produits au plus par inventaire.'}), 413);
        final inconnus = <String>[];
        final choisis = <FauxProduit>[];
        for (final d in demandes) {
          final p = produits.where((p) => 'F${p.id}' == d || p.cip == d || p.ean == d).firstOrNull;
          if (p == null || (filtre.isNotEmpty && !filtre.contains(p.rayon))) {
            inconnus.add(d);
          } else if (!choisis.contains(p)) {
            choisis.add(p);
          }
        }
        if (choisis.isEmpty) {
          return http.Response.bytes(
              utf8.encode(json.encode({'success': 0, 'inconnus': inconnus, 'message': "Aucun inventaire n'a ete cree : aucun des produits n'a ete retrouve."})), 200);
        }
        final id = 'NEW${creations.length}';
        inventaires = {id: nom, ...inventaires};
        final base = 100000 * creations.length;
        final copies = [for (final p in choisis) p.copie(base + p.id)];
        crees[id] = FauxInventaireCree(copies, {for (final p in choisis) base + p.id: p.id}, {for (final c in copies) c.id});
        return http.Response.bytes(
            utf8.encode(json.encode({
              'inconnus': inconnus,
              'success': 1,
              'lignes': choisis.length,
              'nombre': '${choisis.length} article(s) inventorie(s)',
              'lgInventaireId': id,
              'libelle': nom,
            })),
            200);
      }
      final inclus = filtre.isEmpty ? produits : produits.where((p) => filtre.contains(p.rayon)).toList();
      if (inclus.isEmpty) return http.Response(json.encode({'success': 0, 'message': "Aucun inventaire n'a ete cree."}), 200);
      // Le plus récent en tête (ORDER BY dtCREATED DESC).
      final id = 'NEW${creations.length}';
      inventaires = {id: nom, ...inventaires};
      final base = 100000 * creations.length;
      final copies = [for (final p in inclus) p.copie(base + p.id)];
      crees[id] = FauxInventaireCree(copies, {for (final p in inclus) base + p.id: p.id}, retenue == 0 ? {} : {for (final c in copies) c.id});
      if (creationReponsePerdue) throw const SocketException('Connection reset');
      return http.Response.bytes(
          utf8.encode(json.encode({
            'success': 1,
            'lignes': inclus.length,
            'nombre': '${inclus.length} article(s) inventorie(s)',
            if (routesRecentes) 'lgInventaireId': id,
            if (routesRecentes) 'libelle': nom,
          })),
          200);
    }
    if (req.method == 'POST' && fin == 'retenue' && chemin.endsWith('lignes/retenue')) {
      if (sansRouteRetenue) return http.Response('', 404);
      final b = json.decode(req.body) as Map<String, dynamic>;
      final inv = '${b['lg_INVENTAIRE_ID'] ?? ''}';
      final ps = [for (final e in (b['produits'] as List? ?? const [])) '$e'];
      final ids = [for (final e in (b['ids'] as List? ?? const [])) '$e'];
      if (ps.isNotEmpty || inv.isNotEmpty) retenues.add((inv, ps));
      final c = crees[inv];
      var count = 0;
      if (c != null) {
        for (final e in c.produitDe.entries) {
          if (ps.contains('F${e.value}') || ids.contains('${e.key}')) {
            c.retenues.add(e.key);
            count++;
          }
        }
      } else if (inventaires.containsKey(inv)) {
        count = produits.where((p) => ps.contains('F${p.id}') || ids.contains('${p.id}')).length;
      }
      if (count == 0) return http.Response(json.encode({'success': 0, 'errors': 'Aucun article a traiter.'}), 200);
      return http.Response(json.encode({'success': 1, 'count': count, 'errors': "$count article(s) ajoute(s) a l'inventaire."}), 200);
    }
    if (req.method == 'GET' && fin == 'etat' && chemin.endsWith('/rayons/etat')) {
      if (!routesRecentes) return http.Response('', 404);
      final segs = req.url.pathSegments;
      final inv = segs[segs.length - 3];
      if (!inventaires.containsKey(inv) && !crees.containsKey(inv)) {
        return http.Response(json.encode({'success': 0, 'code': 'INVENTAIRE_INCONNU'}), 410);
      }
      final c = crees[inv];
      final toutes = c?.lignes ?? produits;
      final retenuesInv = lignesDe(inv).map((p) => p.id).toSet();
      final ids = <String>[];
      // Demande 47 : seulement les rayons qui ont des lignes à compter (HAVING … > 0).
      for (final p in toutes.where((p) => retenuesInv.contains(p.id))) {
        if (!ids.contains(p.rayon)) ids.add(p.rayon);
      }
      ids.sort((a, b) => (rayons[a] ?? a).compareTo(rayons[b] ?? b));
      return http.Response.bytes(
          utf8.encode(json.encode([
            for (final r in ids)
              () {
                final ls = toutes.where((p) => p.rayon == r && retenuesInv.contains(p.id)).toList();
                final comptes = ls.where((p) => p.dtUpdated != null).length;
                return {'rayonId': r, 'code': r, 'libelle': rayons[r] ?? autresEmplacements[r] ?? r, 'totalProduits': ls.length, 'comptes': comptes, 'restants': ls.length - comptes, 'derniereSaisie': null};
              }(),
          ])),
          200);
    }
    if (req.method == 'POST' && fin == 'versement') {
      if (!routesRecentes) return http.Response('', 404);
      final segs = req.url.pathSegments;
      final inv = segs[segs.length - 2];
      Map<String, dynamic> b;
      try {
        b = Map<String, dynamic>.from(json.decode(req.body) as Map);
      } catch (_) {
        return http.Response(json.encode({'success': 0, 'code': 'REQUETE_INVALIDE'}), 400);
      }
      versementsLot.add(b);
      final cle = '${b['cle'] ?? ''}';
      final mode = '${b['mode'] ?? ''}';
      final ls = b['lignes'];
      if (cle.isEmpty || ls is! List || (mode != 'ajouter' && mode != 'remplacer')) {
        return http.Response(json.encode({'success': 0, 'code': 'REQUETE_INVALIDE'}), 400);
      }
      if (ls.length > 500) return http.Response(json.encode({'success': 0, 'code': 'TROP_DE_LIGNES'}), 413);
      if (!inventaires.containsKey(inv) && !crees.containsKey(inv)) return http.Response(json.encode({'success': 0, 'code': 'INVENTAIRE_INCONNU'}), 410);
      final empreinte = '$mode|${json.encode(ls)}';
      final deja = _cles[cle];
      if (deja != null) {
        if (deja.$1 != inv || deja.$2 != empreinte) return http.Response(json.encode({'success': 0, 'code': 'CLE_REUTILISEE'}), 409);
        return http.Response.bytes(utf8.encode(json.encode({...deja.$3, 'dejaTraite': true})), 200);
      }
      final lignesInv = lignesDe(inv);
      final sortie = <Map<String, dynamic>>[];
      for (var i = 0; i < ls.length; i++) {
        final e = ls[i] as Map;
        final code = '${e['code'] ?? ''}'.trim();
        final q = e['quantite'];
        final r = <String, dynamic>{'index': i, 'code': code, 'quantite': q};
        if (code.isEmpty || q is! int || q < 0) {
          sortie.add({...r, 'statut': 'refuse', 'motif': 'Quantité invalide.'});
          continue;
        }
        final trouvees = lignesInv.where((p) => p.cip == code || p.ean == code).toList();
        if (trouvees.isEmpty) {
          sortie.add({...r, 'statut': 'inconnu'});
          continue;
        }
        if (trouvees.length > 1) {
          sortie.add({...r, 'statut': 'ambigu', 'lignesPossibles': [for (final t in trouvees) {'id': '${t.id}', 'cip': t.cip, 'libelle': t.nom}]});
          continue;
        }
        final p = trouvees.single;
        p.saisi = mode == 'ajouter' && p.dtUpdated != null ? p.saisi + q : q;
        p.dtUpdated = '2026-10-15T10:00:00';
        p.auteur = 'admin';
        sortie.add({...r, 'statut': 'ok', 'ligneId': '${p.id}', 'quantiteFinale': p.saisi});
      }
      final rapport = {'success': 1, 'dejaTraite': false, 'mode': mode, 'total': ls.length, 'lignes': sortie};
      _cles[cle] = (inv, empreinte, rapport);
      if (versementsReponsePerdue > 0) {
        versementsReponsePerdue--;
        throw const SocketException('Connection reset');
      }
      return http.Response.bytes(utf8.encode(json.encode(rapport)), 200);
    }
    if (req.method == 'PUT' && fin == 'details') {
      if (verrouPut != null) await verrouPut!.future;
      final b = json.decode(req.body) as Map<String, dynamic>;
      final id = (b['id'] as num).toInt();
      final quantite = (b['quantite'] as num).toInt();
      puts.add((id, quantite));
      final p = _ligne(id);
      if (p == null) return http.Response('', 500); // comme le serveur : NPE → 500
      p.saisi = quantite;
      p.dtUpdated = '2026-10-13T10:00:00';
      return http.Response('', 200);
    }
    switch (fin) {
      case 'inventaires':
        return http.Response.bytes(utf8.encode(json.encode([for (final e in inventaires.entries) {'id': e.key, 'libelle': e.value}])), 200);
      case 'rayons':
        // Comme fetchRayon : les rayons de TOUTES les lignes de l'inventaire (retenues ou non).
        final c = crees[q['idInventaire']];
        // Serveur à jour (demande 47) : seulement les rayons des lignes à compter (retenues).
        final lignesRayons = c == null ? null : (routesRecentes ? c.lignesRetenues : c.lignes);
        final ids = lignesRayons == null ? rayons.keys.toList() : [for (final r in rayons.keys) if (lignesRayons.any((l) => l.rayon == r)) r];
        return http.Response.bytes(utf8.encode(json.encode([for (final r in ids) {'id': r, 'code': r, 'libelle': rayons[r]}])), 200);
      case 'details':
        return liste(lignes.where((p) => p.rayon == q['idRayon'] && correspond(p)));
      case 'detailsAll':
        return liste(lignes.where(correspond));
      case 'detailsAllTouched':
        return liste(touches().where(correspond));
      case 'detailsTouchedRayon':
        return liste(touches().where((p) => p.rayon == q['idRayon'] && correspond(p)));
      case 'detailsAllUntouched':
        return liste(lignes.where((p) => p.dtUpdated == null && correspond(p)));
      case 'detailsUntouchedRayon':
        return liste(lignes.where((p) => p.dtUpdated == null && p.rayon == q['idRayon'] && correspond(p)));
      case 'detailsAllEcarts':
        return liste(touches().where((p) => p.saisi != p.theorique && correspond(p)));
      case 'zones-geographiques':
        final tous = {...rayons, ...autresEmplacements};
        return http.Response.bytes(
            utf8.encode(json.encode({
              'total': tous.length,
              'results': [for (final e in tous.entries) {'lg_ZONE_GEO_ID': e.key, 'str_CODE': e.key, 'str_LIBELLEE': e.value}],
            })),
            200);
      case 'fiche':
        // Recherche de la fiche article (produit-search/fiche) : CIP, EAN-13 ; emplacement en libellé et en identifiant.
        final cherche = q['search_value'] ?? '';
        final ps = produits.where((p) => cherche.isNotEmpty && (p.cip.startsWith(cherche) || (p.ean != null && p.ean!.startsWith(cherche))));
        return http.Response.bytes(
            utf8.encode(json.encode({
              'total': ps.length,
              'results': [
                for (final p in ps.take(int.tryParse(q['limit'] ?? '') ?? 20))
                  {
                    'lg_FAMILLE_ID': 'F${p.id}',
                    'int_CIP': p.cip,
                    'int_EAN13': p.ean ?? '',
                    'str_NAME': p.nom,
                    'lg_ZONE_GEO_ID': rayons[p.rayon] ?? '',
                    'lg_ZONE_GEO_ID_REEL': p.rayon,
                  },
              ],
            })),
            200);
      case 'find':
        // Fin de licence relative à aujourd'hui (une date fixe rendait les tests rouges à son échéance).
        final fin = DateTime.now().add(const Duration(days: 400)).toIso8601String().substring(0, 10);
        return http.Response(json.encode({'id': 'L1', 'dateStart': '2026-01-01', 'dateEnd': fin, 'typeLicence': 'ANNUELLE'}), 200);
      case 'auth':
        return http.Response(
            json.encode({
              'success': true,
              'str_LOGIN': 'admin',
              'str_FIRST_NAME': 'Test',
              if (routesRecentes) 'role': {'code': 'PHARMACIEN', 'libelle': 'Pharmacien'},
              if (routesRecentes) 'droits': {'creerInventaire': true, ...droitsInventaire},
              if (cumulServeur82 || modeInvalide82 || capaciteCommentaireLigne)
                'capacites': {
                  if (cumulServeur82 || modeInvalide82) 'cumulServeur': true,
                  if (capaciteCommentaireLigne) 'commentaireLigne': true,
                },
            }),
            200,
            headers: {'set-cookie': 'JSESSIONID=abc; Path=/'});
    }
    return http.Response('', 404);
  }
}

/// Client HTTP qui délègue à [interne] mais coupe (erreur réseau) les requêtes désignées par [coupe].
abstract class BaseClientDelegue extends http.BaseClient {
  final http.Client interne;
  BaseClientDelegue(this.interne);

  bool coupe(Uri url, String methode);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (coupe(request.url, request.method)) throw const SocketException('Connexion coupée (essai)');
    return interne.send(request);
  }
}
