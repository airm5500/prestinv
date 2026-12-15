// lib/ui/ecrans/commentaire_ligne.dart
// Nouvelle interface — 5.3.0 : COMMENTAIRE PAR LIGNE D'INVENTAIRE (voir lib/inventaire/commentaires.dart).
//  - [BoutonCommentaire] : icône « note » à DROITE de la ligne, hors de la zone de quantité, zone de toucher
//    48 × 48 qui lui est propre (un appui n'ouvre ni ne valide jamais la quantité, et inversement). Deux états :
//    contour (pas de commentaire), pleine et colorée (commentaire présent). Masquée si le serveur ne donne pas
//    le commentaire (serveur ancien) : rien ne change.
//  - [ApercuCommentaire] : première ligne du texte DU SERVEUR, en petit, sous le libellé ; « en attente d'envoi »
//    ou le refus du serveur (409, 404) sur la ligne concernée.
//  - [ouvrirFeuilleCommentaire] : feuille du bas, texte prérempli et présélectionné, clavier ouvert, compteur
//    « n / 255 », « Enregistrer » et « Effacer le commentaire » ; pas de fenêtre de confirmation : « ✓ Enregistré »
//    dans le bouton, puis la feuille se ferme. Inventaire clôturé : lecture seule.
// Aucune requête tant que l'icône n'est pas touchée ; le texte n'est jamais journalisé.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:prestinv/inventaire/commentaires.dart';
import 'package:prestinv/models/product.dart';
import 'package:prestinv/saisie/saisie_queue.dart';
import 'package:prestinv/ui/theme.dart';
import 'package:provider/provider.dart';

/// File des saisies de l'écran (Provider), sinon celle de l'application.
SaisieQueue? _file(BuildContext context) {
  try {
    return Provider.of<SaisieQueue>(context, listen: false);
  } catch (_) {
    return SaisieQueue.instance;
  }
}

/// Première ligne d'un commentaire (le serveur le ramène déjà à une ligne ; prudence pour un texte ancien).
String premiereLigne(String texte) => texte.split(RegExp(r'[\r\n]')).first.trim();

/// Icône « note » d'une ligne produit. [lectureSeule] : forcée (sinon : inventaire clôturé connu de l'appareil).
class BoutonCommentaire extends StatelessWidget {
  final String inventoryId;
  final Product product;

  /// Appelé à la fermeture de la feuille (saisie guidée : le champ de scan reprend le focus).
  final VoidCallback? apres;
  const BoutonCommentaire({super.key, required this.inventoryId, required this.product, this.apres});

  @override
  Widget build(BuildContext context) {
    final q = _file(context);
    if (q == null) return const SizedBox.shrink();
    final fc = q.commentaires;
    return ListenableBuilder(
      listenable: fc,
      builder: (context, _) {
        if (!fc.disponible(inventoryId, product)) return const SizedBox.shrink();
        final nv = context.nv;
        final present = fc.present(inventoryId, product);
        final attente = fc.enAttente(inventoryId, product.id) != null;
        final erreur = fc.erreur(inventoryId, product.id) != null;
        final couleur = erreur ? nv.erreur.fg : (present || attente ? nv.action : nv.gris);
        return Semantics(
          button: true,
          label: present ? 'Commentaire de la ligne (présent)' : 'Ajouter un commentaire à la ligne',
          excludeSemantics: true,
          child: InkResponse(
            key: ValueKey('nv-commentaire-${product.id}'),
            radius: 24,
            onTap: () async {
              await ouvrirFeuilleCommentaire(context, inventoryId: inventoryId, product: product);
              apres?.call();
            },
            child: SizedBox(
              width: 48,
              height: 48,
              child: Stack(alignment: Alignment.center, children: [
                Icon(present ? Icons.sticky_note_2 : Icons.sticky_note_2_outlined,
                    key: ValueKey(present ? 'nv-commentaire-plein-${product.id}' : 'nv-commentaire-contour-${product.id}'), color: couleur, size: 24),
                if (attente || erreur)
                  Positioned(
                    top: 9,
                    right: 8,
                    child: Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(color: erreur ? nv.erreur.fg : Pal.amber, shape: BoxShape.circle, border: Border.all(color: nv.carte, width: 1.5)),
                    ),
                  ),
              ]),
            ),
          ),
        );
      },
    );
  }
}

/// Première ligne du commentaire (texte du serveur), en petit, sous le libellé ; rien s'il n'y en a pas.
class ApercuCommentaire extends StatelessWidget {
  final String inventoryId;
  final Product product;

