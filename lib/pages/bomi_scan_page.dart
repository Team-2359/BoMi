import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../theme.dart';

class _DraftEntryItem {
  int? productId;
  String name;
  String? productCode;
  int quantity;
  String? batchNumber;
  String? expiryDate;
  bool isUnmatched;
  bool isManuallyConfirmed;

  _DraftEntryItem({
    this.productId,
    required this.name,
    this.productCode,
    required this.quantity,
    this.batchNumber,
    this.expiryDate,
    this.isUnmatched = false,
    this.isManuallyConfirmed = false,
  });

  factory _DraftEntryItem.fromJson(Map<String, dynamic> json) {
    final unmatched = json['is_unmatched'] == true;
    return _DraftEntryItem(
      productId: (json['product_id'] as num?)?.toInt(),
      name: (json['matched_product_name'] ?? json['product_name'] ?? 'Item')
          .toString(),
      productCode: json['product_code']?.toString(),
      quantity: (json['quantity'] as num?)?.round() ?? 0,
      batchNumber: json['batch_number']?.toString(),
      expiryDate: json['expiry_date']?.toString(),
      isUnmatched: unmatched,
      isManuallyConfirmed: !unmatched,
    );
  }
}

class BoMIScanPage extends StatefulWidget {
  const BoMIScanPage({super.key});

  static const Color primaryGreen = Color(0xFF167D68);
  static const Color lightGreen = Color(0xFFE8F5F0);
  static const Color primaryPurple = Color(0xFF7952C7);
  static const Color lightPurple = Color(0xFFF0EAFE);
  static const Color warningOrange = Color(0xFFAD741E);
  static const Color lightOrange = Color(0xFFFFF3DC);

  @override
  State<BoMIScanPage> createState() => _BoMIScanPageState();
}

class _BoMIScanPageState extends State<BoMIScanPage> {
  final ImagePicker _imagePicker = ImagePicker();

  bool _hasSelectedFile = false;
  bool _isProcessing = false;
  bool _isApproving = false;

  String? _selectedFileName;
  Uint8List? _selectedFileBytes;
  String? _selectedMimeType;
  bool _isPdf = false;

  String? _supplierName;
  String? _invoiceNumber;
  String? _invoiceDate;
  double _confidence = 0.0;
  String? _scanError;

  List<_DraftEntryItem> _draftItems = [];

  String _toFriendlyScanError(Object error) {
    final raw = error.toString().toLowerCase();

    if (raw.contains('503') ||
        raw.contains('unavailable') ||
        raw.contains('high demand') ||
        raw.contains('overloaded')) {
      return 'The AI scanner is currently busy due to high demand. Please wait a moment and tap Retry.';
    }
    if (raw.contains('429') ||
        raw.contains('quota') ||
        raw.contains('rate limit')) {
      return 'Too many scan requests right now. Please wait a minute and try again.';
    }
    if (raw.contains('failed to fetch') ||
        raw.contains('socketexception') ||
        raw.contains('network') ||
        raw.contains('connection') ||
        raw.contains('timeout')) {
      return 'Unable to connect to the scanning service. Please check your internet connection and try again.';
    }
    if (raw.contains('404') || raw.contains('not_found')) {
      return 'The scanning service is temporarily unavailable. Please try again later.';
    }
    if (raw.contains('401') ||
        raw.contains('403') ||
        raw.contains('secret') ||
        raw.contains('api key')) {
      return 'The AI scanner could not be authenticated. Please contact your administrator.';
    }
    if (raw.contains('formatexception') || raw.contains('json')) {
      return 'We could not read the invoice clearly. Please try uploading a clearer image or PDF.';
    }
    return 'Something went wrong while reading the invoice. Please try again or enter the items manually.';
  }

  String _toFriendlyDbError(Object error) {
    final raw = error.toString().toLowerCase();

    if (raw.contains('42501') || raw.contains('row-level security')) {
      return 'You do not have permission to update this inventory record.';
    }
    if (raw.contains('23502') || raw.contains('not-null')) {
      return 'Some required product details are missing. Please review the draft lines and try again.';
    }
    if (raw.contains('23505') || raw.contains('duplicate')) {
      return 'This record already exists in the database.';
    }
    if (raw.contains('no category found')) {
      return 'Please add at least one product category before adding new items.';
    }
    if (raw.contains('failed to fetch') ||
        raw.contains('socketexception') ||
        raw.contains('network') ||
        raw.contains('connection')) {
      return 'Network error while saving to the database. Please check your connection and try again.';
    }
    return 'Could not save the stock update right now. Please try again.';
  }

