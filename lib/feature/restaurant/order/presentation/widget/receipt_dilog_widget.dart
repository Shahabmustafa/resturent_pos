import 'dart:typed_data';
import 'package:resturent_application/core/constants/app_info.dart';
import 'package:resturent_application/core/constants/app_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../../../pos_and_order/presentation/widget/till_dialog.dart';
import 'package:resturent_application/feature/restaurant/setup/pos_setup.dart';
import '../../../../../core/constants/app_colors.dart';
import '../../../pos_and_order/data/model/order_model.dart';
import '../../../setting/data/model/branch_setting_model.dart';
import '../../../setting/data/model/receipt_settings_model.dart';
import '../../../setting/presentation/provider/receipt_settings_provider.dart';
import 'package:resturent_application/core/constants/currency.dart';

// ── Font cache — downloaded once, then served from memory ────────────────────
pw.Font? _cachedRegular;
pw.Font? _cachedBold;

Future<(pw.Font, pw.Font)> _getFonts() async {
  _cachedRegular ??= await PdfGoogleFonts.notoSansRegular();
  _cachedBold ??= await PdfGoogleFonts.notoSansBold();
  return (_cachedRegular!, _cachedBold!);
}

class ReceiptPrintDialog extends ConsumerStatefulWidget {
  final OrderModel order;
  const ReceiptPrintDialog({super.key, required this.order});

  @override
  ConsumerState<ReceiptPrintDialog> createState() => _ReceiptPrintDialogState();
}

class _ReceiptPrintDialogState extends ConsumerState<ReceiptPrintDialog> {
  bool _printing = false;

