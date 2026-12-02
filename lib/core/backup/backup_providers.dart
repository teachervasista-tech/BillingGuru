import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../database/database_provider.dart';
import 'auto_backup_service.dart';
import 'backup_service.dart';
import 'drive_backup_service.dart';
import 'google_drive_auth.dart';

final backupServiceProvider = Provider<BackupService>((ref) {
  return BackupService(database: ref.watch(appDatabaseProvider));
});

final autoBackupServiceProvider = Provider<AutoBackupService>((ref) {
  return AutoBackupService(backup: ref.watch(backupServiceProvider));
});

/// Latest automatic backup outcome; invalidate after a run or folder change.
final autoBackupStatusProvider = FutureProvider<AutoBackupStatus>((ref) {
  return ref.watch(autoBackupServiceProvider).status();
});

final googleDriveAuthProvider = Provider<GoogleDriveAuth>(
  (ref) => GoogleSignInDriveAuth(),
);

/// Copies the automatic backup to the user's Google Drive (Android).
final driveBackupServiceProvider = Provider<DriveBackupService>((ref) {
  final service = DriveBackupService(
    auth: ref.watch(googleDriveAuthProvider),
    autoBackup: ref.watch(autoBackupServiceProvider),
  );
  ref.onDispose(service.dispose);
  return service;
});

/// Google Drive backup state; invalidate after connecting or an upload.
final driveBackupStatusProvider = FutureProvider<DriveBackupStatus>((ref) {
  return ref.watch(driveBackupServiceProvider).status();
});

/// Makes the daily backup if due, then copies it to Google Drive if the
/// user connected one. Never throws.
Future<void> runDailyBackup(
  AutoBackupService local,
  DriveBackupService drive,
) async {
  await local.runIfDue();
  await drive.uploadIfDue();
}
