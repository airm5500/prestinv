// lib/screens/uncounted_screen.dart

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:prestinv/api/api_service.dart';
import 'package:prestinv/config/app_colors.dart';
import 'package:prestinv/config/app_config.dart';
import 'package:prestinv/models/product.dart';
import 'package:prestinv/models/rayon.dart';
import 'package:prestinv/providers/auth_provider.dart';
import 'package:prestinv/widgets/numeric_keyboard.dart';
import 'package:prestinv/providers/entry_provider.dart';
import 'package:prestinv/saisie/saisie.dart';
import 'package:prestinv/saisie/saisie_correction.dart';
import 'package:prestinv/utils/saisie_input.dart';
import 'package:prestinv/widgets/chargement_erreur.dart';

enum StockFilterType { none, less, more, lessEq, moreEq, diff, equal }

class UncountedScreen extends StatefulWidget {
  final String inventoryId;
  final String inventoryName;

  const UncountedScreen({
    super.key,
    required this.inventoryId,
    required this.inventoryName,
  });

  @override
  State<UncountedScreen> createState() => _UncountedScreenState();
}

class _UncountedScreenState extends State<UncountedScreen> {
  final _searchController = TextEditingController();
  final _searchFocusNode = FocusNode();

  Timer? _debounceTimer;
  bool _isSearching = false;

  late ApiService _apiService;

  List<Product> _allUntouched = [];
  List<Product> _displayedProducts = [];
  bool _isLoading = true;
  String? _errorMessage;
  Object? _erreur;

  /// Emplacements non chargés (le filtre par emplacement est indisponible) : bandeau + Réessayer.
  Object? _erreurRayons;

  List<Rayon> _rayons = [];
  Rayon? _selectedRayon;

  String? _notificationMessage;
  Color? _notificationColor;
  Timer? _notificationTimer;

  StockFilterType _currentFilterType = StockFilterType.none;
  int _currentFilterValue = 0;

