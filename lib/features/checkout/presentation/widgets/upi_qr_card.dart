import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../domain/payment_option.dart';

/// QR code the customer scans with any UPI app; the amount is filled in.
class UpiQrCard extends StatelessWidget {
  const UpiQrCard({
    required this.upiId,
    required this.payeeName,
    required this.amountCents,
    required this.amountLabel,
    super.key,
  });

  final String upiId;
  final String payeeName;
  final int amountCents;
  final String amountLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final uri = upiPaymentUri(
      upiId: upiId,
      payeeName: payeeName,
      amountCents: amountCents,
      note: payeeName,
    );
    return Card(
      key: const Key('upiQrCard'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Text(
              'Scan to pay $amountLabel',
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 12),
            Container(
              color: Colors.white,
              padding: const EdgeInsets.all(8),
              child: QrImageView(
                data: uri,
                size: 200,
                backgroundColor: Colors.white,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              upiId,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Check the payment arrived on your phone before you finish.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}
