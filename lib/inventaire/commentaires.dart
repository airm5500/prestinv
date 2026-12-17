// lib/inventaire/commentaires.dart
// 5.3.0 — COMMENTAIRE PAR LIGNE D'INVENTAIRE (demande du pharmacien du 15/12, transmission du serveur
// docs/serveur/TRANSMISSION_MOBILE_2026-12-15_commentaire-ligne-inventaire.md).
//
// Pendant le comptage, l'agent note sur une ligne ce qui reste à faire (« lot périmé en réserve »…). Le serveur
// (V8.5.9, `t_inventaire_famille.str_COMMENTAIRE`, 255 caractères) :
//  - lecture : `str_COMMENTAIRE` de chaque ligne (route `GET v1/inventaire/detail` ; les routes
//    `ws/inventaires/details*` lues par l'application ne l'ont pas encore : demande 83) ;
//  - écriture : `POST v1/inventaire/ligne/commentaire` {lg_INVENTAIRE_FAMILLE_ID, str_COMMENTAIRE} → 200
//    {success:true, str_COMMENTAIRE:<texte ENREGISTRÉ>} ; vide = retiré ; 404 ligne inconnue ; 409 inventaire
//    clôturé ; 401 session.
//
// Règles de l'application :
//  1. Le texte AFFICHÉ est toujours celui renvoyé par le serveur (normalisé par lui : une ligne, 255 caractères),
//     jamais celui saisi. Une modification pas encore confirmée est signalée « en attente d'envoi ».
//  2. Même file que les quantités : le commentaire est écrit sur l'appareil AVANT tout envoi ; mode Direct :
//     envoyé tout de suite ; serveur injoignable, session expirée ou mode Collecte : gardé, rejoué par la file
//     des saisies (reprise automatique, reconnexion, « Envoyer »). La dernière saisie d'une ligne remplace la
//     précédente (texte entier : renvoyer deux fois ne change rien).
//  3. Au rejeu, un 409 (inventaire clôturé) ou un 404 (ligne supprimée sur le poste) s'affiche SUR LA LIGNE
//     concernée et n'arrête pas les autres.
//  4. Le texte n'est JAMAIS écrit dans le journal de l'application (ni dans un message d'erreur).
//  5. Le commentaire ne touche ni la quantité ni l'état « Compté » (rien n'est écrit dans la file des quantités).
//
// 5.3.1 — demande 83 livrée (le serveur l'appelle « demande 85 », numéro d'origine avant renumérotation ;
// transmission docs/serveur/TRANSMISSION_MOBILE_2026-12-16_demande85-commentaire-ligne.md). La base de Prestige est
// en utf8 sur 3 octets : le serveur retire les emojis (200) et répond 400 {success:false, errors:"Les émojis…"} à un
// texte fait d'emojis seuls, en gardant le commentaire existant. Côté application :
//  6. [EmojisCommentaire.retirer] : caractères hors BMP (emojis, drapeaux), liant U+200D, sélecteurs U+FE00 à
//     U+FE0F et U+20E3 retirés à la saisie (formatter de la feuille) ET avant chaque envoi (file déjà enregistrée
//     par une version précédente). Un texte non vide qui devient vide n'est JAMAIS envoyé (ce serait un
//     effacement) : refus noté sur la ligne, le commentaire du serveur est gardé.
//  7. Le 400 est traité comme le 409 : message du serveur (`errors`) sur la ligne, sans bloquer les autres envois.
//  8. `capacites.commentaireLigne: true` à la connexion : l'icône « note » s'affiche même sur une ligne sans le
//     champ (serveur ancien : rien ne change ; aucune requête de plus).
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:prestinv/models/product.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 5.3.1 — Caractères que la base de Prestige (utf8 sur 3 octets) ne stocke pas : emojis et symboles hors BMP,
/// et les caractères invisibles qui les composent. Les symboles du BMP (✓, ❤ sans sélecteur, « », —, n°, Œ, accents)
/// restent.
class EmojisCommentaire {
  EmojisCommentaire._();

  /// Message du serveur pour un texte fait d'emojis seuls (400), repris quand sa réponse n'en donne pas.
  static const messageRefus = 'Les émojis et symboles spéciaux ne sont pas acceptés dans le commentaire.';

  /// Message de l'application quand le texte, une fois les emojis retirés, serait vide : rien n'est envoyé.
  static const messageVide = 'Les émojis et symboles spéciaux ne sont pas acceptés : commentaire non envoyé, '
      'le commentaire précédent est gardé.';

  /// Point de code retiré : hors BMP (> U+FFFF), demi-code isolé, liant U+200D, sélecteurs U+FE00 à U+FE0F, U+20E3.
  static bool retire(int r) =>
      r > 0xFFFF || (r >= 0xD800 && r <= 0xDFFF) || r == 0x200D || (r >= 0xFE00 && r <= 0xFE0F) || r == 0x20E3;

