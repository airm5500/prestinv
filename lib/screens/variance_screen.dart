// lib/screens/variance_screen.dart

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:prestinv/api/api_service.dart';
import 'package:prestinv/config/app_colors.dart';
import 'package:prestinv/config/app_config.dart';
import 'package:prestinv/models/product.dart';
import 'package:prestinv/ui/exports.dart';
import 'package:prestinv/providers/auth_provider.dart';
import 'package:prestinv/widgets/numeric_keyboard.dart';
import 'package:prestinv/saisie/saisie.dart';
import 'package:prestinv/saisie/saisie_correction.dart';
import 'package:prestinv/saisie/saisie_serveur.dart';
import 'package:prestinv/utils/saisie_input.dart';
import 'package:prestinv/widgets/chargement_erreur.dart';
import 'package:provider/provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

class VarianceScreen extends StatefulWidget {
  final String inventoryId;
  final String rayonId;
  final String rayonName;

  const VarianceScreen({
    super.key,
    required this.inventoryId,
    required this.rayonId,
    required this.rayonName,
  });

  @override
  State<VarianceScreen> createState() => _VarianceScreenState();
}

class _VarianceScreenState extends State<VarianceScreen> {
  final _searchController = TextEditingController();
  final _searchFocusNode = FocusNode();

  final _quantityController = TextEditingController();
  final _quantityFocusNode = FocusNode();

  List<Product> _productsWithVariance = [];
  List<Product> _filteredProducts = [];
  int _currentProductIndex = 0;

  bool _isLoading = true;
  Object? _erreurChargement;
  bool _showSearchResults = false;

  // Cette variable sert à savoir si on doit remplacer le texte au lieu de l'ajouter
  bool _isNewEntry = true;

  late ApiService _apiService;

  bool _isPrinting = false;

  /// Envoi d'une correction en cours : OK verrouillé.
  bool _envoiEnCours = false;

  bool _continuousScanMode = false;
  bool _isSearching = false;

  String? _notificationMessage;
  Color? _notificationColor;
  Timer? _notificationTimer;

