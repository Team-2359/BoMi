import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../theme.dart';

enum _AlertFilter { lowStock, expiring, expired }

class _StockAlert {
  final String id;
  final int inventoryId;
  final String productName;
  final String subtitle;
  final _AlertFilter type;
  bool isMarkedForReorder;

  _StockAlert({
    required this.id,
    required this.inventoryId,
    required this.productName,
    required this.subtitle,
    required this.type,
    this.isMarkedForReorder = false,
  });
}

class AlertsCenterScreen extends StatefulWidget {
  final VoidCallback? onNavigateToInventory;

  const AlertsCenterScreen({super.key, this.onNavigateToInventory});

  static const Color alertRed = Color(0xFFE53935);
  static const Color alertRedBg = Color(0xFFFDECEA);
  static const Color alertRedBorder = Color(0x66E53935);
  static const Color expiringAmber = Color(0xFFF5A623);
  static const Color expiringAmberBg = Color(0xFFFEF3C7);
  static const Color expiredCrimson = Color(0xFF9E1C2E);
  static const Color expiredCrimsonBg = Color(0xFFF5E6E8);
  static const Color expiredCrimsonBorder = Color(0x669E1C2E);
  static const Color reorderGreen = Color(0xFF1B5E20);

  @override
  State<AlertsCenterScreen> createState() => _AlertsCenterScreenState();
}

