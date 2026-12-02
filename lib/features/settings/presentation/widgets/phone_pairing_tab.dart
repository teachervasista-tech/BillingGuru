import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../../app/widgets/section_card.dart';
import '../../../../core/database/database_provider.dart';
import '../../../../core/sync/sync_meta.dart';
import '../../../../core/sync/sync_pairing.dart';
import '../../../../core/sync/sync_providers.dart';
import '../../../../core/sync/sync_server.dart';

final _shopIdProvider = FutureProvider<String>((ref) async {
  final db = await ref.watch(appDatabaseProvider).database;
  return SyncMeta.shopId(db);
});

/// PC: Settings → Phone pairing. Shows the pairing QR and the paired phones.
class PhonePairingTab extends ConsumerStatefulWidget {
  const PhonePairingTab({super.key});

  @override
  ConsumerState<PhonePairingTab> createState() => _PhonePairingTabState();
}

class _PhonePairingTabState extends ConsumerState<PhonePairingTab> {
  Timer? _tick;
  PairingCode? _code;
  String? _address;

  @override
  void initState() {
    super.initState();
    final pairing = ref.read(pairingServiceProvider);
    _code = pairing.activeCode ?? pairing.newCode();
    unawaited(ref.read(syncServerProvider).refreshAddresses());
    // Countdown, and the paired list (last seen) stays current.
    _tick = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return;
      setState(() {
        // A phone used the code: show a fresh one for the next phone.
        if (_code != null && pairing.activeCode == null && !_code!.isExpired) {
          _code = pairing.newCode();
        }
      });
      if (timer.tick % 5 == 0) ref.invalidate(pairedDevicesProvider);
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  void _newCode() =>
      setState(() => _code = ref.read(pairingServiceProvider).newCode());

  Future<void> _revoke(PairedDevice device) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Unpair ${device.name}?'),
        content: const Text(
          'The phone will no longer send sales to this PC or receive '
          'products. Its sales already sent stay here. To use it again, pair '
          'it again.',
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
    if (ok != true) return;
    await ref.read(pairingServiceProvider).revoke(device.id);
    ref.invalidate(pairedDevicesProvider);
  }

  @override
  Widget build(BuildContext context) {
    final server = ref.watch(syncServerProvider);
    return ValueListenableBuilder<SyncServerStatus>(
      valueListenable: server.status,
      builder: (context, status, _) => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SectionCard(
            title: 'Pair a phone',
            description:
                'Bill on Android phones too. Everything is kept here on this '
                'PC: sales and products made on a phone arrive within seconds, '
                'and phones get this PC\'s users, products and prices.',
            child: _pairBody(context, status),
          ),
          const SizedBox(height: 16),
          SectionCard(title: 'Paired phones', child: _devices(context)),
        ],
      ),
    );
  }

  Widget _pairBody(BuildContext context, SyncServerStatus status) {
    final theme = Theme.of(context);
    final error = status.error;
    if (error != null) {
      return Text(error, style: TextStyle(color: theme.colorScheme.error));
    }
    if (!status.running) {
      return const Row(
        children: [
          SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          SizedBox(width: 12),
          Text('Starting…'),
        ],
      );
    }
    if (status.addresses.isEmpty) {
      return Text(
        'This PC is not connected to a network. Connect it to the shop '
        'Wi-Fi (or router) the phones use.',
        style: TextStyle(color: theme.colorScheme.error),
      );
    }
    final address = status.addresses.contains(_address)
        ? _address!
        : status.addresses.first;
    final shopId = ref.watch(_shopIdProvider).value;
    final code = _code;

    final steps = Text(
      '1. Connect the phone to the same Wi-Fi as this PC.\n'
      '2. Scan this code with the phone\'s camera. It opens Katha Pustakam '
      'on Google Play: install it.\n'
      '3. Open the app. It pairs by itself; if not, tap "Pair with your PC" '
      'and scan this code again.\n'
      '4. Sign in on the phone with the same user ID and password as here.',
      style: theme.textTheme.bodyMedium,
    );

    final Widget qrArea;
    if (shopId == null || code == null) {
      qrArea = const SizedBox(
        width: 240,
        height: 240,
        child: Center(child: CircularProgressIndicator()),
      );
    } else if (code.isExpired) {
      qrArea = SizedBox(
        width: 240,
        height: 240,
        child: Center(
          child: FilledButton.icon(
            onPressed: _newCode,
            icon: const Icon(Icons.qr_code_2),
            label: const Text('Show a new code'),
          ),
        ),
      );
    } else {
      final left = code.expiresAt.difference(DateTime.now());
      final qr = PairingQr(
        host: address,
        port: status.port!,
        shopId: shopId,
        code: code.value,
      );
      qrArea = Column(
        children: [
          Container(
            color: Colors.white,
            padding: const EdgeInsets.all(12),
            child: QrImageView(
              key: ValueKey(qr.toUrl()),
              data: qr.toUrl(),
              size: 240,
              semanticsLabel: 'Pairing code for phones',
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Valid for ${left.inMinutes}:'
            '${(left.inSeconds % 60).toString().padLeft(2, '0')} · one phone',
            style: theme.textTheme.bodySmall,
          ),
          TextButton(onPressed: _newCode, child: const Text('New code')),
        ],
      );
    }

    return Wrap(
      spacing: 32,
      runSpacing: 16,
      crossAxisAlignment: WrapCrossAlignment.start,
      children: [
        qrArea,
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              steps,
              const SizedBox(height: 16),
              if (status.addresses.length > 1)
                DropdownButtonFormField<String>(
                  initialValue: address,
                  decoration: const InputDecoration(
                    labelText: 'Network address phones use',
                    helperText: 'Pick the shop Wi-Fi if this PC has several.',
                  ),
                  items: [
                    for (final a in status.addresses)
                      DropdownMenuItem(value: a, child: Text(a)),
                  ],
                  onChanged: (value) => setState(() => _address = value),
                )
              else
                Text(
                  'This PC: $address (port ${status.port})',
                  style: theme.textTheme.bodySmall,
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _devices(BuildContext context) {
    final devices = ref.watch(pairedDevicesProvider);
    return devices.when(
      loading: () => const LinearProgressIndicator(),
      error: (error, _) => Text('$error'),
      data: (list) {
        final active = list.where((d) => !d.revoked).toList();
        if (active.isEmpty) {
          return const Text('No phones yet.');
        }
        final format = DateFormat('d MMM, HH:mm');
        return Column(
          children: [
            for (final device in active)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  Icons.smartphone,
                  color: _recentlySeen(device)
                      ? Colors.green
                      : Theme.of(context).disabledColor,
                ),
                title: Text(device.name),
                subtitle: Text(
                  'Invoices ${device.invoicePrefix}… · '
                  '${device.lastSeenAt == null
                      ? 'not connected yet'
                      : _recentlySeen(device)
                      ? 'connected'
                      : 'last seen ${format.format(device.lastSeenAt!)}'}',
                ),
                trailing: TextButton(
                  onPressed: () => _revoke(device),
                  child: const Text('Unpair'),
                ),
              ),
          ],
        );
      },
    );
  }

  static bool _recentlySeen(PairedDevice device) {
    final seen = device.lastSeenAt;
    return seen != null &&
        DateTime.now().difference(seen) < const Duration(minutes: 1);
  }
}
