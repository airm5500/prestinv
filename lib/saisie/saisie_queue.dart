// lib/saisie/saisie_queue.dart
// File PERSISTANTE des quantités comptées (toutes les saisies : guidée, rapide/scan, écarts, restants).
//
// Règles :
// 1. Toute quantité saisie est écrite sur l'appareil ([enregistrer]) AVANT tout envoi et avant de
//    passer au produit suivant. Une ligne d'inventaire = une saisie : la dernière valeur remplace la
//    précédente (quantité TOTALE, jamais un ajout).
// 2. Envoi idempotent : le serveur reçoit la quantité totale (« quantite = X ») ; renvoyer la même
//    valeur ne crée aucun doublon. Une seule requête en vol par ligne ; une correction faite pendant
//    l'envoi est renvoyée ensuite (numéro de version) — la ligne n'est « envoyée » que si le serveur a
//    confirmé la DERNIÈRE valeur.
// 3. Panne réseau / session expirée : rien n'est perdu, la saisie reste « en attente ». Reprise
//    automatique ([demarrerReprise]) toutes les 15 s en mode Direct (et pour les corrections Écarts /
//    Restants, qui partent toujours tout de suite), au retour au premier plan et après reconnexion.
//    5.0.2 : serveur ÉTEINT ou en erreur pendant l'inventaire (5xx, 502 / 503 / 504, délai dépassé, relais,
//    connexion refusée) : la saisie RESTE « en attente », quel que soit le nombre d'essais (avant : « refusée »
//    après 3 erreurs 5xx, la relance s'arrêtait). Relances espacées tant que le serveur ne répond pas (15 s,
//    30 s, 1 min, puis 2 min au plus) ; l'envoi reprend seul au retour du serveur, dans l'ordre de saisie, sans
//    doublon (quantité totale). Un envoi DEMANDÉ (mode Collecte : « Envoyer ») interrompu ainsi reprend aussi
//    seul. Seuls les refus MÉTIER du serveur (4xx explicites : 400, 404 JSON, 409, 422…) donnent « refusée ».
//    Bandeau non bloquant : « N saisies en attente d'envoi (serveur injoignable) » ([messageAttenteServeur]).
//    5.0.3 : une réponse qui n'est PAS celle du serveur Prestige (page HTML d'un portail captif, texte, JSON d'un
//    autre service, redirection vers une page de connexion) n'est jamais un succès : ApiService la classe
//    « serveur injoignable » (ResultatEnvoi.reseau), la saisie reste en attente, même traitement que ci-dessus.
//    5.0.4 : HEURE DU SERVEUR FAUSSE — le serveur refuse toute écriture (HTTP 423, horlogeBloquee) : la saisie
//    RESTE en attente (jamais « refusée », jamais perdue), même relance espacée que ci-dessus (pas de boucle),
//    repart seule quand l'heure est remise, même quantité totale (aucun doublon). Le bandeau affiche le message
//    du serveur tel quel à la place de « serveur injoignable » ([messageAttenteServeur]). Une saisie passée en
//    « refusée » par ce refus en 5.0.3 est remise en attente au chargement.
// 4. Inventaire clôturé : avant d'envoyer, la liste des inventaires ouverts est lue ; une saisie d'un
//    inventaire absent de cette liste n'est PAS envoyée, elle passe en « refusée » (visible dans
//    « À envoyer »).
// 5. Les anciennes saisies non envoyées (clés `inv_<inventaire>_ray_<rayon>_unsynced` des versions
//    précédentes) sont reprises dans la file au premier lancement, sans perte ([migrerAnciennesCles]).
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:prestinv/inventaire/commentaires.dart';
import 'package:prestinv/saisie/saisie.dart';
import 'package:prestinv/saisie/saisie_serveur.dart';
import 'package:prestinv/saisie/saisie_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Bilan d'un envoi groupé.
class BilanEnvoi {
  final int envoyees;
  final int refusees;
  final int restantes;

  /// Envoi interrompu (serveur injoignable, session expirée…) : message à afficher.
  final String? interruption;
  final bool sessionExpiree;

  const BilanEnvoi({this.envoyees = 0, this.refusees = 0, this.restantes = 0, this.interruption, this.sessionExpiree = false});

  bool get complet => restantes == 0 && interruption == null;
}

class SaisieQueue extends ChangeNotifier {
  final SaisieStore store;
  final DateTime Function() _clock;

  /// Instance de l'application (posée au démarrage ; remplaçable dans les tests).
  static SaisieQueue? instance;

  /// Serveur courant (null : pas connecté ou pas configuré → rien n'est envoyé).
  SaisieServeur? Function()? serveurFactory;

  /// Mode d'envoi Direct (toutes les saisies partent automatiquement) ; sinon seules les saisies
  /// [SaisieLigne.envoiAuto] partent automatiquement.
  bool Function() modeDirect = () => false;

  /// 5.0.2 — Relance automatique espacée quand le serveur ne répond pas : après k tours de reprise en échec
  /// consécutifs, on attend 2^(k-1) intervalles (15 s, 30 s, 1 min…), au plus [plafondIntervallesReprise]
  /// intervalles (2 min). Toute réponse du serveur remet l'espacement à zéro.
  static const plafondIntervallesReprise = 8;

