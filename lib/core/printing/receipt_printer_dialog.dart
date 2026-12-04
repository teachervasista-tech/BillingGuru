import 'dart:typed_data';

import 'package:billing_guru/core/currency/currency.dart';
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../features/checkout/domain/sale.dart';
import '../config/app_platform.dart';
import 'receipt_logo.dart';
import 'receipt_paper_size.dart';
import 'receipt_printer_service.dart';
import 'receipt_template.dart';

typedef PrinterLoader = Future<List<Printer>> Function();

Future<List<Printer>> _listSystemPrinters() => Printing.listPrinters();

/// Resolves to true when the receipt was printed.
Future<bool> showReceiptPrintDialog(
  BuildContext context, {
  required Sale sale,
  required AppCurrency currency,
  required ReceiptTemplate template,
  required String businessDetails,
  Uint8List? logo,
  ReceiptPaperSize paperSize = ReceiptPaperSize.threeInch,
  PrinterLoader printerLoader = _listSystemPrinters,
}) {
  final receipt = ReceiptFormatter.format(
    sale,
    currency,
    template: template,
    businessDetails: businessDetails,
    showLogoPlaceholder: logo == null,
    paperSize: paperSize,
  );

  return showDialog<bool>(
    context: context,
    builder: (context) => _ReceiptPrintDialog(
      title: 'Print receipt (${template.label})',
      receipt: receipt,
      logo: logo,
      paperSize: paperSize,
      printerLoader: printerLoader,
    ),
  ).then((printed) => printed ?? false);
}

/// Prints plain text (e.g. a day-close report) on the receipt printer, with
/// an optional QR code under it (e.g. a UPI payment link on a pre-bill).
Future<bool> showTextPrintDialog(
  BuildContext context, {
  required String title,
  required String text,
  String? qrData,
  String? qrCaption,
  ReceiptPaperSize paperSize = ReceiptPaperSize.threeInch,
  PrinterLoader printerLoader = _listSystemPrinters,
}) {
  return showDialog<bool>(
    context: context,
    builder: (context) => _ReceiptPrintDialog(
      title: title,
      receipt: text,
      logo: null,
      qrData: qrData,
      qrCaption: qrCaption,
      paperSize: paperSize,
      printerLoader: printerLoader,
    ),
  ).then((printed) => printed ?? false);
}