class _AlertsCenterScreenState extends State<AlertsCenterScreen> {
  _AlertFilter _selectedFilter = _AlertFilter.lowStock;
  List<_StockAlert> _lowStockAlerts = [];
  List<_StockAlert> _expiringAlerts = [];
  List<_StockAlert> _expiredAlerts = [];
  bool _isLoading = true;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _fetchAlerts();
  }

  Future<void> _fetchAlerts() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final response = await Supabase.instance.client
          .from('inventory')
          .select('''
            inventory_id,
            current_stock,
            min_stock_level,
            reorder_marked,
            products!inner (
              product_id,
              product_name,
              unit_of_measure,
              product_batches (
                batch_id,
                quantity,
                expiry_date
              )
            )
          ''')
          .eq('branch_id', 1)
          .order('inventory_id', ascending: true);

      final rows = (response as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();

      final lowStock = <_StockAlert>[];
      final expiring = <_StockAlert>[];
      final expired = <_StockAlert>[];

      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);

      for (final row in rows) {
        final product = row['products'] as Map<String, dynamic>? ?? {};
        final name = (product['product_name'] ?? 'Unnamed item').toString();
        final unit = (product['unit_of_measure'] ?? 'units').toString();
        final inventoryId = (row['inventory_id'] as num).toInt();

        final currentStock = (row['current_stock'] as num?)?.toDouble() ?? 0.0;
        final minStock = (row['min_stock_level'] as num?)?.toDouble() ?? 0.0;
        final reorderMarked = row['reorder_marked'] == true;

        // 1. Low stock alert
        if (currentStock <= minStock || reorderMarked) {
          lowStock.add(
            _StockAlert(
              id: 'low_$inventoryId',
              inventoryId: inventoryId,
              productName: name,
              subtitle:
                  '${_formatNum(currentStock)} $unit remaining • Min ${_formatNum(minStock)}',
              type: _AlertFilter.lowStock,
              isMarkedForReorder: reorderMarked,
            ),
          );
        }

        // 2. Expired / Expiring soon alerts from product_batches
        final rawBatches = product['product_batches'] as List? ?? [];
        final batches = rawBatches
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();

        for (final batch in batches) {
          final qty = (batch['quantity'] as num?)?.toDouble() ?? 0.0;
          final expiryStr = batch['expiry_date'] as String?;
          if (qty <= 0 || expiryStr == null) continue;

          final expiryDate = DateTime.tryParse(expiryStr);
          if (expiryDate == null) continue;

          final expiryDay = DateTime(
            expiryDate.year,
            expiryDate.month,
            expiryDate.day,
          );
          final daysLeft = expiryDay.difference(today).inDays;
          final batchId = batch['batch_id'].toString();

          if (daysLeft < 0) {
            expired.add(
              _StockAlert(
                id: 'expired_$batchId',
                inventoryId: inventoryId,
                productName: name,
                subtitle:
                    '${_formatNum(qty)} $unit • expired ${_formatDate(expiryDay)}',
                type: _AlertFilter.expired,
              ),
            );
          } else if (daysLeft <= 90) {
            expiring.add(
              _StockAlert(
                id: 'exp_$batchId',
                inventoryId: inventoryId,
                productName: name,
                subtitle:
                    '${_formatNum(qty)} $unit • expires ${_formatDate(expiryDay)}',
                type: _AlertFilter.expiring,
              ),
            );
          }
        }
      }

      if (!mounted) return;
      setState(() {
        _lowStockAlerts = lowStock;
        _expiringAlerts = expiring;
        _expiredAlerts = expired;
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

  Future<void> _toggleMarkForReorder(_StockAlert alert) async {
    final newValue = !alert.isMarkedForReorder;
    setState(() => alert.isMarkedForReorder = newValue);

    try {
      await Supabase.instance.client
          .from('inventory')
          .update({'reorder_marked': newValue})
          .eq('inventory_id', alert.inventoryId);
    } catch (e) {
      if (!mounted) return;
      setState(() => alert.isMarkedForReorder = !newValue);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Failed to update reorder status',
            style: inter(12, w: FontWeight.w500, c: kWhite),
          ),
          backgroundColor: AlertsCenterScreen.alertRed,
        ),
      );
    }
  }

  String _formatNum(double value) =>
      value % 1 == 0 ? value.toInt().toString() : value.toStringAsFixed(1);

  String _formatDate(DateTime date) {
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

  void _handleViewItem(BuildContext context, _StockAlert alert) {
    if (widget.onNavigateToInventory != null) {
      widget.onNavigateToInventory!();
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Viewing ${alert.productName}',
          style: inter(12, w: FontWeight.w500, c: kWhite),
        ),
        backgroundColor: kDark,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Top Header Bar
            Container(
              width: double.infinity,
              color: kWhite,
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 14),
              child: SizedBox(
                height: 34,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Text(
                      'Alerts',
                      style: playfair(24, w: FontWeight.w700, c: kDark),
                    ),
                  ],
                ),
              ),
            ),

            // Body Content
            Expanded(child: _buildBody(context)),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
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
                'Failed to load alerts',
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
                onPressed: _fetchAlerts,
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

    final isLowSelected = _selectedFilter == _AlertFilter.lowStock;
    final isExpiringSelected = _selectedFilter == _AlertFilter.expiring;
    final isExpiredSelected = _selectedFilter == _AlertFilter.expired;

    return RefreshIndicator(
      onRefresh: _fetchAlerts,
      color: kDark,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 110),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Resolve stock risks before they affect cares',
              style: inter(13, w: FontWeight.w400, c: const Color(0xFF8E8E93)),
            ),
            const SizedBox(height: 10),
            _FilterTabBar(
              selectedFilter: _selectedFilter,
              lowStockCount: _lowStockAlerts.length,
              expiringCount: _expiringAlerts.length,
              expiredCount: _expiredAlerts.length,
              onSelectFilter: (filter) =>
                  setState(() => _selectedFilter = filter),
            ),
            const SizedBox(height: 20),

            if (isLowSelected) ...[
              Text(
                'ACTION NEEDED',
                style: inter(
                  12,
                  w: FontWeight.w700,
                  c: AlertsCenterScreen.alertRed,
                ).copyWith(letterSpacing: 0.5),
              ),
              const SizedBox(height: 10),
              if (_lowStockAlerts.isEmpty)
                _EmptySection(text: 'No low stock alerts')
              else
                ..._lowStockAlerts.map(
                  (alert) => Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _LowStockAlertCard(
                      alert: alert,
                      onToggleReorder: () => _toggleMarkForReorder(alert),
                      onViewItem: () => _handleViewItem(context, alert),
                    ),
                  ),
                ),
            ] else if (isExpiringSelected) ...[
              Text('Expiring Soon', style: inter(14, w: FontWeight.w700)),
              const SizedBox(height: 10),
              if (_expiringAlerts.isEmpty)
                _EmptySection(text: 'No expiring items within 90 days')
              else
                ..._expiringAlerts.map(
                  (alert) => Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _StatusAlertCard(
                      alert: alert,
                      label: 'Expiring',
                      dotColor: AlertsCenterScreen.expiringAmber,
                      bgColor: AlertsCenterScreen.expiringAmberBg,
                      textColor: const Color(0xFFB45309),
                      onViewItem: () => _handleViewItem(context, alert),
                    ),
                  ),
                ),
            ] else if (isExpiredSelected) ...[
              Text(
                'EXPIRED ITEMS',
                style: inter(
                  12,
                  w: FontWeight.w700,
                  c: AlertsCenterScreen.expiredCrimson,
                ).copyWith(letterSpacing: 0.5),
              ),
              const SizedBox(height: 10),
              if (_expiredAlerts.isEmpty)
                _EmptySection(text: 'No expired items')
              else
                ..._expiredAlerts.map(
                  (alert) => Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _StatusAlertCard(
                      alert: alert,
                      label: 'Expired',
                      dotColor: AlertsCenterScreen.expiredCrimson,
                      bgColor: AlertsCenterScreen.expiredCrimsonBg,
                      borderColor: AlertsCenterScreen.expiredCrimsonBorder,
                      textColor: AlertsCenterScreen.expiredCrimson,
                      onViewItem: () => _handleViewItem(context, alert),
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _EmptySection extends StatelessWidget {
  final String text;

  const _EmptySection({required this.text});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 28),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: kWhite,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Text(
        text,
        style: inter(13, w: FontWeight.w400, c: const Color(0xFF8E8E93)),
      ),
    );
  }
}

class _FilterTabBar extends StatelessWidget {
  final _AlertFilter selectedFilter;
  final int lowStockCount;
  final int expiringCount;
  final int expiredCount;
  final ValueChanged<_AlertFilter> onSelectFilter;

