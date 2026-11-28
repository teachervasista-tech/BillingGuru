import 'dart:io';

import 'package:license_core/license_core.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common/sqlite_api.dart';

import 'license_config.dart';
import 'sqlite_clock_store.dart';

/// Creates and starts the license service. Call once in main(), after you
/// open your SQLite database.
///
/// [database]      your app's open database (adds the strongest clock store)
/// [databasePath]  path of that database file (its "last modified" date is
///                 used as evidence if the clock is set back)
Future<LicenseService> createLicenseService({
  Database? database,
  String? databasePath,
}) async {
  final support = await getApplicationSupportDirectory();

  final extraStores = <ClockStore>[
    // A second copy outside the app folder, with a meaningless name.
    if (Platform.environment['LOCALAPPDATA'] case final local?)
      FileClockStore(
        '$local${Platform.pathSeparator}${hiddenStoreName(kClockSecret)}',
      ),
    if (database != null) SqliteClockStore(database),
  ];

  final service = LicenseService(
    config: kLicenseConfig,
    dataDir: support,
    extraClockStores: extraStores,
    evidenceFiles: [?databasePath],
  );
  await service.refresh();
  service.start(); // re-checks every 10 minutes while the app is open
  return service;
}