  /// 5.0.2 — Erreurs serveur (5xx) consécutives dans un même envoi groupé avant de l'interrompre (serveur qui
  /// s'arrête : on n'insiste pas ; une erreur isolée sur UNE ligne ne bloque pas les suivantes).
  static const erreursServeurAvantInterruption = 2;

  /// Motifs d'erreur serveur (et non de refus) : une saisie « refusée » ainsi par une version précédente
  /// (avant 5.0.2 : après 3 erreurs 5xx) est remise en attente au chargement.
  /// 5.0.4 : aussi le refus « heure du serveur fausse » (423), classé « refusée » par la 5.0.3.
  static const _motifsErreurServeur = [
    'Erreur du serveur',
    'Réponse illisible du serveur',
    'Réponse inattendue du serveur',
    'Opération refusée : l\'heure du serveur est fausse',
  ];

  /// Les saisies envoyées sont gardées 7 jours (historique « À envoyer », export), puis purgées.
  static const conservationEnvoyees = Duration(days: 7);

  /// Durée de validité de la liste des inventaires ouverts lue sur le serveur.
  static const validiteListeOuverts = Duration(seconds: 60);

  /// Session expirée (401 / 403) pendant un envoi, ou avant même le premier : reconnexion proposée.
  static const messageSessionExpiree =
      'Session expirée — reconnectez-vous : les saisies sont gardées sur l\'appareil et partiront après la reconnexion.';

  static const motifCloture = 'Inventaire clôturé ou supprimé sur le serveur : quantité non envoyée.';

  SaisieQueue({required this.store, DateTime Function()? clock}) : _clock = clock ?? DateTime.now {
    // 5.3.1 : capacité `commentaireLigne` du serveur courant (annoncée à la connexion ; aucune requête).
    commentaires.capacite = () => serveurCommentaires()?.commentaireLigne ?? false;
  }

  /// 5.3.0 — commentaires de ligne : MÊME FILE que les quantités (écrits sur l'appareil avant tout envoi, rejoués
  /// par la reprise automatique en mode Direct, par « Envoyer » et après la reconnexion), sans rien changer aux
  /// quantités ni à leurs compteurs. Voir lib/inventaire/commentaires.dart.
  final FileCommentaires commentaires = FileCommentaires();

  /// 5.3.0 — Rejoue les commentaires en attente (aucune requête s'il n'y en a pas). Session expirée : attend
  /// la reconnexion.
  Future<void> rejouerCommentaires() async {
    await commentaires.load();
    if (!commentaires.aRejouer || _sessionExpiree) return;
    final s = _serveur();
    if (s is CommentaireServeur) await commentaires.rejouer(s as CommentaireServeur);
  }

  /// 5.3.0 — Serveur pour un commentaire (null : pas connecté, ou serveur sans commentaires).
  CommentaireServeur? serveurCommentaires() {
    final s = _serveur();
    return s is CommentaireServeur ? s as CommentaireServeur : null;
  }

  /// 5.3.0 — Inventaire clôturé connu de l'appareil (409 sur un commentaire, ou saisie refusée pour clôture) :
  /// commentaires en lecture seule.
  bool inventaireCloture(String inventaireId) =>
      commentaires.cloture(inventaireId) || _lignes.values.any((s) => s.inventaireId == inventaireId && s.refusee && s.motif == motifCloture);

  final Map<String, SaisieLigne> _lignes = {};
  final Map<String, Future<ReponseEnvoi>> _enVol = {};
  bool _charge = false;
  Future<void>? _chargement;
  Future<BilanEnvoi>? _envoiGroupe;
  String? _derniereErreur;
  bool _sessionExpiree = false;

  /// Envoi groupé demandé puis interrompu par une session expirée : repris après la reconnexion
  /// (clé : inventaire concerné, '' = tous).
  String? _envoiARependre;
  InventairesOuverts? _ouverts;
  DateTime? _ouvertsLe;
  Timer? _reprise;
  String? _erreurLecture;

  /// 5.0.2 : dernier essai d'envoi sans réponse utilisable du serveur (injoignable, 5xx, délai…).
  bool _injoignable = false;

  /// 5.0.4 : message du serveur (tel quel) quand le dernier envoi a été refusé parce que l'heure du serveur est
  /// fausse (423) ; null sinon. Effacé dès une autre réponse (envoi accepté, refus, panne…).
  String? _horlogeBloquee;

  /// 5.0.2 : tours de reprise automatique en échec consécutifs, et tours encore à laisser passer.
  int _echecsReprise = 0;
  int _toursAttente = 0;

  // ---------------------------------------------------------------------------
  // Lecture de l'état
  // ---------------------------------------------------------------------------

  bool get charge => _charge;

  /// Dernière interruption d'envoi (réseau, session…), null si le dernier envoi est complet.
  String? get derniereErreur => _derniereErreur;

  /// Un envoi a reçu 401/403 : reconnexion nécessaire (la file est conservée).
  bool get sessionExpiree => _sessionExpiree;

  /// Stockage illisible au chargement (le fichier n'est pas effacé).
  String? get erreurLecture => _erreurLecture;

