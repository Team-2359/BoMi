import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../theme.dart';
import 'item_details_page.dart';
import 'stock_movement_history_page.dart';

class InventoryPage extends StatefulWidget {
  const InventoryPage({super.key});

  /// Call `InventoryPage.notifyStockChanged()` from anywhere after
  /// saving a stock update so InventoryPage auto-refreshes immediately.
  static final ValueNotifier<int> refreshTrigger = ValueNotifier<int>(0);

  static void notifyStockChanged() {
    refreshTrigger.value++;
  }

  @override
  State<InventoryPage> createState() => _InventoryPageState();
}

class _InventoryPageState extends State<InventoryPage> {
  static const List<String> _sortOptions = [
    'Default',
    'Recently added',
    'Name (A-Z)',
    'Lowest stock',
    'Expiry date',
  ];
  static const List<String> _statusOptions = [
    'All',
    'In stock',
    'Low',
    'Expiring',
    'Expired',
  ];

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

  final TextEditingController _searchController = TextEditingController();
  String _selectedCategory = 'All';
  String _selectedSort = 'Default';
  String _selectedStatus = 'All';
  String _searchQuery = '';
  int _branchId = 1;

  List<_InventoryItem> _items = [];
  List<String> _categories = const ['All'];
  bool _isLoading = true;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    InventoryPage.refreshTrigger.addListener(_onExternalStockChange);
    _fetchInventory();
  }

  void _onExternalStockChange() {
    if (mounted) {
      _fetchInventory(showLoader: false);
    }
  }

  Future<void> _fetchInventory({bool showLoader = true}) async {
    if (showLoader) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
      });
    } else {
      _errorMessage = null;
    }

    final supabase = Supabase.instance.client;

    try {
      int branchId = 1;
      final userId = supabase.auth.currentUser?.id;
      if (userId != null) {
        try {
          final userRow = await supabase
              .from('users')
              .select('branch_id')
              .eq('user_id', userId)
              .maybeSingle();
          final dbBranch = (userRow?['branch_id'] as num?)?.toInt();
          if (dbBranch != null && dbBranch > 0) {
            branchId = dbBranch;
          }
        } on PostgrestException catch (e) {
          debugPrint(
            '[InventoryPage] users lookup skipped: ${e.code} ${e.message}',
          );
        }
      }
      _branchId = branchId;

      List<dynamic> response = await supabase
          .from('inventory')
          .select('''
            inventory_id,
            current_stock,
            min_stock_level,
            reorder_marked,
            products!inner (
              product_id,
              product_name,
              product_code,
              unit_of_measure,
              product_categories (
                category_name
              ),
              product_batches (
                expiry_date,
                quantity
              )
            )
          ''')
          .eq('branch_id', branchId)
          .order('inventory_id', ascending: true);

      if (response.isEmpty) {
        response = await supabase
            .from('inventory')
            .select('''
            inventory_id,
            current_stock,
            min_stock_level,
            reorder_marked,
            products!inner (
              product_id,
              product_name,
              product_code,
              unit_of_measure,
              product_categories (
                category_name
              ),
              product_batches (
                expiry_date,
                quantity
              )
            )
          ''')
            .order('inventory_id', ascending: true);
      }

      final rows = response
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      final parsedItems = rows.map(_InventoryItem.fromSupabase).toList();

      final categorySet = <String>{'All'};
      for (final item in parsedItems) {
        if (item.category.isNotEmpty) {
          categorySet.add(item.category);
        }
      }

      if (!mounted) return;
      setState(() {
        _items = parsedItems;
        _categories = categorySet.toList();
        if (!_categories.contains(_selectedCategory)) {
          _selectedCategory = 'All';
        }
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = e.toString();
        _isLoading = false;
      });
    }
  }

  String _generateProductCode(int categoryId) {
    final selectedCategory = _dbCategories.firstWhere(
      (c) => c['id'] == categoryId,
      orElse: () => _dbCategories.first,
    );
    final prefix = selectedCategory['prefix'] as String;
    final uniqueSuffix = DateTime.now().millisecondsSinceEpoch
        .toString()
        .substring(7);
    return '$prefix-$uniqueSuffix';
  }

  String _formatDateLabel(DateTime date) {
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
    return '${date.day} ${months[date.month - 1]} ${date.year}';
  }

  String _toIsoDate(DateTime date) {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  void _showAddProductDialog() {
    final formKey = GlobalKey<FormState>();
    final nameController = TextEditingController();
    final stockController = TextEditingController(text: '0');
    final minStockController = TextEditingController(text: '5');

    int selectedCategoryId = 1;
    final generatedCode = _generateProductCode(selectedCategoryId);
    final codeController = TextEditingController(text: generatedCode);
    bool codeEditedManually = false;

    String selectedUnit = 'units';
    DateTime? selectedExpiryDate;
    bool isSaving = false;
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
              final productCode = codeController.text.trim().isEmpty
                  ? _generateProductCode(selectedCategoryId)
                  : codeController.text.trim().toUpperCase();
              final stockQty =
                  double.tryParse(stockController.text.trim()) ?? 0;
              final minStockQty =
                  double.tryParse(minStockController.text.trim()) ?? 0;

              setDialogState(() {
                isSaving = true;
                dialogError = null;
              });

              try {
                final supabase = Supabase.instance.client;

                // 1. Insert into products table
                final insertedProduct = await supabase
                    .from('products')
                    .insert({
                      'category_id': selectedCategoryId,
                      'product_name': productName,
                      'product_code': productCode,
                      'unit_of_measure': selectedUnit,
                      'product_status': 'active',
                    })
                    .select('product_id')
                    .single();

                final productId = (insertedProduct['product_id'] as num)
                    .toInt();

                // 2. Insert matching row into inventory table
                await supabase.from('inventory').insert({
                  'branch_id': _branchId,
                  'product_id': productId,
                  'current_stock': stockQty,
                  'min_stock_level': minStockQty,
                  'reorder_marked': false,
                });

                // 3. Insert initial batch row so Stock In/Out/Adjust and expiry alerts work
                await supabase.from('product_batches').insert({
                  'branch_id': _branchId,
                  'product_id': productId,
                  'batch_number': 'BATCH-$productCode',
                  'quantity': stockQty,
                  'expiry_date': selectedExpiryDate != null
                      ? _toIsoDate(selectedExpiryDate!)
                      : null,
                  'received_date': _toIsoDate(DateTime.now()),
                });

                if (dialogContext.mounted) {
                  Navigator.pop(dialogContext);
                }

                await _fetchInventory(showLoader: false);

                if (mounted) {
                  ScaffoldMessenger.of(this.context)
                    ..hideCurrentSnackBar()
                    ..showSnackBar(
                      SnackBar(
                        content: Text(
                          'Added "$productName" ($productCode) to inventory',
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
              } catch (e) {
                setDialogState(() {
                  isSaving = false;
                  dialogError = 'Failed to add product: $e';
                });
              }
            }

            return AlertDialog(
              backgroundColor: kWhite,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              title: Text(
                'Add Product',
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
                        enabled: !isSaving,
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
                        onChanged: isSaving
                            ? null
                            : (value) {
                                if (value != null) {
                                  setDialogState(() {
                                    selectedCategoryId = value;
                                    if (!codeEditedManually) {
                                      codeController.text =
                                          _generateProductCode(value);
                                    }
                                  });
                                }
                              },
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: codeController,
                        enabled: !isSaving,
                        textCapitalization: TextCapitalization.characters,
                        style: inter(13, c: kDark),
                        onChanged: (_) => codeEditedManually = true,
                        decoration: InputDecoration(
                          labelText: 'Product code',
                          hintText: 'e.g. SKN-003',
                          helperText: 'Auto-generated (editable)',
                          helperStyle: inter(10, c: const Color(0xFF8E8E93)),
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
                        onChanged: isSaving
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
                              enabled: !isSaving,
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
                              enabled: !isSaving,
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
                        onTap: isSaving ? null : pickExpiryDate,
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
                                    onPressed: isSaving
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
                                ? _formatDateLabel(selectedExpiryDate!)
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
                  onPressed: isSaving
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
                  onPressed: isSaving ? null : handleSave,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF5D8A8C),
                    foregroundColor: kWhite,
                    shape: const StadiumBorder(),
                  ),
                  child: isSaving
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: kWhite,
                          ),
                        )
                      : Text(
                          'Add',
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

  List<_InventoryItem> get _filteredItems {
    final result = _items.where((item) {
      final matchesCategory =
          _selectedCategory == 'All' || item.category == _selectedCategory;
      final matchesStatus =
          _selectedStatus == 'All' || item.status == _selectedStatus;
      final q = _searchQuery.trim().toLowerCase();
      final matchesQuery =
          q.isEmpty ||
          item.name.toLowerCase().contains(q) ||
          item.initials.toLowerCase().contains(q) ||
          item.productCode.toLowerCase().contains(q);
      return matchesCategory && matchesStatus && matchesQuery;
    }).toList();

    switch (_selectedSort) {
      case 'Recently added':
        // Assumes a higher inventory_id means a newer item.
        result.sort((a, b) => b.inventoryId.compareTo(a.inventoryId));
      case 'Name (A-Z)':
        result.sort(
          (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        );
      case 'Lowest stock':
        result.sort((a, b) => a.currentStock.compareTo(b.currentStock));
      case 'Expiry date':
        result.sort((a, b) {
          final da = a.soonestExpiry;
          final db = b.soonestExpiry;
          if (da == null && db == null) return 0;
          if (da == null) return 1;
          if (db == null) return -1;
          return da.compareTo(db);
        });
    }
    return result;
  }

  @override
  void dispose() {
    InventoryPage.refreshTrigger.removeListener(_onExternalStockChange);
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _openItemDetails(_InventoryItem item) async {
    await Navigator.push<bool>(
      context,
      MaterialPageRoute<bool>(
        builder: (_) => ItemDetailsPage(
          inventoryId: item.inventoryId,
          productId: item.productId,
        ),
      ),
    );
    if (mounted) {
      await _fetchInventory(showLoader: false);
    }
  }

  Future<void> _openMovementHistory() async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute<void>(builder: (_) => const StockMovementHistoryPage()),
    );
    if (mounted) {
      await _fetchInventory(showLoader: false);
    }
  }

  void _showFilterSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: kWhite,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            // Updates both the page and the open sheet.
            void update(VoidCallback change) {
              setState(change);
              setSheetState(() {});
            }

            return SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Filter by',
                          style: playfair(18, w: FontWeight.w700, c: kDark),
                        ),
                        TextButton(
                          onPressed: () => update(() {
                            _selectedSort = 'Default';
                            _selectedStatus = 'All';
                            _selectedCategory = 'All';
                          }),
                          child: Text(
                            'Reset',
                            style: inter(13, w: FontWeight.w600, c: kDark),
                          ),
                        ),
                      ],
                    ),
                    _filterGroup(
                      'Sort by',
                      _sortOptions,
                      _selectedSort,
                      (v) => update(() => _selectedSort = v),
                    ),
                    _filterGroup(
                      'Status',
                      _statusOptions,
                      _selectedStatus,
                      (v) => update(() => _selectedStatus = v),
                    ),
                    _filterGroup(
                      'Category',
                      _categories,
                      _selectedCategory,
                      (v) => update(() => _selectedCategory = v),
                    ),
                    const SizedBox(height: 18),
                    SizedBox(
                      width: double.infinity,
                      height: 44,
                      child: ElevatedButton(
                        onPressed: () => Navigator.pop(sheetContext),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: kDark,
                          shape: const StadiumBorder(),
                        ),
                        child: Text(
                          'Done',
                          style: inter(13, w: FontWeight.w600, c: kWhite),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _filterGroup(
    String title,
    List<String> options,
    String current,
    ValueChanged<String> onSelected,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 12),
        Text(
          title,
          style: inter(12, w: FontWeight.w600, c: const Color(0xFF6B7280)),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: options.map((option) {
            final selected = current == option;
            return ChoiceChip(
              label: Text(
                option,
                style: inter(
                  12,
                  w: selected ? FontWeight.w600 : FontWeight.w400,
                  c: selected ? kWhite : kDark,
                ),
              ),
              selected: selected,
              showCheckmark: false,
              selectedColor: kDark,
              backgroundColor: kWhite,
              onSelected: (_) => onSelected(option),
            );
          }).toList(),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final visibleItems = _filteredItems;

    return Scaffold(
      backgroundColor: kBg,
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Top Header Bar with Movement History button
            Container(
              width: double.infinity,
              color: kWhite,
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 14),
              child: SizedBox(
                height: 34,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Text(
                      'Inventory',
                      style: playfair(24, w: FontWeight.w700, c: kDark),
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: 'Movement History',
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      onPressed: _openMovementHistory,
                      icon: const Icon(
                        Icons.history_rounded,
                        color: kDark,
                        size: 24,
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // Body Content
            Expanded(
              child: Stack(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Subtitle + total items count
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Find stock and keep up to dates',
                              style: inter(
                                12,
                                w: FontWeight.w400,
                                c: const Color(0xFF8E8E93),
                              ),
                            ),
                            Text(
                              '${_items.length} ${_items.length == 1 ? 'item' : 'items'}',
                              style: inter(
                                11,
                                w: FontWeight.w400,
                                c: const Color(0xFF8E8E93),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),

                        // Search bar with filter sliders icon
                        Container(
                          decoration: BoxDecoration(
                            color: kWhite,
                            borderRadius: BorderRadius.circular(14),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x05000000),
                                blurRadius: 8,
                                offset: Offset(0, 2),
                              ),
                            ],
                          ),
                          child: TextField(
                            controller: _searchController,
                            onChanged: (value) =>
                                setState(() => _searchQuery = value),
                            style: inter(13, w: FontWeight.w400, c: kDark),
                            decoration: InputDecoration(
                              hintText: 'Search item...',
                              hintStyle: inter(
                                13,
                                w: FontWeight.w400,
                                c: const Color(0xFF8E8E93),
                              ),
                              prefixIcon: const Icon(
                                Icons.search,
                                color: Color(0xFF8E8E93),
                                size: 22,
                              ),
                              suffixIcon: IconButton(
                                icon: const Icon(
                                  Icons.tune,
                                  color: Color(0xFFD1D5DB),
                                  size: 20,
                                ),
                                onPressed: _showFilterSheet,
                              ),
                              border: InputBorder.none,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 13,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),

                        // Dynamic category tabs
                        SizedBox(
                          height: 40,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            itemCount: _categories.length,
                            separatorBuilder: (context, index) =>
                                const SizedBox(width: 10),
                            itemBuilder: (context, index) {
                              final category = _categories[index];
                              final selected = _selectedCategory == category;
                              return GestureDetector(
                                onTap: () => setState(
                                  () => _selectedCategory = category,
                                ),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 18,
                                  ),
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: selected ? kDark : kWhite,
                                    borderRadius: BorderRadius.circular(12),
                                    boxShadow: const [
                                      BoxShadow(
                                        color: Color(0x05000000),
                                        blurRadius: 6,
                                        offset: Offset(0, 2),
                                      ),
                                    ],
                                  ),
                                  child: Text(
                                    category,
                                    style: inter(
                                      12,
                                      w: selected
                                          ? FontWeight.w600
                                          : FontWeight.w400,
                                      c: selected ? kWhite : kDark,
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                        const SizedBox(height: 14),

                        // Item cards list / loading / error states
                        Expanded(child: _buildListBody(visibleItems)),
                      ],
                    ),
                  ),

                  // Teal circular + floating button above bottom nav bar
                  Positioned(
                    right: 22,
                    bottom: 96,
                    child: GestureDetector(
                      onTap: _showAddProductDialog,
                      child: Container(
                        width: 50,
                        height: 50,
                        decoration: const BoxDecoration(
                          color: Color(0xFF5D8A8C),
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: Color(0x22000000),
                              blurRadius: 8,
                              offset: Offset(0, 3),
                            ),
                          ],
                        ),
                        child: const Icon(Icons.add, color: kWhite, size: 28),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildListBody(List<_InventoryItem> visibleItems) {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator(color: kDark));
    }

    if (_errorMessage != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Failed to load inventory',
                style: inter(14, w: FontWeight.w600, c: kDark),
              ),
              const SizedBox(height: 6),
              Text(
                _errorMessage!,
                textAlign: TextAlign.center,
                style: inter(
                  11,
                  w: FontWeight.w400,
                  c: const Color(0xFF8E8E93),
                ),
              ),
              const SizedBox(height: 12),
              ElevatedButton(
                onPressed: _fetchInventory,
                style: ElevatedButton.styleFrom(backgroundColor: kDark),
                child: Text(
                  'Retry',
                  style: inter(12, w: FontWeight.w600, c: kWhite),
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (visibleItems.isEmpty) {
      return RefreshIndicator(
        onRefresh: _fetchInventory,
        child: ListView(
          children: [
            const SizedBox(height: 80),
            Center(
              child: Text(
                'No inventory items found',
                style: inter(
                  13,
                  w: FontWeight.w400,
                  c: const Color(0xFF8E8E93),
                ),
              ),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _fetchInventory,
      color: kDark,
      child: ListView.separated(
        padding: const EdgeInsets.only(bottom: 140),
        itemCount: visibleItems.length,
        separatorBuilder: (context, index) => const SizedBox(height: 12),
        itemBuilder: (context, index) {
          return _InventoryCard(
            item: visibleItems[index],
            onTap: () => _openItemDetails(visibleItems[index]),
          );
        },
      ),
    );
  }
}

class _InventoryItem {
  final int inventoryId;
  final int productId;
  final String initials;
  final String name;
  final String productCode;
  final String category;
  final String unitText;
  final String? minText;
  final String stockLabel;
  final double progress;
  final String status;
  final double currentStock;
  final DateTime? soonestExpiry;

  const _InventoryItem({
    required this.inventoryId,
    required this.productId,
    required this.initials,
    required this.name,
    required this.productCode,
    required this.category,
    required this.unitText,
    required this.minText,
    required this.stockLabel,
    required this.progress,
    required this.status,
    required this.currentStock,
    required this.soonestExpiry,
  });

  factory _InventoryItem.fromSupabase(Map<String, dynamic> row) {
    final product = row['products'] as Map<String, dynamic>? ?? {};
    final categoryMap =
        product['product_categories'] as Map<String, dynamic>? ?? {};
    final rawBatches = product['product_batches'] as List? ?? [];
    final batches = rawBatches
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();

    final inventoryId = (row['inventory_id'] as num?)?.toInt() ?? 0;
    final productId = (product['product_id'] as num?)?.toInt() ?? 0;
    final name = (product['product_name'] ?? 'Unnamed item').toString();
    final productCode = (product['product_code'] ?? '').toString();
    final category = (categoryMap['category_name'] ?? 'Uncategorized')
        .toString();
    final unit = (product['unit_of_measure'] ?? 'units').toString();

    final currentStock = (row['current_stock'] as num?)?.toDouble() ?? 0.0;
    final minStock = (row['min_stock_level'] as num?)?.toDouble() ?? 0.0;
    final reorderMarked = row['reorder_marked'] == true;

    bool isExpired = false;
    bool isExpiringSoon = false;
    DateTime? soonestExpiry;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    for (final batch in batches) {
      final qty = (batch['quantity'] as num?)?.toDouble() ?? 0.0;
      final expiryStr = batch['expiry_date'] as String?;
      if (qty > 0 && expiryStr != null) {
        final expiryDate = DateTime.tryParse(expiryStr);
        if (expiryDate != null) {
          final expiryDay = DateTime(
            expiryDate.year,
            expiryDate.month,
            expiryDate.day,
          );
          if (soonestExpiry == null || expiryDay.isBefore(soonestExpiry)) {
            soonestExpiry = expiryDay;
          }
          if (expiryDay.isBefore(today)) {
            isExpired = true;
          } else if (expiryDay.difference(today).inDays <= 90) {
            isExpiringSoon = true;
          }
        }
      }
    }

    String status;
    if (isExpired) {
      status = 'Expired';
    } else if (currentStock <= minStock || reorderMarked) {
      status = 'Low';
    } else if (isExpiringSoon) {
      status = 'Expiring';
    } else {
      status = 'In stock';
    }

    final targetMax = minStock > 0 ? minStock * 3 : 100.0;
    final progress = (currentStock / targetMax).clamp(0.05, 1.0);

    String formatNum(double value) =>
        value % 1 == 0 ? value.toInt().toString() : value.toStringAsFixed(1);

    return _InventoryItem(
      inventoryId: inventoryId,
      productId: productId,
      initials: _buildInitials(name),
      name: name,
      productCode: productCode,
      category: category,
      unitText: '${formatNum(currentStock)} $unit',
      minText: minStock > 0 ? '• Min ${formatNum(minStock)}' : null,
      stockLabel: 'Stock : ${formatNum(currentStock)}',
      progress: progress,
      status: status,
      currentStock: currentStock,
      soonestExpiry: soonestExpiry,
    );
  }

  static String _buildInitials(String name) {
    final parts = name.trim().split(RegExp(r'\s+'));
    if (parts.length >= 2) {
      return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
    }
    if (name.length >= 2) {
      return name.substring(0, 2).toUpperCase();
    }
    return name.toUpperCase();
  }
}

class _InventoryCard extends StatelessWidget {
  final _InventoryItem item;
  final VoidCallback onTap;

  const _InventoryCard({required this.item, required this.onTap});

  @override
  Widget build(BuildContext context) {
    Color badgeBg;
    Color badgeBorder;
    Color accentColor;

    if (item.status == 'Expired') {
      badgeBg = const Color(0xFFF5E6E8);
      badgeBorder = const Color(0xFF9E1C2E);
      accentColor = const Color(0xFF9E1C2E);
    } else if (item.status == 'Low') {
      badgeBg = const Color(0xFFFDECEC);
      badgeBorder = const Color(0xFFEF5350);
      accentColor = const Color(0xFFFF2D20);
    } else if (item.status == 'Expiring') {
      badgeBg = const Color(0xFFFEF6DC);
      badgeBorder = const Color(0xFFE6A800);
      accentColor = const Color(0xFFD99B00);
    } else {
      badgeBg = const Color(0xFFE6F7ED);
      badgeBorder = const Color(0xFF4CAF50);
      accentColor = const Color(0xFF28C76F);
    }

    return Material(
      color: kWhite,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            boxShadow: const [
              BoxShadow(
                color: Color(0x05000000),
                blurRadius: 8,
                offset: Offset(0, 2),
              ),
            ],
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // Left grey initials box
              Container(
                width: 68,
                height: 68,
                decoration: BoxDecoration(
                  color: const Color(0xFFEDEDED),
                  borderRadius: BorderRadius.circular(14),
                ),
                alignment: Alignment.center,
                child: Text(
                  item.initials,
                  style: inter(18, w: FontWeight.w700, c: kDark),
                ),
              ),
              const SizedBox(width: 14),

              // Right details + progress bar
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            item.name,
                            style: inter(14, w: FontWeight.w700, c: kDark),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: badgeBg,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: badgeBorder, width: 1),
                          ),
                          child: Text(
                            item.status,
                            style: inter(
                              10,
                              w: FontWeight.w500,
                              c: accentColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      item.unitText,
                      style: inter(
                        11,
                        w: FontWeight.w400,
                        c: const Color(0xFF6B7280),
                      ),
                    ),
                    if (item.minText != null) ...[
                      const SizedBox(height: 1),
                      Text(
                        item.minText!,
                        style: inter(
                          10,
                          w: FontWeight.w400,
                          c: const Color(0xFF8E8E93),
                        ),
                      ),
                    ] else
                      const SizedBox(height: 10),
                    const SizedBox(height: 6),

                    // Progress bar + Stock count + right chevron
                    Row(
                      children: [
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: LinearProgressIndicator(
                              value: item.progress,
                              minHeight: 7,
                              backgroundColor: const Color(0xFFEEEEEE),
                              valueColor: AlwaysStoppedAnimation<Color>(
                                accentColor,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          item.stockLabel,
                          style: inter(10, w: FontWeight.w600, c: accentColor),
                        ),
                        const SizedBox(width: 6),
                        const Icon(
                          Icons.chevron_right,
                          size: 18,
                          color: Color(0xFF8E8E93),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
