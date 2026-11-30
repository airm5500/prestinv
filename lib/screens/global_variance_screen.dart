// lib/screens/global_variance_screen.dart

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:prestinv/api/api_service.dart';
import 'package:prestinv/config/app_colors.dart';
import 'package:prestinv/config/app_config.dart';
import 'package:prestinv/models/product.dart';
import 'package:prestinv/models/rayon.dart';
import 'package:prestinv/providers/auth_provider.dart';
import 'package:prestinv/widgets/numeric_keyboard.dart';
import 'package:prestinv/saisie/saisie.dart';
import 'package:prestinv/saisie/saisie_correction.dart';
import 'package:prestinv/utils/saisie_input.dart';
import 'package:prestinv/widgets/chargement_erreur.dart';

class GlobalVarianceScreen extends StatefulWidget {
  final String inventoryId;
  final String inventoryName;

  const GlobalVarianceScreen({
    super.key,
    required this.inventoryId,
    required this.inventoryName,
  });

  @override
  State<GlobalVarianceScreen> createState() => _GlobalVarianceScreenState();
}

class _GlobalVarianceScreenState extends State<GlobalVarianceScreen> {
  final _searchController = TextEditingController();
  final _searchFocusNode = FocusNode();
  Timer? _debounceTimer;

  late ApiService _apiService;

  List<Product> _allVariances = [];
  List<Product> _displayedVariances = [];
  List<Rayon> _rayons = [];
  Rayon? _selectedRayonFilter;

  bool _isLoading = true;
  String? _errorMessage;
  Object? _erreur;

  // --- NOUVEAU : Mémoire des écarts réellement validés ---
  final Set<int> _correctedProductIds = {};

