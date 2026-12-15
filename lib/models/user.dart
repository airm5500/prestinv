// lib/models/user.dart

/// 5.1.0 (demande 75, réponse du serveur du 30/11) — droits d'inventaire donnés par le serveur dans l'objet
/// `droits` de `POST v1/user/auth` : `voirStockTheorique` (P_INVENTAIRE_VOIR_STOCK_THEORIQUE),
/// `voirDejaCompte` (P_INVENTAIRE_VOIR_DEJA_COMPTE), `cumulQuantite` (paramètre KEY_INVENTAIRE_CUMUL_QUANTITE).
/// Présent seulement si le serveur est à jour (`voirStockTheorique` booléen) ; sinon (ancien serveur) les
/// réglages de l'appareil restent en vigueur. Un champ manquant ou illisible : null (réglage de l'appareil).
class DroitsInventaire {
  final bool voirStockTheorique;
  final bool? voirDejaCompte;
  final bool? cumulQuantite;
  const DroitsInventaire({required this.voirStockTheorique, this.voirDejaCompte, this.cumulQuantite});

  /// null : `droits` absent, ou sans `voirStockTheorique` booléen (serveur ancien).
  static DroitsInventaire? depuis(Object? droits) {
    if (droits is! Map || droits['voirStockTheorique'] is! bool) return null;
    bool? b(String cle) => droits[cle] is bool ? droits[cle] as bool : null;
    return DroitsInventaire(
        voirStockTheorique: droits['voirStockTheorique'] as bool, voirDejaCompte: b('voirDejaCompte'), cumulQuantite: valeurParametre(droits['cumulQuantite']));
  }

  /// 5.2.0 — `cumulQuantite` est un PARAMÈTRE de l'officine (t_parameters, KEY_INVENTAIRE_CUMUL_QUANTITE), pas un
  /// privilège : le serveur du 30/11 l'envoie en booléen, mais une valeur brute du paramètre est lue aussi — vrai :
  /// `true`, 1, « 1 », « true », « vrai », « O », « oui », « Y », « yes » ; faux : `false`, 0, « 0 », « false », « faux »,
  /// « N », « non », « no » (casse et espaces ignorés). Autre valeur (absente, null, illisible) : null → réglage de
  /// l'appareil, comme avant.
  static bool? valeurParametre(Object? v) {
    if (v is bool) return v;
    if (v is num) return v == 1 ? true : (v == 0 ? false : null);
    if (v is String) {
      final t = v.trim().toLowerCase();
      if (const {'1', 'true', 'vrai', 'o', 'oui', 'y', 'yes'}.contains(t)) return true;
      if (const {'0', 'false', 'faux', 'n', 'non', 'no'}.contains(t)) return false;
    }
    return null;
  }
}

class AppUser {
  final String id;
  final String login;
  final String firstName;
  final String lastName;
  final String officine;

  /// Écran d'accueil que le serveur Prestige attribue au profil (« xtypeuser » de la réponse de
  /// POST /user/auth) : « dashboard » pour l'utilisateur système, le pharmacien, l'administrateur et le
  /// super administrateur (AccountResource.auth) ; « mainmenumanager » pour les autres profils.
  /// null : serveur qui ne l'envoie pas (profil inconnu).
  final String? typeAccueil;

  /// 4.15 — Droit de CRÉER un inventaire donné par le serveur (`droits.creerInventaire` de la réponse de
  /// connexion, privilège P_CREER_INVENTAIRE, demande 10). null : serveur qui ne l'envoie pas (ancien).
  final bool? droitCreation;

  /// 5.1.0 — droits d'inventaire du serveur à jour (null : serveur ancien). Voir [DroitsInventaire].
  final DroitsInventaire? droitsInventaire;

  /// Droit de création qui décide : celui du serveur ; serveur à jour (5.1.0) sans `creerInventaire` lisible :
  /// refusé (le réglage de l'appareil « autres comptes » n'existe plus) ; serveur ancien : null (règles 4.13).
  bool? get droitCreationServeur => droitCreation ?? (droitsInventaire != null ? false : null);

  AppUser({
    required this.id,
    required this.login,
    required this.firstName,
    required this.lastName,
    required this.officine,
    this.typeAccueil,
    this.droitCreation,
    this.droitsInventaire,
  });

  /// Administrateur ou pharmacien ? null : le serveur ne l'a pas dit (voir [typeAccueil]).
  bool? get adminOuPharmacien {
    final t = typeAccueil?.trim().toLowerCase();
    if (t == null || t.isEmpty) return null;
    return t == 'dashboard';
  }

  /// Nom affiché (« Prénom Nom »), l'identifiant à défaut.
  String get nomComplet {
    final n = [firstName.trim(), lastName.trim()].where((e) => e.isNotEmpty).join(' ');
    return n.isEmpty ? login : n;
  }

  factory AppUser.fromJson(Map<String, dynamic> json) {
    return AppUser(
      id: json['str_USER_ID'] ?? '',
      login: json['str_LOGIN'] ?? '',
      firstName: json['str_FIRST_NAME'] ?? '',
      lastName: json['str_LAST_NAME'] ?? '',
      officine: json['OFFICINE'] ?? '',
      typeAccueil: json['xtypeuser'] is String ? json['xtypeuser'] as String : null,
      droitCreation: json['droits'] is Map && (json['droits'] as Map)['creerInventaire'] is bool ? (json['droits'] as Map)['creerInventaire'] as bool : null,
      droitsInventaire: DroitsInventaire.depuis(json['droits']),
    );
  }
}