/// Receipt-roll PDF of [text] in a monospaced font, with an optional logo
/// above and QR code below.
Future<Uint8List> buildTextReceiptPdf(
  String text, {
  required ReceiptPaperSize paperSize,
  Uint8List? logo,
  String? qrData,
  String? qrCaption,
}) async {
  final doc = pw.Document();
  pw.MemoryImage? logoImage;
  if (logo != null) {
    try {
      logoImage = pw.MemoryImage(logo);
    } catch (_) {
      logoImage = null;
    }
  }
  // Printer drivers handle a fixed page height better than the unbounded
  // roll format.
  final lines = '\n'.allMatches(text).length + 1;
  final height =
      lines * 11.0 +
      (logoImage != null ? 76 : 0) +
      (qrData != null ? 150 : 0) +
      48;
  doc.addPage(
    pw.Page(
      pageFormat: PdfPageFormat(paperSize.printableWidth, height),
      margin: pw.EdgeInsets.symmetric(
        horizontal: paperSize.horizontalMargin,
        vertical: 16,
      ),
      build: (_) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          if (logoImage != null)
            pw.Center(
              child: pw.Padding(
                padding: const pw.EdgeInsets.only(bottom: 8),
                child: pw.Image(logoImage, height: 60),
              ),
            ),
          pw.Text(
            text,
            style: pw.TextStyle(
              font: pw.Font.courierBold(),
              fontSize: paperSize.fontSize,
            ),
          ),
          if (qrData != null)
            pw.Center(
              child: pw.Padding(
                padding: const pw.EdgeInsets.only(top: 8),
                child: pw.Column(
                  children: [
                    pw.BarcodeWidget(
                      barcode: pw.Barcode.qrCode(),
                      data: qrData,
                      width: 110,
                      height: 110,
                    ),
                    if (qrCaption != null)
                      pw.Padding(
                        padding: const pw.EdgeInsets.only(top: 4),
                        child: pw.Text(
                          qrCaption,
                          style: pw.TextStyle(
                            font: pw.Font.courierBold(),
                            fontSize: paperSize.fontSize,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    ),
  );
  return doc.save();
}

/// Prints [text] on the printer called [printerName] without asking (e.g.
/// kitchen tickets). False when the printer is not found or printing failed.
Future<bool> printTextDirect(
  String printerName,
  String text, {
  ReceiptPaperSize paperSize = ReceiptPaperSize.threeInch,
  String jobName = 'Ticket',
  PrinterLoader printerLoader = _listSystemPrinters,
}) async {
  try {
    final printers = await printerLoader();
    final printer = printers.where((p) => p.name == printerName).firstOrNull;
    if (printer == null) return false;
    final bytes = await buildTextReceiptPdf(text, paperSize: paperSize);
    return await Future.value(
      Printing.directPrintPdf(
        printer: printer,
        onLayout: (_) async => bytes,
        name: jobName,
        format: paperSize.pageFormat,
        usePrinterSettings: true,
      ),
    ).timeout(const Duration(seconds: 15));
  } catch (error) {
    debugPrint('Direct print to $printerName failed: $error');
    return false;
  }
}

/// Names of the printers on this computer (empty where they cannot be
/// listed, e.g. Android).
Future<List<String>> listPrinterNames() async {
  try {
    return [for (final p in await _listSystemPrinters()) p.name];
  } catch (_) {
    return const [];
  }
}

class _ReceiptPrintDialog extends StatefulWidget {
  const _ReceiptPrintDialog({
    required this.title,
    required this.receipt,
    required this.logo,
    required this.paperSize,
    required this.printerLoader,
    this.qrData,
    this.qrCaption,
  });

  final String title;
  final String receipt;
  final Uint8List? logo;
  final String? qrData;
  final String? qrCaption;
  final ReceiptPaperSize paperSize;
  final PrinterLoader printerLoader;

  @override
  State<_ReceiptPrintDialog> createState() => _ReceiptPrintDialogState();
}

class _ReceiptPrintDialogState extends State<_ReceiptPrintDialog> {
  List<Printer> _printers = const [];
  Printer? _selected;
  bool _loading = true;
  bool _printing = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadPrinters();
  }

  Future<void> _loadPrinters() async {
    try {
      final printers = await widget.printerLoader();
      if (!mounted) return;
      setState(() {
        _printers = printers;
        _selected =
            printers.where((p) => p.isDefault).firstOrNull ??
            printers.firstOrNull;
        _loading = false;
      });
    } catch (error) {
      // Some platforms (e.g. Android) cannot list printers and throw a
      // platform error; the user only needs to know none was found.
      debugPrint('Printer detection failed: $error');
      if (!mounted) return;
      setState(() {
        _printers = const [];
        _selected = null;
        _loading = false;
      });
    }
  }

  Future<List<int>> _buildPdf(PdfPageFormat format) => buildTextReceiptPdf(
    widget.receipt,
    paperSize: widget.paperSize,
    logo: widget.logo,
    qrData: widget.qrData,
    qrCaption: widget.qrCaption,
  );

  Future<void> _print() async {
    final printer = _selected;
    if (printer == null) return;
    setState(() {
      _printing = true;
      _error = null;
    });
    try {
      Future<Uint8List> layout(PdfPageFormat format) async =>
          Uint8List.fromList(await _buildPdf(format));

      var ok = false;
      try {
        // On Windows the plugin never completes the future when the driver
        // rejects the custom paper size, so use the printer's own settings
        // and a timeout instead of waiting forever.
        ok = await Future.value(
          Printing.directPrintPdf(
            printer: printer,
            onLayout: layout,
            name: 'Receipt',
            format: widget.paperSize.pageFormat,
            usePrinterSettings: true,
          ),
        ).timeout(const Duration(seconds: 15));
      } catch (_) {
        ok = false;
      }
      // Fall back to the operating system print dialog if direct printing fails.
      if (!ok) {
        ok = await Printing.layoutPdf(
          onLayout: layout,
          name: 'Receipt',
          format: widget.paperSize.pageFormat,
        );
      }
      if (!mounted) return;
      if (ok) {
        Navigator.of(context).pop(true);
        return;
      }
      setState(() => _error = 'The receipt was not printed.');
    } catch (error) {
      if (mounted) setState(() => _error = 'Unable to print: $error');
    } finally {
      if (mounted) setState(() => _printing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440, maxHeight: 560),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_loading)
              const LinearProgressIndicator()
            else if (_printers.isEmpty)
              PrinterWarning(
                'No printer was found on this ${AppPlatform.deviceNoun}. '
                'Connect a printer and open this dialog again.',
              )
            else
              DropdownButtonFormField<Printer>(
                key: ValueKey(_selected?.url),
                initialValue: _selected,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Printer',
                  prefixIcon: Icon(Icons.print_outlined),
                ),
                items: [
                  for (final printer in _printers)
                    DropdownMenuItem(
                      value: printer,
                      child: Text(
                        printer.name,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (printer) => setState(() => _selected = printer),
              ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            const SizedBox(height: 12),
            Flexible(
              child: ReceiptPreview(receipt: widget.receipt, logo: widget.logo),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
        FilledButton.icon(
          onPressed: _selected == null || _printing ? null : _print,
          icon: const Icon(Icons.print),
          label: const Text('Print'),
        ),
      ],
    );
  }
}

/// Amber warning panel, e.g. when no printer is found. Colours are fixed
/// (not from the theme) so it always reads as a warning, with text contrast
/// above WCAG AA.
class PrinterWarning extends StatelessWidget {
  const PrinterWarning(this.message, {super.key});

  final String message;

  static const background = Color(0xFFFFF4D6);
  static const border = Color(0xFFF0B429);
  static const foreground = Color(0xFF6B4400);

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('printerWarning'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: background,
        border: Border.all(color: border),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.warning_amber_rounded, color: foreground),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                color: foreground,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
