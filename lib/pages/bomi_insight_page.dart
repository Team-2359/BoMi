import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../theme.dart';
import 'generated_report_page.dart';

class BoMIInsightPage extends StatefulWidget {
  const BoMIInsightPage({super.key});

  @override
  State<BoMIInsightPage> createState() => _BoMIInsightPageState();
}

class _BoMIInsightPageState extends State<BoMIInsightPage> {
  bool _isWeekly = true;
  String _selectedMonth = 'Oct 2026';
  int _selectedBarIndex = 4;

  static const List<String> _dayLabels = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
  static const List<double> _weeklyValues = [
    0.58,
    0.42,
    0.50,
    0.64,
    0.72,
    0.88,
    0.08,
  ];
  static const List<double> _monthlyValues = [
    0.66,
    0.54,
    0.70,
    0.60,
    0.84,
    0.76,
    0.18,
  ];

  // Role & access control
  bool _isCheckingAccess = true;
  bool _isAccessLocked = false;
  String _currentRole = 'Staff';
  int _branchId = 1;

  // Live metrics from Supabase
  int _unitsUsed = 0;
  int _nearExpiryCount = 0;
  int _belowMinCount = 0;

  // Gemini AI output
  String _aiSummary = 'Generating AI insight...';
  String _aiRecommendation = 'Analyzing your current stock levels...';
  bool _isAiLoading = true;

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
        _isAiLoading = false;
      });
      return;
    }

    String roleName = '';
    int branchId = 1;

    try {
      final userRow = await supabase
          .from('users')
          .select('branch_id, roles(role_name)')
          .eq('user_id', authUser.id)
          .maybeSingle();

      if (userRow != null) {
        final roleMap = userRow['roles'] as Map<String, dynamic>?;
        roleName = (roleMap?['role_name'] ?? '').toString().trim();
        final dbBranch = (userRow['branch_id'] as num?)?.toInt();
        if (dbBranch != null && dbBranch > 0) {
          branchId = dbBranch;
        }
      }
    } on PostgrestException catch (e) {
      debugPrint('[BoMIInsight] role check failed: ${e.code} ${e.message}');
    } catch (e) {
      debugPrint('[BoMIInsight] role check error: $e');
    }

    final isManager = roleName.toLowerCase().contains('manager');

    if (!mounted) return;
    if (!isManager) {
      setState(() {
        _currentRole = roleName.isEmpty ? 'Staff' : roleName;
        _isAccessLocked = true;
        _isCheckingAccess = false;
        _isAiLoading = false;
      });
      return;
    }

    setState(() {
      _currentRole = roleName;
      _branchId = branchId;
      _isAccessLocked = false;
      _isCheckingAccess = false;
    });

    await _loadInsightData();
  }

  Future<void> _loadInsightData() async {
    setState(() => _isAiLoading = true);

    try {
      final supabase = Supabase.instance.client;

      // 1. Fetch inventory & batches for user's branch
      final invResponse = await supabase
          .from('inventory')
          .select('''
            current_stock,
            min_stock_level,
            products!inner (
              product_name,
              product_batches (
                quantity,
                expiry_date
              )
            )
          ''')
          .eq('branch_id', _branchId);

      final invRows = (invResponse as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();

      int belowMin = 0;
      int nearExpiry = 0;
      final lowItems = <String>[];
      final expiringItems = <String>[];

      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);

      for (final row in invRows) {
        final currentStock = (row['current_stock'] as num?)?.toDouble() ?? 0.0;
        final minStock = (row['min_stock_level'] as num?)?.toDouble() ?? 0.0;
        final product = row['products'] as Map<String, dynamic>? ?? {};
        final name = (product['product_name'] ?? 'Item').toString();

        if (currentStock <= minStock) {
          belowMin++;
          lowItems.add(name);
        }

        final rawBatches = product['product_batches'] as List? ?? [];
        for (final b in rawBatches) {
          final batch = Map<String, dynamic>.from(b as Map);
          final qty = (batch['quantity'] as num?)?.toDouble() ?? 0.0;
          final expStr = batch['expiry_date'] as String?;
          if (qty <= 0 || expStr == null) continue;
          final expDate = DateTime.tryParse(expStr);
          if (expDate == null) continue;
          final daysLeft = DateTime(
            expDate.year,
            expDate.month,
            expDate.day,
          ).difference(today).inDays;
          if (daysLeft <= 90) {
            nearExpiry++;
            expiringItems.add(
              daysLeft < 0 ? '$name (expired)' : '$name (in $daysLeft days)',
            );
          }
        }
      }

      // 2. Fetch OUT movements for "Units used"
      final movResponse = await supabase
          .from('stock_movements')
          .select('quantity, movement_type')
          .eq('branch_id', _branchId)
          .eq('movement_type', 'OUT');

      final movRows = (movResponse as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();

      double usedTotal = 0;
      for (final m in movRows) {
        usedTotal += (m['quantity'] as num?)?.toDouble() ?? 0.0;
      }

      if (mounted) {
        setState(() {
          _unitsUsed = usedTotal.round();
          _nearExpiryCount = nearExpiry;
          _belowMinCount = belowMin;
        });
      }

      // 3. Call Supabase Edge Function (Gemini AI) with debug logs
      final statsPayload = {
        'units_used': usedTotal.round(),
        'near_expiry_or_expired_count': nearExpiry,
        'below_min_count': belowMin,
        'low_stock_items': lowItems,
        'expiring_or_expired_items': expiringItems,
      };

      final session = supabase.auth.currentSession;
      debugPrint('=== [BoMI Insight DEBUG] ===');
      debugPrint('Has session: ${session != null}');
      debugPrint('User ID: ${session?.user.id}');
      debugPrint('Role: $_currentRole | Branch: $_branchId');
      debugPrint('Payload: $statsPayload');

      final aiRes = await supabase.functions.invoke(
        'clever-responder',
        body: {'branch_id': _branchId, 'stats': statsPayload},
      );

      debugPrint('Function status: ${aiRes.status}');
      debugPrint('Function raw data: ${aiRes.data}');

      final data = aiRes.data is Map
          ? Map<String, dynamic>.from(aiRes.data as Map)
          : <String, dynamic>{};

      if (!mounted) return;
      setState(() {
        _aiSummary = (data['summary'] ?? 'No AI summary returned.').toString();
        _aiRecommendation =
            (data['recommendation'] ?? 'No recommendation returned.')
                .toString();
        _isAiLoading = false;
      });
    } on FunctionException catch (e, stack) {
      debugPrint('=== [BoMI Insight FunctionException] ===');
      debugPrint('Status: ${e.status}');
      debugPrint('Reason: ${e.reasonPhrase}');
      debugPrint('Details: ${e.details}');
      debugPrint('Stack: $stack');
      if (!mounted) return;
      setState(() {
        _aiSummary = 'FunctionException (status ${e.status})';
        _aiRecommendation = 'Details: ${e.details}';
        _isAiLoading = false;
      });
    } catch (e, stack) {
      debugPrint('=== [BoMI Insight General Error] ===');
      debugPrint('Type: ${e.runtimeType}');
      debugPrint('Error: $e');
      debugPrint('Stack: $stack');
      if (!mounted) return;
      setState(() {
        _aiSummary = 'Error (${e.runtimeType})';
        _aiRecommendation = e.toString();
        _isAiLoading = false;
      });
    }
  }

  void _openGeneratedReport() {
    Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => const GeneratedReportPage()),
    );
  }

  void _pickMonth() {
    const months = ['Aug 2026', 'Sep 2026', 'Oct 2026', 'Nov 2026', 'Dec 2026'];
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
                  'Select Month',
                  style: playfair(18, w: FontWeight.w700, c: kDark),
                ),
                const SizedBox(height: 12),
                ...months.map((month) {
                  final selected = _selectedMonth == month;
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      month,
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
                      setState(() => _selectedMonth = month);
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

  Widget _buildHeader({required bool showRefresh}) {
    const purpleAccent = Color(0xFF8B5CF6);
    const purpleBg = Color(0xFFF3EFFE);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 14),
      decoration: const BoxDecoration(
        color: kWhite,
        border: Border(bottom: BorderSide(color: Color(0xFFEEEEEE), width: 1)),
      ),
      child: Row(
        children: [
          Text(
            'BoMI Insight',
            style: playfair(24, w: FontWeight.w700, c: kDark),
          ),
          const SizedBox(width: 10),
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: purpleBg,
              shape: BoxShape.circle,
              border: Border.all(color: purpleAccent, width: 1),
            ),
            alignment: Alignment.center,
            child: Text(
              'AI',
              style: inter(11, w: FontWeight.w600, c: kDark),
            ),
          ),
          const Spacer(),
          if (showRefresh)
            IconButton(
              tooltip: 'Refresh Insight',
              onPressed: _isAiLoading ? null : _loadInsightData,
              icon: const Icon(Icons.refresh_rounded, color: kDark),
            ),
        ],
      ),
    );
  }

  Widget _buildLockedView() {
    const purpleAccent = Color(0xFF8B5CF6);
    const purpleBg = Color(0xFFF3EFFE);

    return Expanded(
      child: Center(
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
                    color: purpleBg,
                    shape: BoxShape.circle,
                    border: Border.all(color: purpleAccent, width: 1.5),
                  ),
                  child: const Icon(
                    Icons.lock_outline_rounded,
                    size: 32,
                    color: purpleAccent,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'Manager Access Only',
                  style: playfair(22, w: FontWeight.w700, c: kDark),
                ),
                const SizedBox(height: 8),
                Text(
                  'BoMI Insight and AI inventory reports are restricted to managers. '
                  'Your current role is $_currentRole.',
                  textAlign: TextAlign.center,
                  style: inter(
                    13,
                    w: FontWeight.w400,
                    c: const Color(0xFF6B7280),
                  ),
                ),
                const SizedBox(height: 20),
                if (Navigator.canPop(context))
                  SizedBox(
                    width: double.infinity,
                    height: 46,
                    child: ElevatedButton(
                      onPressed: () => Navigator.pop(context),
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
                  )
                else
                  SizedBox(
                    width: double.infinity,
                    height: 46,
                    child: OutlinedButton.icon(
                      onPressed: _checkRoleAndLoad,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: kDark,
                        side: const BorderSide(color: kDark),
                        shape: const StadiumBorder(),
                      ),
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: Text(
                        'Re-check Access',
                        style: inter(13, w: FontWeight.w600, c: kDark),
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

  @override
  Widget build(BuildContext context) {
    final barValues = _isWeekly ? _weeklyValues : _monthlyValues;

    return Scaffold(
      backgroundColor: kBg,
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildHeader(showRefresh: !_isCheckingAccess && !_isAccessLocked),

            if (_isCheckingAccess)
              const Expanded(
                child: Center(child: CircularProgressIndicator(color: kDark)),
              )
            else if (_isAccessLocked)
              _buildLockedView()
            else
              Expanded(
                child: RefreshIndicator(
                  onRefresh: _loadInsightData,
                  color: kDark,
                  child: SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 110),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Invoice Insight',
                          style: inter(
                            13,
                            w: FontWeight.w400,
                            c: const Color(0xFF8E8E93),
                          ),
                        ),
                        const SizedBox(height: 10),

                        // Weekly / Monthly segmented control
                        Container(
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
                              Expanded(
                                child: GestureDetector(
                                  onTap: () => setState(() => _isWeekly = true),
                                  child: Container(
                                    height: 38,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: _isWeekly
                                          ? kDark
                                          : Colors.transparent,
                                      borderRadius: BorderRadius.circular(11),
                                    ),
                                    child: Text(
                                      'Weekly',
                                      style: inter(
                                        13,
                                        w: _isWeekly
                                            ? FontWeight.w600
                                            : FontWeight.w400,
                                        c: _isWeekly ? kWhite : kDark,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              Expanded(
                                child: GestureDetector(
                                  onTap: () =>
                                      setState(() => _isWeekly = false),
                                  child: Container(
                                    height: 38,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: !_isWeekly
                                          ? kDark
                                          : Colors.transparent,
                                      borderRadius: BorderRadius.circular(11),
                                    ),
                                    child: Text(
                                      'Monthly',
                                      style: inter(
                                        13,
                                        w: !_isWeekly
                                            ? FontWeight.w600
                                            : FontWeight.w400,
                                        c: !_isWeekly ? kWhite : kDark,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),

                        // Date range + Month selector pill
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              _isWeekly
                                  ? 'This week overview'
                                  : 'Period: $_selectedMonth',
                              style: inter(
                                12,
                                w: FontWeight.w400,
                                c: const Color(0xFF4B5563),
                              ),
                            ),
                            GestureDetector(
                              onTap: _pickMonth,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: kWhite,
                                  borderRadius: BorderRadius.circular(12),
                                  boxShadow: const [
                                    BoxShadow(
                                      color: Color(0x05000000),
                                      blurRadius: 6,
                                      offset: Offset(0, 2),
                                    ),
                                  ],
                                ),
                                child: Row(
                                  children: [
                                    const Icon(
                                      Icons.calendar_month_outlined,
                                      size: 18,
                                      color: kDark,
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      _selectedMonth,
                                      style: inter(
                                        12,
                                        w: FontWeight.w400,
                                        c: const Color(0xFF4B5563),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    const Icon(
                                      Icons.keyboard_arrow_down,
                                      size: 18,
                                      color: kDark,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),

                        // 3 KPI Metric Cards (live from Supabase)
                        Row(
                          children: [
                            Expanded(
                              child: _InsightMetricCard(
                                value: '$_unitsUsed',
                                valueColor: kDark,
                                label: 'Units used',
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _InsightMetricCard(
                                value: '$_nearExpiryCount',
                                valueColor: const Color(0xFFE69D00),
                                label: 'Near expiry',
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _InsightMetricCard(
                                value: '$_belowMinCount',
                                valueColor: const Color(0xFFFF2D20),
                                label: 'Below min',
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),

                        // Usage trend bar chart card
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                          decoration: BoxDecoration(
                            color: kWhite,
                            borderRadius: BorderRadius.circular(16),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x05000000),
                                blurRadius: 8,
                                offset: Offset(0, 2),
                              ),
                            ],
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Usage trend',
                                style: inter(
                                  13,
                                  w: FontWeight.w500,
                                  c: const Color(0xFF374151),
                                ),
                              ),
                              const SizedBox(height: 12),
                              SizedBox(
                                height: 82,
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceAround,
                                  children: List.generate(barValues.length, (
                                    index,
                                  ) {
                                    final isHighlighted =
                                        index == _selectedBarIndex;
                                    final isSunday = index == 6;
                                    Color barColor;
                                    if (isHighlighted) {
                                      barColor = const Color(0xFF568B8E);
                                    } else if (isSunday) {
                                      barColor = const Color(0xFFE5E7EB);
                                    } else {
                                      barColor = const Color(0xFFD9EDF8);
                                    }

                                    return GestureDetector(
                                      onTap: () => setState(
                                        () => _selectedBarIndex = index,
                                      ),
                                      child: Container(
                                        width: 18,
                                        height: 78 * barValues[index],
                                        decoration: BoxDecoration(
                                          color: barColor,
                                          borderRadius: BorderRadius.circular(
                                            5,
                                          ),
                                        ),
                                      ),
                                    );
                                  }),
                                ),
                              ),
                              const Divider(
                                height: 8,
                                thickness: 1,
                                color: Color(0xFFF3F4F6),
                              ),
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceAround,
                                children: _dayLabels.map((day) {
                                  return SizedBox(
                                    width: 18,
                                    child: Text(
                                      day,
                                      textAlign: TextAlign.center,
                                      style: inter(
                                        10,
                                        w: FontWeight.w400,
                                        c: const Color(0xFF9CA3AF),
                                      ),
                                    ),
                                  );
                                }).toList(),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),

                        // AI Summary purple card (live from Gemini)
                        _AiInsightBox(
                          badgeLabel: 'AI Summary',
                          bodyText: _aiSummary,
                          isLoading: _isAiLoading,
                        ),
                        const SizedBox(height: 10),

                        // AI Recommendation purple card (live from Gemini)
                        _AiInsightBox(
                          badgeLabel: 'AI Recommendation',
                          bodyText: _aiRecommendation,
                          isLoading: _isAiLoading,
                        ),
                        const SizedBox(height: 10),

                        // Disclaimer row
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Padding(
                              padding: EdgeInsets.only(top: 1),
                              child: Icon(
                                Icons.info_outline,
                                size: 16,
                                color: Color(0xFF34C759),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                'All figures are calculated by BoMI from your stock log. The AI only explains them',
                                style: inter(
                                  11,
                                  w: FontWeight.w400,
                                  c: const Color(0xFF6B7280),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),

                        // Right-aligned Draft inventory report button
                        Align(
                          alignment: Alignment.centerRight,
                          child: OutlinedButton.icon(
                            onPressed: _openGeneratedReport,
                            style: OutlinedButton.styleFrom(
                              backgroundColor: kWhite,
                              foregroundColor: kDark,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                              side: const BorderSide(
                                color: Color(0xFF4B5563),
                                width: 1,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            icon: const Icon(
                              Icons.description_outlined,
                              size: 18,
                              color: kDark,
                            ),
                            label: Text(
                              'Draft inventory report',
                              style: inter(
                                12,
                                w: FontWeight.w400,
                                c: const Color(0xFF4B5563),
                              ),
                            ),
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

class _InsightMetricCard extends StatelessWidget {
  final String value;
  final Color valueColor;
  final String label;

  const _InsightMetricCard({
    required this.value,
    required this.valueColor,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
      decoration: BoxDecoration(
        color: kWhite,
        borderRadius: BorderRadius.circular(16),
        boxShadow: const [
          BoxShadow(
            color: Color(0x05000000),
            blurRadius: 8,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        children: [
          Text(
            value,
            style: playfair(28, w: FontWeight.w700, c: valueColor),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            style: inter(11, w: FontWeight.w400, c: const Color(0xFF6B7280)),
          ),
        ],
      ),
    );
  }
}

class _AiInsightBox extends StatelessWidget {
  final String badgeLabel;
  final String bodyText;
  final bool isLoading;

  const _AiInsightBox({
    required this.badgeLabel,
    required this.bodyText,
    this.isLoading = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
      decoration: BoxDecoration(
        color: const Color(0xFFF3EFFE),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFF9F7AEA), width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFF8B5CF6),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  badgeLabel,
                  style: inter(10, w: FontWeight.w600, c: kWhite),
                ),
              ),
              if (isLoading) ...[
                const SizedBox(width: 8),
                const SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Color(0xFF8B5CF6),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          Text(
            bodyText,
            style: inter(11.5, w: FontWeight.w400, c: const Color(0xFF4B5563)),
          ),
        ],
      ),
    );
  }
}
