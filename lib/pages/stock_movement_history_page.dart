import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../theme.dart';

class StockMovementHistoryPage extends StatefulWidget {
  const StockMovementHistoryPage({super.key});

  @override
  State<StockMovementHistoryPage> createState() =>
      _StockMovementHistoryPageState();
}

class _StockMovementHistoryPageState extends State<StockMovementHistoryPage> {
  String _selectedTab = 'All';
  String _selectedDateRange = 'Last 30 days';
  int _currentPage = 1;
  static const int _pageSize = 10;

  // Role & access control
  bool _isCheckingAccess = true;
  bool _isAccessLocked = false;
  String _currentRole = 'Staff';

  List<_MovementRecord> _records = [];
  bool _isLoading = true;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _checkRoleAndLoad();
  }

  Future<void> _checkRoleAndLoad() async {
    if (mounted) {
      setState(() {
        _isCheckingAccess = true;
        _isAccessLocked = false;
      });
    }

    final supabase = Supabase.instance.client;
    final authUser = supabase.auth.currentUser;

    if (authUser == null) {
      if (!mounted) return;
      setState(() {
        _currentRole = 'Guest';
        _isAccessLocked = true;
        _isCheckingAccess = false;
        _isLoading = false;
      });
      return;
    }

    String roleName = '';
    try {
      final userRow = await supabase
          .from('users')
          .select('roles(role_name)')
          .eq('user_id', authUser.id)
          .maybeSingle();

      if (userRow != null) {
        final roleMap = userRow['roles'] as Map<String, dynamic>?;
        roleName = (roleMap?['role_name'] ?? '').toString().trim();
      }
    } on PostgrestException catch (e) {
      debugPrint('[MovementHistory] role check failed: ${e.code} ${e.message}');
    } catch (e) {
      debugPrint('[MovementHistory] role check error: $e');
    }

    final isManager = roleName.toLowerCase().contains('manager');

    if (!mounted) return;
    if (!isManager) {
      setState(() {
        _currentRole = roleName.isEmpty ? 'Staff' : roleName;
        _isAccessLocked = true;
        _isCheckingAccess = false;
        _isLoading = false;
      });
      return;
    }

    setState(() {
      _currentRole = roleName;
      _isAccessLocked = false;
      _isCheckingAccess = false;
    });

    await _fetchMovements();
  }

  Future<void> _fetchMovements() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final response = await Supabase.instance.client
          .from('stock_movements')
          .select('''
            movement_id,
            movement_type,
            movement_reason,
            quantity,
            remarks,
            movement_date,
            scan_id,
            products (
              product_name,
              product_code,
              unit_of_measure,
              inventory (
                current_stock
              )
            ),
            users (
              name
            )
          ''')
          .eq('branch_id', 1)
          .order('movement_date', ascending: false);

      final rows = (response as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();

      if (!mounted) return;
      setState(() {
        _records = rows.map(_MovementRecord.fromSupabase).toList();
        _currentPage = 1;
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

  List<_MovementRecord> get _filteredRecords {
    final now = DateTime.now();
    return _records.where((r) {
      if (_selectedTab == 'In' && r.movementType != 'IN') return false;
      if (_selectedTab == 'Out' && r.movementType != 'OUT') return false;

      if (r.rawDate != null) {
        final diffDays = now.difference(r.rawDate!).inDays;
        if (_selectedDateRange == 'Today' && diffDays > 0) return false;
        if (_selectedDateRange == 'Last 7 days' && diffDays > 7) return false;
        if (_selectedDateRange == 'Last 30 days' && diffDays > 30) return false;
      }
      return true;
    }).toList();
  }

  void _openFilterSheet() {
    const options = ['Today', 'Last 7 days', 'Last 30 days', 'All time'];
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
                  'Filter by Date Range',
                  style: playfair(18, w: FontWeight.w700, c: kDark),
                ),
                const SizedBox(height: 12),
                ...options.map((option) {
                  final selected = _selectedDateRange == option;
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      option,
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
                      setState(() {
                        _selectedDateRange = option;
                        _currentPage = 1;
                      });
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

  Widget _buildLockedView() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: kWhite,
            borderRadius: BorderRadius.circular(20),
            boxShadow: const [
              BoxShadow(
                color: Color(0x08000000),
                blurRadius: 12,
                offset: Offset(0, 4),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 68,
                height: 68,
                decoration: BoxDecoration(
                  color: const Color(0xFFF3EFFE),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: const Color(0xFF8B5CF6),
                    width: 1.5,
                  ),
                ),
                child: const Icon(
                  Icons.lock_outline_rounded,
                  size: 32,
                  color: Color(0xFF8B5CF6),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Manager Access Only',
                style: playfair(22, w: FontWeight.w700, c: kDark),
              ),
              const SizedBox(height: 8),
              Text(
                'Movement History is restricted to managers. '
                'Your current role is $_currentRole.',
                textAlign: TextAlign.center,
                style: inter(
                  13,
                  w: FontWeight.w400,
                  c: const Color(0xFF6B7280),
                ),
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                height: 46,
                child: ElevatedButton(
                  onPressed: () => Navigator.maybePop(context),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: kDark,
                    foregroundColor: kWhite,
                    shape: const StadiumBorder(),
                  ),
                  child: Text(
                    'Go Back',
                    style: inter(13, w: FontWeight.w600, c: kWhite),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filteredRecords;
    final totalCount = filtered.length;
    final totalPages = totalCount == 0 ? 1 : (totalCount / _pageSize).ceil();
    final safePage = _currentPage.clamp(1, totalPages);
    final start = (safePage - 1) * _pageSize;
    final end = (start + _pageSize).clamp(0, totalCount);
    final visibleRecords = totalCount == 0
        ? <_MovementRecord>[]
        : filtered.sublist(start, end);

    return Scaffold(
      backgroundColor: kBg,
      appBar: AppBar(
        backgroundColor: kWhite,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: kDark),
          onPressed: () => Navigator.maybePop(context),
        ),
        titleSpacing: 0,
        title: Text(
          'Movement History',
          style: playfair(20, w: FontWeight.w500, c: kDark),
        ),
        actions: [
          if (!_isCheckingAccess && !_isAccessLocked) ...[
            IconButton(
              icon: const Icon(
                Icons.filter_alt_outlined,
                color: kDark,
                size: 26,
              ),
              tooltip: 'Filter',
              onPressed: _openFilterSheet,
            ),
            const SizedBox(width: 6),
          ],
        ],
      ),
      body: SafeArea(
        child: _isCheckingAccess
            ? const Center(child: CircularProgressIndicator(color: kDark))
            : _isAccessLocked
            ? _buildLockedView()
            : Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 3-tab filter bar: All, In, Out
                    Row(
                      children: ['All', 'In', 'Out'].map((tab) {
                        final isSelected = _selectedTab == tab;
                        final isLast = tab == 'Out';
                        return Expanded(
                          child: Padding(
                            padding: EdgeInsets.only(right: isLast ? 0 : 10),
                            child: GestureDetector(
                              onTap: () {
                                setState(() {
                                  _selectedTab = tab;
                                  _currentPage = 1;
                                });
                              },
                              child: Container(
                                height: 40,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: isSelected ? kDark : kWhite,
                                  borderRadius: BorderRadius.circular(12),
                                  boxShadow: const [
                                    BoxShadow(
                                      color: Color(0x06000000),
                                      blurRadius: 6,
                                      offset: Offset(0, 2),
                                    ),
                                  ],
                                ),
                                child: Text(
                                  tab,
                                  style: inter(
                                    13,
                                    w: isSelected
                                        ? FontWeight.w600
                                        : FontWeight.w500,
                                    c: isSelected ? kWhite : kDark,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 12),

                    // Total Movements counter
                    Text(
                      'Total Movements : $totalCount',
                      style: inter(
                        13,
                        w: FontWeight.w400,
                        c: const Color(0xFF6B7280),
                      ),
                    ),
                    const SizedBox(height: 10),

                    // Movement cards list
                    Expanded(child: _buildList(visibleRecords)),
                    const SizedBox(height: 12),

                    // Bottom dark pill pagination bar
                    Container(
                      height: 48,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      decoration: const ShapeDecoration(
                        color: kDark,
                        shape: StadiumBorder(),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          IconButton(
                            icon: Icon(
                              Icons.chevron_left,
                              color: safePage > 1
                                  ? const Color(0xFFD1D5DB)
                                  : const Color(0xFF6B7280),
                              size: 26,
                            ),
                            onPressed: safePage > 1
                                ? () => setState(
                                    () => _currentPage = safePage - 1,
                                  )
                                : null,
                          ),
                          Text(
                            'Page $safePage of $totalPages',
                            style: inter(13, w: FontWeight.w600, c: kWhite),
                          ),
                          IconButton(
                            icon: Icon(
                              Icons.chevron_right,
                              color: safePage < totalPages
                                  ? const Color(0xFFD1D5DB)
                                  : const Color(0xFF6B7280),
                              size: 26,
                            ),
                            onPressed: safePage < totalPages
                                ? () => setState(
                                    () => _currentPage = safePage + 1,
                                  )
                                : null,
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

  Widget _buildList(List<_MovementRecord> visibleRecords) {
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
                'Failed to load movements',
                style: inter(14, w: FontWeight.w600, c: kDark),
              ),
              const SizedBox(height: 6),
              Text(
                _errorMessage!,
                textAlign: TextAlign.center,
                style: inter(11, c: const Color(0xFF8E8E93)),
              ),
              const SizedBox(height: 12),
              ElevatedButton(
                onPressed: _fetchMovements,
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
    if (visibleRecords.isEmpty) {
      return RefreshIndicator(
        onRefresh: _fetchMovements,
        color: kDark,
        child: ListView(
          children: [
            const SizedBox(height: 80),
            Center(
              child: Text(
                'No movements found',
                style: inter(13, c: const Color(0xFF8E8E93)),
              ),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _fetchMovements,
      color: kDark,
      child: ListView.separated(
        itemCount: visibleRecords.length,
        separatorBuilder: (_, _) => const SizedBox(height: 12),
        itemBuilder: (context, index) {
          return _MovementCard(record: visibleRecords[index]);
        },
      ),
    );
  }
}

class _MovementRecord {
  final String initials;
  final String productName;
  final String timestamp;
  final DateTime? rawDate;
  final String movementType;
  final String deltaText;
  final String reason;
  final String staff;
  final String newBalanceText;
  final String unit;

  const _MovementRecord({
    required this.initials,
    required this.productName,
    required this.timestamp,
    required this.rawDate,
    required this.movementType,
    required this.deltaText,
    required this.reason,
    required this.staff,
    required this.newBalanceText,
    required this.unit,
  });

  factory _MovementRecord.fromSupabase(Map<String, dynamic> row) {
    final product = row['products'] as Map<String, dynamic>? ?? {};
    final user = row['users'] as Map<String, dynamic>? ?? {};
    final name = (product['product_name'] ?? 'Unknown').toString();
    final code = (product['product_code'] ?? '').toString();
    final unit = (product['unit_of_measure'] ?? 'units').toString();
    final type = (row['movement_type'] ?? 'ADJUST').toString().toUpperCase();
    final qty = (row['quantity'] as num?)?.toDouble() ?? 0.0;
    final scanId = row['scan_id'];
    final reasonCode = row['movement_reason']?.toString();
    final remarks = row['remarks']?.toString();
    final rawDate = DateTime.tryParse(row['movement_date']?.toString() ?? '');

    final rawInv = product['inventory'] as List? ?? [];
    final currentStock = rawInv.isNotEmpty
        ? ((Map<String, dynamic>.from(rawInv.first as Map))['current_stock']
                      as num?)
                  ?.toDouble() ??
              0.0
        : 0.0;

    String formatNum(double v) =>
        v % 1 == 0 ? v.toInt().toString() : v.toStringAsFixed(1);

    final deltaPrefix = type == 'IN' ? '+' : (type == 'OUT' ? '-' : '');
    final reasonBase = _mapReason(reasonCode) ?? remarks ?? 'Adjustment';
    final reasonText = scanId != null
        ? '$reasonBase (Scan #$scanId)'
        : reasonBase;

    return _MovementRecord(
      initials: _buildInitials(name),
      productName: code.isNotEmpty ? '$name ($code)' : name,
      timestamp: _formatTimestamp(rawDate),
      rawDate: rawDate?.toLocal(),
      movementType: type,
      deltaText: '$deltaPrefix${formatNum(qty)}',
      reason: reasonText,
      staff: (user['name'] ?? 'Unknown').toString(),
      newBalanceText: formatNum(currentStock),
      unit: unit,
    );
  }

  static String? _mapReason(String? code) {
    switch (code) {
      case 'R':
        return 'Received';
      case 'S':
        return 'Sold';
      case 'T':
        return 'Team Purchase';
      case 'X':
        return 'Expired / Damaged';
      case 'P':
        return 'Professional';
      case 'D':
        return 'Demo';
      case 'F':
        return 'Free';
      default:
        return null;
    }
  }

  static String _buildInitials(String name) {
    final parts = name.trim().split(RegExp(r'\s+'));
    if (parts.length >= 2) {
      return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
    }
    return name.length >= 2
        ? name.substring(0, 2).toUpperCase()
        : name.toUpperCase();
  }

  static String _formatTimestamp(DateTime? dt) {
    if (dt == null) return '-';
    final local = dt.toLocal();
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
    final h = local.hour % 12 == 0 ? 12 : local.hour % 12;
    final m = local.minute.toString().padLeft(2, '0');
    final period = local.hour >= 12 ? 'PM' : 'AM';
    return '${local.day} ${months[local.month - 1]} ${local.year}, $h:$m $period';
  }
}

class _MovementCard extends StatelessWidget {
  final _MovementRecord record;

  const _MovementCard({required this.record});

  @override
  Widget build(BuildContext context) {
    final Color accentColor;
    final String statusLabel;

    if (record.movementType == 'IN') {
      accentColor = const Color(0xFF28C76F);
      statusLabel = 'Stock-in';
    } else if (record.movementType == 'OUT') {
      accentColor = const Color(0xFFFF3B30);
      statusLabel = 'Stock-Out';
    } else {
      accentColor = const Color(0xFFD99B00);
      statusLabel = 'Adjust';
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: kWhite,
        borderRadius: BorderRadius.circular(16),
        boxShadow: const [
          BoxShadow(
            color: Color(0x06000000),
            blurRadius: 8,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                record.timestamp,
                style: inter(
                  11,
                  w: FontWeight.w400,
                  c: const Color(0xFF9CA3AF),
                ),
              ),
              Text(
                statusLabel,
                style: inter(11, w: FontWeight.w600, c: accentColor),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: const Color(0xFFEDEDED),
                  borderRadius: BorderRadius.circular(12),
                ),
                alignment: Alignment.center,
                child: Text(
                  record.initials,
                  style: inter(16, w: FontWeight.w700, c: kDark),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      record.productName,
                      style: inter(13, w: FontWeight.w700, c: kDark),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Reason : ${record.reason}',
                      style: inter(
                        11,
                        w: FontWeight.w400,
                        c: const Color(0xFF6B7280),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Staff : ${record.staff}',
                      style: inter(
                        11,
                        w: FontWeight.w400,
                        c: const Color(0xFF6B7280),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: accentColor,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: Text(
                  record.deltaText,
                  style: inter(11, w: FontWeight.w700, c: kWhite),
                ),
              ),
            ],
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 10),
            child: Divider(height: 1, thickness: 1, color: Color(0xFFF0F0F0)),
          ),
          Text(
            'New Balance : ${record.newBalanceText} ${record.unit}',
            style: inter(11, w: FontWeight.w400, c: const Color(0xFF6B7280)),
          ),
        ],
      ),
    );
  }
}
