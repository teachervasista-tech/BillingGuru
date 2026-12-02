import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

/// Camera sheet that returns the first scanned code [accept] agrees with,
/// or null if the sheet was closed.
Future<String?> showQrScanSheet(
  BuildContext context, {
  required String title,
  bool Function(String value)? accept,
  String? hint,
}) {
  var done = false;
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    builder: (sheetContext) {
      return SizedBox(
        height: MediaQuery.of(context).size.height * 0.75,
        child: Column(
          children: [
            AppBar(
              title: Text(title),
              leading: IconButton(
                tooltip: 'Close',
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.of(sheetContext).pop(),
              ),
            ),
            if (hint != null)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(hint, textAlign: TextAlign.center),
              ),
            Expanded(
              child: MobileScanner(
                onDetect: (capture) {
                  if (done) return;
                  final value = capture.barcodes.firstOrNull?.rawValue?.trim();
                  if (value == null || value.isEmpty) return;
                  if (accept != null && !accept(value)) return;
                  done = true;
                  Navigator.of(sheetContext).pop(value);
                },
              ),
            ),
          ],
        ),
      );
    },
  );
}
