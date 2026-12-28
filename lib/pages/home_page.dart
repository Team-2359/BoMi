import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../theme.dart';
import 'alerts_centre_page.dart';
import 'bomi_insight_page.dart';
import 'bomi_scan_page.dart';
import 'inventory_page.dart';
import 'login_page.dart';
import 'notifications_page.dart';

class HomePage extends StatefulWidget {
  final VoidCallback? onNavigateToInventory;
  final VoidCallback? onNavigateToAlerts;
  final VoidCallback? onNavigateToInsight;
  final VoidCallback? onNavigateToScan;

  const HomePage({
    super.key,
    this.onNavigateToInventory,
    this.onNavigateToAlerts,
    this.onNavigateToInsight,
    this.onNavigateToScan,
  });

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  static const int _expiringWindowDays = 90;

  bool _isLoading = true;
  bool _hasLoaded = false;
  bool _isLoggingOut = false;

  int _totalItems = 0;
  int _lowStockCount = 0;
  int _expiringSoonCount = 0;
  int _expiredCount = 0;
  String _priorityText = 'All inventory levels look healthy right now.';
  String? _syncError;
  String _userName = 'User';
  String _userRole = 'Staff';
  String _branchName = 'Borneo Medispa - Miri Branch';

  bool get _isManager => _userRole.toLowerCase().contains('manager');

  BoxDecoration get _card => BoxDecoration(
    color: kWhite,
    borderRadius: BorderRadius.circular(14),
    boxShadow: [
      BoxShadow(
        color: Colors.black.withValues(alpha: 0.05),
        blurRadius: 8,
        offset: const Offset(0, 2),
      ),
    ],
  );

  @override
  void initState() {
    super.initState();
    _loadOverview();
  }

