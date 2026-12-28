import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../theme.dart';
import 'stock_movement_history_page.dart';

class ItemDetailsPage extends StatefulWidget {
  final int inventoryId;
  final int productId;

  const ItemDetailsPage({
    super.key,
    required this.inventoryId,
    required this.productId,
  });

  @override
  State<ItemDetailsPage> createState() => _ItemDetailsPageState();
}

class _ItemDetailsPageState extends State<ItemDetailsPage> {
  static const Map<String, String> _outReasonLabels = {
    'T': 'Used in treatment',
    'S': 'Sale / Retail',
    'D': 'Damaged',
    'X': 'Expired',
    'P': 'Lost / Missing',
    'F': 'Staff / Free use',
    'R': 'Return to supplier',
  };

  // Exact 3 categories from public.product_categories
  static const List<Map<String, dynamic>> _dbCategories = [
    {'id': 1, 'name': 'Skincare', 'prefix': 'SKN'},
    {'id': 2, 'name': 'Treatment Supplies', 'prefix': 'SUP'},
    {'id': 3, 'name': 'Retail Products', 'prefix': 'RTL'},
  ];

  static const List<String> _unitOptions = [
    'units',
    'bottle',
    'pack',
    'tube',
    'box',
    'jar',
    'sachet',
  ];

  bool _isLoading = true;
  bool _isSaving = false;
  bool _hasChanges = false;
  String? _errorMessage;

  int _branchId = 1;
  int _categoryId = 1;
  int? _activeBatchId;
  String _productName = '';
  String _productCode = '';
  String _categoryName = 'Uncategorized';
  String _unit = 'units';
  double _currentStock = 0.0;
  double _minStock = 0.0;
  bool _reorderMarked = false;
  DateTime? _soonestExpiry;
  List<Map<String, dynamic>> _movements = [];

  @override
  void initState() {
    super.initState();
    _loadItemDetails();
  }

