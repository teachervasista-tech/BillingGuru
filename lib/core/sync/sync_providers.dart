import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../database/database_provider.dart';
import '../settings/app_settings_provider.dart';
import 'sync_client.dart';
import 'sync_ingest.dart';
import 'sync_pairing.dart';
import 'sync_server.dart';

/// PC: pairing codes and paired phones.
final pairingServiceProvider = Provider<PairingService>(
  (ref) => PairingService(database: ref.watch(appDatabaseProvider)),
);

/// PC: the API phones talk to. Started by `SyncHost` on desktop.
final syncServerProvider = Provider<SyncServer>((ref) {
  final server = SyncServer(
    database: ref.watch(appDatabaseProvider),
    pairing: ref.watch(pairingServiceProvider),
    ingest: SyncIngestService(database: ref.watch(appDatabaseProvider)),
    shopName: () async => ref.read(appSettingsProvider).business.displayName,
  );
  ref.onDispose(server.dispose);
  return server;
});

/// Phone: pairing and sync with the PC. Started by `SyncHost` on mobile.
final syncClientProvider = Provider<SyncClient>((ref) {
  final client = SyncClient(database: ref.watch(appDatabaseProvider));
  ref.onDispose(client.dispose);
  return client;
});

/// PC: paired phones, for Settings → Phone pairing.
final pairedDevicesProvider = FutureProvider<List<PairedDevice>>(
  (ref) => ref.watch(pairingServiceProvider).devices(),
);
