import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common/sqlite_api.dart';

import 'clock_guard.dart';
import 'keygen_client.dart';
import 'license_config.dart';
import 'license_service.dart';
import 'machine_fingerprint.dart';
import 'sqlite_clock_store.dart';

/// Creates and starts the license service. Call once in main(), after the
/// app's SQLite database is open.
///
/// [database]      the app's open database (holds the strongest clock store)
/// [databasePath]  path of that database file (its "last modified" date is
///                 used as evidence if the clock is set back)
Future<LicenseService> createLicenseService({
  Database? database,
  String? databasePath,
}) async {
  final support = await getApplicationSupportDirectory();
  final sep = Platform.pathSeparator;
  final licenseDir = Directory('${support.path}${sep}license');

  final stores = <ClockStore>[
    FileClockStore('${licenseDir.path}$sep.clock'),
    // A second copy outside the app folder, with a meaningless name.
    if (Platform.environment['LOCALAPPDATA'] case final local?)
      FileClockStore('$local$sep${hiddenStoreName(kClockSecret)}'),
    if (database != null) SqliteClockStore(database),
  ];

  final service = LicenseService(
    dataDir: licenseDir,
    clock: ClockGuard(
      secret: kClockSecret,
      stores: stores,
      evidenceFiles: [?databasePath],
    ),
    fingerprintReader: () =>
        readMachineFingerprint(salt: kFingerprintSalt, fallbackDir: licenseDir),
    publicKeyHex: kKeygenPublicKey,
    signingSecret: kClockSecret,
    keygen: KeygenClient(accountId: kKeygenAccountId, baseUrl: kKeygenApiBase),
    productId: kKeygenProductId.isEmpty ? null : kKeygenProductId,
    warnDays: kWarnDays,
    graceDays: kGraceDays,
    machineFileTtl: kMachineFileTtl,
    onlineCheckEvery: kOnlineCheckEvery,
  );
  await service.refresh();
  service.start();
  return service;
}
