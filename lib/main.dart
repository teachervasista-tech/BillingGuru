import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/app.dart';
import 'app/auto_backup_on_exit.dart';
import 'app/sync_host.dart';
import 'app/theme.dart';
import 'core/backup/backup_providers.dart';
import 'core/config/app_features.dart';
import 'core/config/app_platform.dart';
import 'core/database/app_database.dart';
import 'core/database/database_initializer.dart';
import 'core/printing/receipt_template_provider.dart';
import 'core/settings/app_settings_provider.dart';
import 'core/tax/tax_rate_provider.dart';
import 'licensing/license_guard.dart';
import 'licensing/license_setup.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppFeatures.load();
  await AppColorTheme.load();

  await initializeDatabase();
  final db = await AppDatabase.instance.database;

  // Keygen license check: desktop only. The Google Play build is a paid app,
  // so Play handles the purchase (Play policy forbids outside license keys).
  if (AppPlatform.usesKeygenLicense) {
    LicenseGuard.service = await createLicenseService(
      database: db,
      databasePath: await AppDatabase.instance.databasePath,
    );
  }

  final container = ProviderContainer();

  await container
      .read(appSettingsProvider.notifier)
      .load(defaultColorThemeId: AppColorTheme.selected.id);
  await Future.wait([
    container.read(receiptTemplateProvider.notifier).loadSavedTemplate(),
    container.read(defaultTaxRateProvider.notifier).loadSavedTaxRate(),
  ]);

  // Daily backup (and its Google Drive copy, if connected) in the
  // background; never delays startup.
  unawaited(
    runDailyBackup(
      container.read(autoBackupServiceProvider),
      container.read(driveBackupServiceProvider),
    ),
  );

  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const AutoBackupOnExit(child: SyncHost(child: BillingGuru())),
    ),
  );
}