  @override
  void initState() {
    super.initState();
    final authProvider = Provider.of<AuthProvider>(context, listen: false);
    _apiService = ApiService(
      baseUrl: Provider.of<AppConfig>(context, listen: false).currentApiUrl,
      cookie: () => authProvider.sessionCookie,
    );
    _fetchAndSetupProducts();
    _searchController.addListener(_filterProducts);

    _searchFocusNode.addListener(() {
      setState(() {
        _isSearching = _searchFocusNode.hasFocus;
      });
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocusNode.dispose();
    _quantityController.dispose();
    _quantityFocusNode.dispose();
    _notificationTimer?.cancel();
    super.dispose();
  }

  Future<void> _fetchAndSetupProducts() async {
    setState(() {
      _isLoading = true;
      _erreurChargement = null;
    });
    try {
      List<Product> allProductsFromServer =
      await _apiService.fetchProducts(widget.inventoryId, widget.rayonId);
      if (allProductsFromServer.any((p) => p.ecart == null)) {
        // 5.1.0 : écart non calculable sur l'appareil (quantité non communiquée par le serveur) : la liste
        // des écarts du serveur fait foi, limitée aux lignes de ce rayon (affichées sans écart chiffré).
        final ids = {for (final p in allProductsFromServer) p.id};
        final ecartsServeur = (await _apiService.fetchGlobalVariances(widget.inventoryId)).where((p) => ids.contains(p.id)).toList();
        if (mounted) {
          setState(() {
            _productsWithVariance = ecartsServeur;
            if (_productsWithVariance.isNotEmpty) _updateCurrentProduct(0);
            _isLoading = false;
          });
        }
        return;
      }

      if (mounted) {
        setState(() {
          _productsWithVariance = allProductsFromServer
              .where((p) => p.aUnEcart)
              .toList();

          if (_productsWithVariance.isNotEmpty) {
            _updateCurrentProduct(0);
          }
          _isLoading = false;
        });
      }
    } catch (e) {
      // Échec ≠ « aucun écart » : écran d'erreur avec Réessayer (avant : message 2 s puis « Aucun
      // produit avec un écart de stock n'a été trouvé »).
      if (mounted) {
        setState(() {
          _erreurChargement = e;
          _isLoading = false;
        });
      }
    }
  }

  void _updateCurrentProduct(int index) {
    setState(() {
      _currentProductIndex = index;
      _quantityController.text = qteTexte(_productsWithVariance[index].quantiteSaisie, '');
      _isNewEntry = true; // Signale qu'on vient de charger un nouveau produit

      // Surligne tout le texte pour la sélection visuelle
      _quantityController.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _quantityController.text.length,
      );
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _quantityFocusNode.requestFocus();
    });
  }

  void _handleScanOrSearch(String query) {
    query = SaisieInput.nettoyerRecherche(query);
    if (query.isEmpty) return;

    final matches = _productsWithVariance.where((p) {
      final q = query.toLowerCase();
      return p.produitCip.toLowerCase().contains(q) ||
          p.produitName.toLowerCase().contains(q);
    }).toList();

    if (matches.length == 1) {
      _openQuickEntryDialog(matches.first);
      _searchController.clear();
      setState(() {
        _showSearchResults = false;
      });
    } else if (matches.length > 1) {
      setState(() {
        _filteredProducts = matches;
        _showSearchResults = true;
      });
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Ce produit n\'est pas dans la liste des écarts.'),
            backgroundColor: Colors.red),
      );
      _searchFocusNode.requestFocus();
      Future.delayed(const Duration(milliseconds: 50), () {
        if (mounted && _searchController.text.isNotEmpty) {
          _searchController.selection = TextSelection(
            baseOffset: 0,
            extentOffset: _searchController.text.length,
          );
        }
      });
    }
  }

  void _openQuickEntryDialog(Product product) {
    final quickQtyController = TextEditingController(text: qteTexte(product.quantiteSaisie, ''));
    final appConfig = Provider.of<AppConfig>(context, listen: false);

    // Surlignage du texte dès l'ouverture
    quickQtyController.selection = TextSelection(
      baseOffset: 0,
      extentOffset: quickQtyController.text.length,
    );
    bool isQuickNewEntry = true;
    String? erreurSaisie;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        return StatefulBuilder(
            builder: (context, setDialogState) {

              // Calcul de l'écart en direct
              // 5.1.0 : stock théorique non communiqué → écart non calculé (« — »).
              final int? currentQty = int.tryParse(quickQtyController.text) ?? (product.quantiteInitiale == null ? null : 0);
              final qi = product.quantiteInitiale;
              final int? ecart = currentQty == null || qi == null ? null : currentQty - qi;

              Color ecartColor;
              if (ecart == null) {
                ecartColor = Colors.grey;
              } else if (ecart > 0) ecartColor = Colors.green;
              else if (ecart < 0) ecartColor = Colors.red;
              else ecartColor = Colors.blue;

              return AlertDialog(
                title: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Correction Rapide', style: TextStyle(fontSize: 14, color: Colors.grey)),
                    const SizedBox(height: 4),
                    Text(product.produitName, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                    Text('CIP: ${product.produitCip}', style: const TextStyle(fontSize: 14)),
                    const Divider(),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        // Condition Théo
                        if (appConfig.showTheoreticalStock && product.quantiteInitiale != null)
                          Text('Théo: ${product.quantiteInitiale}', style: const TextStyle(fontWeight: FontWeight.bold))
                        else
                          const Text('Théo: ***', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.grey)),

                        // Écart en direct
                        Text(
                            'Écart: ${ecart == null ? '—' : (ecart > 0) ? "+$ecart" : "$ecart"}',
                            style: TextStyle(
                                color: ecartColor,
                                fontWeight: FontWeight.bold)),
                      ],
                    ),
                  ],
                ),
                content: SizedBox(
                  width: double.maxFinite,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextField(
                        controller: quickQtyController,
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 32, fontWeight: FontWeight.bold, color: AppColors.accent),
                        decoration: InputDecoration(labelText: 'Nouvelle Qté', border: const OutlineInputBorder(), errorText: erreurSaisie),
                        readOnly: true,
                        autofocus: true,
                        showCursor: true,
                      ),
                      const SizedBox(height: 16),
                      SizedBox(
                        height: 280,
                        child: NumericKeyboard(
                          onKeyPressed: (key) {
                            if (key == 'OK') {
                              // Champ vide : refusé (avant, il envoyait 0 = « produit absent »).
                              final erreur = SaisieInput.erreurQuantite(quickQtyController.text);
                              if (erreur != null) {
                                setDialogState(() => erreurSaisie = erreur);
                                return;
                              }
                              if (_envoiEnCours) return;
                              final int qty = SaisieInput.parseQuantite(quickQtyController.text)!;
                              _applyQuickCorrection(product, qty);
                              Navigator.of(ctx).pop();

                              Future.delayed(const Duration(milliseconds: 100), () {
                                if (mounted) {
                                  if (_continuousScanMode) {
                                    _searchFocusNode.requestFocus();
                                  } else {
                                    _quantityFocusNode.requestFocus();
                                  }
                                }
                              });
                            } else if (key == 'DEL') {
                              setDialogState(() {
                                if (quickQtyController.text.isNotEmpty) {
                                  quickQtyController.text = quickQtyController.text.substring(0, quickQtyController.text.length - 1);
                                }
                                isQuickNewEntry = false;
                                // Replace le curseur à la fin
                                quickQtyController.selection = TextSelection.collapsed(offset: quickQtyController.text.length);
                              });
                            } else {
                              setDialogState(() {
                                erreurSaisie = null;
                                if (isQuickNewEntry) {
                                  quickQtyController.text = key;
                                  isQuickNewEntry = false;
                                } else {
                                  quickQtyController.text = SaisieInput.ajouterChiffre(quickQtyController.text, key);
                                }
                                // Replace le curseur à la fin
                                quickQtyController.selection = TextSelection.collapsed(offset: quickQtyController.text.length);
                              });
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      child: const Text('Annuler', style: TextStyle(color: Colors.red))),
                ],
              );
            }
        );
      },
    );
  }

  /// Correction depuis la fenêtre rapide : enregistrée sur l'appareil puis envoyée ; la valeur
  /// affichée ne change qu'après confirmation du serveur.
  void _applyQuickCorrection(Product product, int newQuantity) async {
    if (_envoiEnCours) return;
    setState(() => _envoiEnCours = true);
    try {
      final r = await _corriger(product, newQuantity);
      if (!mounted) return;
      if (r.estOk) {
        setState(() {
          product.quantiteSaisie = newQuantity;
          if (_productsWithVariance.isNotEmpty &&
              _productsWithVariance[_currentProductIndex].id == product.id) {
            _quantityController.text = newQuantity.toString();
            // On remet la sélection après la correction rapide si c'était le même produit à l'écran
            _quantityController.selection = TextSelection(
              baseOffset: 0,
              extentOffset: _quantityController.text.length,
            );
            _isNewEntry = true;
          }
        });
        _showNotification('Correction enregistrée !', Colors.green);
      } else {
        _showNotification(messageEchecCorrection(r), Colors.red);
      }
    } catch (e) {
      if (mounted) _showNotification('Enregistrement impossible sur l\'appareil : $e', Colors.red);
    } finally {
      if (mounted) setState(() => _envoiEnCours = false);
    }
  }

  Future<ReponseEnvoi> _corriger(Product product, int quantite) => corrigerQuantite(
        inventoryId: widget.inventoryId,
        product: product,
        quantite: quantite,
        origine: OrigineSaisie.ecarts,
        rayonId: widget.rayonId,
        rayonLibelle: widget.rayonName,
        auteur: Provider.of<AuthProvider>(context, listen: false).user?.login ?? '',
      );

  void _filterProducts() {
    final query = _searchController.text.toLowerCase();
    if (query.isEmpty) {
      if (mounted) {
        setState(() {
          _filteredProducts = [];
          _showSearchResults = false;
        });
      }
      return;
    }
    if (mounted) {
      setState(() {
        _filteredProducts = _productsWithVariance.where((product) {
          return product.produitCip.toLowerCase().contains(query) ||
              product.produitName.toLowerCase().contains(query);
        }).toList();
        _showSearchResults = true;
      });
    }
  }

  void _selectProduct(Product product) {
    _openQuickEntryDialog(product);
    _searchController.clear();
    setState(() {
      _showSearchResults = false;
    });
    FocusScope.of(context).unfocus();
  }

  void _previousProduct() {
    if (_currentProductIndex > 0) {
      _updateCurrentProduct(_currentProductIndex - 1);
    }
  }

  void _nextProduct() {
    if (_currentProductIndex < _productsWithVariance.length - 1) {
      _updateCurrentProduct(_currentProductIndex + 1);
    }
  }

  // Comportement de saisie dans l'écran principal
  void _onKeyPressed(String value) {
    if (value == 'DEL') {
      setState(() {
        if (_quantityController.text.isNotEmpty) {
          _quantityController.text = _quantityController.text.substring(0, _quantityController.text.length - 1);
        }
        _isNewEntry = false;
        _quantityController.selection = TextSelection.collapsed(offset: _quantityController.text.length);
      });
    } else if (value == 'OK') {
      _updateQuantityAndSend();
    } else {
      setState(() {
        if (_isNewEntry) {
          _quantityController.text = value; // Écrase le texte
          _isNewEntry = false;
        } else {
          _quantityController.text = SaisieInput.ajouterChiffre(_quantityController.text, value); // Ajoute à la suite (5 chiffres max)
        }
        _quantityController.selection = TextSelection.collapsed(offset: _quantityController.text.length);
      });
    }
  }

  /// OK de l'écran principal : champ vide refusé, OK verrouillé pendant l'envoi, « Correction
  /// envoyée » et passage au suivant seulement après confirmation du serveur.
  void _updateQuantityAndSend() async {
    if (_productsWithVariance.isEmpty || !mounted || _envoiEnCours) return;

    final product = _productsWithVariance[_currentProductIndex];
    final erreur = SaisieInput.erreurQuantite(_quantityController.text);
    if (erreur != null) {
      _showNotification(erreur, Colors.orange);
      return;
    }
    final newQuantity = SaisieInput.parseQuantite(_quantityController.text)!;

    setState(() => _envoiEnCours = true);
    try {
      final r = await _corriger(product, newQuantity);
      if (!mounted) return;
      if (r.estOk) {
        setState(() => product.quantiteSaisie = newQuantity);
        _showNotification('Correction envoyée !', Colors.green);
        _nextProduct();
      } else {
        _showNotification(messageEchecCorrection(r), Colors.red);
      }
    } catch (e) {
      if (mounted) _showNotification('Enregistrement impossible sur l\'appareil : $e', Colors.red);
    } finally {
      if (mounted) setState(() => _envoiEnCours = false);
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

  Future<void> _printVariances() async {
    if (_isPrinting) return;

    setState(() {
      _isPrinting = true;
    });

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext context) {
        return const AlertDialog(
          content: Row(
            children: [
              CircularProgressIndicator(),
              SizedBox(width: 20),
              Text("Génération du PDF..."),
            ],
          ),
        );
      },
    );

    await Future.delayed(const Duration(milliseconds: 100));

    try {
      final doc = pw.Document();

      // 5.1.0 : mêmes colonnes qu'avant ; une quantité non communiquée par le serveur retire sa colonne.
      final tableData = NvExports.tableauEcarts(_productsWithVariance);
      final n = tableData.first.length;
      final largeurs = {'CIP': 2.0, 'Désignation': 5.0, 'Stock Théo.': 1.5, 'Stock Corrigé': 1.5, 'Écart': 1.0};

      doc.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4,
          header: (context) => pw.Header(
              level: 0, text: 'Rapport des Écarts - ${widget.rayonName}'),
          build: (context) => [
            pw.TableHelper.fromTextArray(
              context: context,
              data: tableData,
              headerStyle:
              pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 9),
              cellStyle: const pw.TextStyle(fontSize: 9),
              cellAlignments: {for (var i = 0; i < n; i++) i: i < 2 ? pw.Alignment.centerLeft : pw.Alignment.centerRight},
              columnWidths: {for (var i = 0; i < n; i++) i: pw.FlexColumnWidth(largeurs[tableData.first[i]] ?? 1.0)},
            )
          ],
        ),
      );

      await Printing.layoutPdf(onLayout: (format) => doc.save());
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Erreur lors de l\'impression : $e'),
              backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) {
        Navigator.of(context).pop();
        setState(() {
          _isPrinting = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('Correction Écarts - ${widget.rayonName}'),
        actions: [
          IconButton(
            icon: const Icon(Icons.print_outlined),
            tooltip: 'Imprimer les écarts',
            onPressed: (_productsWithVariance.isEmpty || _isPrinting)
                ? null
                : _printVariances,
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _erreurChargement != null
          ? LoadErrorView.depuis(_erreurChargement!, onRetry: _fetchAndSetupProducts)
          : (_productsWithVariance.isEmpty && !_isLoading)
          ? const Center(
          child: Padding(
              padding: EdgeInsets.all(16.0),
              child: Text("Aucun produit avec un écart de stock n'a été trouvé.",
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 16))))
          : Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(8.0),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _searchController,
                    inputFormatters: SaisieInput.rechercheFormatters,
                    focusNode: _searchFocusNode,
                    onSubmitted: (value) => _handleScanOrSearch(value),
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      labelText:
                      'Rechercher / Scanner un produit avec écart',
                      prefixIcon: const Icon(Icons.search),
                      border: const OutlineInputBorder(),
                      suffixIcon: _searchController.text.isNotEmpty
                          ? IconButton(
                          icon: const Icon(Icons.clear),
                          onPressed: () {
                            _searchController.clear();
                            _searchFocusNode.requestFocus();
                          })
                          : null,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Column(
                  children: [
                    Switch(
                      value: _continuousScanMode,
                      onChanged: (value) {
                        setState(() {
                          _continuousScanMode = value;
                        });
                        if (value) {
                          _searchFocusNode.requestFocus();
                        }
                      },
                    ),
                    const Text('Mode Scan',
                        style: TextStyle(fontSize: 10)),
                  ],
                ),
              ],
            ),
          ),
          Expanded(
            child: Stack(
              children: [
                if (_productsWithVariance.isNotEmpty &&
                    !_showSearchResults)
                  buildProductView(
                      _productsWithVariance[_currentProductIndex]),
                if (_showSearchResults)
                  Container(
                    color: const Color(0xF2FFFFFF),
                    child: _filteredProducts.isEmpty
                        ? const Center(
                        child: Text(
                            "Ce produit ne fait pas partie des écarts."))
                        : ListView.builder(
                      itemCount: _filteredProducts.length,
                      itemBuilder: (context, index) {
                        final product = _filteredProducts[index];
                        return Card(
                          margin: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 2),
                          child: ListTile(
                            title: Text(product.produitName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis),
                            subtitle: Column(
                              crossAxisAlignment:
                              CrossAxisAlignment.start,
                              children: [
                                Text(
                                    'CIP: ${product.produitCip}'),
                                Text(
                                    'Prix Vente: ${product.produitPrixUni.toStringAsFixed(0)} F',
                                    style: TextStyle(
                                        color: Colors
                                            .grey.shade800,
                                        fontWeight:
                                        FontWeight.w500)),
                              ],
                            ),
                            onTap: () => _selectProduct(
                                _filteredProducts[index]),
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
          _buildNotificationArea(),
          if (!_isSearching && !_showSearchResults)
            NumericKeyboard(onKeyPressed: _onKeyPressed, okActif: !_envoiEnCours),
        ],
      ),
    );
  }

  Widget _buildNotificationArea() {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 300),
      transitionBuilder: (Widget child, Animation<double> animation) {
        return FadeTransition(opacity: animation, child: child);
      },
      child: _notificationMessage == null
          ? const SizedBox(height: 50, key: ValueKey('empty'))
          : Container(
        key: const ValueKey('notification'),
        height: 50,
        child: Center(
          child: Text(
            _notificationMessage!,
            style: TextStyle(
                color: _notificationColor,
                fontWeight: FontWeight.bold,
                fontSize: 16),
          ),
        ),
      ),
    );
  }

  Widget buildProductView(Product product) {
    final appConfig = Provider.of<AppConfig>(context);

    // Calcul de l'écart dynamique basé sur ce qu'il y a dans le champ texte
    // 5.1.0 : quantité non communiquée par le serveur → écart non calculé (« — »), jamais avec un 0.
    final int? currentQty = int.tryParse(_quantityController.text) ?? product.quantiteSaisie;
    final qi = product.quantiteInitiale;
    final int? ecart = currentQty == null || qi == null ? null : currentQty - qi;

    Color ecartColor;
    if (ecart == null) {
      ecartColor = Colors.grey;
    } else if (ecart > 0) ecartColor = Colors.green;
    else if (ecart < 0) ecartColor = Colors.red;
    else ecartColor = Colors.blue;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Text(
            'Produit ${_currentProductIndex + 1} sur ${_productsWithVariance.length}',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              '${product.produitCip} - ${product.produitName}',
              style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: AppColors.primary),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(height: 10),

          // Théo & Écart
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              if (appConfig.showTheoreticalStock && product.quantiteInitiale != null)
                Text('Stock Théorique: ${product.quantiteInitiale}', style: const TextStyle(fontWeight: FontWeight.bold))
              else
                const Text('Stock Théorique: ***', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.grey)),

              Text('Écart: ${ecart == null ? '—' : (ecart > 0) ? "+$ecart" : "$ecart"}',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: ecartColor)
              ),
            ],
          ),

          const SizedBox(height: 20),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              SizedBox(
                width: 64,
                height: 64,
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    shape: const CircleBorder(),
                    padding: const EdgeInsets.all(12),
                    side: BorderSide(
                        color: Theme.of(context).colorScheme.secondary,
                        width: 2),
                  ),
                  onPressed:
                  _currentProductIndex > 0 ? _previousProduct : null,
                  child: Icon(Icons.chevron_left,
                      size: 30,
                      color: Theme.of(context).colorScheme.secondary),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _quantityController,
                  focusNode: _quantityFocusNode,
                  decoration: const InputDecoration(
                      labelText: 'Quantité Corrigée',
                      border: OutlineInputBorder()),
                  keyboardType: TextInputType.none,
                  readOnly: true,
                  showCursor: true,
                  style: const TextStyle(
                      fontSize: 24, fontWeight: FontWeight.bold),
                  textAlign: TextAlign.center,
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 64,
                height: 64,
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    shape: const CircleBorder(),
                    padding: const EdgeInsets.all(12),
                    side: BorderSide(
                        color: Theme.of(context).colorScheme.secondary,
                        width: 2),
                  ),
                  onPressed: _currentProductIndex <
                      _productsWithVariance.length - 1
                      ? _nextProduct
                      : null,
                  child: Icon(Icons.chevron_right,
                      size: 30,
                      color: Theme.of(context).colorScheme.secondary),
                ),
              ),
            ],
          )
        ],
      ),
    );
  }
}