  /// Ligne RÉSERVÉE même sans commentaire (saisie guidée : la carte garde sa hauteur d'un produit à l'autre),
  /// seulement si le serveur donne le commentaire (serveur ancien : rien, carte identique).
  final bool reserver;
  const ApercuCommentaire({super.key, required this.inventoryId, required this.product, this.reserver = false});

  @override
  Widget build(BuildContext context) {
    final q = _file(context);
    if (q == null) return const SizedBox.shrink();
    final fc = q.commentaires;
    return ListenableBuilder(
      listenable: fc,
      builder: (context, _) {
        final nv = context.nv;
        final erreur = fc.erreur(inventoryId, product.id);
        final attente = fc.enAttente(inventoryId, product.id) != null;
        final texte = premiereLigne(fc.texte(inventoryId, product) ?? '');
        if (erreur == null && !attente && texte.isEmpty) {
          if (!reserver || !fc.disponible(inventoryId, product)) return const SizedBox.shrink();
          return SizedBox(height: MediaQuery.textScalerOf(context).scale(12.5) * 1.4 + 2);
        }
        final (String ligne, Color couleur) = erreur != null
            ? (erreur, nv.erreur.fg)
            : attente
                ? (texte.isEmpty ? 'Commentaire en attente d\'envoi' : '$texte · modification en attente d\'envoi', nv.attente.fg)
                : (texte, nv.gris);
        return Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Row(children: [
            Icon(erreur != null ? Icons.error_outline : Icons.notes, size: 14, color: couleur),
            const SizedBox(width: 4),
            Expanded(
              child: Text(ligne,
                  key: ValueKey('nv-apercu-commentaire-${product.id}'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  strutStyle: const StrutStyle(fontSize: 12.5, height: 1.4, forceStrutHeight: true),
                  style: TextStyle(fontSize: 12.5, height: 1.4, color: couleur, fontStyle: erreur == null ? FontStyle.italic : FontStyle.normal, fontWeight: erreur == null ? FontWeight.w500 : FontWeight.w700)),
            ),
          ]),
        );
      },
    );
  }
}

/// Feuille du bas du commentaire de [product]. Se termine à la fermeture de la feuille.
Future<void> ouvrirFeuilleCommentaire(BuildContext context, {required String inventoryId, required Product product}) async {
  final q = _file(context);
  if (q == null) return;
  await q.commentaires.load();
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    constraints: const BoxConstraints(maxWidth: 640),
    builder: (_) => FeuilleCommentaire(file: q, inventoryId: inventoryId, product: product),
  );
}

class FeuilleCommentaire extends StatefulWidget {
  final SaisieQueue file;
  final String inventoryId;
  final Product product;
  const FeuilleCommentaire({super.key, required this.file, required this.inventoryId, required this.product});

  /// Durée d'affichage de « ✓ Enregistré » dans le bouton avant la fermeture.
  static const dureeConfirmation = Duration(milliseconds: 700);

  @override
  State<FeuilleCommentaire> createState() => _FeuilleCommentaireState();
}

class _FeuilleCommentaireState extends State<FeuilleCommentaire> {
  late final TextEditingController _ctrl;
  final _focus = FocusNode();
  late bool _lectureSeule;
  bool _envoi = false;
  String? _fait;
  String? _erreur;

  FileCommentaires get _fc => widget.file.commentaires;