  @override
  void initState() {
    super.initState();
    final authProvider = Provider.of<AuthProvider>(context, listen: false);
    _apiService = ApiService(
      baseUrl: Provider.of<AppConfig>(context, listen: false).currentApiUrl,
      cookie: () => authProvider.sessionCookie,
    );

    _searchFocusNode.addListener(() {
      setState(() {
        _isSearching = _searchFocusNode.hasFocus;
      });
    });

    _loadRayons();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocusNode.dispose();
    _debounceTimer?.cancel();
    _notificationTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadRayons() async {
    try {
      final rayons = await _apiService.fetchRayons(widget.inventoryId);
      if (mounted) {
        setState(() {
          _rayons = rayons;
          _erreurRayons = null;
        });

        final provider = Provider.of<EntryProvider>(context, listen: false);
        provider.loadRayonStatuses(_apiService, widget.inventoryId);

        _loadUntouchedProducts();
      }
    } catch (e) {
      if (mounted) setState(() => _erreurRayons = e);
      _loadUntouchedProducts();
    }
  }

  Future<void> _loadUntouchedProducts() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _erreur = null;
    });
    try {
      List<Product> products;
      if (_selectedRayon != null) {
        products = await _apiService.fetchUntouchedProductsByRayon(
            widget.inventoryId, _selectedRayon!.id);
      } else {
        products = await _apiService.fetchUntouchedProducts(widget.inventoryId);
      }

      if (mounted) {
        setState(() {
          _allUntouched = products;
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

  void _onSearchChanged(String query) {
    if (_debounceTimer?.isActive ?? false) _debounceTimer!.cancel();
    _applyFilters();
    _debounceTimer = Timer(const Duration(milliseconds: 500), () {
      if (query.isNotEmpty) {
        _performApiSearch(query);
      }
    });
  }

  void _applyFilters() {
    final query = _searchController.text.toLowerCase();

    setState(() {
      _displayedProducts = _allUntouched.where((p) {
        bool matchesQuery = true;
        if (query.isNotEmpty) {
          matchesQuery = p.produitCip.contains(query) ||
              p.produitName.toLowerCase().contains(query);
        }

        bool matchesStock = true;
        if (_currentFilterType != StockFilterType.none) {
          // 5.1.0 : stock théorique non communiqué → aucune condition sur le stock n'est remplie.
          final stock = p.quantiteInitiale ?? 0;
          final val = _currentFilterValue;
          if (p.quantiteInitiale == null) {
            matchesStock = false;
          } else {
            switch (_currentFilterType) {
            case StockFilterType.less:
              matchesStock = stock < val;
              break;
            case StockFilterType.more:
              matchesStock = stock > val;
              break;
            case StockFilterType.lessEq:
              matchesStock = stock <= val;
              break;
            case StockFilterType.moreEq:
              matchesStock = stock >= val;
              break;
            case StockFilterType.diff:
              matchesStock = stock != val;
              break;
            case StockFilterType.equal:
              matchesStock = stock == val;
              break;
            default:
              break;
            }
          }
        }

        return matchesQuery && matchesStock;
      }).toList();
    });
  }

  void _showStockFilterDialog() {
    StockFilterType tempType = _currentFilterType;
    final TextEditingController valController =
    TextEditingController(text: _currentFilterValue.toString());

    showDialog(
        context: context,
        builder: (ctx) {
          return StatefulBuilder(
            builder: (context, setDialogState) {
              return AlertDialog(
                title: const Text("Filtrer par Stock Théo"),
                content: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      RadioListTile<StockFilterType>(
                        title: const Text("Aucun filtre"),
                        value: StockFilterType.none,
                        groupValue: tempType,
                        dense: true,
                        onChanged: (val) =>
                            setDialogState(() => tempType = val!),
                      ),
                      const Divider(),
                      RadioListTile<StockFilterType>(
                        title: const Text("Supérieur à (>)"),
                        value: StockFilterType.more,
                        groupValue: tempType,
                        dense: true,
                        onChanged: (val) =>
                            setDialogState(() => tempType = val!),
                      ),
                      RadioListTile<StockFilterType>(
                        title: const Text("Inférieur à (<)"),
                        value: StockFilterType.less,
                        groupValue: tempType,
                        dense: true,
                        onChanged: (val) =>
                            setDialogState(() => tempType = val!),
                      ),
                      RadioListTile<StockFilterType>(
                        title: const Text("Supérieur ou égal (>=)"),
                        value: StockFilterType.moreEq,
                        groupValue: tempType,
                        dense: true,
                        onChanged: (val) =>
                            setDialogState(() => tempType = val!),
                      ),
                      RadioListTile<StockFilterType>(
                        title: const Text("Inférieur ou égal (<=)"),
                        value: StockFilterType.lessEq,
                        groupValue: tempType,
                        dense: true,
                        onChanged: (val) =>
                            setDialogState(() => tempType = val!),
                      ),
                      RadioListTile<StockFilterType>(
                        title: const Text("Égal à (=)"),
                        value: StockFilterType.equal,
                        groupValue: tempType,
                        dense: true,
                        onChanged: (val) =>
                            setDialogState(() => tempType = val!),
                      ),
                      RadioListTile<StockFilterType>(
                        title: const Text("Différent de (!=)"),
                        value: StockFilterType.diff,
                        groupValue: tempType,
                        dense: true,
                        onChanged: (val) =>
                            setDialogState(() => tempType = val!),
                      ),
                      const SizedBox(height: 15),
                      if (tempType != StockFilterType.none)
                        TextField(
                          controller: valController,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly
                          ],
                          decoration: const InputDecoration(
                            labelText: "Valeur de référence",
                            hintText: "Ex: 0",
                            border: OutlineInputBorder(),
                            prefixIcon: Icon(Icons.numbers),
                          ),
                          autofocus: true,
                        )
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text("Annuler")),
                  ElevatedButton(
                      onPressed: () {
                        setState(() {
                          _currentFilterType = tempType;
                          _currentFilterValue =
                              int.tryParse(valController.text) ?? 0;
                        });
                        _applyFilters();
                        Navigator.pop(ctx);
                      },
                      child: const Text("Appliquer")),
                ],
              );
            },
          );
        });
  }

  Future<void> _performApiSearch(String query) async {
    query = SaisieInput.nettoyerRecherche(query);
    if (query.isEmpty) return;
    try {
      List<Product> results;
      if (_selectedRayon != null) {
        results = await _apiService.fetchUntouchedProductsByRayon(
            widget.inventoryId, _selectedRayon!.id,
            query: query);
      } else {
        results = await _apiService.fetchUntouchedProducts(widget.inventoryId,
            query: query);
      }

      if (!mounted) return;

      if (results.length == 1) {
        _openSaisieDialog(results.first);
        _searchController.clear();
        _applyFilters();
        FocusScope.of(context).unfocus();
      } else if (results.isNotEmpty) {
        setState(() {
          _allUntouched = results;
          _applyFilters();
        });
      }
    } catch (e) {
      // Recherche en échec : on le dit (avant : erreur avalée).
      if (mounted) _showNotification(messageErreur(e), Colors.red);
    }
  }

  void _openSaisieDialog(Product product) {
    final qtyController = TextEditingController();
    final appConfig = Provider.of<AppConfig>(context, listen: false);
    // Envoi en cours (OK verrouillé) et message d'erreur affiché dans la fenêtre.
    bool envoiEnCours = false;
    String? erreur;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        return StatefulBuilder(builder: (ctx, setDialogState) => AlertDialog(
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Saisie Restant',
                  style: TextStyle(fontSize: 14, color: Colors.grey)),
              const SizedBox(height: 4),
              Text(product.produitName,
                  style: const TextStyle(
                      fontSize: 18, fontWeight: FontWeight.bold)),
              Text('CIP: ${product.produitCip}',
                  style: const TextStyle(fontSize: 14)),
              const Divider(),
              if (appConfig.showTheoreticalStock && product.quantiteInitiale != null)
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Stock Théo: ${product.quantiteInitiale}',
                        style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: _currentFilterType != StockFilterType.none
                                ? Colors.blue
                                : Colors.blueGrey,
                            fontSize: 16)),
                  ],
                )
            ],
          ),
          content: SizedBox(
            width: double.maxFinite,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: qtyController,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 32,
                      fontWeight: FontWeight.bold,
                      color: AppColors.accent),
                  decoration: InputDecoration(
                      labelText: 'Quantité', border: const OutlineInputBorder(), errorText: erreur, errorMaxLines: 4),
                  readOnly: true,
                  autofocus: true,
                  showCursor: true,
                ),
                const SizedBox(height: 16),
                SizedBox(
                  height: 280,
                  child: NumericKeyboard(
                    okActif: !envoiEnCours,
                    onKeyPressed: (key) async {
                      if (key == 'OK') {
                        if (envoiEnCours) return;
                        // Champ vide : refusé (avant, OK sur un champ vide enregistrait 0).
                        final e = SaisieInput.erreurQuantite(qtyController.text);
                        if (e != null) {
                          setDialogState(() => erreur = e);
                          return;
                        }
                        final int qty = SaisieInput.parseQuantite(qtyController.text)!;
                        setDialogState(() {
                          envoiEnCours = true;
                          erreur = null;
                        });
                        final echec = await _applySaisie(product, qty);
                        if (!ctx.mounted) return;
                        if (echec != null) {
                          // Rien n'est retiré de la liste : la fenêtre reste ouverte avec le motif.
                          setDialogState(() {
                            envoiEnCours = false;
                            erreur = echec;
                          });
                          return;
                        }
                        Navigator.of(ctx).pop();

                        Future.delayed(const Duration(milliseconds: 100), () {
                          if (mounted) _searchFocusNode.requestFocus();
                        });
                      } else if (key == 'DEL') {
                        if (qtyController.text.isNotEmpty) {
                          qtyController.text = qtyController.text.substring(
                              0, qtyController.text.length - 1);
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
                child:
                const Text('Annuler', style: TextStyle(color: Colors.red))),
          ],
        ));
      },
    );
  }

  /// Enregistre sur l'appareil puis envoie. Le produit ne quitte la liste des restants qu'après
  /// confirmation du serveur. Renvoie `null` si confirmé, sinon le message d'échec.
  Future<String?> _applySaisie(Product product, int quantity) async {
    try {
      final r = await corrigerQuantite(
        inventoryId: widget.inventoryId,
        inventoryName: widget.inventoryName,
        product: product,
        quantite: quantity,
        origine: OrigineSaisie.restants,
        rayonId: _selectedRayon?.id,
        rayonLibelle: _selectedRayon?.libelle,
        auteur: Provider.of<AuthProvider>(context, listen: false).user?.login ?? '',
      );
      if (!r.estOk) return messageEchecCorrection(r);

      if (mounted) {
        _showNotification(
            '${product.produitName} : $quantity saisi', Colors.green);
        setState(() {
          _allUntouched.removeWhere((p) => p.id == product.id);
          _applyFilters();
        });

        final provider = Provider.of<EntryProvider>(context, listen: false);
        provider.loadRayonStatuses(_apiService, widget.inventoryId);
      }
      return null;
    } catch (e) {
      return 'Enregistrement impossible sur l\'appareil : $e';
    }
  }

  void _showNotification(String message, Color color) {
    _notificationTimer?.cancel();
    setState(() {
      _notificationMessage = message;
      _notificationColor = color;
    });
    _notificationTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) {
        setState(() => _notificationMessage = null);
      }
    });
  }

  String _getFilterSymbol(StockFilterType type) {
    switch (type) {
      case StockFilterType.less:
        return "<";
      case StockFilterType.more:
        return ">";
      case StockFilterType.lessEq:
        return "<=";
      case StockFilterType.moreEq:
        return ">=";
      case StockFilterType.equal:
        return "=";
      case StockFilterType.diff:
        return "!=";
      default:
        return "";
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Restants à faire'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _loadUntouchedProducts,
            tooltip: 'Actualiser la liste',
          )
        ],
      ),
      body: Column(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            color: Colors.grey.shade100,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text("Filtrer par Emplacement :",
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: Colors.grey)),
                const SizedBox(height: 4),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(8),
                    border:
                    Border.all(color: AppColors.primary.withOpacity(0.3)),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: Consumer<EntryProvider>(
                        builder: (context, provider, child) {
                          return DropdownButton<Rayon?>(
                            isExpanded: true,
                            value: _selectedRayon,
                            hint: const Text("Tous les emplacements"),
                            items: [
                              const DropdownMenuItem<Rayon?>(
                                value: null,
                                child: Text("Tous les emplacements",
                                    style: TextStyle(fontWeight: FontWeight.bold)),
                              ),
                              ..._rayons.map((rayon) {
                                final int status =
                                    provider.rayonStatuses[rayon.id] ?? 0;
                                Color textColor = Colors.black;
                                String iconTxt = "";

                                if (status == 2) {
                                  textColor = Colors.green.shade700;
                                  iconTxt = "✔ ";
                                } else if (status == 1) {
                                  textColor = Colors.orange.shade800;
                                  iconTxt = "⏳ ";
                                }

                                return DropdownMenuItem<Rayon?>(
                                  value: rayon,
                                  child: Text(
                                    "$iconTxt${rayon.code} - ${rayon.libelle}",
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                        color: textColor,
                                        fontWeight: status > 0
                                            ? FontWeight.bold
                                            : FontWeight.normal),
                                  ),
                                );
                              }),
                            ],
                            onChanged: (Rayon? newValue) {
                              if (newValue != _selectedRayon) {
                                setState(() {
                                  _selectedRayon = newValue;
                                });
                                _loadUntouchedProducts();
                                Future.delayed(const Duration(milliseconds: 100),
                                        () {
                                      if (mounted) _searchFocusNode.requestFocus();
                                    });
                              }
                            },
                          );
                        }),
                  ),
                ),
                if (!_isLoading)
                  Padding(
                    padding: const EdgeInsets.only(top: 8.0),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Text(
                          "${_allUntouched.length} produits restants",
                          style: TextStyle(
                              color: _allUntouched.isEmpty
                                  ? Colors.green
                                  : Colors.red,
                              fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                  )
              ],
            ),
          ),
          const Divider(height: 1),
          if (_erreurRayons != null)
            LoadErrorBanner(
                message: messageErreur(_erreurRayons!),
                sessionExpiree: estSessionExpiree(_erreurRayons),
                onRetry: _loadRayons),
          Padding(
            padding: const EdgeInsets.all(12.0),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _searchController,
                    inputFormatters: SaisieInput.rechercheFormatters,
                    focusNode: _searchFocusNode,
                    textInputAction: TextInputAction.search,
                    onChanged: _onSearchChanged,
                    onSubmitted: (val) => _performApiSearch(val),
                    autofocus: true,
                    decoration: InputDecoration(
                      labelText: 'Scanner ou Rechercher',
                      hintText: 'CIP, Nom...',
                      prefixIcon: const Icon(Icons.qr_code_scanner,
                          size: 28, color: AppColors.primary),
                      border: const OutlineInputBorder(),
                      filled: true,
                      fillColor: Colors.white,
                      suffixIcon: _searchController.text.isNotEmpty
                          ? IconButton(
                          icon: const Icon(Icons.clear),
                          onPressed: () {
                            _searchController.clear();
                            _applyFilters();
                            _searchFocusNode.requestFocus();
                          })
                          : null,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Stack(
                  alignment: Alignment.topRight,
                  children: [
                    FloatingActionButton(
                      mini: true,
                      backgroundColor:
                      _currentFilterType != StockFilterType.none
                          ? Colors.orange
                          : Colors.grey.shade200,
                      foregroundColor:
                      _currentFilterType != StockFilterType.none
                          ? Colors.white
                          : Colors.black,
                      onPressed: _showStockFilterDialog,
                      child: const Icon(Icons.filter_list),
                    ),
                    if (_currentFilterType != StockFilterType.none)
                      Container(
                        padding: const EdgeInsets.all(4),
                        decoration: const BoxDecoration(
                            color: Colors.red, shape: BoxShape.circle),
                        constraints:
                        const BoxConstraints(minWidth: 12, minHeight: 12),
                      )
                  ],
                )
              ],
            ),
          ),
          if (_currentFilterType != StockFilterType.none)
            Container(
              width: double.infinity,
              color: Colors.orange.shade100,
              padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                      "Filtre actif : Stock ${_getFilterSymbol(_currentFilterType)} $_currentFilterValue",
                      style: TextStyle(
                          color: Colors.orange.shade900,
                          fontWeight: FontWeight.bold)),
                  InkWell(
                    onTap: () {
                      setState(() => _currentFilterType = StockFilterType.none);
                      _applyFilters();
                    },
                    child:
                    const Icon(Icons.close, size: 18, color: Colors.orange),
                  )
                ],
              ),
            ),
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : _errorMessage != null
                ? LoadErrorView.depuis(_erreur ?? _errorMessage!, onRetry: _loadUntouchedProducts)
                : _displayedProducts.isEmpty
                ? Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                      _currentFilterType != StockFilterType.none
                          ? Icons.filter_alt_off
                          : Icons.check_circle,
                      size: 64,
                      color: Colors.grey.shade300),
                  const SizedBox(height: 16),
                  Text(
                      _currentFilterType != StockFilterType.none
                          ? "Aucun produit ne correspond au filtre."
                          : "Tout est inventorié !",
                      style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold)),
                ],
              ),
            )
                : ListView.separated(
              itemCount: _displayedProducts.length,
              separatorBuilder: (ctx, i) =>
              const Divider(height: 1),
              itemBuilder: (ctx, i) {
                final p = _displayedProducts[i];
                return ListTile(
                  title: Text(p.produitName,
                      style: const TextStyle(
                          fontWeight: FontWeight.bold)),
                  subtitle: Text('CIP: ${p.produitCip}'),
                  trailing: Consumer<AppConfig>(
                      builder: (context, appConfig, child) {
                        if (appConfig.showTheoreticalStock && p.quantiteInitiale != null) {
                          return Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                                color: Colors.grey.shade100,
                                borderRadius:
                                BorderRadius.circular(4),
                                border: Border.all(
                                    color: Colors.grey.shade300)),
                            child: Text(
                                'Théo: ${p.quantiteInitiale}',
                                style: const TextStyle(
                                    fontWeight: FontWeight.bold)),
                          );
                        }
                        return const SizedBox.shrink();
                      }),
                  onTap: () => _openSaisieDialog(p),
                );
              },
            ),
          ),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 300),
            child: _notificationMessage == null
                ? const SizedBox(height: 0, key: ValueKey('empty'))
                : Container(
              key: const ValueKey('notification'),
              width: double.infinity,
              color: _notificationColor,
              padding: const EdgeInsets.all(12),
              child: Text(
                _notificationMessage!,
                textAlign: TextAlign.center,
                style: const TextStyle(
                    color: Colors.white, fontWeight: FontWeight.bold),
              ),
            ),
          ),
          if (!_isSearching && _displayedProducts.isNotEmpty)
            const SizedBox(height: 0),
        ],
      ),
    );
  }
}