  @override
  void initState() {
    super.initState();
    final authProvider = Provider.of<AuthProvider>(context, listen: false);
    _apiService = ApiService(
      baseUrl: Provider.of<AppConfig>(context, listen: false).currentApiUrl,
      cookie: () => authProvider.sessionCookie,
    );

    _loadInitialData();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocusNode.dispose();
    _debounceTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadInitialData() async {
    setState(() { _isLoading = true; _errorMessage = null; _erreur = null; });
    try {
      final futures = await Future.wait([
        _apiService.fetchGlobalVariances(widget.inventoryId),
        _apiService.fetchRayons(widget.inventoryId)
      ]);

      if (mounted) {
        setState(() {
          _allVariances = futures[0] as List<Product>;
          _rayons = futures[1] as List<Rayon>;

          _applyFilters();
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = messageErreur(e);
          _erreur = e;
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _loadAllVariances() async {
    setState(() { _isLoading = true; _errorMessage = null; _erreur = null; });
    try {
      final products = await _apiService.fetchGlobalVariances(widget.inventoryId);
      if (mounted) {
        setState(() {
          _allVariances = products;
          _applyFilters();
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = messageErreur(e);
          _erreur = e;
          _isLoading = false;
        });
      }
    }
  }

  // --- LOGIQUE DE SÉCURITÉ DE SORTIE ---
  Future<bool> _handleExitSecurity() async {
    if (_displayedVariances.isEmpty) return true;

    // On compte combien de produits affichés n'ont pas encore été validés
    int remaining = _displayedVariances.where((p) => !_correctedProductIds.contains(p.id)).length;

    if (remaining == 0) return true; // Tout a été corrigé

    // S'il reste des produits à corriger, on bloque et on avertit
    return await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('Quitter la correction ?'),
        content: Text('Attention, il reste encore $remaining écart(s) à vérifier dans cette liste.\n\nVous avez l\'obligation de tous les traiter.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false), // Annule la sortie
              child: const Text('Rester et Corriger')
          ),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true), // Force la sortie (Optionnel, vous pouvez le retirer pour bloquer totalement)
              child: const Text('Forcer la sortie', style: TextStyle(color: Colors.red))
          ),
        ],
      ),
    ) ?? false;
  }

  void _onSearchChanged(String query) {
    if (_debounceTimer?.isActive ?? false) _debounceTimer!.cancel();
    _applyFilters(query: query);
    _debounceTimer = Timer(const Duration(milliseconds: 500), () {
      if (query.isNotEmpty) _performApiSearch(query);
    });
  }

  // Dans lib/screens/global_variance_screen.dart

  void _onRayonFilterChanged(Rayon? rayon) async {
    setState(() {
      _selectedRayonFilter = rayon;
      _isLoading = true; // On affiche le sablier pendant qu'on interroge le serveur
      _errorMessage = null;
      _erreur = null;
    });

    try {
      List<Product> newVariances;

      if (rayon == null) {
        // Cas 1 : "Tous les emplacements" -> On garde l'ancienne méthode globale
        newVariances = await _apiService.fetchGlobalVariances(widget.inventoryId);
      } else {
        // Cas 2 : Un rayon spécifique -> ON UTILISE VOTRE API AVEC L'ID !
        newVariances = await _apiService.fetchTouchedProductsByRayon(
            widget.inventoryId,
            rayon.id
        );
      }

      if (mounted) {
        setState(() {
          _allVariances = newVariances;
          // On réapplique le filtre de la barre de recherche au cas où vous auriez scanné un truc
          _applyFilters(query: _searchController.text);
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = messageErreur(e);
          _erreur = e;
          _isLoading = false;
        });
      }
    }
  }

  void _applyFilters({String query = ''}) {
    List<Product> temp = List.from(_allVariances);

    // Filtre par Texte/Scan (Géré localement pour être très rapide)
    if (query.isNotEmpty) {
      final lowerQuery = query.toLowerCase();
      temp = temp.where((p) =>
      p.produitCip.contains(lowerQuery) ||
          p.produitName.toLowerCase().contains(lowerQuery)
      ).toList();
    }

    setState(() {
      _displayedVariances = temp;
    });
  }

  Future<void> _performApiSearch(String query) async {
    query = SaisieInput.nettoyerRecherche(query);
    if (query.isEmpty) return;
    try {
      final results = await _apiService.fetchGlobalVariances(widget.inventoryId, query: query);
      if (!mounted) return;

      if (results.length == 1) {
        setState(() { _displayedVariances = results; });
        _openCorrectionDialog(0);
        _searchController.clear();
        _applyFilters();
        FocusScope.of(context).unfocus();
      } else if (results.isNotEmpty) {
        setState(() { _displayedVariances = results; });
      }
    } catch (e) {
      // Recherche en échec : on le dit (avant : erreur avalée, rien ne se passait).
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(messageErreur(e)), backgroundColor: Colors.red));
      }
    }
  }

  // --- CORRECTION AVEC NAVIGATION (< >) ---
  void _openCorrectionDialog(int startIndex) {
    int currentIndex = startIndex;
    final qtyController = TextEditingController();
    final appConfig = Provider.of<AppConfig>(context, listen: false);
    // Envoi en cours (OK verrouillé) et message d'erreur affiché dans la fenêtre.
    bool envoiEnCours = false;
    String? erreur;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        return StatefulBuilder(
            builder: (context, setDialogState) {
              final product = _displayedVariances[currentIndex];
              final bool isValidated = _correctedProductIds.contains(product.id);

              return AlertDialog(
                title: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(isValidated ? '✅ Écart Vérifié' : 'Correction Écart',
                            style: TextStyle(fontSize: 14, color: isValidated ? Colors.green : Colors.grey, fontWeight: FontWeight.bold)),
                        Text('${currentIndex + 1} / ${_displayedVariances.length}',
                            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.blue)),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(product.produitName,
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis
                    ),
                    Text('CIP: ${product.produitCip}', style: const TextStyle(fontSize: 14)),
                    if (product.locationLabel != null)
                      Text('Emplacement: ${product.locationLabel}', style: const TextStyle(fontSize: 13, color: Colors.blueGrey)),
                    const Divider(),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        // 5.1.0 : quantité non communiquée par le serveur → « *** », jamais « 0 ».
                        if (appConfig.showTheoreticalStock && product.quantiteInitiale != null)
                          Text('Théo: ${product.quantiteInitiale}', style: const TextStyle(fontWeight: FontWeight.bold))
                        else
                          const Text('Théo: ***', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.grey)),

                        Text(
                            'Saisi: ${qteTexte(product.quantiteSaisie, '***')}',
                            style: TextStyle(
                                fontWeight: FontWeight.bold,
                                color: product.ecart == null ? Colors.grey : (product.ecart == 0 ? Colors.green : Colors.red)
                            )
                        ),
                      ],
                    ),
                  ],
                ),
                content: SizedBox(
                  width: double.maxFinite,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // --- NAVIGATION ET SAISIE ---
                      Row(
                        children: [
                          // Flèche Précédent
                          IconButton(
                            icon: Icon(Icons.chevron_left, size: 36, color: currentIndex > 0 ? Colors.deepPurple : Colors.grey),
                            onPressed: currentIndex > 0 && !envoiEnCours ? () {
                              setDialogState(() {
                                currentIndex--;
                                qtyController.clear();
                                erreur = null;
                              });
                            } : null,
                          ),
                          // Champ Quantité
                          Expanded(
                            child: TextField(
                              controller: qtyController,
                              textAlign: TextAlign.center,
                              style: const TextStyle(fontSize: 32, fontWeight: FontWeight.bold, color: AppColors.accent),
                              decoration: InputDecoration(labelText: 'Quantité', border: const OutlineInputBorder(), errorText: erreur, errorMaxLines: 4),
                              readOnly: true,
                              autofocus: true,
                              showCursor: true,
                            ),
                          ),
                          // Flèche Suivant
                          IconButton(
                            icon: Icon(Icons.chevron_right, size: 36, color: currentIndex < _displayedVariances.length - 1 ? Colors.deepPurple : Colors.grey),
                            onPressed: currentIndex < _displayedVariances.length - 1 && !envoiEnCours ? () {
                              setDialogState(() {
                                currentIndex++;
                                qtyController.clear();
                                erreur = null;
                              });
                            } : null,
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      // Clavier
                      SizedBox(
                        height: 280,
                        child: NumericKeyboard(
                          okActif: !envoiEnCours,
                          onKeyPressed: (key) async {
                            if (key == 'OK') {
                              if (envoiEnCours) return;
                              final e = SaisieInput.erreurQuantite(qtyController.text);
                              if (e != null) {
                                setDialogState(() => erreur = e);
                                return;
                              }
                              final int qty = SaisieInput.parseQuantite(qtyController.text)!;

                              // 1. Enregistrée sur l'appareil puis envoyée ; « validé » SEULEMENT si le
                              //    serveur a confirmé (avant : marqué validé même en cas d'échec).
                              setDialogState(() {
                                envoiEnCours = true;
                                erreur = null;
                              });
                              final echec = await _applyCorrection(product, qty);
                              if (!ctx.mounted) return;
                              setDialogState(() {
                                envoiEnCours = false;
                                erreur = echec;
                              });
                              if (echec != null) return; // pas de passage au suivant : à refaire ou à passer (›)
                              setState(() { _correctedProductIds.add(product.id); }); // Mémorise la validation

                              // 2. Passage automatique
                              if (currentIndex < _displayedVariances.length - 1) {
                                setDialogState(() {
                                  currentIndex++;
                                  qtyController.clear();
                                });
                              } else {
                                Navigator.of(ctx).pop();
                                ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(content: Text('Fin de la liste atteinte.'), backgroundColor: Colors.blue)
                                );
                                Future.delayed(const Duration(milliseconds: 100), () {
                                  if (mounted) _searchFocusNode.requestFocus();
                                });
                              }

                            } else if (key == 'DEL') {
                              if (qtyController.text.isNotEmpty) {
                                qtyController.text = qtyController.text.substring(0, qtyController.text.length - 1);
                              }
                            } else {
                              qtyController.text = SaisieInput.ajouterChiffre(qtyController.text, key);
                              if (erreur != null) setDialogState(() => erreur = null);
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                      onPressed: envoiEnCours ? null : () => Navigator.of(ctx).pop(),
                      child: const Text('Fermer', style: TextStyle(color: Colors.red))
                  ),
                ],
              );
            }
        );
      },
    );
  }

  /// Enregistre sur l'appareil puis envoie. La valeur affichée ne change qu'après confirmation du
  /// serveur. Renvoie `null` si confirmé, sinon le message d'échec.
  Future<String?> _applyCorrection(Product product, int newQuantity) async {
    try {
      final r = await corrigerQuantite(
        inventoryId: widget.inventoryId,
        inventoryName: widget.inventoryName,
        product: product,
        quantite: newQuantity,
        origine: OrigineSaisie.ecarts,
        rayonId: _selectedRayonFilter?.id,
        rayonLibelle: _selectedRayonFilter?.libelle,
        auteur: Provider.of<AuthProvider>(context, listen: false).user?.login ?? '',
      );
      if (r.estOk) {
        if (mounted) setState(() => product.quantiteSaisie = newQuantity);
        return null;
      }
      return messageEchecCorrection(r);
    } catch (e) {
      return 'Enregistrement impossible sur l\'appareil : $e';
    }
  }

  @override
  Widget build(BuildContext context) {
    final appConfig = Provider.of<AppConfig>(context);

    // Ajout du WillPopScope pour intercepter la touche "Retour" du téléphone
    return WillPopScope(
      onWillPop: _handleExitSecurity,
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: () async {
              if (await _handleExitSecurity()) {
                if (mounted) Navigator.of(context).pop();
              }
            },
          ),
          title: const Text('Correction Écarts'),
          actions: [
            IconButton(
              icon: const Icon(Icons.refresh),
              onPressed: _loadAllVariances,
              tooltip: 'Actualiser la liste',
            )
          ],
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12.0, 12.0, 12.0, 4.0),
              child: TextField(
                controller: _searchController,
                inputFormatters: SaisieInput.rechercheFormatters,
                focusNode: _searchFocusNode,
                textInputAction: TextInputAction.search,
                onChanged: _onSearchChanged,
                onSubmitted: (val) => _performApiSearch(val),
                autofocus: true,
                decoration: InputDecoration(
                  labelText: 'Scanner ou Rechercher un produit',
                  hintText: 'CIP, Nom...',
                  prefixIcon: const Icon(Icons.qr_code_scanner, size: 28, color: AppColors.primary),
                  border: const OutlineInputBorder(),
                  filled: true,
                  fillColor: Colors.white,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 10.0),
                  suffixIcon: _searchController.text.isNotEmpty
                      ? IconButton(
                    icon: const Icon(Icons.clear),
                    onPressed: () {
                      _searchController.clear();
                      _applyFilters();
                      _searchFocusNode.requestFocus();
                    },
                  )
                      : null,
                ),
              ),
            ),

            if (_rayons.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 4.0),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12.0),
                  decoration: BoxDecoration(
                    color: Colors.blue.shade50,
                    borderRadius: BorderRadius.circular(8.0),
                    border: Border.all(color: Colors.blue.shade200),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<Rayon?>(
                      isExpanded: true,
                      value: _selectedRayonFilter,
                      icon: const Icon(Icons.filter_list, color: AppColors.primary),
                      hint: const Text("Filtrer par emplacement", style: TextStyle(fontWeight: FontWeight.bold)),
                      items: [
                        const DropdownMenuItem<Rayon?>(
                          value: null,
                          child: Text("Tous les emplacements", style: TextStyle(fontWeight: FontWeight.bold)),
                        ),
                        ..._rayons.map((Rayon r) {
                          return DropdownMenuItem<Rayon?>(
                            value: r,
                            child: Text(r.libelle, style: const TextStyle(fontSize: 14)),
                          );
                        }).toList(),
                      ],
                      onChanged: _onRayonFilterChanged,
                    ),
                  ),
                ),
              ),

            const Divider(height: 1, thickness: 1),

            Expanded(
              child: _isLoading
                  ? const Center(child: CircularProgressIndicator())
                  : _errorMessage != null
                  ? LoadErrorView.depuis(_erreur ?? _errorMessage!, onRetry: () => _rayons.isEmpty ? _loadInitialData() : _onRayonFilterChanged(_selectedRayonFilter))
                  : _displayedVariances.isEmpty
                  ? Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.check_circle_outline, size: 64, color: Colors.green.shade300),
                    const SizedBox(height: 16),
                    const Text("Aucun écart trouvé !", style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                    const Text("Tout semble correct pour ce filtre.", style: TextStyle(color: Colors.grey)),
                  ],
                ),
              )
                  : ListView.separated(
                itemCount: _displayedVariances.length,
                separatorBuilder: (ctx, i) => const Divider(height: 1),
                itemBuilder: (ctx, i) {
                  final p = _displayedVariances[i];
                  final ecart = p.ecart; // 5.1.0 : null = non calculable (quantité non communiquée)
                  final isValidated = _correctedProductIds.contains(p.id); // Vérifie si on a cliqué sur OK pour ce produit

                  Color badgeColor;
                  Color badgeTextColor;
                  Color badgeBorderColor;

                  if (ecart != null && ecart > 0) {
                    badgeColor = Colors.green.shade100;
                    badgeTextColor = Colors.green.shade800;
                    badgeBorderColor = Colors.green;
                  } else if (ecart != null && ecart < 0) {
                    badgeColor = Colors.red.shade100;
                    badgeTextColor = Colors.red.shade800;
                    badgeBorderColor = Colors.red;
                  } else {
                    badgeColor = Colors.grey.shade100;
                    badgeTextColor = Colors.grey.shade800;
                    badgeBorderColor = Colors.grey;
                  }

                  return ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 4.0),
                    // Ajout d'une coche verte visuelle si le produit a été vérifié
                    leading: isValidated
                        ? const Icon(Icons.check_circle, color: Colors.green)
                        : const Icon(Icons.radio_button_unchecked, color: Colors.grey),
                    title: Text(
                      p.produitName,
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                        color: isValidated ? Colors.grey.shade700 : Colors.black, // Grise légèrement le nom si validé
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                        'CIP: ${p.produitCip}${p.locationLabel != null ? ' • ${p.locationLabel}' : ''}',
                        style: const TextStyle(fontSize: 12)
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            if (appConfig.showTheoreticalStock && p.quantiteInitiale != null)
                              Text('Théo: ${p.quantiteInitiale}', style: const TextStyle(fontSize: 11, color: Colors.grey))
                            else
                              const Text('Théo: ***', style: TextStyle(fontSize: 11, color: Colors.grey)),

                            Text('Saisi: ${qteTexte(p.quantiteSaisie, '***')}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                          ],
                        ),
                        const SizedBox(width: 8),
                        Container(
                          width: 45,
                          alignment: Alignment.center,
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          decoration: BoxDecoration(
                              color: badgeColor,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: badgeBorderColor)
                          ),
                          child: Text(
                            ecart == null ? '—' : ((ecart > 0) ? "+$ecart" : "$ecart"),
                            style: TextStyle(
                                color: badgeTextColor,
                                fontWeight: FontWeight.bold,
                                fontSize: 12
                            ),
                          ),
                        )
                      ],
                    ),
                    onTap: () => _openCorrectionDialog(i),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}