  Future<void> _loadItemDetails() async {
    if (mounted) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
      });
    }

    final supabase = Supabase.instance.client;

    try {
      final invRow = await supabase
          .from('inventory')
          .select('''
            inventory_id,
            branch_id,
            product_id,
            current_stock,
            min_stock_level,
            reorder_marked,
            products!inner (
              product_id,
              category_id,
              product_name,
              product_code,
              unit_of_measure,
              product_categories (
                category_name
              ),
              product_batches (
                batch_id,
                branch_id,
                quantity,
                expiry_date
              )
            )
          ''')
          .eq('inventory_id', widget.inventoryId)
          .single();

      final row = Map<String, dynamic>.from(invRow);
      final branchId = (row['branch_id'] as num?)?.toInt() ?? 1;
      final product = row['products'] as Map<String, dynamic>? ?? {};
      final categoryMap =
          product['product_categories'] as Map<String, dynamic>? ?? {};

      final rawBatches = product['product_batches'] as List<dynamic>? ?? [];
      final batches = rawBatches
          .map((e) => Map<String, dynamic>.from(e as Map))
          .where(
            (b) => ((b['branch_id'] as num?)?.toInt() ?? branchId) == branchId,
          )
          .toList();

      batches.sort((a, b) {
        final da = DateTime.tryParse(a['expiry_date']?.toString() ?? '');
        final db = DateTime.tryParse(b['expiry_date']?.toString() ?? '');
        if (da == null && db == null) return 0;
        if (da == null) return 1;
        if (db == null) return -1;
        return da.compareTo(db);
      });

      int? activeBatchId;
      DateTime? soonestExpiry;
      for (final b in batches) {
        final qty = (b['quantity'] as num?)?.toDouble() ?? 0.0;
        final exp = DateTime.tryParse(b['expiry_date']?.toString() ?? '');
        if (qty > 0 && activeBatchId == null) {
          activeBatchId = (b['batch_id'] as num?)?.toInt();
          soonestExpiry = exp;
        }
      }
      if (activeBatchId == null && batches.isNotEmpty) {
        activeBatchId = (batches.first['batch_id'] as num?)?.toInt();
        soonestExpiry = DateTime.tryParse(
          batches.first['expiry_date']?.toString() ?? '',
        );
      }

      List<Map<String, dynamic>> movementRows = [];
      try {
        final mResp = await supabase
            .from('stock_movements')
            .select(
              'movement_id, movement_type, movement_reason, quantity, remarks, movement_date, users(name)',
            )
            .eq('product_id', widget.productId)
            .eq('branch_id', branchId)
            .order('movement_date', ascending: false)
            .limit(4);

        movementRows = (mResp as List<dynamic>)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
      } on PostgrestException catch (e) {
        debugPrint(
          '[ItemDetails] movements query fallback: ${e.code} ${e.message}',
        );
        try {
          final mResp = await supabase
              .from('stock_movements')
              .select(
                'movement_id, movement_type, movement_reason, quantity, remarks, movement_date',
              )
              .eq('product_id', widget.productId)
              .eq('branch_id', branchId)
              .order('movement_date', ascending: false)
              .limit(4);
          movementRows = (mResp as List)
              .map((e) => Map<String, dynamic>.from(e as Map))
              .toList();
        } catch (_) {}
      }

      if (!mounted) return;
      setState(() {
        _branchId = branchId;
        _categoryId = (product['category_id'] as num?)?.toInt() ?? 1;
        _activeBatchId = activeBatchId;
        _productName = (product['product_name'] ?? 'Unnamed item').toString();
        _productCode = (product['product_code'] ?? '').toString();
        _categoryName = (categoryMap['category_name'] ?? 'Uncategorized')
            .toString();
        _unit = (product['unit_of_measure'] ?? 'units').toString();
        _currentStock = (row['current_stock'] as num?)?.toDouble() ?? 0.0;
        _minStock = (row['min_stock_level'] as num?)?.toDouble() ?? 0.0;
        _reorderMarked = row['reorder_marked'] == true;
        _soonestExpiry = soonestExpiry;
        _movements = movementRows;
        _isLoading = false;
      });
    } catch (e) {
      debugPrint('[ItemDetails] load error: $e');
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Failed to load item details.';
        _isLoading = false;
      });
    }
  }

  String _toIsoDate(DateTime date) {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  void _showEditProductDialog() {
    final formKey = GlobalKey<FormState>();
    final nameController = TextEditingController(text: _productName);
    final codeController = TextEditingController(text: _productCode);
    final stockController = TextEditingController(
      text: _formatNum(_currentStock),
    );
    final minStockController = TextEditingController(
      text: _formatNum(_minStock),
    );

    int selectedCategoryId = _dbCategories.any((c) => c['id'] == _categoryId)
        ? _categoryId
        : 1;
    String selectedUnit = _unitOptions.contains(_unit) ? _unit : 'units';
    DateTime? selectedExpiryDate = _soonestExpiry;
    bool isDialogSaving = false;
    String? dialogError;

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            Future<void> pickExpiryDate() async {
              final now = DateTime.now();
              final picked = await showDatePicker(
                context: dialogContext,
                initialDate:
                    selectedExpiryDate ?? now.add(const Duration(days: 180)),
                firstDate: DateTime(now.year - 1),
                lastDate: DateTime(now.year + 10),
              );
              if (picked != null) {
                setDialogState(() => selectedExpiryDate = picked);
              }
            }

            Future<void> handleSave() async {
              if (!formKey.currentState!.validate()) return;

              final productName = nameController.text.trim();
              final productCode = codeController.text.trim().toUpperCase();
              final stockQty =
                  double.tryParse(stockController.text.trim()) ?? 0;
              final minStockQty =
                  double.tryParse(minStockController.text.trim()) ?? 0;

              setDialogState(() {
                isDialogSaving = true;
                dialogError = null;
              });

              try {
                final supabase = Supabase.instance.client;

                // 1. Update products table
                await supabase
                    .from('products')
                    .update({
                      'category_id': selectedCategoryId,
                      'product_name': productName,
                      'product_code': productCode,
                      'unit_of_measure': selectedUnit,
                    })
                    .eq('product_id', widget.productId);

                // 2. Update inventory table
                await supabase
                    .from('inventory')
                    .update({
                      'current_stock': stockQty,
                      'min_stock_level': minStockQty,
                    })
                    .eq('inventory_id', widget.inventoryId);

                // 3. Update active batch row (or create one if missing)
                final expiryIso = selectedExpiryDate != null
                    ? _toIsoDate(selectedExpiryDate!)
                    : null;

                if (_activeBatchId != null) {
                  await supabase
                      .from('product_batches')
                      .update({'quantity': stockQty, 'expiry_date': expiryIso})
                      .eq('batch_id', _activeBatchId!);
                } else {
                  final codePart = productCode.isNotEmpty
                      ? productCode
                      : '${widget.productId}';
                  await supabase.from('product_batches').insert({
                    'branch_id': _branchId,
                    'product_id': widget.productId,
                    'batch_number': 'BATCH-$codePart',
                    'quantity': stockQty,
                    'expiry_date': expiryIso,
                    'received_date': _toIsoDate(DateTime.now()),
                  });
                }

                _hasChanges = true;
                if (dialogContext.mounted) {
                  Navigator.pop(dialogContext);
                }
                await _loadItemDetails();

                if (!mounted) return;
                _showSnackBar('Updated "$productName" ($productCode).');
              } catch (e) {
                setDialogState(() {
                  isDialogSaving = false;
                  dialogError = 'Failed to update product: $e';
                });
              }
            }

            return AlertDialog(
              backgroundColor: kWhite,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              title: Text(
                'Edit Product',
                style: playfair(18, w: FontWeight.w700, c: kDark),
              ),
              content: SingleChildScrollView(
                child: Form(
                  key: formKey,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextFormField(
                        controller: nameController,
                        enabled: !isDialogSaving,
                        textCapitalization: TextCapitalization.words,
                        style: inter(13, c: kDark),
                        decoration: InputDecoration(
                          labelText: 'Product name',
                          hintText: 'e.g. Soothing Aloe Gel',
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                          isDense: true,
                        ),
                        validator: (value) {
                          if (value == null || value.trim().isEmpty) {
                            return 'Please enter a product name';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<int>(
                        initialValue: selectedCategoryId,
                        decoration: InputDecoration(
                          labelText: 'Category',
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                          isDense: true,
                        ),
                        items: _dbCategories
                            .map(
                              (cat) => DropdownMenuItem<int>(
                                value: cat['id'] as int,
                                child: Text(
                                  cat['name'] as String,
                                  style: inter(13, c: kDark),
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: isDialogSaving
                            ? null
                            : (value) {
                                if (value != null) {
                                  setDialogState(
                                    () => selectedCategoryId = value,
                                  );
                                }
                              },
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: codeController,
                        enabled: !isDialogSaving,
                        textCapitalization: TextCapitalization.characters,
                        style: inter(13, c: kDark),
                        decoration: InputDecoration(
                          labelText: 'Product code',
                          hintText: 'e.g. SKN-003',
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                          isDense: true,
                        ),
                        validator: (value) {
                          if (value == null || value.trim().isEmpty) {
                            return 'Please enter a product code';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        initialValue: selectedUnit,
                        decoration: InputDecoration(
                          labelText: 'Unit of measure',
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                          isDense: true,
                        ),
                        items: _unitOptions
                            .map(
                              (unit) => DropdownMenuItem<String>(
                                value: unit,
                                child: Text(unit, style: inter(13, c: kDark)),
                              ),
                            )
                            .toList(),
                        onChanged: isDialogSaving
                            ? null
                            : (value) {
                                if (value != null) {
                                  setDialogState(() => selectedUnit = value);
                                }
                              },
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: stockController,
                              enabled: !isDialogSaving,
                              keyboardType: TextInputType.number,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                              ],
                              style: inter(13, c: kDark),
                              decoration: InputDecoration(
                                labelText: 'Stock qty',
                                hintText: 'e.g. 20',
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                isDense: true,
                              ),
                              validator: (value) {
                                if (value == null || value.trim().isEmpty) {
                                  return 'Required';
                                }
                                final parsed = int.tryParse(value.trim());
                                if (parsed == null || parsed < 0) {
                                  return 'Invalid';
                                }
                                return null;
                              },
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextFormField(
                              controller: minStockController,
                              enabled: !isDialogSaving,
                              keyboardType: TextInputType.number,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                              ],
                              style: inter(13, c: kDark),
                              decoration: InputDecoration(
                                labelText: 'Min stock',
                                hintText: 'e.g. 5',
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                isDense: true,
                              ),
                              validator: (value) {
                                if (value == null || value.trim().isEmpty) {
                                  return 'Required';
                                }
                                final parsed = int.tryParse(value.trim());
                                if (parsed == null || parsed < 0) {
                                  return 'Invalid';
                                }
                                return null;
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      InkWell(
                        onTap: isDialogSaving ? null : pickExpiryDate,
                        borderRadius: BorderRadius.circular(10),
                        child: InputDecorator(
                          decoration: InputDecoration(
                            labelText: 'Expiry date (optional)',
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                            isDense: true,
                            suffixIcon: selectedExpiryDate != null
                                ? IconButton(
                                    icon: const Icon(Icons.close, size: 18),
                                    onPressed: isDialogSaving
                                        ? null
                                        : () => setDialogState(
                                            () => selectedExpiryDate = null,
                                          ),
                                  )
                                : const Icon(
                                    Icons.calendar_today_outlined,
                                    size: 18,
                                  ),
                          ),
                          child: Text(
                            selectedExpiryDate != null
                                ? _formatDate(selectedExpiryDate)
                                : 'Tap to select date',
                            style: inter(
                              13,
                              c: selectedExpiryDate != null
                                  ? kDark
                                  : const Color(0xFF8E8E93),
                            ),
                          ),
                        ),
                      ),
                      if (dialogError != null) ...[
                        const SizedBox(height: 10),
                        Text(
                          dialogError!,
                          style: inter(
                            11,
                            w: FontWeight.w500,
                            c: const Color(0xFFFF3B30),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: isDialogSaving
                      ? null
                      : () => Navigator.pop(dialogContext),
                  child: Text(
                    'Cancel',
                    style: inter(
                      13,
                      w: FontWeight.w500,
                      c: const Color(0xFF6B7280),
                    ),
                  ),
                ),
                ElevatedButton(
                  onPressed: isDialogSaving ? null : handleSave,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF5D8A8C),
                    foregroundColor: kWhite,
                    shape: const StadiumBorder(),
                  ),
                  child: isDialogSaving
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: kWhite,
                          ),
                        )
                      : Text(
                          'Save',
                          style: inter(13, w: FontWeight.w600, c: kWhite),
                        ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _confirmDeleteProduct() {
    showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: kWhite,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          title: Text(
            'Delete Product?',
            style: playfair(18, w: FontWeight.w700, c: kDark),
          ),
          content: Text(
            'Are you sure you want to delete "$_productName"? This will remove the product, its stock record, batches, and movement history.',
            style: inter(13, w: FontWeight.w400, c: const Color(0xFF4B5563)),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(
                'Cancel',
                style: inter(
                  13,
                  w: FontWeight.w500,
                  c: const Color(0xFF6B7280),
                ),
              ),
            ),
            ElevatedButton(
              onPressed: () {
                Navigator.pop(dialogContext);
                _deleteProduct();
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFFF3B30),
                foregroundColor: kWhite,
                shape: const StadiumBorder(),
              ),
              child: Text(
                'Delete',
                style: inter(13, w: FontWeight.w600, c: kWhite),
              ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _deleteProduct() async {
    if (_isSaving) return;
    setState(() => _isSaving = true);

    try {
      final supabase = Supabase.instance.client;

      // Remove child records first to satisfy foreign key constraints
      await supabase
          .from('stock_movements')
          .delete()
          .eq('product_id', widget.productId);
      await supabase
          .from('product_batches')
          .delete()
          .eq('product_id', widget.productId);
      await supabase
          .from('inventory')
          .delete()
          .eq('product_id', widget.productId);
      await supabase
          .from('products')
          .delete()
          .eq('product_id', widget.productId);

      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      debugPrint('[ItemDetails] delete error: $e');
      if (!mounted) return;
      setState(() => _isSaving = false);
      _showSnackBar('Failed to delete product: $e');
    }
  }

  Future<void> _recordMovement({
    required String movementType,
    required double deltaQty,
    required double newStockTotal,
    String? movementReason,
    String? remarks,
  }) async {
    if (_isSaving) return;
    final supabase = Supabase.instance.client;
    final userId = supabase.auth.currentUser?.id;

    if (userId == null) {
      _showSnackBar('Please sign in again to update stock.');
      return;
    }

    if (_activeBatchId == null) {
      _showSnackBar(
        'No product batch found for this item. Please create a batch first.',
      );
      return;
    }

    setState(() => _isSaving = true);
    try {
      await supabase
          .from('inventory')
          .update({'current_stock': newStockTotal})
          .eq('inventory_id', widget.inventoryId);

      final batchRow = await supabase
          .from('product_batches')
          .select('quantity')
          .eq('batch_id', _activeBatchId!)
          .maybeSingle();

      if (batchRow != null) {
        final batchQty = (batchRow['quantity'] as num?)?.toDouble() ?? 0.0;
        double updatedBatchQty = batchQty;
        if (movementType == 'IN') {
          updatedBatchQty = batchQty + deltaQty;
        } else if (movementType == 'OUT') {
          updatedBatchQty = (batchQty - deltaQty).clamp(0.0, double.infinity);
        } else {
          updatedBatchQty = (batchQty + (newStockTotal - _currentStock)).clamp(
            0.0,
            double.infinity,
          );
        }
        await supabase
            .from('product_batches')
            .update({'quantity': updatedBatchQty})
            .eq('batch_id', _activeBatchId!);
      }

      await supabase.from('stock_movements').insert({
        'product_id': widget.productId,
        'batch_id': _activeBatchId!,
        'branch_id': _branchId,
        'user_id': userId,
        'movement_type': movementType,
        'movement_reason': movementReason,
        'quantity': deltaQty,
        'remarks': (remarks != null && remarks.trim().isNotEmpty)
            ? remarks.trim()
            : null,
        'movement_date': DateTime.now().toUtc().toIso8601String(),
      });

      _hasChanges = true;
      await _loadItemDetails();

      if (!mounted) return;
      _showSnackBar(
        movementType == 'ADJUST'
            ? 'Stock adjusted to ${_formatNum(newStockTotal)} $_unit.'
            : 'Stock $movementType recorded (${_formatNum(deltaQty)} $_unit).',
      );
    } catch (e) {
      debugPrint('[ItemDetails] save error: $e');
      if (!mounted) return;
      _showSnackBar('Failed to save stock update: $e');
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  void _showSnackBar(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            message,
            style: inter(13, w: FontWeight.w500, c: kWhite),
          ),
          backgroundColor: kDark,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
      );
  }

  void _showStockInDialog() {
    int quantity = 1;
    final qtyController = TextEditingController(text: '1');
    final remarksController = TextEditingController();

    showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            void setQty(int value) {
              final next = value < 1 ? 1 : value;
              setDialogState(() {
                quantity = next;
                qtyController.text = '$next';
                qtyController.selection = TextSelection.collapsed(
                  offset: qtyController.text.length,
                );
              });
            }

            return AlertDialog(
              backgroundColor: kWhite,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              title: Text(
                'Stock In',
                style: playfair(18, w: FontWeight.w700, c: kDark),
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _productCode.isNotEmpty
                        ? '$_productName ($_productCode)'
                        : _productName,
                    style: inter(13, w: FontWeight.w600, c: kDark),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        onPressed: quantity > 1
                            ? () => setQty(quantity - 1)
                            : null,
                        icon: const Icon(Icons.remove_circle_outline),
                        color: kDark,
                      ),
                      SizedBox(
                        width: 84,
                        child: TextField(
                          controller: qtyController,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                          textAlign: TextAlign.center,
                          style: inter(16, w: FontWeight.w700, c: kDark),
                          decoration: InputDecoration(
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 10,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          onChanged: (value) {
                            final parsed = int.tryParse(value.trim());
                            setDialogState(() {
                              quantity = parsed ?? 0;
                            });
                          },
                        ),
                      ),
                      IconButton(
                        onPressed: () => setQty(quantity + 1),
                        icon: const Icon(Icons.add_circle_outline),
                        color: kDark,
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: remarksController,
                    decoration: InputDecoration(
                      labelText: 'Remarks (optional)',
                      hintText: 'e.g. Supplier delivery',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      isDense: true,
                    ),
                    style: inter(13, c: kDark),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: Text(
                    'Cancel',
                    style: inter(
                      13,
                      w: FontWeight.w500,
                      c: const Color(0xFF6B7280),
                    ),
                  ),
                ),
                ElevatedButton(
                  onPressed: () {
                    final parsed = int.tryParse(qtyController.text.trim()) ?? 0;
                    if (parsed <= 0) {
                      _showSnackBar('Please enter a quantity greater than 0.');
                      return;
                    }
                    final qty = parsed.toDouble();
                    final remarks = remarksController.text;
                    Navigator.pop(dialogContext);
                    _recordMovement(
                      movementType: 'IN',
                      deltaQty: qty,
                      newStockTotal: _currentStock + qty,
                      movementReason: 'R',
                      remarks: remarks,
                    );
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF34C759),
                    foregroundColor: kWhite,
                    shape: const StadiumBorder(),
                  ),
                  child: Text(
                    'Save',
                    style: inter(13, w: FontWeight.w600, c: kWhite),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showStockOutDialog() {
    if (_currentStock <= 0) {
      _showSnackBar('No stock available to remove.');
      return;
    }

    final maxQty = _currentStock.floor();
    int quantity = 1;
    final qtyController = TextEditingController(text: '1');
    String selectedReason = 'T';
    final remarksController = TextEditingController();

    showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            void setQty(int value) {
              final next = value.clamp(1, maxQty);
              setDialogState(() {
                quantity = next;
                qtyController.text = '$next';
                qtyController.selection = TextSelection.collapsed(
                  offset: qtyController.text.length,
                );
              });
            }

            return AlertDialog(
              backgroundColor: kWhite,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              title: Text(
                'Stock Out',
                style: playfair(18, w: FontWeight.w700, c: kDark),
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _productCode.isNotEmpty
                        ? '$_productName ($_productCode)'
                        : _productName,
                    style: inter(13, w: FontWeight.w600, c: kDark),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        onPressed: quantity > 1
                            ? () => setQty(quantity - 1)
                            : null,
                        icon: const Icon(Icons.remove_circle_outline),
                        color: kDark,
                      ),
                      SizedBox(
                        width: 84,
                        child: TextField(
                          controller: qtyController,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                          textAlign: TextAlign.center,
                          style: inter(16, w: FontWeight.w700, c: kDark),
                          decoration: InputDecoration(
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 10,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          onChanged: (value) {
                            final parsed = int.tryParse(value.trim());
                            setDialogState(() {
                              quantity = parsed ?? 0;
                            });
                          },
                        ),
                      ),
                      IconButton(
                        onPressed: quantity < maxQty
                            ? () => setQty(quantity + 1)
                            : null,
                        icon: const Icon(Icons.add_circle_outline),
                        color: kDark,
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: selectedReason,
                    decoration: InputDecoration(
                      labelText: 'Reason',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      isDense: true,
                    ),
                    items: _outReasonLabels.entries
                        .map(
                          (e) => DropdownMenuItem<String>(
                            value: e.key,
                            child: Text(e.value, style: inter(13, c: kDark)),
                          ),
                        )
                        .toList(),
                    onChanged: (value) {
                      if (value != null) {
                        setDialogState(() => selectedReason = value);
                      }
                    },
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: remarksController,
                    decoration: InputDecoration(
                      labelText: 'Remarks (optional)',
                      hintText: 'Additional details',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      isDense: true,
                    ),
                    style: inter(13, c: kDark),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: Text(
                    'Cancel',
                    style: inter(
                      13,
                      w: FontWeight.w500,
                      c: const Color(0xFF6B7280),
                    ),
                  ),
                ),
                ElevatedButton(
                  onPressed: () {
                    final parsed = int.tryParse(qtyController.text.trim()) ?? 0;
                    if (parsed <= 0) {
                      _showSnackBar('Please enter a quantity greater than 0.');
                      return;
                    }
                    if (parsed > maxQty) {
                      _showSnackBar('Cannot remove more than $maxQty.');
                      return;
                    }
                    final qty = parsed.toDouble();
                    final remarks = remarksController.text;
                    Navigator.pop(dialogContext);
                    _recordMovement(
                      movementType: 'OUT',
                      deltaQty: qty,
                      newStockTotal: (_currentStock - qty).clamp(
                        0.0,
                        double.infinity,
                      ),
                      movementReason: selectedReason,
                      remarks: remarks,
                    );
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFFF3B30),
                    foregroundColor: kWhite,
                    shape: const StadiumBorder(),
                  ),
                  child: Text(
                    'Remove',
                    style: inter(13, w: FontWeight.w600, c: kWhite),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showAdjustStockDialog() {
    int quantity = _currentStock.round();
    final remarksController = TextEditingController();

    showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: kWhite,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              title: Text(
                'Adjust Stock',
                style: playfair(18, w: FontWeight.w700, c: kDark),
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _productCode.isNotEmpty
                        ? '$_productName ($_productCode)'
                        : _productName,
                    style: inter(13, w: FontWeight.w600, c: kDark),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Set corrected physical count:',
                    style: inter(
                      12,
                      w: FontWeight.w400,
                      c: const Color(0xFF6B7280),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        onPressed: quantity > 0
                            ? () => setDialogState(() => quantity--)
                            : null,
                        icon: const Icon(Icons.remove_circle_outline),
                        color: kDark,
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        child: Text(
                          '$quantity $_unit',
                          style: inter(16, w: FontWeight.w700, c: kDark),
                        ),
                      ),
                      IconButton(
                        onPressed: () => setDialogState(() => quantity++),
                        icon: const Icon(Icons.add_circle_outline),
                        color: kDark,
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: remarksController,
                    decoration: InputDecoration(
                      labelText: 'Remarks (optional)',
                      hintText: 'e.g. Stock count correction',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      isDense: true,
                    ),
                    style: inter(13, c: kDark),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: Text(
                    'Cancel',
                    style: inter(
                      13,
                      w: FontWeight.w500,
                      c: const Color(0xFF6B7280),
                    ),
                  ),
                ),
                ElevatedButton(
                  onPressed: () {
                    final newQty = quantity.toDouble();
                    final delta = (newQty - _currentStock).abs();
                    final remarks = remarksController.text;
                    Navigator.pop(dialogContext);
                    if (delta == 0) return;
                    _recordMovement(
                      movementType: 'ADJUST',
                      deltaQty: delta,
                      newStockTotal: newQty,
                      remarks: remarks,
                    );
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: kDark,
                    foregroundColor: kWhite,
                    shape: const StadiumBorder(),
                  ),
                  child: Text(
                    'Save',
                    style: inter(13, w: FontWeight.w600, c: kWhite),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  String _formatNum(double v) =>
      v % 1 == 0 ? v.toInt().toString() : v.toStringAsFixed(1);

  String _formatDate(DateTime? d) {
    if (d == null) return 'N/A';
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${d.day} ${months[d.month - 1]} ${d.year}';
  }

  String _formatTimestamp(String? iso) {
    if (iso == null) return '';
    final parsed = DateTime.tryParse(iso)?.toLocal();
    if (parsed == null) return '';
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(parsed.year, parsed.month, parsed.day);
    final time =
        '${parsed.hour.toString().padLeft(2, '0')}:${parsed.minute.toString().padLeft(2, '0')}';

    if (day == today) return 'Today, $time';
    if (day == today.subtract(const Duration(days: 1))) {
      return 'Yesterday, $time';
    }
    return '${_formatDate(parsed)}, $time';
  }

  String _buildInitials(String name) {
    final parts = name.trim().split(RegExp(r'\s+'));
    if (parts.length >= 2) {
      return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
    }
    if (name.length >= 2) {
      return name.substring(0, 2).toUpperCase();
    }
    return name.toUpperCase();
  }

  String _statusLabel() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    if (_soonestExpiry != null && _soonestExpiry!.isBefore(today)) {
      return 'Expired';
    }
    if (_currentStock <= _minStock || _reorderMarked) {
      return 'Low';
    }
    if (_soonestExpiry != null &&
        _soonestExpiry!.difference(today).inDays <= 90) {
      return 'Expiring';
    }
    return 'In stock';
  }

  @override
  Widget build(BuildContext context) {
    final status = _statusLabel();
    Color statusBg = const Color(0xFFE3F5EA);
    Color statusBorder = const Color(0xFF34C759);
    Color statusText = const Color(0xFF28A745);

    if (status == 'Expired') {
      statusBg = const Color(0xFFF5E6E8);
      statusBorder = const Color(0xFF9E1C2E);
      statusText = const Color(0xFF9E1C2E);
    } else if (status == 'Low') {
      statusBg = const Color(0xFFFDECEC);
      statusBorder = const Color(0xFFEF5350);
      statusText = const Color(0xFFFF2D20);
    } else if (status == 'Expiring') {
      statusBg = const Color(0xFFFEF6DC);
      statusBorder = const Color(0xFFE6A800);
      statusText = const Color(0xFFD99B00);
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          Navigator.of(context).pop(_hasChanges);
        }
      },
      child: Scaffold(
        backgroundColor: kBg,
        appBar: AppBar(
          backgroundColor: kWhite,
          elevation: 0,
          scrolledUnderElevation: 0,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back, color: kDark),
            onPressed: () => Navigator.of(context).pop(_hasChanges),
          ),
          titleSpacing: 0,
          title: Text(
            'Item Details',
            style: playfair(20, w: FontWeight.w500, c: kDark),
          ),
          actions: [
            IconButton(
              icon: const Icon(Icons.history, color: kDark, size: 24),
              tooltip: 'Movement History',
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => const StockMovementHistoryPage(),
                ),
              ),
            ),
            const SizedBox(width: 6),
          ],
        ),
        body: SafeArea(
          child: _isLoading
              ? const Center(child: CircularProgressIndicator(color: kDark))
              : _errorMessage != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _errorMessage!,
                          style: inter(13, w: FontWeight.w500, c: kDark),
                        ),
                        const SizedBox(height: 12),
                        ElevatedButton(
                          onPressed: _loadItemDetails,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: kDark,
                            foregroundColor: kWhite,
                          ),
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _loadItemDetails,
                  color: kDark,
                  child: SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: kWhite,
                            borderRadius: BorderRadius.circular(16),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x08000000),
                                blurRadius: 10,
                                offset: Offset(0, 2),
                              ),
                            ],
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 72,
                                height: 72,
                                decoration: BoxDecoration(
                                  color: const Color(0xFFEDEDED),
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                alignment: Alignment.center,
                                child: Text(
                                  _buildInitials(_productName),
                                  style: inter(
                                    24,
                                    w: FontWeight.w700,
                                    c: kDark,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _productCode.isNotEmpty
                                          ? '$_productName\n($_productCode)'
                                          : _productName,
                                      style: inter(
                                        16,
                                        w: FontWeight.w700,
                                        c: kDark,
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      'Category: $_categoryName',
                                      style: inter(
                                        12,
                                        w: FontWeight.w400,
                                        c: const Color(0xFF6B7280),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Stock Information',
                              style: inter(
                                12,
                                w: FontWeight.w500,
                                c: const Color(0xFF6B7280),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Edit Product',
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(),
                              icon: const Icon(
                                Icons.edit_outlined,
                                size: 18,
                                color: kDark,
                              ),
                              onPressed: _isSaving
                                  ? null
                                  : _showEditProductDialog,
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: kWhite,
                            borderRadius: BorderRadius.circular(16),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x08000000),
                                blurRadius: 10,
                                offset: Offset(0, 2),
                              ),
                            ],
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Current stock',
                                          style: inter(
                                            12,
                                            w: FontWeight.w500,
                                            c: const Color(0xFF4B5563),
                                          ),
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          '${_formatNum(_currentStock)} $_unit',
                                          style: playfair(
                                            22,
                                            w: FontWeight.w700,
                                            c: kDark,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                      vertical: 6,
                                    ),
                                    decoration: BoxDecoration(
                                      color: statusBg,
                                      borderRadius: BorderRadius.circular(20),
                                      border: Border.all(
                                        color: statusBorder,
                                        width: 1,
                                      ),
                                    ),
                                    child: Text(
                                      status,
                                      style: inter(
                                        12,
                                        w: FontWeight.w600,
                                        c: statusText,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    'Minimum stock',
                                    style: inter(
                                      12,
                                      w: FontWeight.w400,
                                      c: const Color(0xFF6B7280),
                                    ),
                                  ),
                                  Text(
                                    '${_formatNum(_minStock)} $_unit',
                                    style: inter(
                                      13,
                                      w: FontWeight.w700,
                                      c: kDark,
                                    ),
                                  ),
                                ],
                              ),
                              const Padding(
                                padding: EdgeInsets.symmetric(vertical: 10),
                                child: Divider(
                                  height: 1,
                                  thickness: 1,
                                  color: Color(0xFFF0F0F0),
                                ),
                              ),
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    'Expiry date',
                                    style: inter(
                                      12,
                                      w: FontWeight.w400,
                                      c: const Color(0xFF6B7280),
                                    ),
                                  ),
                                  Text(
                                    _formatDate(_soonestExpiry),
                                    style: inter(
                                      13,
                                      w: FontWeight.w700,
                                      c: kDark,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: _QuickActionCard(
                                icon: Icons.add_circle,
                                iconColor: const Color(0xFF34C759),
                                title: 'Stock In',
                                subtitle: 'Receive Stock',
                                onTap: _isSaving ? () {} : _showStockInDialog,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: _QuickActionCard(
                                icon: Icons.remove_circle,
                                iconColor: const Color(0xFFFF3B30),
                                title: 'Stock Out',
                                subtitle: 'Remove Stock',
                                onTap: _isSaving ? () {} : _showStockOutDialog,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Material(
                          color: kDark,
                          shape: const StadiumBorder(),
                          child: InkWell(
                            customBorder: const StadiumBorder(),
                            onTap: _isSaving ? null : _showAdjustStockDialog,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 20,
                                vertical: 12,
                              ),
                              child: Row(
                                children: [
                                  const Icon(
                                    Icons.tune,
                                    color: kWhite,
                                    size: 22,
                                  ),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.center,
                                      children: [
                                        Text(
                                          _isSaving
                                              ? 'Saving...'
                                              : 'Adjust Stock',
                                          style: inter(
                                            14,
                                            w: FontWeight.w600,
                                            c: kWhite,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          'Correct item quantity',
                                          style: inter(
                                            10,
                                            w: FontWeight.w400,
                                            c: const Color(0xFFD1D5DB),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const Icon(
                                    Icons.chevron_right,
                                    color: Color(0xFF9CA3AF),
                                    size: 22,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          'Recent movement',
                          style: inter(13, w: FontWeight.w600, c: kDark),
                        ),
                        const SizedBox(height: 10),
                        if (_movements.isEmpty)
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(vertical: 20),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: kWhite,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Text(
                              'No stock movements recorded yet.',
                              style: inter(12, c: const Color(0xFF8E8E93)),
                            ),
                          )
                        else
                          ...List.generate(_movements.length, (index) {
                            final m = _movements[index];
                            final type = (m['movement_type'] ?? '')
                                .toString()
                                .toUpperCase();
                            final qty =
                                (m['quantity'] as num?)?.toDouble() ?? 0.0;
                            final reasonCode = m['movement_reason']
                                ?.toString()
                                .trim();
                            final remarks = m['remarks']?.toString().trim();
                            final userMap = m['users'] as Map<String, dynamic>?;
                            final actor =
                                (userMap?['name']?.toString() ?? 'Staff');
                            final timeStr = _formatTimestamp(
                              m['movement_date']?.toString(),
                            );

                            Color dotColor = const Color(0xFF34C759);
                            Color badgeBg = const Color(0xFFE3F5EA);
                            Color badgeTextColor = const Color(0xFF28A745);
                            String title = 'Stock In (+${_formatNum(qty)})';
                            String badgeText = '+${_formatNum(qty)} $_unit';

                            if (type == 'OUT') {
                              dotColor = const Color(0xFFFF3B30);
                              badgeBg = const Color(0xFFFCE8E8);
                              badgeTextColor = const Color(0xFFE53935);
                              title = 'Stock Out (-${_formatNum(qty)})';
                              badgeText = '-${_formatNum(qty)} $_unit';
                            } else if (type == 'ADJUST') {
                              dotColor = const Color(0xFFF5A623);
                              badgeBg = const Color(0xFFFEF3C7);
                              badgeTextColor = const Color(0xFFB45309);
                              title = 'Adjustment (${_formatNum(qty)})';
                              badgeText = '${_formatNum(qty)} $_unit';
                            }

                            final subtitle =
                                (remarks != null && remarks.isNotEmpty)
                                ? remarks
                                : type == 'IN'
                                ? 'Received'
                                : (_outReasonLabels[reasonCode] ??
                                      'Inventory update');

                            return _MovementTimelineItem(
                              dotColor: dotColor,
                              title: title,
                              badgeText: badgeText,
                              badgeBg: badgeBg,
                              badgeTextColor: badgeTextColor,
                              subtitle: subtitle,
                              timestamp: '$actor • $timeStr',
                              isLast: index == _movements.length - 1,
                            );
                          }),
                        const SizedBox(height: 24),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            onPressed: _isSaving ? null : _confirmDeleteProduct,
                            icon: const Icon(
                              Icons.delete_outline,
                              color: Color(0xFFFF3B30),
                              size: 20,
                            ),
                            label: Text(
                              'Delete Product',
                              style: inter(
                                13,
                                w: FontWeight.w600,
                                c: const Color(0xFFFF3B30),
                              ),
                            ),
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              side: const BorderSide(
                                color: Color(0xFFFF3B30),
                                width: 1.2,
                              ),
                              shape: const StadiumBorder(),
                              backgroundColor: kWhite,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}

class _QuickActionCard extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _QuickActionCard({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: kWhite,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            boxShadow: const [
              BoxShadow(
                color: Color(0x06000000),
                blurRadius: 8,
                offset: Offset(0, 2),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: iconColor, size: 28),
              const SizedBox(height: 6),
              Text(
                title,
                style: inter(13, w: FontWeight.w700, c: kDark),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: inter(
                  10,
                  w: FontWeight.w400,
                  c: const Color(0xFF9CA3AF),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MovementTimelineItem extends StatelessWidget {
  final Color dotColor;
  final String title;
  final String badgeText;
  final Color badgeBg;
  final Color badgeTextColor;
  final String subtitle;
  final String timestamp;
  final bool isLast;

  const _MovementTimelineItem({
    required this.dotColor,
    required this.title,
    required this.badgeText,
    required this.badgeBg,
    required this.badgeTextColor,
    required this.subtitle,
    required this.timestamp,
    this.isLast = false,
  });

  @override
  Widget build(BuildContext context) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 20,
            child: Column(
              children: [
                const SizedBox(height: 5),
                Container(
                  width: 9,
                  height: 9,
                  decoration: BoxDecoration(
                    color: dotColor,
                    shape: BoxShape.circle,
                  ),
                ),
                Expanded(
                  child: Container(width: 1.5, color: const Color(0xFFD1D5DB)),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: isLast ? 0 : 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          style: inter(13, w: FontWeight.w700, c: kDark),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: badgeBg,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          badgeText,
                          style: inter(
                            10,
                            w: FontWeight.w600,
                            c: badgeTextColor,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: inter(
                      12,
                      w: FontWeight.w400,
                      c: const Color(0xFF4B5563),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    timestamp,
                    style: inter(
                      11,
                      w: FontWeight.w400,
                      c: const Color(0xFF9CA3AF),
                    ),
                  ),
                  if (!isLast) ...[
                    const SizedBox(height: 10),
                    const Divider(
                      height: 1,
                      thickness: 1,
                      color: Color(0xFFECECEC),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