  /// [texte] sans les caractères retirés (identique s'il n'y en a pas : le texte normal part tel quel).
  static String retirer(String texte) {
    if (!texte.runes.any(retire)) return texte;
    return String.fromCharCodes(texte.runes.where((r) => !retire(r)));
  }

  /// Le texte contient au moins un caractère retiré.
  static bool contient(String texte) => texte.runes.any(retire);

  /// Texte NON vide qui deviendrait vide une fois filtré (emojis seuls) : à ne jamais envoyer.
  static bool seuls(String texte) => texte.trim().isNotEmpty && retirer(texte).trim().isEmpty;
}

/// Issue de l'envoi d'un commentaire.
enum IssueCommentaire {
  /// Le serveur a enregistré le commentaire ([ReponseCommentaire.texte] : texte enregistré).
  enregistre,

  /// Pas envoyé maintenant (serveur injoignable, en erreur, heure fausse, mode Collecte) : gardé sur l'appareil.
  enAttente,

  /// Session expirée (401 / 403) : gardé sur l'appareil, rejoué après la reconnexion.
  session,

  /// 409 : inventaire clôturé — rien d'enregistré.
  cloture,

  /// 404 avec la réponse de Prestige : la ligne n'existe plus (supprimée sur le poste).
  ligneInconnue,

  /// Serveur sans la route (ancien) : commentaires impossibles sur ce serveur.
  routeAbsente,

  /// Autre refus métier du serveur (message du serveur) ; 5.3.1 : 400 (emojis seuls) et texte d'emojis seuls jamais
  /// envoyé ([EmojisCommentaire.seuls]). Le commentaire du serveur est gardé.
  refus,
}

class ReponseCommentaire {
  final IssueCommentaire issue;

  /// Texte ENREGISTRÉ par le serveur (issue [IssueCommentaire.enregistre]) ; « » = commentaire retiré.
  final String? texte;

  /// Message lisible (jamais le texte du commentaire).
  final String message;
  const ReponseCommentaire(this.issue, {this.texte, this.message = ''});

  bool get ok => issue == IssueCommentaire.enregistre;

  /// Refus définitif affiché sur la ligne (409, 404, route absente, autre refus).
  bool get refusDefinitif =>
      issue == IssueCommentaire.cloture || issue == IssueCommentaire.ligneInconnue || issue == IssueCommentaire.routeAbsente || issue == IssueCommentaire.refus;
}

/// Ce dont les commentaires ont besoin du serveur (ApiService ; faux serveur dans les tests).
abstract class CommentaireServeur {
  /// `POST v1/inventaire/ligne/commentaire`. Ne lève jamais : l'issue est classée.
  Future<ReponseCommentaire> poserCommentaire(int ligneId, String texte);

  /// 5.3.1 — La connexion a annoncé `capacites.commentaireLigne: true`.
  bool get commentaireLigne;
}

/// Commentaire saisi sur l'appareil, pas encore confirmé par le serveur.
class AttenteCommentaire {
  final String inventaireId;
  final int ligneId;
  final String texte;
  final DateTime le;
  const AttenteCommentaire(this.inventaireId, this.ligneId, this.texte, this.le);

  Map<String, dynamic> toJson() => {'inv': inventaireId, 'id': ligneId, 't': texte, 'le': le.toIso8601String()};

  static AttenteCommentaire? depuis(Object? j) {
    if (j is! Map || j['inv'] is! String || j['id'] is! num || j['t'] is! String) return null;
    return AttenteCommentaire(j['inv'] as String, (j['id'] as num).toInt(), j['t'] as String, DateTime.tryParse('${j['le']}') ?? DateTime.now());
  }
}

/// Commentaires de ligne : texte confirmé par le serveur, saisies en attente, refus à afficher sur la ligne.
class FileCommentaires extends ChangeNotifier {
  /// Longueur de la colonne `str_COMMENTAIRE` (compteur « n / 255 » de la saisie).
  static const longueurMax = 255;

  /// Clé des préférences (saisies en attente et refus affichés sur la ligne).
  static const clePreferences = 'commentaires_lignes_v1';

  static String cle(String inventaireId, int ligneId) => '$inventaireId#$ligneId';

  final Map<String, AttenteCommentaire> _attente = {};
  final Map<String, String> _confirmes = {};
  final Map<String, String> _erreurs = {};
  final Map<String, Map<int, String>> _connus = {};
  final Set<String> _clotures = {};
  bool _charge = false;
  Future<void>? _chargement;
  Future<int>? _rejeu;

  bool get charge => _charge;