  void _showSourcePicker() {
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
                  'Scan or Upload Invoice',
                  style: playfair(18, w: FontWeight.w700, c: kDark),
                ),
                const SizedBox(height: 12),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: BoMIScanPage.lightPurple,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.camera_alt_outlined,
                      color: BoMIScanPage.primaryPurple,
                    ),
                  ),
                  title: Text(
                    'Open Camera',
                    style: inter(14, w: FontWeight.w600, c: kDark),
                  ),
                  subtitle: Text(
                    'Take a photo of a supplier invoice',
                    style: inter(12, c: Colors.grey.shade600),
                  ),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _pickFromImageSource(ImageSource.camera);
                  },
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: BoMIScanPage.lightPurple,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.photo_library_outlined,
                      color: BoMIScanPage.primaryPurple,
                    ),
                  ),
                  title: Text(
                    'Choose from Gallery',
                    style: inter(14, w: FontWeight.w600, c: kDark),
                  ),
                  subtitle: Text(
                    'Select JPG or PNG image from device',
                    style: inter(12, c: Colors.grey.shade600),
                  ),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _pickFromImageSource(ImageSource.gallery);
                  },
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: BoMIScanPage.lightPurple,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.upload_file_outlined,
                      color: BoMIScanPage.primaryPurple,
                    ),
                  ),
                  title: Text(
                    'Select File (PDF, JPG, PNG)',
                    style: inter(14, w: FontWeight.w600, c: kDark),
                  ),
                  subtitle: Text(
                    'Pick an invoice document from files',
                    style: inter(12, c: Colors.grey.shade600),
                  ),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _pickDocumentFile();
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _pickFromImageSource(ImageSource source) async {
    try {
      final XFile? file = await _imagePicker.pickImage(
        source: source,
        imageQuality: 85,
      );
      if (file == null) return;

      final bytes = await file.readAsBytes();
      final lower = file.name.toLowerCase();
      final mimeType = lower.endsWith('.png') ? 'image/png' : 'image/jpeg';

      await _scanWithGemini(
        fileName: file.name,
        bytes: bytes,
        mimeType: mimeType,
        isPdf: false,
      );
    } catch (e) {
      debugPrint('[BoMI Scan] Image pick error: $e');
      if (!mounted) return;
      _showMessage(
        'Could not open the camera or gallery. Please check permissions and try again.',
        isError: true,
      );
    }
  }

  Future<void> _pickDocumentFile() async {
    try {
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png'],
      );
      if (files.isEmpty) return;

      final picked = files.first;
      final bytes = await picked.xFile.readAsBytes();

      final ext = (picked.extension ?? '').toLowerCase();
      final isPdf = ext == 'pdf';
      final mimeType = isPdf
          ? 'application/pdf'
          : (ext == 'png' ? 'image/png' : 'image/jpeg');

      await _scanWithGemini(
        fileName: picked.name,
        bytes: bytes,
        mimeType: mimeType,
        isPdf: isPdf,
      );
    } catch (e) {
      debugPrint('[BoMI Scan] File pick error: $e');
      if (!mounted) return;
      _showMessage(
        'Could not select the file. Please try again.',
        isError: true,
      );
    }
  }

  Future<void> _scanWithGemini({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    required bool isPdf,
  }) async {
    setState(() {
      _isProcessing = true;
      _hasSelectedFile = true;
      _selectedFileName = fileName;
      _selectedFileBytes = bytes;
      _selectedMimeType = mimeType;
      _isPdf = isPdf;
      _scanError = null;
      _draftItems = [];
      _supplierName = null;
      _invoiceNumber = null;
      _invoiceDate = null;
      _confidence = 0.0;
    });

    try {
      final res = await Supabase.instance.client.functions.invoke(
        'scan-invoice',
        body: {
          'file_base64': base64Encode(bytes),
          'mime_type': mimeType,
          'file_name': fileName,
          'branch_id': 1,
        },
      );

      final data = res.data is Map
          ? Map<String, dynamic>.from(res.data as Map)
          : <String, dynamic>{};

      if (data['error'] != null) {
        throw Exception(data['error'].toString());
      }

      final rawItems = data['items'] as List? ?? [];
      final parsed = rawItems
          .map(
            (e) =>
                _DraftEntryItem.fromJson(Map<String, dynamic>.from(e as Map)),
          )
          .toList();

      if (!mounted) return;
      setState(() {
        _supplierName = data['supplier_name']?.toString();
        _invoiceNumber = data['invoice_number']?.toString();
        _invoiceDate = data['invoice_date']?.toString();
        _confidence = (data['confidence'] as num?)?.toDouble() ?? 0.0;
        _draftItems = parsed;
        _isProcessing = false;
      });
    } on FunctionException catch (e) {
      debugPrint('[BoMI Scan] FunctionException (${e.status}): ${e.details}');
      final friendly = _toFriendlyScanError('${e.status} ${e.details}');
      if (!mounted) return;
      setState(() {
        _scanError = friendly;
        _isProcessing = false;
      });
      _showMessage(friendly, isError: true);
    } catch (e) {
      debugPrint('[BoMI Scan] Scan error: $e');
      final friendly = _toFriendlyScanError(e);
      if (!mounted) return;
      setState(() {
        _scanError = friendly;
        _isProcessing = false;
      });
      _showMessage(friendly, isError: true);
    }
  }

  Future<void> _retryLastScan() async {
    if (_selectedFileName == null ||
        _selectedFileBytes == null ||
        _selectedMimeType == null) {
      _showSourcePicker();
      return;
    }

    await _scanWithGemini(
      fileName: _selectedFileName!,
      bytes: _selectedFileBytes!,
      mimeType: _selectedMimeType!,
      isPdf: _isPdf,
    );
  }

  Future<void> _approveAndUpdateDatabase() async {
    if (_draftItems.isEmpty || _isApproving) return;

    setState(() => _isApproving = true);
    final supabase = Supabase.instance.client;
    final todayStr = DateTime.now().toIso8601String().split('T').first;

    try {
      // 1. Get a valid user_id for branch 1 (needed for invoice_scans & stock_movements FK)
      final userRow = await supabase
          .from('users')
          .select('user_id')
          .eq('branch_id', 1)
          .limit(1)
          .maybeSingle();
      final userId = userRow?['user_id'];

      // 1b. Get a default category_id from `product_categories` (needed for new products FK)
      final categoryRow = await supabase
          .from('product_categories')
          .select('category_id')
          .order('category_id', ascending: true)
          .limit(1)
          .maybeSingle();
      final defaultCategoryId = (categoryRow?['category_id'] as num?)?.toInt();

      // 2. Find or create supplier in `suppliers`
      int? supplierId;
      final sName = (_supplierName ?? '').trim();
      if (sName.isNotEmpty) {
        final existingSupplier = await supabase
            .from('suppliers')
            .select('supplier_id')
            .ilike('supplier_name', sName)
            .limit(1)
            .maybeSingle();

        if (existingSupplier != null) {
          supplierId = (existingSupplier['supplier_id'] as num).toInt();
        } else {
          final insertedSupplier = await supabase
              .from('suppliers')
              .insert({
                'supplier_name': sName,
                'contact_phone': '-',
                'email': '-',
              })
              .select('supplier_id')
              .maybeSingle();
          supplierId = (insertedSupplier?['supplier_id'] as num?)?.toInt();
        }
      }

      // 3. Record scan in `invoice_scans`
      int? scanId;
      if (userId != null) {
        final scanInsert = await supabase
            .from('invoice_scans')
            .insert({
              'branch_id': 1,
              'user_id': userId,
              if (supplierId != null) 'supplier_id': supplierId,
              'image_url': _selectedFileName ?? 'uploaded-invoice',
              'extracted_data': {
                'supplier_name': _supplierName,
                'invoice_number': _invoiceNumber,
                'invoice_date': _invoiceDate,
                'confidence': _confidence,
                'items': _draftItems
                    .map(
                      (i) => {
                        'product_id': i.productId,
                        'name': i.name,
                        'product_code': i.productCode,
                        'quantity': i.quantity,
                        'batch_number': i.batchNumber,
                        'expiry_date': i.expiryDate,
                        'manually_confirmed': i.isManuallyConfirmed,
                      },
                    )
                    .toList(),
              },
              'scan_status': 'approved',
              'reviewed_by': userId,
              'reviewed_at': DateTime.now().toUtc().toIso8601String(),
            })
            .select('scan_id')
            .maybeSingle();
        scanId = (scanInsert?['scan_id'] as num?)?.toInt();
      }

      // 4. Process only ticked (confirmed) items
      int updatedCount = 0;
      int skippedUnchecked = 0;

      for (final item in _draftItems) {
        if (!item.isManuallyConfirmed) {
          skippedUnchecked++;
          continue;
        }
        if (item.quantity <= 0) continue;

        int? productId = item.productId;

        // Try matching by product_code or product_name first
        if (productId == null &&
            (item.productCode?.trim().isNotEmpty ?? false)) {
          final byCode = await supabase
              .from('products')
              .select('product_id')
              .ilike('product_code', item.productCode!.trim())
              .limit(1)
              .maybeSingle();
          if (byCode != null) {
            productId = (byCode['product_id'] as num).toInt();
          }
        }

        if (productId == null) {
          final byName = await supabase
              .from('products')
              .select('product_id')
              .ilike('product_name', item.name.trim())
              .limit(1)
              .maybeSingle();
          if (byName != null) {
            productId = (byName['product_id'] as num).toInt();
          }
        }

        // Still not found, but user ticked the checkbox -> create the product
        if (productId == null) {
          if (defaultCategoryId == null) {
            throw Exception(
              'No category found in product_categories table. Add at least one category first.',
            );
          }

          final generatedCode = (item.productCode?.trim().isNotEmpty ?? false)
              ? item.productCode!.trim()
              : 'NEW-${DateTime.now().millisecondsSinceEpoch % 100000}';

          final insertedProduct = await supabase
              .from('products')
              .insert({
                'category_id': defaultCategoryId,
                'product_code': generatedCode,
                'product_name': item.name.trim(),
                'unit_of_measure': 'units',
                'product_status': 'active',
              })
              .select('product_id')
              .single();

          productId = (insertedProduct['product_id'] as num).toInt();
        }

        // Insert batch (includes required branch_id & received_date)
        int? batchId;
        final batchInsert = await supabase
            .from('product_batches')
            .insert({
              'product_id': productId,
              'branch_id': 1,
              'batch_number': (item.batchNumber?.trim().isNotEmpty ?? false)
                  ? item.batchNumber!.trim()
                  : 'BATCH-${DateTime.now().millisecondsSinceEpoch}',
              'quantity': item.quantity,
              if (item.expiryDate != null && item.expiryDate!.isNotEmpty)
                'expiry_date': item.expiryDate,
              'received_date': todayStr,
            })
            .select('batch_id')
            .maybeSingle();
        batchId = (batchInsert?['batch_id'] as num?)?.toInt();

        // Increment inventory current_stock
        final invRow = await supabase
            .from('inventory')
            .select('inventory_id, current_stock')
            .eq('branch_id', 1)
            .eq('product_id', productId)
            .maybeSingle();

        if (invRow != null) {
          final current = (invRow['current_stock'] as num?)?.toDouble() ?? 0.0;
          await supabase
              .from('inventory')
              .update({'current_stock': current + item.quantity})
              .eq('inventory_id', invRow['inventory_id']);
        } else {
          await supabase.from('inventory').insert({
            'branch_id': 1,
            'product_id': productId,
            'current_stock': item.quantity,
            'min_stock_level': 10,
            'reorder_marked': false,
          });
        }

        // Insert stock movement
        if (userId != null && batchId != null) {
          await supabase.from('stock_movements').insert({
            'product_id': productId,
            'batch_id': batchId,
            'branch_id': 1,
            'user_id': userId,
            if (scanId != null) 'scan_id': scanId,
            'movement_type': 'IN',
            'movement_reason': 'R',
            'quantity': item.quantity,
            'remarks': _invoiceNumber != null
                ? 'Scanned invoice #$_invoiceNumber'
                : 'Scanned from $_selectedFileName',
          });
        }

        updatedCount++;
      }

      if (!mounted) return;
      _showMessage(
        skippedUnchecked > 0
            ? 'Updated $updatedCount item(s) in Supabase ($skippedUnchecked unchecked skipped).'
            : 'Updated $updatedCount item(s) in Supabase!',
      );
      _clearSelection();
    } on PostgrestException catch (e) {
      debugPrint('[BoMI Scan] PostgrestException (${e.code}): ${e.message}');
      if (!mounted) return;
      _showMessage(_toFriendlyDbError('${e.code} ${e.message}'), isError: true);
    } catch (e) {
      debugPrint('[BoMI Scan] Database update error: $e');
      if (!mounted) return;
      _showMessage(_toFriendlyDbError(e), isError: true);
    } finally {
      if (mounted) setState(() => _isApproving = false);
    }
  }

  void _clearSelection() {
    setState(() {
      _hasSelectedFile = false;
      _selectedFileName = null;
      _selectedFileBytes = null;
      _selectedMimeType = null;
      _isPdf = false;
      _supplierName = null;
      _invoiceNumber = null;
      _invoiceDate = null;
      _confidence = 0.0;
      _scanError = null;
      _draftItems = [];
    });
  }

  void _showEditLinesSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: kWhite,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                16,
                20,
                MediaQuery.of(sheetContext).viewInsets.bottom + 20,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        'Edit Draft Details',
                        style: playfair(18, w: FontWeight.w700, c: kDark),
                      ),
                      const Spacer(),
                      TextButton.icon(
                        onPressed: () {
                          setModalState(() {
                            _draftItems.add(
                              _DraftEntryItem(
                                name: 'New Item',
                                quantity: 1,
                                isUnmatched: true,
                                isManuallyConfirmed: false,
                              ),
                            );
                          });
                          setState(() {});
                        },
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('Add line'),
                        style: TextButton.styleFrom(
                          foregroundColor: BoMIScanPage.primaryGreen,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (_draftItems.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      child: Center(
                        child: Text(
                          'No draft items. Tap "Add line" to add one.',
                          style: inter(13, c: Colors.grey.shade600),
                        ),
                      ),
                    )
                  else
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 360),
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: _draftItems.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 12),
                        itemBuilder: (context, index) {
                          final item = _draftItems[index];
                          return Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: kBg,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Column(
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      flex: 3,
                                      child: TextFormField(
                                        initialValue: item.name,
                                        style: inter(13, c: kDark),
                                        decoration: InputDecoration(
                                          labelText: 'Product',
                                          isDense: true,
                                          border: OutlineInputBorder(
                                            borderRadius: BorderRadius.circular(
                                              10,
                                            ),
                                          ),
                                        ),
                                        onChanged: (value) {
                                          item.name = value;
                                          item.productId = null;
                                          item.isUnmatched = true;
                                          item.isManuallyConfirmed = false;
                                          setModalState(() {});
                                          setState(() {});
                                        },
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      flex: 1,
                                      child: TextFormField(
                                        initialValue: item.quantity.toString(),
                                        keyboardType: TextInputType.number,
                                        style: inter(13, c: kDark),
                                        decoration: InputDecoration(
                                          labelText: 'Qty',
                                          isDense: true,
                                          border: OutlineInputBorder(
                                            borderRadius: BorderRadius.circular(
                                              10,
                                            ),
                                          ),
                                        ),
                                        onChanged: (value) {
                                          item.quantity =
                                              int.tryParse(value) ?? 0;
                                          setState(() {});
                                        },
                                      ),
                                    ),
                                    IconButton(
                                      icon: const Icon(
                                        Icons.delete_outline,
                                        color: Colors.redAccent,
                                        size: 20,
                                      ),
                                      onPressed: () {
                                        setModalState(
                                          () => _draftItems.removeAt(index),
                                        );
                                        setState(() {});
                                      },
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Row(
                                  children: [
                                    Expanded(
                                      child: TextFormField(
                                        initialValue: item.batchNumber ?? '',
                                        style: inter(12, c: kDark),
                                        decoration: InputDecoration(
                                          labelText: 'Batch #',
                                          isDense: true,
                                          border: OutlineInputBorder(
                                            borderRadius: BorderRadius.circular(
                                              10,
                                            ),
                                          ),
                                        ),
                                        onChanged: (value) {
                                          item.batchNumber = value;
                                        },
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: TextFormField(
                                        initialValue: item.expiryDate ?? '',
                                        style: inter(12, c: kDark),
                                        decoration: InputDecoration(
                                          labelText: 'Expiry (YYYY-MM-DD)',
                                          isDense: true,
                                          border: OutlineInputBorder(
                                            borderRadius: BorderRadius.circular(
                                              10,
                                            ),
                                          ),
                                        ),
                                        onChanged: (value) {
                                          item.expiryDate = value;
                                        },
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                InkWell(
                                  borderRadius: BorderRadius.circular(8),
                                  onTap: () {
                                    setModalState(() {
                                      item.isManuallyConfirmed =
                                          !item.isManuallyConfirmed;
                                    });
                                    setState(() {});
                                  },
                                  child: Row(
                                    children: [
                                      Checkbox(
                                        value: item.isManuallyConfirmed,
                                        activeColor: BoMIScanPage.primaryGreen,
                                        visualDensity: VisualDensity.compact,
                                        onChanged: (val) {
                                          setModalState(() {
                                            item.isManuallyConfirmed =
                                                val ?? false;
                                          });
                                          setState(() {});
                                        },
                                      ),
                                      Expanded(
                                        child: Text(
                                          'Confirm product is matched manually',
                                          style: inter(
                                            11.5,
                                            w: FontWeight.w500,
                                            c: Colors.black87,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: () => Navigator.pop(sheetContext),
                      style: FilledButton.styleFrom(
                        backgroundColor: BoMIScanPage.primaryGreen,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text('Done'),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  void _showMessage(String message, {bool isError = false}) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message, style: inter(13, c: kWhite)),
          backgroundColor: isError
              ? const Color(0xFFE53935)
              : BoMIScanPage.primaryGreen,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    const purpleAccent = Color(0xFF8B5CF6);
    const purpleBg = Color(0xFFF3EFFE);
    final unconfirmedCount = _draftItems
        .where((i) => i.isUnmatched && !i.isManuallyConfirmed)
        .length;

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
              padding: const EdgeInsets.fromLTRB(12, 16, 20, 14),
              child: SizedBox(
                height: 36,
                child: Row(
                  children: [
                    IconButton(
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: const Icon(
                        Icons.arrow_back_ios_new_rounded,
                        size: 20,
                        color: kDark,
                      ),
                      tooltip: 'Back to Home',
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 36,
                        minHeight: 36,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text('BoMI Scan', style: playfair(26, w: FontWeight.w700)),
                    const SizedBox(width: 8),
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
                    GestureDetector(
                      onTap: () {},
                      child: Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: Colors.grey.shade100,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.history_rounded,
                          size: 20,
                          color: kDark,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // Scrollable Content
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 110),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Invoice to Inventory',
                      style: inter(
                        13,
                        w: FontWeight.w500,
                        c: Colors.grey.shade600,
                      ),
                    ),
                    const SizedBox(height: 8),

                    // Tappable Scan / Upload Box
                    GestureDetector(
                      onTap: _isProcessing ? null : _showSourcePicker,
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          vertical: 24,
                          horizontal: 16,
                        ),
                        decoration: BoxDecoration(
                          color: kWhite,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: BoMIScanPage.primaryPurple.withValues(
                              alpha: 0.4,
                            ),
                            width: 1.2,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: BoMIScanPage.primaryPurple.withValues(
                                alpha: 0.04,
                              ),
                              blurRadius: 10,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: _isProcessing
                            ? Column(
                                children: [
                                  const CircularProgressIndicator(
                                    color: BoMIScanPage.primaryPurple,
                                  ),
                                  const SizedBox(height: 12),
                                  Text(
                                    'Reading invoice with Gemini AI...',
                                    style: inter(
                                      13,
                                      w: FontWeight.w600,
                                      c: kDark,
                                    ),
                                  ),
                                ],
                              )
                            : _hasSelectedFile
                            ? Column(
                                children: [
                                  if (!_isPdf && _selectedFileBytes != null)
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(12),
                                      child: Image.memory(
                                        _selectedFileBytes!,
                                        height: 120,
                                        fit: BoxFit.cover,
                                      ),
                                    )
                                  else
                                    Container(
                                      padding: const EdgeInsets.all(14),
                                      decoration: BoxDecoration(
                                        color: BoMIScanPage.lightPurple,
                                        borderRadius: BorderRadius.circular(16),
                                      ),
                                      child: const Icon(
                                        Icons.picture_as_pdf_outlined,
                                        size: 36,
                                        color: BoMIScanPage.primaryPurple,
                                      ),
                                    ),
                                  const SizedBox(height: 10),
                                  Text(
                                    _selectedFileName ?? 'Selected invoice',
                                    textAlign: TextAlign.center,
                                    style: inter(
                                      13,
                                      w: FontWeight.w700,
                                      c: kDark,
                                    ),
                                  ),
                                  if (_supplierName != null ||
                                      _invoiceNumber != null) ...[
                                    const SizedBox(height: 4),
                                    Text(
                                      [
                                        if (_supplierName != null)
                                          _supplierName!,
                                        if (_invoiceNumber != null)
                                          '#$_invoiceNumber',
                                        if (_invoiceDate != null) _invoiceDate!,
                                      ].join(' • '),
                                      textAlign: TextAlign.center,
                                      style: inter(11, c: Colors.grey.shade600),
                                    ),
                                  ],
                                  const SizedBox(height: 6),
                                  Wrap(
                                    spacing: 8,
                                    children: [
                                      TextButton(
                                        onPressed: _showSourcePicker,
                                        child: Text(
                                          'Change file',
                                          style: inter(
                                            12,
                                            w: FontWeight.w600,
                                            c: BoMIScanPage.primaryPurple,
                                          ),
                                        ),
                                      ),
                                      TextButton(
                                        onPressed: _clearSelection,
                                        child: Text(
                                          'Clear',
                                          style: inter(
                                            12,
                                            w: FontWeight.w600,
                                            c: Colors.grey.shade600,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              )
                            : Column(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(16),
                                    decoration: BoxDecoration(
                                      color: BoMIScanPage.lightPurple,
                                      borderRadius: BorderRadius.circular(20),
                                    ),
                                    child: const Icon(
                                      Icons.camera_alt_outlined,
                                      size: 36,
                                      color: BoMIScanPage.primaryPurple,
                                    ),
                                  ),
                                  const SizedBox(height: 14),
                                  Text(
                                    'Tap to scan or upload\nsupplier invoice',
                                    textAlign: TextAlign.center,
                                    style: inter(
                                      15,
                                      w: FontWeight.w700,
                                    ).copyWith(height: 1.3),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    'PDF, JPG, PNG',
                                    style: inter(
                                      11,
                                      w: FontWeight.w500,
                                      c: Colors.grey.shade500,
                                    ),
                                  ),
                                ],
                              ),
                      ),
                    ),
                    const SizedBox(height: 22),

                    // Draft Stock Entry Header
                    Row(
                      children: [
                        Text(
                          'DRAFT STOCK ENTRY',
                          style: inter(
                            12,
                            w: FontWeight.w700,
                            c: Colors.black87,
                          ).copyWith(letterSpacing: 0.5),
                        ),
                        const Spacer(),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: BoMIScanPage.lightPurple,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            'AI draft',
                            style: inter(
                              10,
                              w: FontWeight.w700,
                              c: BoMIScanPage.primaryPurple,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),

                    if (!_hasSelectedFile)
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          vertical: 28,
                          horizontal: 16,
                        ),
                        decoration: BoxDecoration(
                          color: kWhite,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: Colors.grey.shade200),
                        ),
                        child: Column(
                          children: [
                            Icon(
                              Icons.receipt_long_outlined,
                              size: 32,
                              color: Colors.grey.shade400,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'No draft entry yet',
                              style: inter(
                                13,
                                w: FontWeight.w600,
                                c: Colors.grey.shade700,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Scan or upload a supplier invoice to extract items.',
                              textAlign: TextAlign.center,
                              style: inter(11, c: Colors.grey.shade500),
                            ),
                          ],
                        ),
                      )
                    else if (_isProcessing)
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(vertical: 24),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: kWhite,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: Colors.grey.shade200),
                        ),
                        child: Text(
                          'Extracting invoice items...',
                          style: inter(13, c: Colors.grey.shade600),
                        ),
                      )
                    else if (_scanError != null)
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFDECEA),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: const Color(0x66E53935)),
                        ),
                        child: Column(
                          children: [
                            const Icon(
                              Icons.cloud_off_rounded,
                              size: 30,
                              color: Color(0xFFB71C1C),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Unable to Scan Invoice',
                              style: inter(
                                13,
                                w: FontWeight.w700,
                                c: const Color(0xFFB71C1C),
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              _scanError!,
                              textAlign: TextAlign.center,
                              style: inter(12, c: const Color(0xFFB71C1C)),
                            ),
                            const SizedBox(height: 12),
                            OutlinedButton.icon(
                              onPressed: _retryLastScan,
                              icon: const Icon(Icons.refresh_rounded, size: 16),
                              label: const Text('Retry scan'),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: const Color(0xFFB71C1C),
                                side: const BorderSide(
                                  color: Color(0xFFB71C1C),
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                            ),
                          ],
                        ),
                      )
                    else ...[
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: kWhite,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: Colors.grey.shade200),
                        ),
                        child: _draftItems.isEmpty
                            ? Center(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 12,
                                  ),
                                  child: Text(
                                    'No items detected. Tap "Edit lines" to add items.',
                                    style: inter(12, c: Colors.grey.shade600),
                                  ),
                                ),
                              )
                            : Column(
                                children: List.generate(_draftItems.length, (
                                  index,
                                ) {
                                  final item = _draftItems[index];
                                  return Padding(
                                    padding: EdgeInsets.only(
                                      bottom: index < _draftItems.length - 1
                                          ? 10
                                          : 0,
                                    ),
                                    child: _DraftItemRow(
                                      item: item,
                                      onToggleConfirm: (val) {
                                        setState(() {
                                          item.isManuallyConfirmed = val;
                                        });
                                      },
                                    ),
                                  );
                                }),
                              ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          const Icon(
                            Icons.info_outline,
                            size: 14,
                            color: BoMIScanPage.primaryGreen,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              unconfirmedCount > 0
                                  ? 'Tick the checkbox on unmatched item(s) to confirm manual match'
                                  : 'Stock updates only after approved',
                              style: inter(
                                11,
                                w: FontWeight.w500,
                                c: Colors.grey.shade600,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: unconfirmedCount > 0
                              ? BoMIScanPage.lightOrange
                              : BoMIScanPage.lightGreen,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.donut_large_rounded,
                              color: unconfirmedCount > 0
                                  ? BoMIScanPage.warningOrange
                                  : BoMIScanPage.primaryGreen,
                              size: 22,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'AI Confidence: ${(_confidence * 100).round()}%',
                                    style: inter(
                                      12,
                                      w: FontWeight.w700,
                                      c: unconfirmedCount > 0
                                          ? BoMIScanPage.warningOrange
                                          : BoMIScanPage.primaryGreen,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    unconfirmedCount > 0
                                        ? '$unconfirmedCount unmatched item(s) need manual confirmation.'
                                        : 'All items are matched or manually confirmed.',
                                    style: inter(
                                      11,
                                      c: unconfirmedCount > 0
                                          ? BoMIScanPage.warningOrange
                                          : BoMIScanPage.primaryGreen
                                                .withValues(alpha: 0.85),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 18),

                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: _isApproving
                                  ? null
                                  : _showEditLinesSheet,
                              icon: const Icon(Icons.edit_outlined, size: 18),
                              label: const Text('Edit lines'),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: BoMIScanPage.primaryGreen,
                                side: const BorderSide(
                                  color: BoMIScanPage.primaryGreen,
                                  width: 1,
                                ),
                                padding: const EdgeInsets.symmetric(
                                  vertical: 13,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: FilledButton.icon(
                              onPressed:
                                  _isApproving ||
                                      _draftItems.isEmpty ||
                                      unconfirmedCount > 0
                                  ? null
                                  : _approveAndUpdateDatabase,
                              icon: _isApproving
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: kWhite,
                                      ),
                                    )
                                  : const Icon(Icons.check, size: 18),
                              label: Text(
                                _isApproving
                                    ? 'Updating...'
                                    : 'Approve & update',
                              ),
                              style: FilledButton.styleFrom(
                                backgroundColor: BoMIScanPage.primaryGreen,
                                foregroundColor: kWhite,
                                padding: const EdgeInsets.symmetric(
                                  vertical: 13,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DraftItemRow extends StatelessWidget {
  final _DraftEntryItem item;
  final ValueChanged<bool> onToggleConfirm;

  const _DraftItemRow({required this.item, required this.onToggleConfirm});

  @override
  Widget build(BuildContext context) {
    final subtitleParts = <String>[
      if (item.batchNumber != null && item.batchNumber!.isNotEmpty)
        'Batch: ${item.batchNumber}',
      if (item.expiryDate != null && item.expiryDate!.isNotEmpty)
        'Exp: ${item.expiryDate}',
    ];

    final needsAttention = item.isUnmatched && !item.isManuallyConfirmed;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox(
          width: 28,
          height: 28,
          child: Checkbox(
            value: item.isManuallyConfirmed,
            activeColor: BoMIScanPage.primaryGreen,
            side: BorderSide(
              color: needsAttention
                  ? BoMIScanPage.warningOrange
                  : Colors.grey.shade400,
              width: 1.5,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(5),
            ),
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            onChanged: (val) => onToggleConfirm(val ?? false),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => onToggleConfirm(!item.isManuallyConfirmed),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        item.name,
                        style: inter(
                          13,
                          w: FontWeight.w500,
                          c: needsAttention
                              ? BoMIScanPage.warningOrange
                              : Colors.black87,
                        ),
                      ),
                    ),
                    if (needsAttention) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: BoMIScanPage.lightOrange,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          'Unmatched',
                          style: inter(
                            9,
                            w: FontWeight.w700,
                            c: BoMIScanPage.warningOrange,
                          ),
                        ),
                      ),
                    ] else if (item.isUnmatched &&
                        item.isManuallyConfirmed) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: BoMIScanPage.lightGreen,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          'Confirmed',
                          style: inter(
                            9,
                            w: FontWeight.w700,
                            c: BoMIScanPage.primaryGreen,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                if (subtitleParts.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitleParts.join(' • '),
                    style: inter(10.5, c: Colors.grey.shade600),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          'x${item.quantity}',
          style: inter(13, w: FontWeight.w700, c: Colors.black87),
        ),
      ],
    );
  }
}