  @override
  Widget build(BuildContext context) {
    final settingsState = ref.watch(receiptSettingsProvider);
    final settings = settingsState.settings;
    final branchAsync = ref.watch(receiptBranchProvider);
    final branch = branchAsync.value;

    return TillDialog(
      title: 'Receipt — ${widget.order.orderNumber}',
      width: 420,
      child: settingsState.loading
          ? const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: CircularProgressIndicator(color: kPrimary)),
            )
          : Center(
              child: _ReceiptPreview(
                order: widget.order,
                settings: settings,
                branch: branch,
              ),
            ),
      actions: [
        TillButton(
          label: 'CLOSE',
          icon: AppIcons.closeRounded,
          color: const Color(0xFFB5525A),
          onTap: () => Navigator.pop(context),
        ),
        TillButton(
          label: _printing ? 'PREPARING...' : 'PRINT RECEIPT',
          icon: AppIcons.printRounded,
          color: const Color(0xFF4CA67A),
          onTap: (settings == null || _printing)
              ? null
              : () async {
                  setState(() => _printing = true);
                  try {
                    await _printReceipt(
                      readPosSetup(context).printerUrl,
                      widget.order,
                      settings,
                      branch,
                    );
                  } finally {
                    if (mounted) setState(() => _printing = false);
                  }
                },
        ),
      ],
    );
  }

  /// The receipt still prints when the logo can't be downloaded — just without it.
  static Future<pw.ImageProvider?> _loadLogo(String url) async {
    try {
      return await networkImage(url);
    } catch (_) {
      return null;
    }
  }

  static Future<bool> _printReceipt(
    String printerUrl,
    OrderModel order,
    ReceiptSettings s,
    BranchModel? branch, {
    bool silent = false,
  }) async {
    final doc = pw.Document();

    // FIX: load fonts + logo in parallel (uses the cache too)
    final hasLogo = s.showLogo && s.logoUrl != null && s.logoUrl!.isNotEmpty;
    final results = await Future.wait([
      _getFonts(),
      if (hasLogo) _loadLogo(s.logoUrl!) else Future.value(null),
    ]);

    final (regularFont, boldFont) = results[0] as (pw.Font, pw.Font);
    pw.MemoryImage? logoImage;
    try {
      if (hasLogo && results[1] != null) {
        logoImage = results[1] as pw.MemoryImage;
      }
    } catch (_) {}

    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat(
          // Printable width of an 80mm paper roll (72mm) so the content is centred, not
          // pushed to the left edge.
          72 * PdfPageFormat.mm,
          double.infinity,
          marginAll: 3 * PdfPageFormat.mm,
        ),
        theme: pw.ThemeData.withFont(base: regularFont, bold: boldFont),
        build: (pw.Context ctx) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.center,
          children: [
            if (logoImage != null) ...[
              pw.Image(
                logoImage,
                width: 42,
                height: 42,
                fit: pw.BoxFit.contain,
              ),
              pw.SizedBox(height: 6),
            ],
            pw.Text(
              branch?.restaurantName.isNotEmpty == true
                  ? branch!.restaurantName
                  : kAppName,
              style: pw.TextStyle(
                fontSize: 14,
                fontWeight: pw.FontWeight.bold,
                letterSpacing: 0.5,
              ),
            ),
            if ((branch?.address ?? '').isNotEmpty) ...[
              pw.SizedBox(height: 2),
              pw.Text(
                branch!.address,
                style: const pw.TextStyle(
                  fontSize: 9.5,
                  color: PdfColors.black,
                ),
                textAlign: pw.TextAlign.center,
              ),
            ],
            if ((branch?.phone ?? '').isNotEmpty) ...[
              pw.SizedBox(height: 1),
              pw.Text(
                branch!.phone,
                style: const pw.TextStyle(
                  fontSize: 9.5,
                  color: PdfColors.black,
                ),
                textAlign: pw.TextAlign.center,
              ),
            ],
            if (s.headerNote.isNotEmpty) ...[
              pw.SizedBox(height: 2),
              pw.Text(
                s.headerNote,
                style: const pw.TextStyle(
                  fontSize: 9.5,
                  color: PdfColors.black,
                ),
                textAlign: pw.TextAlign.center,
              ),
            ],
            pw.SizedBox(height: 8),
            _dashedDivider(),
            pw.SizedBox(height: 6),

            // Order info
            _pdfRow('Order #', order.orderNumber, boldValue: true),
            if (order.tableNumber.isNotEmpty)
              _pdfRow('Table', order.tableNumber),
            if (order.customerName.isNotEmpty)
              _pdfRow('Customer', order.customerName),
            if (order.customerPhone.isNotEmpty)
              _pdfRow('Phone', order.customerPhone),
            if (order.deliveryAddress.isNotEmpty)
              _pdfRow('Address', order.deliveryAddress),
            _pdfRow('Type', order.printType),
            _pdfRow('Payment', order.paymentMethod),
            _pdfRow('Date', _formatDate(order.createdAt)),
            pw.SizedBox(height: 6),
            _dashedDivider(),
            pw.SizedBox(height: 6),

            // Items header
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  'ITEM',
                  style: pw.TextStyle(
                    fontSize: 9.5,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColors.black,
                  ),
                ),
                pw.Text(
                  'AMOUNT',
                  style: pw.TextStyle(
                    fontSize: 9.5,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColors.black,
                  ),
                ),
              ],
            ),
            pw.SizedBox(height: 4),

            // Items
            ...order.items.map(
              (item) => pw.Padding(
                padding: const pw.EdgeInsets.symmetric(vertical: 3),
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Row(
                      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                      children: [
                        pw.Expanded(
                          child: pw.Text(
                            item.itemName,
                            style: const pw.TextStyle(fontSize: 10.5),
                          ),
                        ),
                        pw.Text(
                          formatMoney(item.totalPrice),
                          style: pw.TextStyle(
                            fontSize: 10.5,
                            fontWeight: pw.FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    pw.Text(
                      '${item.qty} x ${formatMoney(item.totalPrice / item.qty)}'
                      '${item.size.isNotEmpty ? '  •  ${item.size}' : ''}',
                      style: const pw.TextStyle(
                        fontSize: 9.5,
                        color: PdfColors.black,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            pw.SizedBox(height: 4),
            _dashedDivider(),
            pw.SizedBox(height: 6),

            // Order type, shown above the price
            pw.Center(
              child: pw.Container(
                padding: const pw.EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 3,
                ),
                decoration: pw.BoxDecoration(
                  border: pw.Border.all(width: 1, color: PdfColors.black),
                ),
                child: pw.Text(
                  order.typeBanner,
                  style: pw.TextStyle(
                    fontSize: 12,
                    fontWeight: pw.FontWeight.bold,
                    letterSpacing: 1,
                  ),
                ),
              ),
            ),
            pw.SizedBox(height: 6),

            // Bill
            _pdfRow('Subtotal', formatMoney(order.subtotal)),
            if (order.discountAmt > 0)
              _pdfRow('Discount', '- ${formatMoney(order.discountAmt)}'),
            if (s.showTaxBreakdown)
              _pdfRow(
                'Tax (${order.taxPct.toStringAsFixed(0)}%)',
                formatMoney(order.taxAmt),
              ),
            if (order.deliveryFee > 0)
              _pdfRow('Delivery charge', formatMoney(order.deliveryFee)),
            pw.SizedBox(height: 6),
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(vertical: 6),
              decoration: const pw.BoxDecoration(
                border: pw.Border(
                  top: pw.BorderSide(width: 1, color: PdfColors.black),
                  bottom: pw.BorderSide(width: 1, color: PdfColors.black),
                ),
              ),
              child: pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text(
                    'TOTAL',
                    style: pw.TextStyle(
                      fontSize: 12,
                      fontWeight: pw.FontWeight.bold,
                      letterSpacing: 0.5,
                    ),
                  ),
                  pw.Text(
                    formatMoney(order.total),
                    style: pw.TextStyle(
                      fontSize: 12,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
            pw.SizedBox(height: 8),

            // Payment status
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(
                horizontal: 8,
                vertical: 3,
              ),
              decoration: pw.BoxDecoration(
                border: pw.Border.all(width: 0.7, color: PdfColors.black),
                borderRadius: pw.BorderRadius.circular(3),
              ),
              child: pw.Text(
                order.paymentStatus.toUpperCase(),
                style: pw.TextStyle(
                  fontSize: 9.5,
                  fontWeight: pw.FontWeight.bold,
                  letterSpacing: 0.5,
                ),
              ),
            ),
            if (s.showCashierName) ...[
              pw.SizedBox(height: 6),
              pw.Text(
                'Cashier: ${branch?.name ?? 'N/A'}',
                style: const pw.TextStyle(
                  fontSize: 9.5,
                  color: PdfColors.black,
                ),
              ),
            ],
            pw.SizedBox(height: 10),

            if (s.showHalal && s.halalNote.isNotEmpty) ...[
              pw.Text(
                s.halalNote,
                style: pw.TextStyle(
                  fontSize: 11,
                  fontWeight: pw.FontWeight.bold,
                ),
                textAlign: pw.TextAlign.center,
              ),
              pw.SizedBox(height: 4),
            ],
            if (s.footerText.isNotEmpty)
              pw.Text(
                s.footerText,
                style: pw.TextStyle(
                  fontSize: 10,
                  fontStyle: pw.FontStyle.italic,
                ),
                textAlign: pw.TextAlign.center,
              ),
            // Blank feed after the footer: the printer's cutter sits a few cm
            // below the print head, so without this the slip is cut before the
            // total / UNPAID / thank-you lines come out.
            pw.SizedBox(height: 45 * PdfPageFormat.mm),
            // Visible end marker: some drivers trim trailing blank space, which
            // pulls the cut back into the content. A printed line stops that.
            _dashedDivider(),
            pw.SizedBox(height: 2 * PdfPageFormat.mm),
          ],
        ),
      ),
    );

    // FIX: sharePdf is faster on web — layoutPdf was slow through the browser print dialog
    final bytes = await doc.save();
    // Prints straight to the ticked printer; with none ticked it finds the
    // thermal / default printer itself so the PDF viewer never opens.
    final printer = await _resolvePrinter(printerUrl);
    if (printer != null) {
      try {
        // directPrintPdf defaults to an A4 job. The driver then paginates /
        // cuts by A4 length, so the slip is cut mid-receipt or not cut at all.
        // Send the job with the receipt's real size so one slip = one page.
        final printed = await Printing.directPrintPdf(
          printer: printer,
          name: 'receipt_${order.orderNumber.replaceAll('#', '')}',
          format: _pdfPageSize(bytes),
          dynamicLayout: false,
          onLayout: (_) async => bytes,
        );
        if (printed) return true;
        debugPrint('Printer ${printer.name} did not accept the job');
      } catch (e) {
        debugPrint('Direct print to ${printer.name} failed: $e');
      }
    } else {
      debugPrint('No printer found — add the printer in macOS System Settings');
    }
    // Automatic printing never opens a dialog.
    if (silent) return false;
    // No usable printer: let the user pick one in the system print dialog.
    return Printing.layoutPdf(
      name: 'receipt_${order.orderNumber.replaceAll('#', '')}',
      onLayout: (_) async => bytes,
    );
  }

  /// Reads the page size (points) back from the generated PDF, because the
  /// receipt page has an unbounded height that is only known after layout.
  static PdfPageFormat _pdfPageSize(Uint8List bytes) {
    final text = String.fromCharCodes(bytes);
    final m = RegExp(
      r'/MediaBox\s*\[\s*[\d.]+\s+[\d.]+\s+([\d.]+)\s+([\d.]+)\s*\]',
    ).firstMatch(text);
    if (m == null) {
      return PdfPageFormat(72 * PdfPageFormat.mm, 200 * PdfPageFormat.mm);
    }
    return PdfPageFormat(
      double.parse(m.group(1)!),
      double.parse(m.group(2)!),
    );
  }

  static final _virtualPrinter = RegExp(
    r'pdf|onenote|xps|fax|virtual|snagit',
    caseSensitive: false,
  );

  /// The printer to use: the one chosen in POS Setup, otherwise the system
  /// default, otherwise the first physical printer (thermal printers first).
  static Future<Printer?> _resolvePrinter(String printerUrl) async {
    if (printerUrl.isNotEmpty) return Printer(url: printerUrl);
    try {
      final all = await Printing.listPrinters();
      final real = all.where((p) => !_virtualPrinter.hasMatch(p.name)).toList();
      final thermal = real.where(
        (p) => RegExp(
          r'xp-?80|thermal|pos|receipt',
          caseSensitive: false,
        ).hasMatch(p.name),
      );
      if (thermal.isNotEmpty) return thermal.first;
      final def = real.where((p) => p.isDefault);
      if (def.isNotEmpty) return def.first;
      if (real.isNotEmpty) return real.first;
    } catch (_) {}
    return null;
  }

  static pw.Widget _pdfRow(
    String label,
    String value, {
    bool boldValue = false,
  }) => pw.Padding(
    padding: const pw.EdgeInsets.symmetric(vertical: 1.5),
    child: pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      children: [
        pw.Text(
          label,
          style: const pw.TextStyle(fontSize: 10, color: PdfColors.black),
        ),
        pw.SizedBox(width: 8),
        pw.Flexible(
          child: pw.Text(
            value,
            textAlign: pw.TextAlign.right,
            style: pw.TextStyle(
              fontSize: 10,
              fontWeight: boldValue ? pw.FontWeight.bold : pw.FontWeight.normal,
            ),
          ),
        ),
      ],
    ),
  );

  // Dashed line — reads better on thermal paper than a solid pw.Divider.
  static pw.Widget _dashedDivider() => pw.LayoutBuilder(
    builder: (ctx, constraints) {
      final width = constraints?.maxWidth ?? 180;
      const dashWidth = 3.0, gap = 2.0;
      final count = (width / (dashWidth + gap)).floor();
      return pw.Row(
        children: List.generate(
          count,
          (_) => pw.Container(
            width: dashWidth,
            height: 0.7,
            color: PdfColors.black,
            margin: const pw.EdgeInsets.only(right: gap),
          ),
        ),
      );
    },
  );

  static String _formatDate(DateTime d) =>
      '${d.day}/${d.month}/${d.year} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

/// Prints [order] on the thermal printer picked in POS Setup > Print.
/// With [silent] it never opens a save dialog: if no printer is set up or the
/// print fails it returns false so the till keeps working.
Future<bool> printOrderReceipt(
  ProviderContainer container,
  OrderModel order, {
  bool silent = false,
}) async {
  try {
    final printerUrl = container.read(posSetupProvider).printerUrl;
    var settings = container.read(receiptSettingsProvider).settings;
    if (settings == null) {
      // Settings load lazily — fetch them if this is the first print.
      await container.read(receiptSettingsProvider.notifier).load();
      settings = container.read(receiptSettingsProvider).settings;
    }
    if (settings == null) return false;
    BranchModel? branch;
    try {
      branch = await container.read(receiptBranchProvider.future);
    } catch (_) {}
    return await _ReceiptPrintDialogState._printReceipt(
      printerUrl,
      order,
      settings,
      branch,
      silent: silent,
    );
  } catch (e, st) {
    debugPrint('printOrderReceipt failed: $e\n$st');
    return false;
  }
}

// ── Flutter Receipt Preview (in dialog) ──────────────────────────────────────

class _ReceiptPreview extends StatelessWidget {
  final OrderModel order;
  final ReceiptSettings? settings;
  final BranchModel? branch;
  const _ReceiptPreview({
    required this.order,
    required this.settings,
    required this.branch,
  });

  Color _statusColor(String status) => kPrimary;

  @override
  Widget build(BuildContext context) {
    final s = settings;
    return Container(
      width: 250,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(4),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.10),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: CustomPaint(
        painter: _ZigzagEdgePainter(),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 22),
          child: Column(
            children: [
              if (s?.showLogo == true &&
                  s?.logoUrl != null &&
                  s!.logoUrl!.isNotEmpty) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: Image.network(
                    s.logoUrl!,
                    width: 42,
                    height: 42,
                    fit: BoxFit.contain,
                  ),
                ),
                const SizedBox(height: 8),
              ],
              Text(
                branch?.restaurantName.isNotEmpty == true
                    ? branch!.restaurantName
                    : kAppName,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: Colors.black,
                  letterSpacing: 0.3,
                ),
              ),
              if ((branch?.address ?? '').isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  branch!.address,
                  style: const TextStyle(fontSize: 9.5, color: Colors.black45),
                  textAlign: TextAlign.center,
                ),
              ],
              if ((branch?.phone ?? '').isNotEmpty) ...[
                const SizedBox(height: 1),
                Text(
                  branch!.phone,
                  style: const TextStyle(fontSize: 9.5, color: Colors.black45),
                ),
              ],
              if (s != null && s.headerNote.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  s.headerNote,
                  style: const TextStyle(fontSize: 9.5, color: Colors.black45),
                  textAlign: TextAlign.center,
                ),
              ],
              const SizedBox(height: 10),
              const _DashedDivider(),
              const SizedBox(height: 8),
              _RRow(l: 'Order #', r: order.orderNumber, bold: true),
              if (order.tableNumber.isNotEmpty)
                _RRow(l: 'Table', r: order.tableNumber),
              if (order.customerName.isNotEmpty)
                _RRow(l: 'Customer', r: order.customerName),
              if (order.customerPhone.isNotEmpty)
                _RRow(l: 'Phone', r: order.customerPhone),
              if (order.deliveryAddress.isNotEmpty)
                _RRow(l: 'Address', r: order.deliveryAddress),
              _RRow(l: 'Type', r: order.printType),
              _RRow(l: 'Payment', r: order.paymentMethod),
              _RRow(
                l: 'Date',
                r: '${order.createdAt.day}/${order.createdAt.month}/${order.createdAt.year}',
              ),
              const SizedBox(height: 8),
              const _DashedDivider(),
              const SizedBox(height: 8),
              Row(
                children: const [
                  Text(
                    'ITEM',
                    style: TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w700,
                      color: Colors.black38,
                      letterSpacing: 0.3,
                    ),
                  ),
                  Spacer(),
                  Text(
                    'AMOUNT',
                    style: TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w700,
                      color: Colors.black38,
                      letterSpacing: 0.3,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              ...order.items.map(
                (item) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              item.itemName,
                              style: const TextStyle(
                                fontSize: 11,
                                color: Colors.black87,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          Text(
                            formatMoney(item.totalPrice),
                            style: const TextStyle(
                              fontSize: 11,
                              color: Colors.black87,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                      Text(
                        '${item.qty} x ${formatMoney(item.totalPrice / item.qty)}'
                        '${item.size.isNotEmpty ? '  •  ${item.size}' : ''}',
                        style: const TextStyle(
                          fontSize: 9.5,
                          color: Colors.black38,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 4),
              const _DashedDivider(),
              const SizedBox(height: 8),
              Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.black),
                  ),
                  child: Text(
                    order.typeBanner,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              _RRow(l: 'Subtotal', r: formatMoney(order.subtotal)),
              if (order.discountAmt > 0)
                _RRow(l: 'Discount', r: '- ${formatMoney(order.discountAmt)}'),
              if (s?.showTaxBreakdown == true)
                _RRow(
                  l: 'Tax (${order.taxPct.toStringAsFixed(0)}%)',
                  r: formatMoney(order.taxAmt),
                ),
              if (order.deliveryFee > 0)
                _RRow(l: 'Delivery charge', r: formatMoney(order.deliveryFee)),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(vertical: 10),
                decoration: const BoxDecoration(
                  border: Border(
                    top: BorderSide(color: Colors.black87, width: 1.2),
                    bottom: BorderSide(color: Colors.black87, width: 1.2),
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'TOTAL',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.4,
                      ),
                    ),
                    Text(
                      formatMoney(order.total),
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: _statusColor(
                    order.paymentStatus,
                  ).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: _statusColor(
                      order.paymentStatus,
                    ).withValues(alpha: 0.4),
                  ),
                ),
                child: Text(
                  order.paymentStatus.toUpperCase(),
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.4,
                    color: _statusColor(order.paymentStatus),
                  ),
                ),
              ),
              if (s?.showCashierName == true) ...[
                const SizedBox(height: 8),
                Text(
                  'Cashier: ${branch?.name ?? 'N/A'}',
                  style: const TextStyle(fontSize: 9.5, color: Colors.black45),
                ),
              ],
              if (s != null && s.showHalal && s.halalNote.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  s.halalNote,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: Colors.black,
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
              if (s != null && s.footerText.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  s.footerText,
                  style: const TextStyle(
                    fontSize: 10.5,
                    color: Colors.black54,
                    fontStyle: FontStyle.italic,
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// Dashed divider for the Flutter preview (matches the PDF's dashed rule)
class _DashedDivider extends StatelessWidget {
  const _DashedDivider();
  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const dashWidth = 4.0, gap = 3.0;
        final count = (constraints.maxWidth / (dashWidth + gap)).floor();
        return Row(
          children: List.generate(
            count,
            (_) => Container(
              width: dashWidth,
              height: 1,
              color: const Color(0xFFD8D8D8),
              margin: const EdgeInsets.only(right: gap),
            ),
          ),
        );
      },
    );
  }
}

// Perforated/zigzag bottom edge to mimic a torn thermal receipt strip
class _ZigzagEdgePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = Colors.white;
    const toothWidth = 10.0;
    final path = Path()..moveTo(0, 0);
    path.lineTo(size.width, 0);
    path.lineTo(size.width, size.height - 6);
    var x = size.width;
    var down = true;
    while (x > 0) {
      x -= toothWidth;
      path.lineTo(x, down ? size.height : size.height - 6);
      down = !down;
    }
    path.close();
    canvas.drawShadow(path, Colors.black26, 4, false);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _RRow extends StatelessWidget {
  final String l, r;
  final bool bold;
  const _RRow({required this.l, required this.r, this.bold = false});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2.5),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          l,
          style: TextStyle(
            fontSize: 11,
            color: Colors.black54,
            fontWeight: bold ? FontWeight.w700 : FontWeight.normal,
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            r,
            textAlign: TextAlign.right,
            style: TextStyle(
              fontSize: 11,
              color: Colors.black,
              fontWeight: bold ? FontWeight.w700 : FontWeight.w600,
            ),
          ),
        ),
      ],
    ),
  );
}