  const _FilterTabBar({
    required this.selectedFilter,
    required this.lowStockCount,
    required this.expiringCount,
    required this.expiredCount,
    required this.onSelectFilter,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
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
      child: Row(
        children: [
          _TabItem(
            label: 'Low stock',
            count: lowStockCount,
            badgeColor: AlertsCenterScreen.alertRed,
            isSelected: selectedFilter == _AlertFilter.lowStock,
            onTap: () => onSelectFilter(_AlertFilter.lowStock),
          ),
          _TabItem(
            label: 'Expiring',
            count: expiringCount,
            badgeColor: AlertsCenterScreen.expiringAmber,
            isSelected: selectedFilter == _AlertFilter.expiring,
            onTap: () => onSelectFilter(_AlertFilter.expiring),
          ),
          _TabItem(
            label: 'Expired',
            count: expiredCount,
            badgeColor: AlertsCenterScreen.expiredCrimson,
            isSelected: selectedFilter == _AlertFilter.expired,
            onTap: () => onSelectFilter(_AlertFilter.expired),
          ),
        ],
      ),
    );
  }
}

class _TabItem extends StatelessWidget {
  final String label;
  final int count;
  final Color badgeColor;
  final bool isSelected;
  final VoidCallback onTap;

  const _TabItem({
    required this.label,
    required this.count,
    required this.badgeColor,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          height: 38,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: isSelected ? kDark : Colors.transparent,
            borderRadius: BorderRadius.circular(11),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Flexible(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: inter(
                    12,
                    w: isSelected ? FontWeight.w600 : FontWeight.w400,
                    c: isSelected ? kWhite : kDark,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Transform.translate(
                offset: const Offset(0, -4),
                child: _BadgeCircle(count: count, color: badgeColor),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BadgeCircle extends StatelessWidget {
  final int count;
  final Color color;

  const _BadgeCircle({required this.count, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 18,
      height: 18,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      child: Text(
        '$count',
        style: inter(9.5, w: FontWeight.w700, c: kWhite),
      ),
    );
  }
}

class _LowStockAlertCard extends StatelessWidget {
  final _StockAlert alert;
  final VoidCallback onToggleReorder;
  final VoidCallback onViewItem;

  const _LowStockAlertCard({
    required this.alert,
    required this.onToggleReorder,
    required this.onViewItem,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: kWhite,
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: AlertsCenterScreen.alertRedBg,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: AlertsCenterScreen.alertRedBorder),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.circle,
                  size: 8,
                  color: AlertsCenterScreen.alertRed,
                ),
                const SizedBox(width: 6),
                Text(
                  'Low',
                  style: inter(
                    11,
                    w: FontWeight.w600,
                    c: AlertsCenterScreen.alertRed,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Text(alert.productName, style: inter(15, w: FontWeight.w700)),
          const SizedBox(height: 3),
          Text(alert.subtitle, style: inter(12, c: Colors.black54)),
          const SizedBox(height: 12),
          if (alert.isMarkedForReorder)
            SizedBox(
              height: 40,
              child: ElevatedButton.icon(
                onPressed: onToggleReorder,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AlertsCenterScreen.reorderGreen,
                  foregroundColor: kWhite,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(Icons.check, size: 17),
                label: Text(
                  'Marked for reorder',
                  style: inter(12, w: FontWeight.w600, c: kWhite),
                ),
              ),
            )
          else
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 40,
                    child: ElevatedButton(
                      onPressed: onToggleReorder,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: kDark,
                        foregroundColor: kWhite,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: Text(
                        'Mark for reorder',
                        style: inter(12, w: FontWeight.w600, c: kWhite),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: SizedBox(
                    height: 40,
                    child: TextButton(
                      onPressed: onViewItem,
                      style: TextButton.styleFrom(
                        backgroundColor: const Color(0xFFF0F0F0),
                        foregroundColor: kDark,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: Text(
                        'View item',
                        style: inter(12, w: FontWeight.w600, c: kDark),
                      ),
                    ),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _StatusAlertCard extends StatelessWidget {
  final _StockAlert alert;
  final String label;
  final Color dotColor;
  final Color bgColor;
  final Color? borderColor;
  final Color textColor;
  final VoidCallback onViewItem;

  const _StatusAlertCard({
    required this.alert,
    required this.label,
    required this.dotColor,
    required this.bgColor,
    this.borderColor,
    required this.textColor,
    required this.onViewItem,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: kWhite,
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: bgColor,
              borderRadius: BorderRadius.circular(20),
              border: borderColor != null
                  ? Border.all(color: borderColor!)
                  : null,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.circle, size: 8, color: dotColor),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: inter(11, w: FontWeight.w600, c: textColor),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Text(alert.productName, style: inter(15, w: FontWeight.w700)),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  alert.subtitle,
                  style: inter(12, c: Colors.black54),
                ),
              ),
              const SizedBox(width: 8),
              GestureDetector(
                onTap: onViewItem,
                child: Text(
                  'View Item →',
                  style: inter(12, w: FontWeight.w600, c: Colors.teal),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