  /// 5.0.2 — Saisies en attente ET dernier essai sans réponse du serveur (éteint, injoignable, en erreur).
  bool get serveurInjoignable => _injoignable && enAttente() > 0;

  /// 5.0.4 — Saisies en attente ET dernier envoi refusé parce que l'heure du serveur est fausse (423).
  bool get horlogeServeurBloquee => _horlogeBloquee != null && enAttente() > 0;

  /// 5.0.4 — Message du serveur (tel quel) du dernier refus « heure du serveur fausse », null sinon.
  String? get messageHorlogeServeur => _horlogeBloquee;

  /// 5.0.2 — Texte du bandeau non bloquant : « N saisies en attente d'envoi (serveur injoignable) » (null :
  /// rien à signaler). 5.0.4 : heure du serveur fausse → « N saisies en attente d'envoi. » suivi du message du
  /// serveur, tel quel (jamais « serveur injoignable »).
  String? get messageAttenteServeur {
    final horloge = _horlogeBloquee;
    if (!_injoignable && horloge == null) return null;
    final n = enAttente();
    if (n == 0) return null;
    final attente = n == 1 ? '1 saisie en attente d\'envoi' : '$n saisies en attente d\'envoi';
    if (horloge != null) return '$attente. $horloge';
    return '$attente (serveur injoignable)';
  }

  /// Tours de reprise automatique encore sautés avant le prochain essai (espacement, tests).
  @visibleForTesting
  int get toursAvantRelance => _toursAttente;

  /// Envoi demandé, interrompu, qui reprendra seul (clé : inventaire, '' = tous ; tests).
  @visibleForTesting
  String? get envoiARependre => _envoiARependre;

  bool get envoiEnCours => _envoiGroupe != null || _enVol.isNotEmpty;

  List<SaisieLigne> lignes({String? inventaireId}) =>
      _lignes.values.where((s) => inventaireId == null || s.inventaireId == inventaireId).toList()
        ..sort((a, b) => a.modifieLe.compareTo(b.modifieLe));

  SaisieLigne? ligne(String inventaireId, int ligneId) => _lignes[SaisieLigne.cleDe(inventaireId, ligneId)];

  int enAttente({String? inventaireId, String? rayonId}) => _lignes.values
      .where((s) => s.enAttente && (inventaireId == null || s.inventaireId == inventaireId) && (rayonId == null || s.rayonId == rayonId))
      .length;

  int refusees({String? inventaireId}) =>
      _lignes.values.where((s) => s.refusee && (inventaireId == null || s.inventaireId == inventaireId)).length;

  /// Saisies en attente + refusées (tout ce qui n'est pas confirmé par le serveur).
  int aTraiter({String? inventaireId}) => enAttente(inventaireId: inventaireId) + refusees(inventaireId: inventaireId);

  bool estEnAttente(String inventaireId, int ligneId) => ligne(inventaireId, ligneId)?.enAttente ?? false;

  bool estEnVol(String inventaireId, int ligneId) => _enVol.containsKey(SaisieLigne.cleDe(inventaireId, ligneId));

  /// Tout est réellement confirmé par le serveur pour cet inventaire (rien en attente, rien en vol).
  bool estAJour(String inventaireId) =>
      enAttente(inventaireId: inventaireId) == 0 && !_enVol.keys.any((k) => k.startsWith('$inventaireId#'));

  // ---------------------------------------------------------------------------
  // Chargement
  // ---------------------------------------------------------------------------

  Future<void> load({bool force = false}) {
    if (_charge && !force) return Future.value();
    return _chargement ??= _load().whenComplete(() => _chargement = null);
  }

  Future<void> _load() async {
    try {
      final lues = await store.lire();
      _lignes
        ..clear()
        ..addEntries(lues.map((s) => MapEntry(s.cle, s)));
      _erreurLecture = null;
      // 5.0.2 : saisies passées en « refusée » par une ERREUR DU SERVEUR (versions précédentes, après 3 essais) :
      // ce n'était pas un refus, elles repartent en attente (aucune perte).
      for (final s in _lignes.values.where((s) => s.refusee && _estMotifErreurServeur(s.motif)).toList()) {
        s
          ..etat = EtatSaisie.enAttente
          ..tentatives = 0;
        await store.ecrire(s);
      }
      // Purge des saisies confirmées depuis plus de 7 jours (jamais des saisies en attente / refusées).
      final limite = _clock().subtract(conservationEnvoyees);
      final perimees = _lignes.values.where((s) => s.envoyee && (s.envoyeeLe ?? s.modifieLe).isBefore(limite)).map((s) => s.cle).toList();
      if (perimees.isNotEmpty) {
        perimees.forEach(_lignes.remove);
        await store.remplacerTout(_lignes.values.toList());
      }
    } catch (e) {
      _erreurLecture = 'Saisies enregistrées illisibles : $e';
    }
    _charge = true;
    // 5.3.0 : commentaires en attente (indications sur les lignes après un redémarrage).
    await commentaires.load();
    notifyListeners();
  }

  static bool _estMotifErreurServeur(String? motif) => motif != null && _motifsErreurServeur.any(motif.startsWith);

  // ---------------------------------------------------------------------------
  // Saisie
  // ---------------------------------------------------------------------------