  /// 5.3.1 — Le serveur courant annonce `capacites.commentaireLigne` (posé par la file des saisies ; aucune
  /// requête). Null ou faux : repli de la 5.3.0 (champ lu sur les lignes).
  bool Function()? capacite;

  /// Le serveur courant annonce la capacité `commentaireLigne`.
  bool get capaciteServeur {
    try {
      return capacite?.call() ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> load() {
    if (_charge) return Future.value();
    return _chargement ??= _lire().whenComplete(() => _chargement = null);
  }

  Future<void> _lire() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final brut = prefs.getString(clePreferences);
      if (brut != null && brut.isNotEmpty) {
        final d = json.decode(brut);
        if (d is Map) {
          for (final e in (d['attente'] as List? ?? const [])) {
            final a = AttenteCommentaire.depuis(e);
            if (a != null) _attente.putIfAbsent(cle(a.inventaireId, a.ligneId), () => a);
          }
          final err = d['erreurs'];
          if (err is Map) {
            for (final e in err.entries) {
              if (e.value is String) _erreurs.putIfAbsent('${e.key}', () => e.value as String);
            }
          }
        }
      }
    } catch (_) {
      // Préférences illisibles : rien n'est perdu de la file des quantités ; les commentaires repartent vides.
    }
    _charge = true;
    notifyListeners();
  }

