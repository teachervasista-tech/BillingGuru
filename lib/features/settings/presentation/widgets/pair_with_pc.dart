import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/data_refresh.dart';
import '../../../../app/widgets/qr_scan_sheet.dart';
import '../../../../core/sync/sync_client.dart';
import '../../../../core/sync/sync_pairing.dart';
import '../../../../core/sync/sync_providers.dart';

/// Phone: scan the PC's pairing QR, pair, and load the PC's users and
/// products. True when paired.
Future<bool> pairWithPc(BuildContext context, WidgetRef ref) async {
  final raw = await showQrScanSheet(
    context,
    title: 'Scan the QR on the PC',
    hint:
        'On the PC open Settings → Phone pairing. Keep this phone on the '
        'same Wi-Fi as the PC.',
    accept: (value) => PairingQr.parse(value) != null,
  );
  if (raw == null || !context.mounted) return false;
  final qr = PairingQr.parse(raw)!;

  final name = await _askName(context);
  if (name == null || !context.mounted) return false;

  final navigator = Navigator.of(context, rootNavigator: true);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const AlertDialog(
      content: Row(
        children: [
          CircularProgressIndicator(),
          SizedBox(width: 20),
          Expanded(
            child: Text('Pairing and loading users and products from the PC…'),
          ),
        ],
      ),
    ),
  );
  try {
    final pairing = await ref
        .read(syncClientProvider)
        .pair(qr, deviceName: name);
    navigator.pop();
    refreshDataProviders(ref);
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            'Paired with ${pairing.shopName.isEmpty ? 'the PC' : pairing.shopName}. '
            'Sign in with your usual user ID and password.',
          ),
        ),
      );
    }
    return true;
  } catch (error) {
    navigator.pop();
    if (context.mounted) {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Could not pair'),
          content: Text(
            error is SyncPairException
                ? error.message
                : 'Pairing failed: $error',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('OK'),
            ),
          ],
        ),
      );
    }
    return false;
  }
}

Future<String?> _askName(BuildContext context) {
  final controller = TextEditingController(text: 'Counter phone');
  return showDialog<String>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Name this phone'),
      content: TextField(
        controller: controller,
        autofocus: true,
        decoration: const InputDecoration(
          labelText: 'Shown on the PC',
          hintText: 'e.g. Counter phone',
        ),
        onSubmitted: (value) => Navigator.of(dialogContext).pop(value.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () =>
              Navigator.of(dialogContext).pop(controller.text.trim()),
          child: const Text('Pair'),
        ),
      ],
    ),
  );
}
