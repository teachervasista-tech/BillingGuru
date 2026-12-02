import 'dart:io';

import 'package:billing_guru/core/sync/sync_ingest.dart';
import 'package:billing_guru/core/sync/sync_pairing.dart';
import 'package:billing_guru/core/sync/sync_providers.dart';
import 'package:billing_guru/core/sync/sync_server.dart';
import 'package:billing_guru/features/settings/presentation/widgets/phone_pairing_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'helpers/test_container.dart';

void main() {
  testWidgets('PC tab shows a Play Store pairing QR and paired phones', (
    tester,
  ) async {
    final database = createTestDatabase();
    final pairing = PairingService(database: database);
    final server = SyncServer(
      database: database,
      pairing: pairing,
      ingest: SyncIngestService(database: database),
      port: 0,
      discoveryPort: 0,
      bindAddress: InternetAddress.loopbackIPv4,
    );
    await tester.runAsync(() async {
      await server.start();
      await pairing.register('Counter phone');
    });
    tester.view.physicalSize = const Size(1600, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = await createTestContainer(database: database);
    addTearDown(() async {
      await tester.runAsync(server.stop);
      container.dispose();
    });

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: ProviderContainer(
          parent: container,
          overrides: [
            syncServerProvider.overrideWithValue(server),
            pairingServiceProvider.overrideWithValue(pairing),
          ],
        ),
        child: const MaterialApp(home: Scaffold(body: PhonePairingTab())),
      ),
    );
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump();
    }

    expect(find.text('Pair a phone'), findsOneWidget);
    final status = server.status.value;
    if (status.addresses.isNotEmpty) {
      final qr = tester.widget<QrImageView>(find.byType(QrImageView));
      final parsed = PairingQr.parse((qr.key! as ValueKey<String>).value);
      expect(parsed, isNotNull);
      expect(parsed!.port, status.port);
      expect(parsed.code, pairing.activeCode!.value);
    }
    expect(find.text('Counter phone'), findsOneWidget);
    expect(find.textContaining('M1-'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });
}
