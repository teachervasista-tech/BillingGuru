import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../app/widgets/section_card.dart';
import '../../../../core/sync/sync_client.dart';
import '../../../../core/sync/sync_providers.dart';
import 'pair_with_pc.dart';

/// Phone: Settings → Sync. Pairing with the shop PC and what is waiting to
/// be sent.
class PhoneSyncTab extends ConsumerWidget {
  const PhoneSyncTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final client = ref.watch(syncClientProvider);
    return ValueListenableBuilder<SyncClientStatus>(
      valueListenable: client.status,
      builder: (context, status, _) {
        final pairing = status.pairing;
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (pairing == null || pairing.revoked)
              SectionCard(
                title: 'Pair with your PC',
                description:
                    'Keep all your data on the shop PC. Sales and products '
                    'made here are sent to the PC, and this phone gets the '
                    'PC\'s users, products and prices. On the PC open '
                    'Settings → Phone pairing, then scan the code shown there.',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (pairing?.revoked ?? false) ...[
                      Text(
                        'The PC unpaired this phone. Pair again to continue.',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    FilledButton.icon(
                      onPressed: () => pairWithPc(context, ref),
                      icon: const Icon(Icons.qr_code_scanner),
                      label: const Text('Pair with your PC'),
                    ),
                    if (status.pending > 0) ...[
                      const SizedBox(height: 12),
                      Text(
                        '${status.pending} change(s) are kept on this phone '
                        'and will be sent after pairing.',
                      ),
                    ],
                  ],
                ),
              )
            else
              SectionCard(
                title: pairing.shopName.isEmpty ? 'Shop PC' : pairing.shopName,
                description:
                    'PC ${pairing.host} · this phone numbers its invoices '
                    '${pairing.invoicePrefix}…',
                child: _PairedBody(status: status, client: client),
              ),
            if (status.failed > 0) ...[
              const SizedBox(height: 16),
              _FailedCard(client: client, count: status.failed),
            ],
          ],
        );
      },
    );
  }
}

class _PairedBody extends StatelessWidget {
  const _PairedBody({required this.status, required this.client});

  final SyncClientStatus status;
  final SyncClient client;

  Future<void> _unpair(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Unpair from the PC?'),
        content: const Text(
          'This phone stops sending sales to the PC. Data on this phone is '
          'kept, and anything not yet sent is sent if you pair again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Unpair'),
          ),
        ],
      ),
    );
    if (ok == true) await client.unpair();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final last = status.pairing?.lastSyncAt;
    final (icon, color, label) = switch (status.connected) {
      _ when status.syncing => (
        Icons.sync,
        theme.colorScheme.primary,
        'Syncing…',
      ),
      true => (Icons.cloud_done_outlined, Colors.green, 'Connected to the PC'),
      false => (
        Icons.cloud_off_outlined,
        theme.colorScheme.error,
        'PC not reachable',
      ),
      null => (Icons.sync, theme.disabledColor, 'Not synced yet'),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, color: color),
            const SizedBox(width: 8),
            Text(label, style: theme.textTheme.titleSmall),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          last == null
              ? 'Last sync: never'
              : 'Last sync: ${DateFormat('d MMM, HH:mm:ss').format(last)}',
        ),
        Text(
          status.pending == 0
              ? 'Everything has been sent.'
              : '${status.pending} change(s) waiting to be sent.',
        ),
        if (status.message != null) ...[
          const SizedBox(height: 8),
          Text(status.message!, style: theme.textTheme.bodySmall),
        ],
        const SizedBox(height: 16),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: status.syncing
                  ? null
                  : () => unawaited(client.syncNow()),
              icon: const Icon(Icons.sync),
              label: const Text('Sync now'),
            ),
            OutlinedButton(
              onPressed: () => _unpair(context),
              child: const Text('Unpair'),
            ),
          ],
        ),
      ],
    );
  }
}

class _FailedCard extends StatelessWidget {
  const _FailedCard({required this.client, required this.count});

  final SyncClient client;
  final int count;

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      title: 'Not accepted by the PC ($count)',
      description:
          'Fix the cause on the PC (for example a short code or barcode '
          'already used by another product), then try again.',
      child: FutureBuilder<List<Map<String, Object?>>>(
        future: client.failedChanges(),
        builder: (context, snapshot) {
          final rows = snapshot.data ?? const [];
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final row in rows.take(20))
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.error_outline),
                  title: Text(_kindLabel(row['kind'] as String? ?? '')),
                  subtitle: Text(row['error'] as String? ?? ''),
                ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 12,
                children: [
                  FilledButton(
                    onPressed: () => unawaited(client.retryFailed()),
                    child: const Text('Try again'),
                  ),
                  TextButton(
                    onPressed: () => _discard(context),
                    child: const Text('Discard'),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _discard(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Discard these changes?'),
        content: const Text(
          "They stay on this phone but will never reach the PC, so the PC's "
          "sales and stock will not include them.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    if (ok == true) await client.discardFailed();
  }

  static String _kindLabel(String kind) => switch (kind) {
    'sale' => 'Sale',
    'return' => 'Return',
    'void' => 'Voided sale',
    'product' => 'Product',
    'stock' => 'Stock adjustment',
    'customer' => 'Customer',
    _ => kind,
  };
}