  /// Enregistre sur l'appareil la quantité TOTALE [quantite] de la ligne [ligneId]. Le Future se termine
  /// quand la saisie est écrite sur disque. Ne contacte jamais le serveur.
  Future<SaisieLigne> enregistrer({
    required String inventaireId,
    required int ligneId,
    required int quantite,
    String inventaireLibelle = '',
    String cip = '',
    String nom = '',
    String? rayonId,
    String? rayonLibelle,
    OrigineSaisie origine = OrigineSaisie.guidee,
    bool envoiAuto = false,
    String auteur = '',
    int? ajout,
  }) async {
    if (quantite < 0) throw ArgumentError('quantité négative');
    await load();
    final now = _clock();
    final cle = SaisieLigne.cleDe(inventaireId, ligneId);
    var s = _lignes[cle];
    // 5.3.0 (demande 82 A) : « Ajouter » confié au serveur seulement si la ligne n'a rien en attente ni en vol
    // (sinon : total calculé par l'appareil, comme avant — jamais deux ajouts mêlés).
    final ajoutServeur = ajout != null && ajout >= 0 && (s == null || (!s.enAttente && !_enVol.containsKey(cle))) ? ajout : null;
    if (s == null) {
      s = SaisieLigne(
        inventaireId: inventaireId,
        ligneId: ligneId,
        inventaireLibelle: inventaireLibelle,
        cip: cip,
        nom: nom,
        rayonId: rayonId,
        rayonLibelle: rayonLibelle,
        quantite: quantite,
        origine: origine,
        envoiAuto: envoiAuto,
        auteur: auteur,
        ajout: ajoutServeur,
        cleAjout: ajoutServeur == null ? null : nouvelleCleAjout(),
        creeLe: now,
        modifieLe: now,
      );
      _lignes[cle] = s;
    } else {
      s
        ..quantite = quantite
        ..version = s.version + 1
        ..etat = EtatSaisie.enAttente
        ..motif = null
        ..tentatives = 0
        ..origine = origine
        ..envoiAuto = envoiAuto
        ..ajout = ajoutServeur
        ..cleAjout = ajoutServeur == null ? null : nouvelleCleAjout()
        ..modifieLe = now;
      if (inventaireLibelle.isNotEmpty) s.inventaireLibelle = inventaireLibelle;
      if (cip.isNotEmpty) s.cip = cip;
      if (nom.isNotEmpty) s.nom = nom;
      if (rayonId != null) s.rayonId = rayonId;
      if (rayonLibelle != null) s.rayonLibelle = rayonLibelle;
      if (auteur.isNotEmpty) s.auteur = auteur;
    }
    await store.ecrire(s);
    notifyListeners();
    return s;
  }

  static final Random _aleatoire = Random.secure();

  /// 5.3.0 (demande 82 A) — clé d'une saisie « Ajouter » : 32 caractères hexadécimaux (le serveur en accepte 16 à 64).
  static String nouvelleCleAjout() => List.generate(16, (_) => _aleatoire.nextInt(256).toRadixString(16).padLeft(2, '0')).join();

  /// Saisie refusée remise en attente (action de l'utilisateur dans « À envoyer »).
  Future<void> renvoyer(String cle) async {
    final s = _lignes[cle];
    if (s == null || !s.refusee) return;
    s
      ..etat = EtatSaisie.enAttente
      ..tentatives = 0
      ..motif = null
      ..modifieLe = _clock();
    await store.ecrire(s);
    notifyListeners();
  }

