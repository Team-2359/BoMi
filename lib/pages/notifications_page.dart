import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../theme.dart';

enum _NotificationCategory { lowStock, expiring, expired, info }

class _NotificationItem {
  final String id;
  final String title;
  final String subtitle;
  final String timeAgo;
  final _NotificationCategory category;
  bool isRead;

  _NotificationItem({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.timeAgo,
    required this.category,
    this.isRead = false,
  });
}

class NotificationsPage extends StatefulWidget {
  const NotificationsPage({super.key});

  @override
  State<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<NotificationsPage> {
  String _selectedTab = 'All';

  static const List<String> _tabs = ['All', 'Low stock', 'Expiring', 'Expired'];

  List<_NotificationItem> _notifications = [];
  final Set<String> _readIds = {};
  final Set<String> _dismissedIds = {};
  bool _isLoading = true;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _fetchNotifications();
  }

  Future<void> _fetchNotifications() async {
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
            updated_at,
            products!inner (
              product_id,
              product_name,
              unit_of_measure,
              product_batches (
                batch_id,
                batch_number,
                quantity,
                expiry_date,
                created_at
              )
            )
          ''')
          .eq('branch_id', 1)
          .order('inventory_id', ascending: true);

      final rows = (response as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();

      final generated = <_NotificationItem>[];
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);

      for (final row in rows) {
        final product = row['products'] as Map<String, dynamic>? ?? {};
        final name = (product['product_name'] ?? 'Unnamed item').toString();
        final unit = (product['unit_of_measure'] ?? 'units').toString();
        final inventoryId = row['inventory_id'].toString();

        final currentStock = (row['current_stock'] as num?)?.toDouble() ?? 0.0;
        final minStock = (row['min_stock_level'] as num?)?.toDouble() ?? 0.0;
        final reorderMarked = row['reorder_marked'] == true;
        final updatedAt = DateTime.tryParse(
          row['updated_at']?.toString() ?? '',
        );

        // 1. Low stock notification
        if (currentStock <= minStock || reorderMarked) {
          final id = 'low_$inventoryId';
          if (!_dismissedIds.contains(id)) {
            generated.add(
              _NotificationItem(
                id: id,
                title: name,
                subtitle:
                    '${_formatNum(currentStock)} $unit remaining • Min ${_formatNum(minStock)}',
                timeAgo: _formatTimeAgo(updatedAt),
                category: _NotificationCategory.lowStock,
                isRead: _readIds.contains(id),
              ),
            );
          }
        }

        // 2. Expired / Expiring soon notifications from product_batches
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
          final batchCreated = DateTime.tryParse(
            batch['created_at']?.toString() ?? '',
          );

          if (daysLeft < 0) {
            final id = 'expired_$batchId';
            if (!_dismissedIds.contains(id)) {
              generated.add(
                _NotificationItem(
                  id: id,
                  title: name,
                  subtitle:
                      '${_formatNum(qty)} $unit • expired ${_formatDate(expiryDay)}',
                  timeAgo: _formatTimeAgo(batchCreated),
                  category: _NotificationCategory.expired,
                  isRead: _readIds.contains(id),
                ),
              );
            }
          } else if (daysLeft <= 90) {
            final id = 'exp_$batchId';
            if (!_dismissedIds.contains(id)) {
              generated.add(
                _NotificationItem(
                  id: id,
                  title: name,
                  subtitle:
                      '${_formatNum(qty)} $unit • expires ${_formatDate(expiryDay)}',
                  timeAgo: _formatTimeAgo(batchCreated),
                  category: _NotificationCategory.expiring,
                  isRead: _readIds.contains(id),
                ),
              );
            }
          }
        }
      }

      if (!mounted) return;
      setState(() {
        _notifications = generated;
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

  String _formatTimeAgo(DateTime? dateTime) {
    if (dateTime == null) return 'Recently';
    final diff = DateTime.now().difference(dateTime.toLocal());
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes} min ago';
    if (diff.inHours < 24) return '${diff.inHours} hr ago';
    if (diff.inDays == 1) return 'Yesterday';
    return '${diff.inDays} days ago';
  }

  int get _unreadCount => _notifications.where((n) => !n.isRead).length;

  int get _lowStockCount => _notifications
      .where((n) => n.category == _NotificationCategory.lowStock && !n.isRead)
      .length;

  int get _expiringCount => _notifications
      .where((n) => n.category == _NotificationCategory.expiring && !n.isRead)
      .length;

  int get _expiredCount => _notifications
      .where((n) => n.category == _NotificationCategory.expired && !n.isRead)
      .length;

  int _badgeCountForTab(String tab) {
    switch (tab) {
      case 'Low stock':
        return _lowStockCount;
      case 'Expiring':
        return _expiringCount;
      case 'Expired':
        return _expiredCount;
      default:
        return _unreadCount;
    }
  }

  List<_NotificationItem> get _filteredNotifications {
    switch (_selectedTab) {
      case 'Low stock':
        return _notifications
            .where((n) => n.category == _NotificationCategory.lowStock)
            .toList();
      case 'Expiring':
        return _notifications
            .where((n) => n.category == _NotificationCategory.expiring)
            .toList();
      case 'Expired':
        return _notifications
            .where((n) => n.category == _NotificationCategory.expired)
            .toList();
      default:
        return _notifications;
    }
  }

  void _markAsRead(_NotificationItem item) {
    if (!item.isRead) {
      setState(() {
        item.isRead = true;
        _readIds.add(item.id);
      });
    }
  }

  void _deleteNotification(_NotificationItem item) {
    setState(() {
      _dismissedIds.add(item.id);
      _notifications.removeWhere((n) => n.id == item.id);
    });
  }

  @override
  Widget build(BuildContext context) {
    final visibleItems = _filteredNotifications;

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
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
              child: SizedBox(
                height: 36,
                child: Row(
                  children: [
                    GestureDetector(
                      onTap: () => Navigator.maybePop(context),
                      child: const Padding(
                        padding: EdgeInsets.only(right: 12),
                        child: Icon(Icons.arrow_back, color: kDark, size: 22),
                      ),
                    ),
                    Text(
                      'Home',
                      style: playfair(24, w: FontWeight.w600, c: kDark),
                    ),
                  ],
                ),
              ),
            ),

            // Section Header & Filter Tabs
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '$_unreadCount Unread',
                              style: inter(12, c: Colors.black54),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Notifications',
                              style: inter(22, w: FontWeight.w700, c: kDark),
                            ),
                          ],
                        ),
                      ),
                      const Padding(
                        padding: EdgeInsets.only(bottom: 4),
                        child: Icon(
                          Icons.notifications_none_rounded,
                          size: 26,
                          color: kDark,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),

                  // Four Filter Tabs
                  Row(
                    children: List.generate(_tabs.length, (index) {
                      final tab = _tabs[index];
                      final isSelected = _selectedTab == tab;
                      final badgeCount = _badgeCountForTab(tab);

                      return Expanded(
                        child: Padding(
                          padding: EdgeInsets.only(
                            right: index < _tabs.length - 1 ? 8 : 0,
                          ),
                          child: GestureDetector(
                            onTap: () => setState(() => _selectedTab = tab),
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 11),
                              decoration: BoxDecoration(
                                color: isSelected ? kDark : kWhite,
                                borderRadius: BorderRadius.circular(14),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.04),
                                    blurRadius: 6,
                                    offset: const Offset(0, 2),
                                  ),
                                ],
                              ),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Flexible(
                                    child: Text(
                                      tab,
                                      overflow: TextOverflow.ellipsis,
                                      style: inter(
                                        11.5,
                                        w: isSelected
                                            ? FontWeight.w700
                                            : FontWeight.w500,
                                        c: isSelected ? kWhite : kDark,
                                      ),
                                    ),
                                  ),
                                  if (badgeCount > 0) ...[
                                    const SizedBox(width: 3),
                                    Transform.translate(
                                      offset: const Offset(0, -5),
                                      child: Container(
                                        width: 16,
                                        height: 16,
                                        alignment: Alignment.center,
                                        decoration: const BoxDecoration(
                                          color: Color(0xFFE53935),
                                          shape: BoxShape.circle,
                                        ),
                                        child: Text(
                                          '$badgeCount',
                                          style: inter(
                                            9,
                                            w: FontWeight.w700,
                                            c: kWhite,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    }),
                  ),
                ],
              ),
            ),

            // Notification Cards List
            Expanded(child: _buildBody(visibleItems)),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(List<_NotificationItem> visibleItems) {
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
                'Failed to load notifications',
                style: inter(14, w: FontWeight.w600, c: kDark),
              ),
              const SizedBox(height: 6),
              Text(
                _errorMessage!,
                textAlign: TextAlign.center,
                style: inter(11, c: Colors.black54),
              ),
              const SizedBox(height: 12),
              ElevatedButton(
                onPressed: _fetchNotifications,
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
        onRefresh: _fetchNotifications,
        color: kDark,
        child: ListView(
          children: [
            const SizedBox(height: 80),
            Center(
              child: Text(
                'No notifications',
                style: inter(13, c: Colors.black45),
              ),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _fetchNotifications,
      color: kDark,
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        itemCount: visibleItems.length,
        separatorBuilder: (_, _) => const SizedBox(height: 12),
        itemBuilder: (context, index) {
          final item = visibleItems[index];
          return _NotificationCard(
            item: item,
            onTap: () => _markAsRead(item),
            onDelete: () => _deleteNotification(item),
          );
        },
      ),
    );
  }
}

class _NotificationCard extends StatelessWidget {
  final _NotificationItem item;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  const _NotificationCard({
    required this.item,
    required this.onTap,
    required this.onDelete,
  });

  Color get _panelBgColor {
    switch (item.category) {
      case _NotificationCategory.lowStock:
        return item.isRead ? const Color(0xFFFCF3F2) : const Color(0xFFFDE8E6);
      case _NotificationCategory.expiring:
        return item.isRead ? const Color(0xFFFEF7EC) : const Color(0xFFFEE8C8);
      case _NotificationCategory.expired:
        return item.isRead ? const Color(0xFFFAF2F3) : const Color(0xFFF5E6E8);
      case _NotificationCategory.info:
        return item.isRead ? const Color(0xFFFAF3F3) : const Color(0xFFF5EBEB);
    }
  }

  Color get _iconColor {
    switch (item.category) {
      case _NotificationCategory.lowStock:
        return item.isRead ? const Color(0xFFF0A8A6) : const Color(0xFFE53935);
      case _NotificationCategory.expiring:
        return item.isRead ? const Color(0xFFF7C48B) : const Color(0xFFF58220);
      case _NotificationCategory.expired:
        return item.isRead ? const Color(0xFFCFA1A8) : const Color(0xFF9E1C2E);
      case _NotificationCategory.info:
        return item.isRead ? const Color(0xFFA5D6A7) : const Color(0xFF66BB6A);
    }
  }

  IconData get _iconData {
    switch (item.category) {
      case _NotificationCategory.lowStock:
        return Icons.warning_amber_rounded;
      case _NotificationCategory.expiring:
        return Icons.access_time_rounded;
      case _NotificationCategory.expired:
        return Icons.event_busy_rounded;
      case _NotificationCategory.info:
        return Icons.info_outline_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final titleColor = item.isRead ? Colors.black45 : kDark;
    final subtitleColor = item.isRead ? Colors.black38 : Colors.black54;
    final timeColor = item.isRead ? Colors.black26 : Colors.black45;

    return GestureDetector(
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          color: item.isRead ? kWhite.withValues(alpha: 0.72) : kWhite,
          borderRadius: BorderRadius.circular(14),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.04),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Tinted Left Icon Panel
                Container(
                  width: 80,
                  color: _panelBgColor,
                  alignment: Alignment.center,
                  child: Icon(_iconData, size: 36, color: _iconColor),
                ),

                // Content & Unread Dot / Delete X Button
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                item.title,
                                style: inter(
                                  14,
                                  w: FontWeight.w700,
                                  c: titleColor,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                item.subtitle,
                                style: inter(11.5, c: subtitleColor),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                item.timeAgo,
                                style: inter(10.5, c: timeColor),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        if (!item.isRead)
                          Container(
                            width: 10,
                            height: 10,
                            decoration: const BoxDecoration(
                              color: Color(0xFF0E6B5C),
                              shape: BoxShape.circle,
                            ),
                          )
                        else
                          IconButton(
                            tooltip: 'Delete notification',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 28,
                              minHeight: 28,
                            ),
                            icon: const Icon(
                              Icons.close_rounded,
                              size: 20,
                              color: Colors.black38,
                            ),
                            onPressed: onDelete,
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
