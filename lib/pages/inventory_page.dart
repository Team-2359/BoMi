import 'package:flutter/material.dart';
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
  final TextEditingController _searchController = TextEditingController();
  String _selectedCategory = 'All';
  String _searchQuery = '';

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

  List<_InventoryItem> get _filteredItems {
    return _items.where((item) {
      final matchesCategory =
          _selectedCategory == 'All' || item.category == _selectedCategory;
      final q = _searchQuery.trim().toLowerCase();
      final matchesQuery =
          q.isEmpty ||
          item.name.toLowerCase().contains(q) ||
          item.initials.toLowerCase().contains(q) ||
          item.productCode.toLowerCase().contains(q);
      return matchesCategory && matchesQuery;
    }).toList();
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
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Filter by Category',
                  style: playfair(18, w: FontWeight.w700, c: kDark),
                ),
                const SizedBox(height: 12),
                ..._categories.map((cat) {
                  final selected = _selectedCategory == cat;
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      cat,
                      style: inter(
                        14,
                        w: selected ? FontWeight.w600 : FontWeight.w400,
                        c: kDark,
                      ),
                    ),
                    trailing: selected
                        ? const Icon(Icons.check_circle, color: kDark)
                        : null,
                    onTap: () {
                      setState(() => _selectedCategory = cat);
                      Navigator.pop(sheetContext);
                    },
                  );
                }),
              ],
            ),
          ),
        );
      },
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
                      onTap: () {
                        ScaffoldMessenger.of(context)
                          ..hideCurrentSnackBar()
                          ..showSnackBar(
                            SnackBar(
                              content: Text(
                                'Add new inventory item',
                                style: inter(13, w: FontWeight.w500, c: kWhite),
                              ),
                              backgroundColor: kDark,
                              behavior: SnackBarBehavior.floating,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                          );
                      },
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
      unitText: '${formatNum(currentStock)}$unit',
      minText: minStock > 0 ? '• Min ${formatNum(minStock)}' : null,
      stockLabel: 'Stock : ${formatNum(currentStock)}',
      progress: progress,
      status: status,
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