  @override
  void initState() {
    super.initState();
    final inv = widget.inventoryId, p = widget.product;
    _lectureSeule = widget.file.inventaireCloture(inv);
    // Lecture seule : le texte du serveur. Sinon la saisie en attente, à défaut le texte du serveur.
    final initial = (_lectureSeule ? null : _fc.enAttente(inv, p.id)) ?? _fc.texte(inv, p) ?? '';
    // Texte prérempli et PRÉSÉLECTIONNÉ : une frappe le remplace, une flèche le garde.
    _ctrl = TextEditingController(text: initial)..selection = TextSelection(baseOffset: 0, extentOffset: initial.length);
    _erreur = _fc.erreur(inv, p.id);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _enregistrer(String texte) async {
    if (_envoi || _fait != null || _lectureSeule) return;
    setState(() {
      _envoi = true;
      _erreur = null;
    });
    final q = widget.file;
    final r = await _fc.enregistrer(
      inventaireId: widget.inventoryId,
      ligneId: widget.product.id,
      texte: texte,
      serveur: q.serveurCommentaires(),
      differer: !q.modeDirect(),
    );
    if (!mounted) return;
    switch (r.issue) {
      case IssueCommentaire.enregistre:
        // Texte du serveur (normalisé par lui), jamais celui saisi.
        widget.product.commentaire = r.texte ?? '';
        _confirmer(texte.trim().isEmpty ? '✓ Effacé' : '✓ Enregistré');
      case IssueCommentaire.enAttente:
      case IssueCommentaire.session:
        _confirmer('✓ Enregistré sur l\'appareil');
      case IssueCommentaire.cloture:
        setState(() {
          _envoi = false;
          _lectureSeule = true;
          _erreur = r.message;
          _ctrl.text = _fc.texte(widget.inventoryId, widget.product) ?? '';
        });
      case IssueCommentaire.ligneInconnue:
      case IssueCommentaire.routeAbsente:
      case IssueCommentaire.refus:
        setState(() {
          _envoi = false;
          _erreur = r.message;
        });
    }
  }

  Future<void> _confirmer(String libelle) async {
    setState(() {
      _envoi = false;
      _fait = libelle;
    });
    await Future<void>.delayed(FeuilleCommentaire.dureeConfirmation);
    if (mounted) Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final nv = context.nv;
    final p = widget.product;
    final serveur = _fc.texte(widget.inventoryId, p) ?? '';
    final bloque = _envoi || _fait != null;
    return Padding(
      key: const ValueKey('nv-feuille-commentaire'),
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(Icons.sticky_note_2_outlined, color: nv.action),
            const SizedBox(width: 8),
            Expanded(child: Text('Commentaire de la ligne', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: nv.encre))),
          ]),
          const SizedBox(height: 2),
          Text(p.produitName, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: nv.gris, fontSize: 14)),
          const SizedBox(height: 10),
          if (_lectureSeule)
            Container(
              key: const ValueKey('nv-commentaire-lecture-seule'),
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: nv.info.bg, borderRadius: BorderRadius.circular(12)),
              child: Text('Inventaire clôturé : commentaire en lecture seule.', style: TextStyle(color: nv.info.fg, fontWeight: FontWeight.w600)),
            ),
          TextField(
            key: const ValueKey('nv-commentaire-texte'),
            controller: _ctrl,
            focusNode: _focus,
            autofocus: !_lectureSeule,
            readOnly: _lectureSeule || bloque,
            minLines: 2,
            maxLines: 5,
            maxLength: FileCommentaires.longueurMax,
            maxLengthEnforcement: MaxLengthEnforcement.enforced,
            keyboardType: TextInputType.multiline,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              hintText: _lectureSeule ? 'Aucun commentaire' : 'Ce qui reste à faire sur cette ligne (lot périmé, à recompter…)',
            ),
            buildCounter: (context, {required currentLength, required isFocused, maxLength}) => Text('$currentLength / ${maxLength ?? FileCommentaires.longueurMax}',
                key: const ValueKey('nv-commentaire-compteur'), style: TextStyle(color: nv.gris, fontSize: 12.5)),
            onChanged: (_) {
              if (_erreur != null) setState(() => _erreur = null);
            },
          ),
          if (_erreur != null) ...[
            const SizedBox(height: 6),
            Text(_erreur!, key: const ValueKey('nv-commentaire-erreur'), style: TextStyle(color: nv.erreur.fg, fontWeight: FontWeight.w700, fontSize: 13.5)),
          ],
          const SizedBox(height: 10),
          if (_lectureSeule)
            OutlinedButton(key: const ValueKey('nv-commentaire-fermer'), onPressed: () => Navigator.of(context).maybePop(), child: const Text('Fermer'))
          else
            Row(children: [
              Expanded(
                child: OutlinedButton(
                  key: const ValueKey('nv-commentaire-effacer'),
                  style: OutlinedButton.styleFrom(foregroundColor: nv.erreur.fg, side: BorderSide(color: nv.erreur.fg, width: 1.5), minimumSize: const Size(48, 48)),
                  onPressed: bloque || (serveur.trim().isEmpty && _ctrl.text.trim().isEmpty && _fc.enAttente(widget.inventoryId, p.id) == null) ? null : () => _enregistrer(''),
                  child: const FittedBox(fit: BoxFit.scaleDown, child: Text('Effacer le commentaire')),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton(
                  key: const ValueKey('nv-commentaire-enregistrer'),
                  style: FilledButton.styleFrom(minimumSize: const Size(48, 48), backgroundColor: _fait != null ? Pal.green : null),
                  onPressed: bloque ? (_fait != null ? () {} : null) : () => _enregistrer(_ctrl.text),
                  child: _envoi
                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
                      : FittedBox(fit: BoxFit.scaleDown, child: Text(_fait ?? 'Enregistrer')),
                ),
              ),
            ]),
        ]),
      ),
    );
  }
}