  Future<void> _ecrire() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_attente.isEmpty && _erreurs.isEmpty) {
        await prefs.remove(clePreferences);
      } else {
        await prefs.setString(clePreferences, json.encode({'attente': [for (final a in _attente.values) a.toJson()], 'erreurs': _erreurs}));
      }
    } catch (_) {}
  }

  // ---------------------------------------------------------------------------
  // Lecture
  // ---------------------------------------------------------------------------

  /// Texte du serveur pour la ligne : confirmé pendant cette session, sinon celui de la ligne lue, sinon celui
  /// lu par le filtre « Commentées » ; null : inconnu (serveur sans le champ).
  String? texte(String inventaireId, Product p) {
    final c = _confirmes[cle(inventaireId, p.id)];
    if (c != null) return c;
    if (p.commentaire != null) return p.commentaire;
    final connus = _connus[inventaireId];
    return connus == null ? null : (connus[p.id] ?? '');
  }

  /// L'icône « note » est montrée : le serveur annonce la capacité `commentaireLigne` (5.3.1), ou il a donné le
  /// champ pour cette ligne (ou l'inventaire), ou une saisie / un refus existe déjà sur l'appareil. Serveur ancien
  /// sans le champ ni la capacité : masquée, rien ne change.
  bool disponible(String inventaireId, Product p) => disponibleSurLigne(inventaireId, p) || capaciteServeur;

  /// [disponible] sans la capacité du serveur (ce que la ligne et l'appareil savent).
  bool disponibleSurLigne(String inventaireId, Product p) {
    final k = cle(inventaireId, p.id);
    return texte(inventaireId, p) != null || _attente.containsKey(k) || _erreurs.containsKey(k);
  }

  /// Commentaire présent (texte du serveur non vide).
  bool present(String inventaireId, Product p) => (texte(inventaireId, p) ?? '').trim().isNotEmpty;

  /// Saisie pas encore confirmée par le serveur (null : aucune).
  String? enAttente(String inventaireId, int ligneId) => _attente[cle(inventaireId, ligneId)]?.texte;

  /// Refus du serveur à afficher sur la ligne (409, 404…), null : aucun.
  String? erreur(String inventaireId, int ligneId) => _erreurs[cle(inventaireId, ligneId)];

  /// Inventaire clôturé sur le serveur (409 reçu) : commentaires en lecture seule.
  bool cloture(String inventaireId) => _clotures.contains(inventaireId);

  void noterCloture(String inventaireId) {
    if (_clotures.add(inventaireId)) notifyListeners();
  }

  /// Nombre de commentaires en attente d'envoi.
  int get nombreEnAttente => _attente.length;

  /// Des commentaires attendent d'être envoyés.
  bool get aRejouer => _attente.isNotEmpty;

  /// Filtre « Commentées » (`str_TYPE=COMMENTE`) : commentaires de l'inventaire lus sur le serveur. Les lignes
  /// absentes de [commentees] n'ont pas de commentaire.
  void connaitre(String inventaireId, Map<int, String> commentees) {
    _connus[inventaireId] = Map.of(commentees);
    // Lecture fraîche du serveur : elle remplace ce que cet appareil avait confirmé (modifications du poste).
    _confirmes.removeWhere((k, _) => k.startsWith('$inventaireId#'));
    notifyListeners();
  }

  /// Commentaires de l'inventaire lus par le filtre « Commentées » (null : jamais lus).
  Map<int, String>? connus(String inventaireId) => _connus[inventaireId];

  // ---------------------------------------------------------------------------
  // Saisie et envoi
  // ---------------------------------------------------------------------------

  /// Enregistre [texte] pour la ligne : sur l'appareil d'abord, puis (sauf [differer] ou sans [serveur]) envoyé
  /// tout de suite. Ne lève jamais.
  Future<ReponseCommentaire> enregistrer({
    required String inventaireId,
    required int ligneId,
    required String texte,
    CommentaireServeur? serveur,
    bool differer = false,
  }) async {
    await load();
    final k = cle(inventaireId, ligneId);
    // 5.3.1 : emojis seuls → rien n'est écrit ni envoyé (pas d'effacement par erreur) ; le reste part sans emojis.
    if (EmojisCommentaire.seuls(texte)) return const ReponseCommentaire(IssueCommentaire.refus, message: EmojisCommentaire.messageVide);
    texte = EmojisCommentaire.retirer(texte);
    _attente[k] = AttenteCommentaire(inventaireId, ligneId, texte, DateTime.now());
    _erreurs.remove(k);
    await _ecrire();
    notifyListeners();
    if (differer || serveur == null) return const ReponseCommentaire(IssueCommentaire.enAttente);
    return _envoyer(serveur, k);
  }

  /// Retire une saisie en attente (abandon, ou refus affiché lu par l'utilisateur).
  Future<void> oublierErreur(String inventaireId, int ligneId) async {
    if (_erreurs.remove(cle(inventaireId, ligneId)) != null) {
      await _ecrire();
      notifyListeners();
    }
  }

  Future<ReponseCommentaire> _envoyer(CommentaireServeur serveur, String k) async {
    final a = _attente[k];
    if (a == null) return const ReponseCommentaire(IssueCommentaire.enAttente);
    ReponseCommentaire r;
    try {
      // 5.3.1 : même filtre qu'à la saisie, pour une file enregistrée par une version précédente. Emojis seuls :
      // jamais envoyé — refus noté sur la ligne, le commentaire du serveur est gardé.
      r = EmojisCommentaire.seuls(a.texte)
          ? const ReponseCommentaire(IssueCommentaire.refus, message: EmojisCommentaire.messageVide)
          : await serveur.poserCommentaire(a.ligneId, EmojisCommentaire.retirer(a.texte));
    } catch (_) {
      r = const ReponseCommentaire(IssueCommentaire.enAttente, message: 'Serveur injoignable : commentaire gardé sur l\'appareil.');
    }
    // Saisie remplacée pendant l'envoi : la nouvelle reste en attente (elle partira au prochain envoi).
    final remplacee = !identical(_attente[k], a);
    switch (r.issue) {
      case IssueCommentaire.enregistre:
        _confirmes[k] = r.texte ?? '';
        if (!remplacee) _attente.remove(k);
        _erreurs.remove(k);
      case IssueCommentaire.cloture:
        _clotures.add(a.inventaireId);
        if (!remplacee) {
          _attente.remove(k);
          _erreurs[k] = r.message;
        }
      case IssueCommentaire.ligneInconnue:
      case IssueCommentaire.routeAbsente:
      case IssueCommentaire.refus:
        if (!remplacee) {
          _attente.remove(k);
          _erreurs[k] = r.message;
        }
      case IssueCommentaire.enAttente:
      case IssueCommentaire.session:
        break;
    }
    await _ecrire();
    notifyListeners();
    return r;
  }

  /// Rejoue les commentaires en attente, dans l'ordre de saisie. Un refus (409, 404, 400) est noté sur sa ligne et
  /// n'arrête pas les autres ; serveur injoignable ou session expirée : arrêt (tout reste en attente).
  /// Renvoie le nombre de commentaires enregistrés. Un seul rejeu à la fois.
  Future<int> rejouer(CommentaireServeur serveur) {
    return _rejeu ??= _rejouer(serveur).whenComplete(() => _rejeu = null);
  }

  Future<int> _rejouer(CommentaireServeur serveur) async {
    await load();
    final ordre = _attente.entries.toList()..sort((a, b) => a.value.le.compareTo(b.value.le));
    var faits = 0;
    for (final e in ordre) {
      if (!_attente.containsKey(e.key)) continue;
      final r = await _envoyer(serveur, e.key);
      if (r.ok) faits++;
      if (r.issue == IssueCommentaire.enAttente || r.issue == IssueCommentaire.session) break;
    }
    return faits;
  }

  @visibleForTesting
  void reinitialiser() {
    _attente.clear();
    _confirmes.clear();
    _erreurs.clear();
    _connus.clear();
    _clotures.clear();
    _charge = false;
  }
}
