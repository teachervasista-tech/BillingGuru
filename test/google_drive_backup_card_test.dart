import 'package:billing_guru/core/backup/backup_providers.dart';
import 'package:billing_guru/core/backup/drive_backup_service.dart';
import 'package:billing_guru/features/settings/presentation/widgets/google_drive_backup_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> pumpCard(
    WidgetTester tester,
    DriveBackupStatus status, {
    bool canConfigure = true,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          driveBackupStatusProvider.overrideWith((ref) async => status),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: ListView(
              children: [GoogleDriveBackupCard(canConfigure: canConfigure)],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('hidden when this build has no Google Drive', (tester) async {
    await pumpCard(tester, const DriveBackupStatus());
    expect(find.byKey(const Key('googleDriveBackupCard')), findsNothing);
  });

  testWidgets('offers Connect to an administrator', (tester) async {
    await pumpCard(tester, const DriveBackupStatus(available: true));
    expect(find.byKey(const Key('driveConnect')), findsOneWidget);
    expect(find.byKey(const Key('driveRestore')), findsNothing);
  });

  testWidgets('a seller cannot connect', (tester) async {
    await pumpCard(
      tester,
      const DriveBackupStatus(available: true),
      canConfigure: false,
    );
    expect(find.byKey(const Key('driveConnect')), findsNothing);
    expect(find.textContaining('Ask an administrator'), findsOneWidget);
  });

  testWidgets('connected: shows account, last copy and actions', (
    tester,
  ) async {
    await pumpCard(
      tester,
      DriveBackupStatus(
        available: true,
        account: 'shop@example.com',
        lastUploadAt: DateTime(2026, 12, 2, 9, 30),
        lastUploadName: 'katha-pustakam-2026-12-02-ab12.zip',
        lastError: 'Google Drive backup is waiting for an internet connection.',
      ),
    );
    expect(find.text('shop@example.com'), findsOneWidget);
    expect(find.text('katha-pustakam-2026-12-02-ab12.zip'), findsOneWidget);
    expect(find.byKey(const Key('driveError')), findsOneWidget);
    expect(find.byKey(const Key('driveBackupNow')), findsOneWidget);
    expect(find.byKey(const Key('driveRestore')), findsOneWidget);
    expect(find.byKey(const Key('driveDisconnect')), findsOneWidget);
    expect(find.byKey(const Key('driveConnect')), findsNothing);
  });

  testWidgets('connected seller can back up but not restore', (tester) async {
    await pumpCard(
      tester,
      const DriveBackupStatus(available: true, account: 'shop@example.com'),
      canConfigure: false,
    );
    expect(find.byKey(const Key('driveBackupNow')), findsOneWidget);
    expect(find.byKey(const Key('driveRestore')), findsNothing);
    expect(find.byKey(const Key('driveDisconnect')), findsNothing);
  });
}