  Future<void> _loadOverview() async {
    final supabase = Supabase.instance.client;
    if (mounted) {
      setState(() {
        _isLoading = !_hasLoaded;
        _syncError = null;
      });
    }

    try {
      int branchId = 1;
      String name = _userName;
      String role = _userRole;
      String? lastError;

      final authUser = supabase.auth.currentUser;
      if (authUser != null) {
        final metaName = authUser.userMetadata?['full_name']?.toString();
        if (metaName != null && metaName.trim().isNotEmpty) {
          name = metaName.trim();
        } else if (authUser.email != null && authUser.email!.contains('@')) {
          final prefix = authUser.email!.split('@').first.trim();
          if (prefix.isNotEmpty) {
            name = '${prefix[0].toUpperCase()}${prefix.substring(1)}';
          }
        }

        try {
          final userRow = await supabase
              .from('users')
              .select('name, branch_id, roles(role_name)')
              .eq('user_id', authUser.id)
              .maybeSingle();
          if (userRow != null) {
            final dbName = userRow['name']?.toString();
            final dbBranch = (userRow['branch_id'] as num?)?.toInt();
            final roleMap = userRow['roles'] as Map<String, dynamic>?;
            final dbRole = roleMap?['role_name']?.toString();
            if (dbName != null && dbName.trim().isNotEmpty) {
              name = dbName.trim();
            }
            if (dbRole != null && dbRole.trim().isNotEmpty) {
              role = dbRole.trim();
            }
            if (dbBranch != null && dbBranch > 0) {
              branchId = dbBranch;
            }
          }
        } on PostgrestException catch (e) {
          debugPrint('[HomePage] users lookup skipped: ${e.code}${e.message}');
        }
      }

      String branchLabel = branchId == 1
          ? 'Borneo Medispa - Miri Branch'
          : 'Branch #$branchId';
      final branchTask = () async {
        try {
          final branchRow = await supabase
              .from('branches')
              .select('branch_name')
              .eq('branch_id', branchId)
              .maybeSingle();
          final bName = branchRow?['branch_name']?.toString();
          if (bName != null && bName.trim().isNotEmpty) {
            branchLabel = bName.trim();
          }
        } catch (_) {}
      }();

      List<dynamic> invRows = const [];
      final invTask = () async {
        try {
          invRows = await supabase
              .from('inventory')
              .select(
                'inventory_id, current_stock, min_stock_level, reorder_marked, product_id, branch_id',
              )
              .eq('branch_id', branchId);

          if (invRows.isEmpty) {
            final allRows = await supabase
                .from('inventory')
                .select(
                  'inventory_id, current_stock, min_stock_level, reorder_marked, product_id, branch_id',
                );
            if (allRows.isNotEmpty) {
              invRows = allRows;
            }
          }
        } on PostgrestException catch (e) {
          debugPrint(
            '[HomePage] inventory query failed: ${e.code}${e.message}',
          );
          lastError = 'Inventory read failed (${e.code ?? e.message})';
        }
      }();

      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final cutoff = today.add(const Duration(days: _expiringWindowDays));

      List<dynamic> batchRows = const [];
      final batchTask = () async {
        try {
          batchRows = await supabase
              .from('product_batches')
              .select('batch_id, product_id, expiry_date, quantity')
              .eq('branch_id', branchId)
              .gt('quantity', 0)
              .not('expiry_date', 'is', null)
              .order('expiry_date', ascending: true);

          if (batchRows.isEmpty) {
            batchRows = await supabase
                .from('product_batches')
                .select('batch_id, product_id, expiry_date, quantity')
                .gt('quantity', 0)
                .not('expiry_date', 'is', null)
                .order('expiry_date', ascending: true);
          }
        } on PostgrestException catch (e) {
          debugPrint('[HomePage] batches query failed: ${e.code}${e.message}');
          lastError ??= 'Batches read failed (${e.code ?? e.message})';
        }
      }();

      // Run the three queries at the same time.
      await Future.wait([branchTask, invTask, batchTask]);

      final totalItems = invRows.length;
      int lowStock = 0;
      int? priorityProductId;

      for (final raw in invRows) {
        final row = Map<String, dynamic>.from(raw as Map);
        final current = (row['current_stock'] as num?)?.toDouble() ?? 0.0;
        final min = (row['min_stock_level'] as num?)?.toDouble() ?? 0.0;
        final reorderMarked = row['reorder_marked'] == true;
        if (current <= min || reorderMarked) {
          lowStock++;
          priorityProductId ??= (row['product_id'] as num?)?.toInt();
        }
      }

      int expiringSoon = 0;
      int expired = 0;
      Map<String, dynamic>? soonestExpiringBatch;

      for (final raw in batchRows) {
        final batch = Map<String, dynamic>.from(raw as Map);
        final expiryStr = batch['expiry_date']?.toString();
        if (expiryStr == null) continue;
        final parsed = DateTime.tryParse(expiryStr);
        if (parsed == null) continue;
        final expiryDay = DateTime(parsed.year, parsed.month, parsed.day);

        if (expiryDay.isBefore(today)) {
          expired++;
        } else if (!expiryDay.isAfter(cutoff)) {
          expiringSoon++;
          soonestExpiringBatch ??= batch;
        }
      }

      String priority = 'All inventory levels look healthy right now.';
      if (priorityProductId != null) {
        try {
          final pRow = await supabase
              .from('products')
              .select('product_name')
              .eq('product_id', priorityProductId)
              .maybeSingle();
          final pName = pRow?['product_name']?.toString() ?? 'a low-stock item';
          priority = 'Reorder $pName — stock is at or below minimum level.';
        } catch (_) {
          priority = 'Reorder low-stock item — stock is at or below minimum.';
        }
      } else if (soonestExpiringBatch != null) {
        final expProductId = (soonestExpiringBatch['product_id'] as num?)
            ?.toInt();
        final expDate = soonestExpiringBatch['expiry_date']?.toString() ?? '';
        String pName = 'a product batch';
        if (expProductId != null) {
          try {
            final pRow = await supabase
                .from('products')
                .select('product_name')
                .eq('product_id', expProductId)
                .maybeSingle();
            pName = pRow?['product_name']?.toString() ?? pName;
          } catch (_) {}
        }
        priority = 'Review $pName expiring on $expDate.';
      }

      if (!mounted) return;
      setState(() {
        _userName = name;
        _userRole = role;
        _branchName = branchLabel;
        _totalItems = totalItems;
        _lowStockCount = lowStock;
        _expiringSoonCount = expiringSoon;
        _expiredCount = expired;
        _priorityText = priority;
        _syncError = lastError;
        _isLoading = false;
        _hasLoaded = true;
      });
    } catch (e) {
      debugPrint('[HomePage] Overview load error: $e');
      if (!mounted) return;
      setState(() {
        _syncError = 'Sync failed. Pull down to retry.';
        _priorityText =
            'Could not sync overview from database. Pull down to retry.';
        _isLoading = false;
        _hasLoaded = true;
      });
    }
  }