  /// Saisie non confirmée abandonnée (action de l'utilisateur, après confirmation).
  Future<void> abandonner(String cle) async {
    final s = _lignes[cle];
    if (s == null || _enVol.containsKey(cle)) return;
    _lignes.remove(cle);
    await store.supprimer(cle);
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // Envoi
  // ---------------------------------------------------------------------------

  SaisieServeur? _serveur() {
    try {
      return serveurFactory?.call();
    } catch (_) {
      return null;
    }
  }

  /// Liste des inventaires ouverts (cache de 60 s ; [frais] impose une nouvelle lecture).
  Future<InventairesOuverts?> _lireOuverts(SaisieServeur serveur, {bool frais = false}) async {
    final age = _ouvertsLe == null ? null : _clock().difference(_ouvertsLe!);
    if (!frais && _ouverts != null && age != null && age < validiteListeOuverts) return _ouverts;
    final lus = await serveur.inventairesOuverts();
    if (lus != null) {
      _ouverts = lus;
      _ouvertsLe = _clock();
    }
    return lus;
  }

  /// `true` : ouvert ; `false` : clôturé (certain) ; `null` : impossible à savoir maintenant.
  Future<bool?> _inventaireOuvert(SaisieServeur serveur, String inventaireId) async {
    var ouverts = await _lireOuverts(serveur);
    if (ouverts == null) return null;
    if (ouverts.ids.contains(inventaireId)) return true;
    // Absent d'une liste ancienne : on relit avant de conclure.
    ouverts = await _lireOuverts(serveur, frais: true);
    if (ouverts == null) return null;
    if (ouverts.ids.contains(inventaireId)) return true;
    // Liste vide : le serveur renvoie aussi une liste vide quand sa requête échoue → on ne conclut pas.
    if (ouverts.ids.isEmpty) return null;
    return false;
  }

  Future<void> _marquerCloture(String inventaireId) async {
    for (final s in _lignes.values.where((s) => s.inventaireId == inventaireId && s.enAttente).toList()) {
      s
        ..etat = EtatSaisie.refusee
        ..motif = motifCloture;
      await store.ecrire(s);
    }
    notifyListeners();
  }

  /// Envoie la ligne [cle] jusqu'à ce que le serveur ait confirmé sa DERNIÈRE version.
  /// Une seule requête en vol par ligne : un second appel attend la fin du premier.
  Future<ReponseEnvoi> _envoyerAJour(String cle, SaisieServeur serveur) async {
    for (var tour = 0; tour < 20; tour++) {
      final enVol = _enVol[cle];
      if (enVol != null) {
        await enVol;
        continue;
      }
      final s = _lignes[cle];
      if (s == null) return ReponseEnvoi.ok;
      if (s.envoyee) return ReponseEnvoi.ok;
      if (s.refusee) return ReponseEnvoi(ResultatEnvoi.refus, s.motif ?? 'Refusée');
      final version = s.version;
      var quantite = s.quantite;
      // 5.3.0 (demande 82 A) : « Ajouter » fait par le serveur quand il l'annonce ; sinon quantité totale.
      final ajout = s.ajout, cleAjout = s.cleAjout;
      final Future<ReponseEnvoi> requete;
      if (ajout != null && cleAjout != null && serveur is ServeurCumul && (serveur as ServeurCumul).cumulServeur) {
        requete = _ajouter(serveur as ServeurCumul, s, ajout, cleAjout, version).then((r) {
          quantite = r.$2;
          return r.$1;
        });
      } else {
        requete = _poser(serveur, s.ligneId, quantite, auteurServeur: s.origine == OrigineSaisie.versement);
      }
      _enVol[cle] = requete;
      notifyListeners();
      ReponseEnvoi r;
      try {
        r = await requete;
      } finally {
        _enVol.remove(cle);
      }
      _noterJoignable(r);
      final apres = _lignes[cle];
      if (apres == null) return r; // abandonnée entre-temps
      switch (r.type) {
        case ResultatEnvoi.ok:
          apres
            ..quantiteEnvoyee = quantite
            ..tentatives = 0
            ..motif = null;
          if (apres.version == version) {
            apres
              ..etat = EtatSaisie.envoyee
              ..envoyeeLe = _clock();
            await store.ecrire(apres);
            notifyListeners();
            return r;
          }
          // Corrigée pendant l'envoi : on renvoie la nouvelle valeur.
          await store.ecrire(apres);
          continue;
        case ResultatEnvoi.refus:
          if (apres.version == version) {
            apres
              ..etat = EtatSaisie.refusee
              ..motif = r.message;
            await store.ecrire(apres);
            notifyListeners();
            return r;
          }
          continue;
        case ResultatEnvoi.erreurServeur:
          // 5.0.2 : erreur du SERVEUR (5xx…), pas un refus : la saisie reste en attente, renvoyée automatiquement.
          apres
            ..tentatives = apres.tentatives + 1
            ..motif = r.message;
          await store.ecrire(apres);
          notifyListeners();
          return r;
        case ResultatEnvoi.horlogeBloquee:
          // 5.0.4 : heure du serveur fausse : rien n'est enregistré, la saisie RESTE en attente (même quantité
          // totale, renvoyée seule quand l'heure est remise). Le motif garde le message du serveur.
          apres.motif = r.message;
          await store.ecrire(apres);
          notifyListeners();
          return r;
        case ResultatEnvoi.reseau:
        case ResultatEnvoi.session:
          notifyListeners();
          return r;
      }
    }
    return const ReponseEnvoi(ResultatEnvoi.reseau, 'Trop de corrections successives : nouvel essai plus tard.');
  }

  /// 5.3.0 (demande 82 A) — envoi « ajouter » ; serveur sans le mode (MODE_INVALIDE, route absente) : la ligne
  /// redevient une quantité TOTALE (celle estimée par l'appareil) envoyée comme avant. Renvoie la réponse et la
  /// quantité à noter « envoyée » (quantité finale du serveur si communiquée, sinon le total estimé).
  Future<(ReponseEnvoi, int)> _ajouter(ServeurCumul serveur, SaisieLigne s, int ajout, String cle, int version) async {
    final ResultatAjout r;
    try {
      r = await serveur.ajouterQuantite(s.ligneId, ajout, cle);
    } catch (e) {
      return (ReponseEnvoi(ResultatEnvoi.reseau, 'Erreur réseau : $e'), s.quantite);
    }
    if (r.nonGere) {
      if (s.version == version) {
        s
          ..ajout = null
          ..cleAjout = null;
        await store.ecrire(s);
      }
      return (await _poser(serveur as SaisieServeur, s.ligneId, s.quantite, auteurServeur: s.origine == OrigineSaisie.versement), s.quantite);
    }
    final finale = r.quantiteFinale;
    if (r.reponse.estOk && finale != null && s.version == version) s.quantite = finale;
    return (r.reponse, s.quantite);
  }

  Future<ReponseEnvoi> _poser(SaisieServeur serveur, int ligneId, int quantite, {bool auteurServeur = false}) async {
    try {
      // Versement de la collecte : route qui enregistre l'auteur (session exigée).
      if (auteurServeur) return await serveur.poserQuantiteSession(ligneId, quantite);
      return await serveur.poserQuantite(ligneId, quantite);
    } catch (e) {
      return ReponseEnvoi(ResultatEnvoi.reseau, 'Erreur réseau : $e');
    }
  }

  /// Envoie tout de suite UNE saisie (corrections Écarts / Restants, mode Direct).
  /// Résultat `ok` seulement si le serveur a confirmé la dernière valeur saisie.
  Future<ReponseEnvoi> envoyerLigne(String inventaireId, int ligneId) async {
    await load();
    final cle = SaisieLigne.cleDe(inventaireId, ligneId);
    final s = _lignes[cle];
    if (s == null) return ReponseEnvoi.ok;
    if (s.envoyee) return ReponseEnvoi.ok;
    final serveur = _serveur();
    if (serveur == null) return const ReponseEnvoi(ResultatEnvoi.session, 'Non connecté au serveur.');
    final bool? ouvert;
    try {
      ouvert = await _inventaireOuvert(serveur, inventaireId);
    } on SessionServeurExpiree {
      const r = ReponseEnvoi(ResultatEnvoi.session, messageSessionExpiree);
      _noterResultat(r);
      return r;
    }
    if (ouvert == null) {
      _injoignable = true;
      _horlogeBloquee = null;
      notifyListeners();
      return const ReponseEnvoi(ResultatEnvoi.reseau, 'Serveur injoignable : impossible de vérifier l\'inventaire.');
    }
    if (!ouvert) {
      await _marquerCloture(inventaireId);
      return const ReponseEnvoi(ResultatEnvoi.refus, motifCloture);
    }
    final r = await _envoyerAJour(cle, serveur);
    _noterResultat(r);
    return r;
  }

  /// 5.0.2 : le serveur a-t-il répondu ? (ok / refus / session : oui ; réseau / erreur serveur : non).
  /// 5.0.4 : heure du serveur fausse : le serveur a répondu, mais refuse toute écriture (message gardé).
  void _noterJoignable(ReponseEnvoi r) {
    _horlogeBloquee = null;
    switch (r.type) {
      case ResultatEnvoi.reseau:
      case ResultatEnvoi.erreurServeur:
        _injoignable = true;
      case ResultatEnvoi.horlogeBloquee:
        _injoignable = false;
        _horlogeBloquee = r.message;
      case ResultatEnvoi.ok:
        _injoignable = false;
        _echecsReprise = 0;
        _toursAttente = 0;
      case ResultatEnvoi.refus:
      case ResultatEnvoi.session:
        _injoignable = false;
    }
  }

  /// Envoi DEMANDÉ ([inventaireId], null = tous) interrompu : il reprendra seul (reconnexion, retour du serveur).
  void _memoriserReprise(String? inventaireId) {
    final cle = inventaireId ?? '';
    final avant = _envoiARependre;
    _envoiARependre = avant == null || avant == cle ? cle : '';
  }

  void _noterResultat(ReponseEnvoi r) {
    if (r.type == ResultatEnvoi.session) _sessionExpiree = true;
    if (r.type == ResultatEnvoi.ok) _sessionExpiree = false;
    if (r.type == ResultatEnvoi.reseau ||
        r.type == ResultatEnvoi.session ||
        r.type == ResultatEnvoi.erreurServeur ||
        r.type == ResultatEnvoi.horlogeBloquee) {
      _derniereErreur = r.message;
    }
    notifyListeners();
  }

  /// Envoie les saisies en attente (d'un inventaire, ou toutes), dans l'ordre de saisie.
  /// Un seul envoi groupé à la fois : un second appel attend le premier puis repart.
  Future<BilanEnvoi> envoyer({String? inventaireId, bool seulementAuto = false, void Function(int fait, int total)? onProgress}) async {
    while (_envoiGroupe != null) {
      await _envoiGroupe;
    }
    final f = _envoyer(inventaireId: inventaireId, seulementAuto: seulementAuto, onProgress: onProgress);
    _envoiGroupe = f;
    notifyListeners();
    try {
      final bilan = await f;
      // 5.3.0 : envoi DEMANDÉ (« Envoyer », reprise d'un envoi demandé) : les commentaires en attente partent aussi.
      if (!seulementAuto) await rejouerCommentaires();
      return bilan;
    } finally {
      _envoiGroupe = null;
      notifyListeners();
    }
  }

  Future<BilanEnvoi> _envoyer({String? inventaireId, required bool seulementAuto, void Function(int, int)? onProgress}) async {
    await load();
    List<SaisieLigne> aEnvoyer() => lignes(inventaireId: inventaireId).where((s) => s.enAttente && (!seulementAuto || s.envoiAuto)).toList();
    var candidates = aEnvoyer();
    if (candidates.isEmpty) return const BilanEnvoi();
    final serveur = _serveur();
    if (serveur == null) {
      return BilanEnvoi(restantes: candidates.length, interruption: 'Non connecté au serveur : saisies gardées sur l\'appareil.');
    }

    // Inventaires clôturés : rien n'est envoyé, les saisies passent en « refusées ».
    var refusees = 0;
    for (final inv in candidates.map((s) => s.inventaireId).toSet()) {
      final bool? ouvert;
      try {
        ouvert = await _inventaireOuvert(serveur, inv);
      } on SessionServeurExpiree {
        // 401 / 403 dès la vérification de l'inventaire (session expirée AVANT tout envoi) : ce n'est
        // pas une panne réseau, il faut se reconnecter. Rien n'est perdu ; l'envoi reprend ensuite.
        _sessionExpiree = true;
        _derniereErreur = messageSessionExpiree;
        if (!seulementAuto) _memoriserReprise(inventaireId);
        notifyListeners();
        return BilanEnvoi(restantes: candidates.length, interruption: messageSessionExpiree, sessionExpiree: true);
      }
      if (ouvert == null) {
        const msg = 'Serveur injoignable : saisies gardées sur l\'appareil, nouvel essai automatique.';
        _derniereErreur = msg;
        _injoignable = true;
        _horlogeBloquee = null;
        if (!seulementAuto) _memoriserReprise(inventaireId);
        notifyListeners();
        return BilanEnvoi(restantes: candidates.length, interruption: msg);
      }
      if (!ouvert) {
        refusees += candidates.where((s) => s.inventaireId == inv).length;
        await _marquerCloture(inv);
      }
    }
    candidates = aEnvoyer();
    final total = candidates.length;
    var envoyees = 0;
    String? interruption;
    var session = false;
    // 5.0.2 : erreurs du serveur (5xx) consécutives ; la dernière, pour le message.
    var erreursServeurSuite = 0;
    String? erreurServeur;
    for (final s in candidates) {
      if (!s.enAttente) continue;
      final r = await _envoyerAJour(s.cle, serveur);
      if (r.type != ResultatEnvoi.erreurServeur) erreursServeurSuite = 0;
      switch (r.type) {
        case ResultatEnvoi.ok:
          envoyees++;
          onProgress?.call(envoyees, total);
        case ResultatEnvoi.refus:
          refusees++;
        case ResultatEnvoi.erreurServeur:
          // Gardée en attente. Serveur qui s'arrête (erreurs successives) : envoi interrompu, repris plus tard.
          erreurServeur = r.message;
          if (++erreursServeurSuite >= erreursServeurAvantInterruption) interruption = _messageErreurServeur(r.message);
        case ResultatEnvoi.reseau:
          interruption = r.message.isEmpty ? 'Serveur injoignable.' : r.message;
        case ResultatEnvoi.horlogeBloquee:
          // 5.0.4 : toute écriture est refusée tant que l'heure du serveur est fausse : inutile d'envoyer les
          // suivantes. Envoi interrompu (message du serveur tel quel), toutes gardées en attente, reprise espacée.
          interruption = r.message;
        case ResultatEnvoi.session:
          interruption = messageSessionExpiree;
          session = true;
      }
      if (interruption != null) break;
    }
    final restantes = aEnvoyer().length;
    // Erreur du serveur sur une ligne restée en attente : l'envoi n'est pas complet (message, reprise).
    if (interruption == null && erreurServeur != null && restantes > 0) interruption = _messageErreurServeur(erreurServeur);
    _derniereErreur = interruption;
    if (session) {
      _sessionExpiree = true;
      if (!seulementAuto) _memoriserReprise(inventaireId);
    } else if (interruption == null) {
      _sessionExpiree = false;
      if (!seulementAuto && (inventaireId == null || _envoiARependre == inventaireId)) _envoiARependre = null;
    } else if (!seulementAuto) {
      // 5.0.2 : serveur éteint / injoignable / en erreur pendant un envoi DEMANDÉ : il reprendra seul.
      _memoriserReprise(inventaireId);
    }
    notifyListeners();
    return BilanEnvoi(envoyees: envoyees, refusees: refusees, restantes: restantes, interruption: interruption, sessionExpiree: session);
  }

  static String _messageErreurServeur(String message) =>
      '${message.isEmpty ? 'Erreur du serveur.' : message} Saisies gardées sur l\'appareil, nouvel essai automatique.';

  /// Envoi automatique (mode Direct : tout ; sinon : corrections Écarts / Restants seulement).
  /// 5.0.2 : reprend aussi un envoi DEMANDÉ interrompu par une panne du serveur (hors session expirée, qui
  /// attend la reconnexion). Ne fait rien si un envoi groupé est déjà en cours ou si rien n'est à envoyer.
  Future<void> relancer() async {
    if (_envoiGroupe != null) return;
    await load();
    // 5.3.0 : commentaires en attente (mode Direct), sans rien changer à l'envoi des quantités.
    if (modeDirect()) await rejouerCommentaires();
    final reprise = _envoiARependre;
    if (reprise != null && !_sessionExpiree && _serveur() != null) {
      final b = await envoyer(inventaireId: reprise.isEmpty ? null : reprise);
      if (b.interruption != null) return;
    }
    final direct = modeDirect();
    final aEnvoyer = _lignes.values.any((s) => s.enAttente && (direct || s.envoiAuto));
    if (!aEnvoyer || _serveur() == null) return;
    await envoyer(seulementAuto: !direct);
  }

  /// Reprise automatique périodique (au retour du réseau, la file repart d'elle-même).
  /// 5.0.2 : relances espacées tant que le serveur ne répond pas ([repriseAutomatique]).
  void demarrerReprise({Duration intervalle = const Duration(seconds: 15)}) {
    _reprise?.cancel();
    _echecsReprise = 0;
    _toursAttente = 0;
    _reprise = Timer.periodic(intervalle, (_) => repriseAutomatique());
  }

  /// Un tour de la reprise automatique : relance, sauf pendant l'espacement qui suit des échecs (serveur
  /// éteint : 15 s, 30 s, 1 min, puis 2 min au plus entre deux essais). Toute réponse du serveur le remet à zéro.
  @visibleForTesting
  Future<void> repriseAutomatique() async {
    if (_toursAttente > 0) {
      _toursAttente--;
      return;
    }
    await relancer();
    // 5.0.4 : heure du serveur fausse : même espacement (pas de relance en boucle).
    if (serveurInjoignable || horlogeServeurBloquee) {
      _echecsReprise++;
      // 1, 2, 4 puis 8 intervalles (plafond) entre deux essais.
      final intervalles = (1 << (_echecsReprise - 1).clamp(0, 30)).clamp(1, plafondIntervallesReprise);
      _toursAttente = intervalles - 1;
    } else {
      _echecsReprise = 0;
      _toursAttente = 0;
    }
  }

  void arreterReprise() {
    _reprise?.cancel();
    _reprise = null;
  }

  /// Après une reconnexion réussie : la file repart.
  void signalerReconnexion() {
    _sessionExpiree = false;
    _derniereErreur = null;
    final reprise = _envoiARependre;
    _envoiARependre = null;
    notifyListeners();
    // Envoi demandé puis interrompu par la session : il reprend tel quel ; sinon envoi automatique.
    if (reprise != null) {
      unawaited(envoyer(inventaireId: reprise.isEmpty ? null : reprise));
    } else {
      unawaited(relancer());
    }
  }

  @override
  void dispose() {
    arreterReprise();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // Reprise des saisies des versions précédentes
  // ---------------------------------------------------------------------------

  static final RegExp _ancienneCle = RegExp(r'^inv_(.+?)_ray_(.+)_unsynced$');

  /// Reprend dans la file les saisies non envoyées gardées par les versions précédentes
  /// (`inv_<inventaire>_ray_<rayon>_unsynced`, une liste JSON de produits par rayon).
  /// Les anciennes clés ne sont supprimées qu'APRÈS relecture et vérification de la file.
  /// Renvoie le nombre de saisies reprises.
  Future<int> migrerAnciennesCles({SharedPreferences? prefs}) async {
    await load();
    final SharedPreferences p;
    try {
      p = prefs ?? await SharedPreferences.getInstance();
    } catch (_) {
      return 0;
    }
    var reprises = 0;
    final aVerifier = <String, Map<String, int>>{}; // clé ancienne -> {clé saisie: quantité}
    for (final cle in p.getKeys().toList()) {
      final m = _ancienneCle.firstMatch(cle);
      if (m == null) continue;
      final inv = m.group(1)!;
      final rayon = m.group(2)!;
      final brut = p.getString(cle);
      if (brut == null) {
        await p.remove(cle);
        continue;
      }
      final List<dynamic> liste;
      try {
        liste = json.decode(brut) as List<dynamic>;
      } catch (e) {
        if (kDebugMode) debugPrint('Saisies : ancienne clé illisible gardée ($cle)');
        continue;
      }
      final attendues = <String, int>{};
      for (final brutP in liste) {
        if (brutP is! Map) continue;
        final id = brutP['id'];
        final q = brutP['quantiteSaisie'];
        if (id is! num || q is! num) continue;
        if (brutP['isSynced'] == true) continue;
        final cleSaisie = SaisieLigne.cleDe(inv, id.toInt());
        final existante = _lignes[cleSaisie];
        if (existante != null) {
          attendues[cleSaisie] = existante.quantite;
          continue;
        }
        final now = _clock();
        final s = SaisieLigne(
          inventaireId: inv,
          ligneId: id.toInt(),
          cip: '${brutP['produitCip'] ?? ''}',
          nom: '${brutP['produitName'] ?? ''}',
          rayonId: rayon,
          rayonLibelle: brutP['locationLabel'] as String?,
          quantite: q.toInt() < 0 ? 0 : q.toInt(),
          origine: OrigineSaisie.migration,
          creeLe: now,
          modifieLe: now,
        );
        _lignes[cleSaisie] = s;
        await store.ecrire(s);
        attendues[cleSaisie] = s.quantite;
        reprises++;
      }
      aVerifier[cle] = attendues;
    }
    if (aVerifier.isEmpty) return 0;
    // Relecture du stockage : on ne supprime une ancienne clé que si toutes ses saisies y sont.
    List<SaisieLigne> relues;
    try {
      relues = await store.lire();
    } catch (_) {
      return reprises;
    }
    final parCle = {for (final s in relues) s.cle: s};
    for (final e in aVerifier.entries) {
      final ok = e.value.entries.every((a) => parCle[a.key]?.quantite == a.value);
      if (ok) await p.remove(e.key);
    }
    notifyListeners();
    return reprises;
  }
}
