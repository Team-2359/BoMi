import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../theme.dart';

class _ReportSnapshot {
  final String title;
  final DateTime generatedAt;
  final DateTime periodStart;
  final DateTime periodEnd;
  final int totalItems;
  final int nearExpiry;
  final int lowStock;
  final int stockIn;
  final int stockOut;
  final String keyFindings;
  final List<String> recommendedActions;

  const _ReportSnapshot({
    required this.title,
    required this.generatedAt,
    required this.periodStart,
    required this.periodEnd,
    required this.totalItems,
    required this.nearExpiry,
    required this.lowStock,
    required this.stockIn,
    required this.stockOut,
    required this.keyFindings,
    required this.recommendedActions,
  });
}

class GeneratedReportPage extends StatefulWidget {
  const GeneratedReportPage({super.key});

  @override
  State<GeneratedReportPage> createState() => _GeneratedReportPageState();
}

class _GeneratedReportPageState extends State<GeneratedReportPage> {
  static const int _expiringWindowDays = 90;

  bool _isLoading = true;
  bool _isExporting = false;
  String? _errorMessage;

  _ReportSnapshot? _report;
  final List<_ReportSnapshot> _history = [];

  @override
  void initState() {
    super.initState();
    _loadReport();
  }

  Future<void> _loadReport() async {
    if (mounted) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
      });
    }

    final supabase = Supabase.instance.client;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final periodStart = today.subtract(const Duration(days: 6));
    final cutoff = today.add(const Duration(days: _expiringWindowDays));

    try {
      // 1. Resolve branch_id from logged-in user (fallback to 1)
      int branchId = 1;
      final authEmail = supabase.auth.currentUser?.email;
      if (authEmail != null && authEmail.isNotEmpty) {
        try {
          final userRow = await supabase
              .from('users')
              .select('branch_id')
              .eq('email', authEmail)
              .limit(1)
              .maybeSingle();
          final dbBranch = (userRow?['branch_id'] as num?)?.toInt();
          if (dbBranch != null && dbBranch > 0) {
            branchId = dbBranch;
          }
        } on PostgrestException catch (e) {
          debugPrint('[GeneratedReport] users lookup skipped: ${e.code}');
        }
      }

      // 2. Inventory (Total Items & Low Stock)
      List<dynamic> invRows = await supabase
          .from('inventory')
          .select(
            'inventory_id, product_id, current_stock, min_stock_level, reorder_marked',
          )
          .eq('branch_id', branchId);

      if (invRows.isEmpty) {
        invRows = await supabase
            .from('inventory')
            .select(
              'inventory_id, product_id, current_stock, min_stock_level, reorder_marked',
            );
      }

      final totalItems = invRows.length;
      int lowStockCount = 0;
      final lowStockProductIds = <int>[];

      for (final raw in invRows) {
        final row = Map<String, dynamic>.from(raw as Map);
        final current = (row['current_stock'] as num?)?.toDouble() ?? 0.0;
        final min = (row['min_stock_level'] as num?)?.toDouble() ?? 0.0;
        final reorderMarked = row['reorder_marked'] == true;
        if (current <= min || reorderMarked) {
          lowStockCount++;
          final pid = (row['product_id'] as num?)?.toInt();
          if (pid != null) lowStockProductIds.add(pid);
        }
      }

      // 3. Product Batches (Near Expiry within 90 days)
      List<dynamic> batchRows = await supabase
          .from('product_batches')
          .select('batch_id, product_id, quantity, expiry_date')
          .eq('branch_id', branchId)
          .gt('quantity', 0)
          .not('expiry_date', 'is', null);

      if (batchRows.isEmpty && invRows.isNotEmpty) {
        batchRows = await supabase
            .from('product_batches')
            .select('batch_id, product_id, quantity, expiry_date')
            .gt('quantity', 0)
            .not('expiry_date', 'is', null);
      }

      int nearExpiryCount = 0;
      int expiredCount = 0;
      final expiringProductIds = <int>[];

      for (final raw in batchRows) {
        final batch = Map<String, dynamic>.from(raw as Map);
        final expiryStr = batch['expiry_date']?.toString();
        if (expiryStr == null) continue;
        final parsed = DateTime.tryParse(expiryStr);
        if (parsed == null) continue;
        final expiryDay = DateTime(parsed.year, parsed.month, parsed.day);

        if (expiryDay.isBefore(today)) {
          expiredCount++;
        } else if (!expiryDay.isAfter(cutoff)) {
          nearExpiryCount++;
          final pid = (batch['product_id'] as num?)?.toInt();
          if (pid != null) expiringProductIds.add(pid);
        }
      }

      // 4. Stock Movements (Stock In & Stock Out in the last 7 days)
      int stockIn = 0;
      int stockOut = 0;
      try {
        final movements = await supabase
            .from('stock_movements')
            .select('movement_type, quantity, movement_date')
            .eq('branch_id', branchId)
            .gte('movement_date', periodStart.toUtc().toIso8601String());

        for (final raw in movements) {
          final row = Map<String, dynamic>.from(raw as Map);
          final type = (row['movement_type'] ?? '').toString().toUpperCase();
          final qty = (row['quantity'] as num?)?.round() ?? 0;
          if (type == 'IN') {
            stockIn += qty;
          } else if (type == 'OUT') {
            stockOut += qty;
          }
        }
      } on PostgrestException catch (e) {
        debugPrint(
          '[GeneratedReport] stock_movements query skipped: ${e.code} ${e.message}',
        );
      }

      // 5. Resolve product names for findings & recommended actions
      final lookupIds = <int>{...lowStockProductIds, ...expiringProductIds};
      final productNames = <int, String>{};
      if (lookupIds.isNotEmpty) {
        try {
          final pRows = await supabase
              .from('products')
              .select('product_id, product_name')
              .inFilter('product_id', lookupIds.toList());
          for (final raw in pRows) {
            final row = Map<String, dynamic>.from(raw as Map);
            final pid = (row['product_id'] as num?)?.toInt();
            final pName = row['product_name']?.toString();
            if (pid != null && pName != null && pName.trim().isNotEmpty) {
              productNames[pid] = pName.trim();
            }
          }
        } catch (_) {}
      }

      final lowNames = lowStockProductIds
          .map((id) => productNames[id])
          .whereType<String>()
          .toSet()
          .toList();
      final expiringNames = expiringProductIds
          .map((id) => productNames[id])
          .whereType<String>()
          .toSet()
          .toList();

      // Build dynamic key findings
      final findingParts = <String>[
        'Currently tracking $totalItems inventory item(s) with +$stockIn units received and -$stockOut units used over the past 7 days.',
        if (lowStockCount > 0)
          '$lowStockCount item(s) are at or below minimum stock level'
              '${lowNames.isNotEmpty ? " (${lowNames.take(3).join(", ")})" : ""}.'
        else
          'No items are currently below minimum stock levels.',
        if (nearExpiryCount > 0 || expiredCount > 0)
          '$nearExpiryCount batch(es) expire within $_expiringWindowDays days'
              '${expiredCount > 0 ? " and $expiredCount batch(es) have already expired" : ""}.',
      ];

      // Build dynamic recommended actions
      final actions = <String>[];
      if (lowNames.isNotEmpty) {
        actions.add(
          'Reorder low-stock item(s): ${lowNames.take(4).join(', ')}.',
        );
      } else if (lowStockCount > 0) {
        actions.add(
          'Review and restock $lowStockCount low-stock item(s) in Alerts.',
        );
      }
      if (expiringNames.isNotEmpty) {
        actions.add(
          'Prioritize FEFO usage for expiring item(s): ${expiringNames.take(4).join(', ')}.',
        );
      }
      if (expiredCount > 0) {
        actions.add(
          'Quarantine or remove $expiredCount expired batch(es) from active stock.',
        );
      }
      if (actions.isEmpty) {
        actions.add(
          'All stock levels and expiry windows look healthy. Continue regular monitoring.',
        );
      }

      final snapshot = _ReportSnapshot(
        title: 'Weekly Report',
        generatedAt: now,
        periodStart: periodStart,
        periodEnd: today,
        totalItems: totalItems,
        nearExpiry: nearExpiryCount,
        lowStock: lowStockCount,
        stockIn: stockIn,
        stockOut: stockOut,
        keyFindings: findingParts.join(' '),
        recommendedActions: actions,
      );

      if (!mounted) return;
      setState(() {
        _report = snapshot;
        _history.insert(0, snapshot);
        _isLoading = false;
      });
    } catch (e) {
      debugPrint('[GeneratedReport] load error: $e');
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Could not load report data from Supabase.';
        _isLoading = false;
      });
    }
  }

  String _formatDate(DateTime d) {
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

  String _formatFileDate(DateTime d) {
    final m = d.month.toString().padLeft(2, '0');
    final day = d.day.toString().padLeft(2, '0');
    return '${d.year}-$m-$day';
  }

  String _suggestedPdfFileName(_ReportSnapshot r) {
    return 'BoMI_Weekly_Report_${_formatFileDate(r.periodStart)}_to_${_formatFileDate(r.periodEnd)}.pdf';
  }

  String _formatDateTime(DateTime d) {
    final hour12 = d.hour == 0 ? 12 : (d.hour > 12 ? d.hour - 12 : d.hour);
    final minute = d.minute.toString().padLeft(2, '0');
    final period = d.hour >= 12 ? 'PM' : 'AM';
    return '${_formatDate(d)}, $hour12:$minute $period';
  }

  Future<Uint8List> _buildPdfBytes(_ReportSnapshot r) async {
    final pdf = pw.Document(
      theme: pw.ThemeData.withFont(
        base: pw.Font.times(),
        bold: pw.Font.timesBold(),
        italic: pw.Font.timesItalic(),
        boldItalic: pw.Font.timesBoldItalic(),
      ),
    );

    // Try to load Borneo Medispa logo from assets; fallback to text if unavailable.
    // Change the path below to match your asset path in pubspec.yaml.
    pw.MemoryImage? logoImage;
    try {
      final data = await rootBundle.load(
        'assets/images/borneo_medispa_logo.png',
      );
      logoImage = pw.MemoryImage(data.buffer.asUint8List());
    } catch (_) {
      logoImage = null;
    }

    const black = PdfColors.black;
    final darkGray = PdfColor.fromHex('#333333');
    final midGray = PdfColor.fromHex('#666666');
    final lightRule = PdfColor.fromHex('#CCCCCC');

    final netMovement = r.stockIn - r.stockOut;
    final netLabel = netMovement >= 0 ? '+$netMovement' : '$netMovement';

    pw.Widget headerLogo() {
      if (logoImage != null) {
        return pw.Image(
          logoImage,
          width: 72,
          height: 72,
          fit: pw.BoxFit.contain,
        );
      }
      return pw.Text(
        'Borneo Medispa',
        textAlign: pw.TextAlign.right,
        style: pw.TextStyle(
          fontSize: 16,
          fontWeight: pw.FontWeight.bold,
          color: black,
          letterSpacing: 1.0,
        ),
      );
    }

    pw.Widget metaRow(String label, String value) {
      return pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 3),
        child: pw.Row(
          mainAxisSize: pw.MainAxisSize.min,
          children: [
            pw.SizedBox(
              width: 82,
              child: pw.Text(
                label,
                textAlign: pw.TextAlign.right,
                style: pw.TextStyle(
                  fontSize: 9,
                  fontWeight: pw.FontWeight.bold,
                  color: black,
                ),
              ),
            ),
            pw.SizedBox(width: 10),
            pw.SizedBox(
              width: 112,
              child: pw.Text(
                value,
                textAlign: pw.TextAlign.right,
                style: pw.TextStyle(fontSize: 9, color: darkGray),
              ),
            ),
          ],
        ),
      );
    }

    pw.TableRow tableRow(
      String metric,
      String value,
      String status,
      String notes, {
      bool isLast = false,
    }) {
      return pw.TableRow(
        decoration: isLast
            ? null
            : pw.BoxDecoration(
                border: pw.Border(
                  bottom: pw.BorderSide(color: lightRule, width: 0.5),
                ),
              ),
        children: [
          pw.Padding(
            padding: const pw.EdgeInsets.symmetric(vertical: 9, horizontal: 4),
            child: pw.Text(
              metric,
              style: pw.TextStyle(fontSize: 10, color: darkGray),
            ),
          ),
          pw.Padding(
            padding: const pw.EdgeInsets.symmetric(vertical: 9, horizontal: 4),
            child: pw.Text(
              value,
              textAlign: pw.TextAlign.center,
              style: pw.TextStyle(
                fontSize: 10,
                fontWeight: pw.FontWeight.bold,
                color: black,
              ),
            ),
          ),
          pw.Padding(
            padding: const pw.EdgeInsets.symmetric(vertical: 9, horizontal: 4),
            child: pw.Text(
              status,
              textAlign: pw.TextAlign.center,
              style: pw.TextStyle(fontSize: 9.5, color: darkGray),
            ),
          ),
          pw.Padding(
            padding: const pw.EdgeInsets.symmetric(vertical: 9, horizontal: 4),
            child: pw.Text(
              notes,
              textAlign: pw.TextAlign.right,
              style: pw.TextStyle(fontSize: 9.5, color: midGray),
            ),
          ),
        ],
      );
    }

    pdf.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(44, 46, 44, 40),
        build: (pw.Context context) {
          return pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              // Top Row: REPORT Title on left, Borneo Medispa Logo on right
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                crossAxisAlignment: pw.CrossAxisAlignment.center,
                children: [
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        'REPORT',
                        style: pw.TextStyle(
                          fontSize: 30,
                          fontWeight: pw.FontWeight.bold,
                          color: black,
                          letterSpacing: 3.5,
                        ),
                      ),
                      pw.SizedBox(height: 4),
                      pw.Text(
                        'Weekly Inventory Summary',
                        style: pw.TextStyle(
                          fontSize: 11,
                          color: midGray,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ],
                  ),
                  headerLogo(),
                ],
              ),

              pw.SizedBox(height: 36),

              // Two-column metadata block (matching invoice layout)
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        'PREPARED FOR:',
                        style: pw.TextStyle(
                          fontSize: 9,
                          fontWeight: pw.FontWeight.bold,
                          color: black,
                          letterSpacing: 0.6,
                        ),
                      ),
                      pw.SizedBox(height: 5),
                      pw.Text(
                        'Borneo Medispa',
                        style: pw.TextStyle(fontSize: 10, color: darkGray),
                      ),
                      pw.Text(
                        'BoMI Inventory Intelligence',
                        style: pw.TextStyle(fontSize: 9.5, color: midGray),
                      ),
                    ],
                  ),
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.end,
                    children: [
                      metaRow('REPORT TYPE:', r.title),
                      metaRow(
                        'PERIOD:',
                        '${_formatDate(r.periodStart)} - ${_formatDate(r.periodEnd)}',
                      ),
                      metaRow('GENERATED:', _formatDateTime(r.generatedAt)),
                    ],
                  ),
                ],
              ),

              pw.SizedBox(height: 34),

              // Minimalist Monochrome Metrics Table
              pw.Table(
                columnWidths: {
                  0: const pw.FlexColumnWidth(2.4),
                  1: const pw.FlexColumnWidth(0.9),
                  2: const pw.FlexColumnWidth(1.2),
                  3: const pw.FlexColumnWidth(2.3),
                },
                children: [
                  pw.TableRow(
                    decoration: const pw.BoxDecoration(
                      border: pw.Border(
                        bottom: pw.BorderSide(color: black, width: 1),
                      ),
                    ),
                    children: [
                      pw.Padding(
                        padding: const pw.EdgeInsets.only(
                          bottom: 8,
                          left: 4,
                          right: 4,
                        ),
                        child: pw.Text(
                          'DESCRIPTION',
                          style: pw.TextStyle(
                            fontSize: 8.5,
                            fontWeight: pw.FontWeight.bold,
                            color: black,
                            letterSpacing: 0.6,
                          ),
                        ),
                      ),
                      pw.Padding(
                        padding: const pw.EdgeInsets.only(
                          bottom: 8,
                          left: 4,
                          right: 4,
                        ),
                        child: pw.Text(
                          'QTY',
                          textAlign: pw.TextAlign.center,
                          style: pw.TextStyle(
                            fontSize: 8.5,
                            fontWeight: pw.FontWeight.bold,
                            color: black,
                            letterSpacing: 0.6,
                          ),
                        ),
                      ),
                      pw.Padding(
                        padding: const pw.EdgeInsets.only(
                          bottom: 8,
                          left: 4,
                          right: 4,
                        ),
                        child: pw.Text(
                          'STATUS',
                          textAlign: pw.TextAlign.center,
                          style: pw.TextStyle(
                            fontSize: 8.5,
                            fontWeight: pw.FontWeight.bold,
                            color: black,
                            letterSpacing: 0.6,
                          ),
                        ),
                      ),
                      pw.Padding(
                        padding: const pw.EdgeInsets.only(
                          bottom: 8,
                          left: 4,
                          right: 4,
                        ),
                        child: pw.Text(
                          'REMARKS',
                          textAlign: pw.TextAlign.right,
                          style: pw.TextStyle(
                            fontSize: 8.5,
                            fontWeight: pw.FontWeight.bold,
                            color: black,
                            letterSpacing: 0.6,
                          ),
                        ),
                      ),
                    ],
                  ),
                  tableRow(
                    'Total Tracked Items',
                    '${r.totalItems}',
                    'Active',
                    'SKUs monitored in branch',
                  ),
                  tableRow(
                    'Low Stock Alerts',
                    '${r.lowStock}',
                    r.lowStock > 0 ? 'Action Needed' : 'Optimal',
                    r.lowStock > 0 ? 'At or below minimum' : 'Healthy levels',
                  ),
                  tableRow(
                    'Near Expiry ($_expiringWindowDays days)',
                    '${r.nearExpiry}',
                    r.nearExpiry > 0 ? 'Monitor' : 'Clear',
                    r.nearExpiry > 0
                        ? 'Prioritize FEFO usage'
                        : 'No expiring batches',
                  ),
                  tableRow(
                    'Stock In (Last 7 Days)',
                    '+${r.stockIn}',
                    'Received',
                    'Inbound inventory units',
                  ),
                  tableRow(
                    'Stock Out (Last 7 Days)',
                    '-${r.stockOut}',
                    'Used',
                    'Outbound inventory units',
                    isLast: true,
                  ),
                ],
              ),

              // Closing table rule + Summary line (like Subtotal/Total)
              pw.Container(
                decoration: const pw.BoxDecoration(
                  border: pw.Border(top: pw.BorderSide(color: black, width: 1)),
                ),
                padding: const pw.EdgeInsets.only(top: 10),
                child: pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Text(
                      'NET 7-DAY MOVEMENT',
                      style: pw.TextStyle(
                        fontSize: 9.5,
                        fontWeight: pw.FontWeight.bold,
                        color: black,
                        letterSpacing: 0.5,
                      ),
                    ),
                    pw.Text(
                      '$netLabel units',
                      style: pw.TextStyle(
                        fontSize: 10.5,
                        fontWeight: pw.FontWeight.bold,
                        color: black,
                      ),
                    ),
                  ],
                ),
              ),

              pw.SizedBox(height: 30),

              // AI Key Findings
              pw.Text(
                'KEY FINDINGS:',
                style: pw.TextStyle(
                  fontSize: 9,
                  fontWeight: pw.FontWeight.bold,
                  color: black,
                  letterSpacing: 0.6,
                ),
              ),
              pw.SizedBox(height: 6),
              pw.Text(
                r.keyFindings,
                style: pw.TextStyle(
                  fontSize: 10,
                  color: darkGray,
                  lineSpacing: 3.5,
                ),
              ),

              pw.SizedBox(height: 22),

              // AI Recommended Actions
              pw.Text(
                'RECOMMENDED ACTIONS:',
                style: pw.TextStyle(
                  fontSize: 9,
                  fontWeight: pw.FontWeight.bold,
                  color: black,
                  letterSpacing: 0.6,
                ),
              ),
              pw.SizedBox(height: 6),
              ...List.generate(r.recommendedActions.take(4).length, (index) {
                return pw.Padding(
                  padding: const pw.EdgeInsets.only(bottom: 5),
                  child: pw.Row(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.SizedBox(
                        width: 16,
                        child: pw.Text(
                          '${index + 1}.',
                          style: pw.TextStyle(
                            fontSize: 9.8,
                            fontWeight: pw.FontWeight.bold,
                            color: black,
                          ),
                        ),
                      ),
                      pw.Expanded(
                        child: pw.Text(
                          r.recommendedActions[index],
                          style: pw.TextStyle(
                            fontSize: 9.8,
                            color: darkGray,
                            lineSpacing: 2.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }),

              pw.Spacer(),

              // Minimalist Footer
              pw.Container(
                padding: const pw.EdgeInsets.only(top: 10),
                decoration: pw.BoxDecoration(
                  border: pw.Border(
                    top: pw.BorderSide(color: lightRule, width: 0.6),
                  ),
                ),
                child: pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(
                          'DOCUMENT INFO:',
                          style: pw.TextStyle(
                            fontSize: 8,
                            fontWeight: pw.FontWeight.bold,
                            color: black,
                            letterSpacing: 0.5,
                          ),
                        ),
                        pw.SizedBox(height: 2),
                        pw.Text(
                          'Borneo Medispa | BoMI Inventory Report',
                          style: pw.TextStyle(fontSize: 8.5, color: midGray),
                        ),
                      ],
                    ),
                    pw.Text(
                      'Page 1 of 1',
                      style: pw.TextStyle(
                        fontSize: 8.5,
                        fontWeight: pw.FontWeight.bold,
                        color: black,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );

    return pdf.save();
  }

  Future<void> _downloadPdf() async {
    final r = _report;
    if (r == null || _isExporting) return;

    final fileName = _suggestedPdfFileName(r);
    setState(() => _isExporting = true);

    try {
      final bytes = await _buildPdfBytes(r);
      await Printing.sharePdf(bytes: bytes, filename: fileName);
      if (!mounted) return;
      _showSnackBar('Suggested filename: $fileName');
    } catch (e) {
      debugPrint('[GeneratedReport] PDF export error: $e');
      if (!mounted) return;
      _showSnackBar('Failed to export PDF. Please try again.');
    } finally {
      if (mounted) {
        setState(() => _isExporting = false);
      }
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

  void _showHistorySheet() {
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
                  'Report History',
                  style: playfair(18, w: FontWeight.w700, c: kDark),
                ),
                const SizedBox(height: 10),
                if (_history.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Text(
                      'No reports generated in this session yet.',
                      style: inter(13, c: const Color(0xFF6B7280)),
                    ),
                  )
                else
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 280),
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: _history.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final item = _history[index];
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(
                            Icons.description_rounded,
                            color: Color(0xFF4BA3F2),
                          ),
                          title: Text(
                            item.title,
                            style: inter(13, w: FontWeight.w600, c: kDark),
                          ),
                          subtitle: Text(
                            _formatDateTime(item.generatedAt),
                            style: inter(11, c: const Color(0xFF6B7280)),
                          ),
                          trailing: Text(
                            '${item.totalItems} items',
                            style: inter(12, w: FontWeight.w600, c: kDark),
                          ),
                          onTap: () {
                            setState(() => _report = item);
                            Navigator.pop(sheetContext);
                          },
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    const purpleAccent = Color(0xFF8B5CF6);
    const purpleBg = Color(0xFFF5F3FF);
    final r = _report;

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
          'Generated Report',
          style: playfair(20, w: FontWeight.w500, c: kDark),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.history, color: kDark, size: 26),
            tooltip: 'Report History',
            onPressed: _showHistorySheet,
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: SafeArea(
        child: _isLoading
            ? const Center(child: CircularProgressIndicator(color: kDark))
            : _errorMessage != null || r == null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _errorMessage ?? 'No report data available.',
                        textAlign: TextAlign.center,
                        style: inter(13, w: FontWeight.w500, c: kDark),
                      ),
                      const SizedBox(height: 12),
                      ElevatedButton(
                        onPressed: _loadReport,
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
                onRefresh: _loadReport,
                color: kDark,
                child: SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Light green confirmation banner
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFE3F4EA),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.check_circle,
                              color: Color(0xFF34C759),
                              size: 22,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'Weekly Report Is Ready',
                                style: inter(
                                  13,
                                  w: FontWeight.w600,
                                  c: const Color(0xFF2E9E53),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),

                      // White rounded summary card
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
                            // Header row
                            Row(
                              children: [
                                Container(
                                  width: 48,
                                  height: 48,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFEBF5FF),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: const Icon(
                                    Icons.description_rounded,
                                    color: Color(0xFF4BA3F2),
                                    size: 30,
                                  ),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        r.title,
                                        style: playfair(
                                          18,
                                          w: FontWeight.w700,
                                          c: kDark,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        'Generated on\n${_formatDateTime(r.generatedAt)}',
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
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 14),
                              child: Divider(
                                height: 1,
                                thickness: 1,
                                color: Color(0xFFF0F0F0),
                              ),
                            ),

                            // Row 1: Report Summary + Total Items
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Expanded(
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 4,
                                      vertical: 8,
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Report Summary',
                                          style: playfair(
                                            16,
                                            w: FontWeight.w700,
                                            c: kDark,
                                          ),
                                        ),
                                        const SizedBox(height: 6),
                                        Text(
                                          'Period:\n${_formatDate(r.periodStart)} – ${_formatDate(r.periodEnd)}',
                                          style: inter(
                                            12,
                                            w: FontWeight.w400,
                                            c: const Color(0xFF6B7280),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: _MetricTile(
                                    backgroundColor: const Color(0xFFE3F2FD),
                                    icon: Icons.inventory_2_outlined,
                                    iconColor: const Color(0xFF1E4FA1),
                                    label: 'Total Items',
                                    value: '${r.totalItems}',
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),

                            // Row 2: Near Expiry + Low Stock
                            Row(
                              children: [
                                Expanded(
                                  child: _MetricTile(
                                    backgroundColor: const Color(0xFFF6F6F6),
                                    icon: Icons.timelapse_rounded,
                                    iconColor: const Color(0xFFE53935),
                                    label: 'Near Expiry',
                                    value: '${r.nearExpiry}',
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: _MetricTile(
                                    backgroundColor: const Color(0xFFFEF6DC),
                                    icon: Icons.warning_amber_rounded,
                                    iconColor: const Color(0xFFE6A800),
                                    label: 'Low Stock',
                                    value: '${r.lowStock}',
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),

                            // Row 3: Stock In + Stock Out
                            Row(
                              children: [
                                Expanded(
                                  child: _MetricTile(
                                    backgroundColor: const Color(0xFFE6F3EA),
                                    icon: Icons.inventory_2_outlined,
                                    iconColor: const Color(0xFF374151),
                                    label: 'Stock In',
                                    value: '+${r.stockIn}',
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: _MetricTile(
                                    backgroundColor: const Color(0xFFFCE8E8),
                                    icon: Icons.inventory_2_outlined,
                                    iconColor: const Color(0xFF374151),
                                    label: 'Stock Out',
                                    value: '-${r.stockOut}',
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),

                      // AI key findings
                      const _AiPillBadge(
                        label: 'AI key findings',
                        borderColor: purpleAccent,
                        backgroundColor: purpleBg,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        r.keyFindings,
                        style: inter(
                          13,
                          w: FontWeight.w400,
                          c: const Color(0xFF4B5563),
                        ),
                      ),
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 14),
                        child: Divider(
                          height: 1,
                          thickness: 1,
                          color: Color(0xFFE5E7EB),
                        ),
                      ),

                      // AI recommended actions
                      const _AiPillBadge(
                        label: 'AI recommended actions',
                        borderColor: purpleAccent,
                        backgroundColor: purpleBg,
                      ),
                      const SizedBox(height: 10),
                      ...r.recommendedActions.map(
                        (action) => Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '•  ',
                                style: inter(14, w: FontWeight.w700, c: kDark),
                              ),
                              Expanded(
                                child: Text(
                                  action,
                                  style: inter(
                                    13,
                                    w: FontWeight.w400,
                                    c: const Color(0xFF4B5563),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),

                      // Full-width dark pill Download Report button (direct PDF export)
                      SizedBox(
                        width: double.infinity,
                        height: 52,
                        child: ElevatedButton.icon(
                          onPressed: _isExporting ? null : _downloadPdf,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: kDark,
                            foregroundColor: kWhite,
                            elevation: 0,
                            shape: const StadiumBorder(),
                          ),
                          icon: _isExporting
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: kWhite,
                                  ),
                                )
                              : const Icon(
                                  Icons.file_download_outlined,
                                  size: 20,
                                  color: kWhite,
                                ),
                          label: Text(
                            _isExporting
                                ? 'Generating PDF...'
                                : 'Download Report',
                            style: inter(14, w: FontWeight.w600, c: kWhite),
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

class _MetricTile extends StatelessWidget {
  final Color backgroundColor;
  final IconData icon;
  final Color iconColor;
  final String label;
  final String value;

  const _MetricTile({
    required this.backgroundColor,
    required this.icon,
    required this.iconColor,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Icon(icon, size: 26, color: iconColor),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: inter(
                    12,
                    w: FontWeight.w400,
                    c: const Color(0xFF374151),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  style: inter(20, w: FontWeight.w700, c: kDark),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AiPillBadge extends StatelessWidget {
  final String label;
  final Color borderColor;
  final Color backgroundColor;

  const _AiPillBadge({
    required this.label,
    required this.borderColor,
    required this.backgroundColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: borderColor, width: 1),
      ),
      child: Text(
        label,
        style: inter(11, w: FontWeight.w500, c: borderColor),
      ),
    );
  }
}