  String _greeting() {
    final hour = DateTime.now().hour;
    if (hour < 12) return 'GOOD MORNING';
    if (hour < 17) return 'GOOD AFTERNOON';
    return 'GOOD EVENING';
  }

  String _formattedDate() {
    final now = DateTime.now();
    const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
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
    final wd = weekdays[now.weekday - 1];
    final mo = months[now.month - 1];
    return '$wd, ${now.day} $mo ${now.year}';
  }

  void _goToInventory(BuildContext context) {
    if (widget.onNavigateToInventory != null) {
      widget.onNavigateToInventory!();
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => const InventoryPage()),
    );
  }

  void _goToAlerts(BuildContext context) {
    if (widget.onNavigateToAlerts != null) {
      widget.onNavigateToAlerts!();
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => AlertsCenterScreen(
          onNavigateToInventory: () {
            Navigator.pop(context);
            _goToInventory(context);
          },
        ),
      ),
    );
  }

  void _goToInsight(BuildContext context) {
    if (!_isManager) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              'BoMI Insight is restricted to managers only.',
              style: inter(13, c: kWhite),
            ),
            backgroundColor: kDark,
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
        );
      return;
    }
    if (widget.onNavigateToInsight != null) {
      widget.onNavigateToInsight!();
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => const BoMIInsightPage()),
    );
  }

  void _goToScan(BuildContext context) {
    if (widget.onNavigateToScan != null) {
      widget.onNavigateToScan!();
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => const BoMIScanPage()),
    );
  }

  Future<void> _logout(BuildContext sheetContext) async {
    if (_isLoggingOut) return;
    setState(() => _isLoggingOut = true);

    try {
      await Supabase.instance.client.auth.signOut();
      if (!mounted) return;
      if (sheetContext.mounted) Navigator.pop(sheetContext);
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute<void>(builder: (_) => const LoginPage()),
        (route) => false,
      );
    } catch (e) {
      debugPrint('[HomePage] Logout error: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Could not log out right now. Please try again.',
            style: inter(13, c: kWhite),
          ),
          backgroundColor: const Color(0xFFE53935),
        ),
      );
    } finally {
      if (mounted) setState(() => _isLoggingOut = false);
    }
  }

  void _showProfileSheet(BuildContext context) {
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
                Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: Colors.grey.shade300,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.person_outline, color: kDark),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _userName,
                            style: playfair(18, w: FontWeight.w700, c: kDark),
                          ),
                          Text(
                            '$_userRole • $_branchName',
                            style: inter(12, c: Colors.black54),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  height: 44,
                  child: OutlinedButton.icon(
                    onPressed: _isLoggingOut
                        ? null
                        : () => _logout(sheetContext),
                    icon: const Icon(Icons.logout_rounded, size: 18),
                    label: Text(
                      _isLoggingOut ? 'Logging out...' : 'Log Out',
                      style: inter(
                        13,
                        w: FontWeight.w600,
                        c: const Color(0xFFD32F2F),
                      ),
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFFD32F2F),
                      side: const BorderSide(color: Color(0xFFD32F2F)),
                      shape: const StadiumBorder(),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  height: 44,
                  child: ElevatedButton(
                    onPressed: () => Navigator.pop(sheetContext),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: kDark,
                      foregroundColor: kWhite,
                      shape: const StadiumBorder(),
                    ),
                    child: Text(
                      'Close',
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
  }

  Widget _stat(String num, String label, String sub, Color color) => Expanded(
    child: Container(
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: _card,
      child: Column(
        children: [
          Text(
            num,
            style: playfair(30, w: FontWeight.w700, c: color),
          ),
          Text(label, style: inter(11, c: Colors.black54)),
          Text(sub, style: inter(9, c: Colors.black38)),
        ],
      ),
    ),
  );

  Widget _quick(
    IconData icon,
    Color color,
    String title,
    String sub, {
    required VoidCallback onTap,
  }) => Expanded(
    child: GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: _card,
        child: Row(
          children: [
            Icon(icon, color: color, size: 30),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: inter(13, w: FontWeight.w600)),
                  Text(sub, style: inter(10, c: Colors.black54)),
                ],
              ),
            ),
            const Icon(Icons.arrow_forward, size: 16, color: Colors.black26),
          ],
        ),
      ),
    ),
  );

  Widget _aiTool(
    IconData icon,
    String title,
    String desc,
    String link, {
    required VoidCallback onTap,
    bool locked = false,
  }) => GestureDetector(
    onTap: onTap,
    child: Opacity(
      opacity: locked ? 0.65 : 1.0,
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(14),
        decoration: _card,
        child: Row(
          children: [
            Icon(
              locked ? Icons.lock_outline_rounded : icon,
              color: locked ? Colors.grey.shade600 : const Color(0xFF7C6FE0),
              size: 40,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(title, style: inter(13, w: FontWeight.w600)),
                      if (locked) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.grey.shade200,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            'Manager only',
                            style: inter(
                              9,
                              w: FontWeight.w600,
                              c: Colors.grey.shade700,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(desc, style: inter(10, c: Colors.black54)),
                  const SizedBox(height: 2),
                  Text(
                    locked ? 'Locked for staff' : '$link  →',
                    style: inter(
                      10,
                      w: FontWeight.w600,
                      c: locked
                          ? Colors.grey.shade600
                          : const Color(0xFF7C6FE0),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _section(String t) => Padding(
    padding: const EdgeInsets.only(top: 18, bottom: 10),
    child: Text(t, style: inter(14, w: FontWeight.w700)),
  );

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 30),
      child: _hasLoaded
          ? KeyedSubtree(
              key: const ValueKey('content'),
              child: _buildContent(context),
            )
          : Scaffold(
              key: const ValueKey('loading'),
              backgroundColor: kBg,
              body: const Center(
                child: CircularProgressIndicator(color: kDark),
              ),
            ),
    );
  }

  Widget _buildContent(BuildContext context) {
    final totalAlerts = _lowStockCount + _expiringSoonCount;
    final badgeAlerts = totalAlerts + _expiredCount;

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
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 14),
              child: SizedBox(
                height: 34,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Text(
                      'BoMI',
                      style: playfair(24, w: FontWeight.w700, c: kDark),
                    ),
                    const SizedBox(width: 12),
                    Flexible(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Flexible(
                            child: Text(
                              '${_greeting()}, ${_userName.toUpperCase()}',
                              overflow: TextOverflow.ellipsis,
                              style: inter(10, w: FontWeight.w500, c: kDark),
                            ),
                          ),
                          const SizedBox(width: 10),
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute<void>(
                                builder: (_) => const NotificationsPage(),
                              ),
                            ),
                            child: Stack(
                              clipBehavior: Clip.none,
                              children: [
                                const Icon(
                                  Icons.notifications_none,
                                  size: 26,
                                  color: kDark,
                                ),
                                if (badgeAlerts > 0)
                                  Positioned(
                                    right: -2,
                                    top: -2,
                                    child: Container(
                                      padding: const EdgeInsets.all(4),
                                      decoration: const BoxDecoration(
                                        color: Colors.red,
                                        shape: BoxShape.circle,
                                      ),
                                      child: Text(
                                        badgeAlerts > 99
                                            ? '99+'
                                            : '$badgeAlerts',
                                        style: inter(
                                          8,
                                          w: FontWeight.w700,
                                          c: kWhite,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          GestureDetector(
                            onTap: () => _showProfileSheet(context),
                            child: Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                color: Colors.grey.shade300,
                                shape: BoxShape.circle,
                              ),
                              alignment: Alignment.center,
                              child: const Icon(
                                Icons.person_outline,
                                color: kDark,
                                size: 20,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // Scrollable Content
            Expanded(
              child: RefreshIndicator(
                onRefresh: _loadOverview,
                color: kDark,
                child: SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 110),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Overview', style: playfair(24, w: FontWeight.w700)),
                      Text(
                        '$_branchName • ${_formattedDate()}',
                        style: inter(11, c: Colors.black54),
                      ),
                      if (_syncError != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          _syncError!,
                          style: inter(11, w: FontWeight.w600, c: Colors.red),
                        ),
                      ],
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          _stat(
                            _isLoading ? '-' : '$_totalItems',
                            'Total Items',
                            'Tracked',
                            kDark,
                          ),
                          const SizedBox(width: 10),
                          _stat(
                            _isLoading ? '-' : '$_lowStockCount',
                            'Low stock',
                            'Needs action',
                            Colors.red,
                          ),
                          const SizedBox(width: 10),
                          _stat(
                            _isLoading ? '-' : '$_expiringSoonCount',
                            'Expiring soon',
                            'Next $_expiringWindowDays days',
                            Colors.orange,
                          ),
                        ],
                      ),
                      _section('Quick actions'),
                      Row(
                        children: [
                          _quick(
                            Icons.assignment_outlined,
                            kDark,
                            'Inventory',
                            _isLoading ? 'Loading...' : '$_totalItems items',
                            onTap: () => _goToInventory(context),
                          ),
                          const SizedBox(width: 10),
                          _quick(
                            Icons.error_outline,
                            Colors.red,
                            'Alerts',
                            _isLoading
                                ? 'Loading...'
                                : '$totalAlerts need review',
                            onTap: () => _goToAlerts(context),
                          ),
                        ],
                      ),
                      Padding(
                        padding: const EdgeInsets.only(top: 18, bottom: 10),
                        child: Row(
                          children: [
                            Text(
                              'AI Tools',
                              style: inter(14, w: FontWeight.w700),
                            ),
                            const Spacer(),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFFEDEAFB),
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(
                                  color: const Color(0xFF7C6FE0),
                                ),
                              ),
                              child: Row(
                                children: [
                                  const Icon(
                                    Icons.auto_awesome,
                                    size: 12,
                                    color: Color(0xFF7C6FE0),
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    'AI POWERED',
                                    style: inter(9, c: const Color(0xFF7C6FE0)),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      _aiTool(
                        Icons.center_focus_strong,
                        'BoMI Scan',
                        'Turn supplier invoices into draft stock entries.',
                        'Open scan',
                        onTap: () => _goToScan(context),
                      ),
                      _aiTool(
                        Icons.bar_chart,
                        'BoMI Insight',
                        'Explain usage trends, suggest replenishment and reports',
                        'View insight',
                        locked: !_isLoading && !_isManager,
                        onTap: () => _goToInsight(context),
                      ),
                      _section("Today's Priority"),
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: _card,
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                _isLoading
                                    ? 'Checking inventory...'
                                    : _priorityText,
                                style: inter(11, c: Colors.black54),
                              ),
                            ),
                            GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => _goToAlerts(context),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 4,
                                ),
                                child: Text(
                                  'Review',
                                  style: inter(
                                    11,
                                    w: FontWeight.w600,
                                    c: Colors.teal,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
