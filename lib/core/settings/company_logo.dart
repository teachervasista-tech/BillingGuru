import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../printing/receipt_logo.dart';
import '../storage/app_file_storage.dart';
import 'app_settings_provider.dart';

/// The company logo shown on the Home screen, in colour. Stored in the
/// branding folder, so it is part of every backup.
class CompanyLogoStore {
  CompanyLogoStore({Future<Directory> Function()? root})
    : _root = root ?? AppFileStorage.root;

  final Future<Directory> Function() _root;

  static const fileName = 'company_logo';

  Future<File> _file() async {
    final dir = Directory(
      p.join((await _root()).path, AppFileStorage.brandingFolder),
    );
    if (!dir.existsSync()) await dir.create(recursive: true);
    return File(p.join(dir.path, fileName));
  }

  Future<Uint8List?> read() async {
    final file = await _file();
    return await file.exists() ? file.readAsBytes() : null;
  }

  Future<void> save(Uint8List bytes) async =>
      (await _file()).writeAsBytes(bytes, flush: true);

  Future<void> delete() async {
    final file = await _file();
    if (await file.exists()) await file.delete();
  }
}

final companyLogoStoreProvider = Provider<CompanyLogoStore>(
  (ref) => CompanyLogoStore(),
);

/// Company logo bytes, or null when none was chosen.
final companyLogoProvider = FutureProvider<Uint8List?>((ref) async {
  try {
    return await ref.watch(companyLogoStoreProvider).read();
  } catch (_) {
    return null;
  }
});

/// Saves [bytes] as the company logo and also as the receipt logo (printed
/// in black and white, as Settings → Printer does). Throws
/// `LogoProcessingException` if the image can't be read, before anything is
/// stored.
Future<void> saveCompanyLogo(WidgetRef ref, Uint8List bytes) async {
  final settings = ref.read(appSettingsProvider);
  await ref
      .read(receiptLogoStoreProvider)
      .save(bytes, LogoPrintStyle.parse(settings.receiptLogoStyle));
  await ref.read(companyLogoStoreProvider).save(bytes);
  await ref
      .read(appSettingsProvider.notifier)
      .update((s) => s.copyWith(receiptLogoSource: 'custom'));
  ref.invalidate(companyLogoProvider);
  ref.invalidate(receiptLogoProvider);
}

/// Removes the Home screen logo. The receipt logo is left as it is (change
/// it in Settings → Printer).
Future<void> removeCompanyLogo(WidgetRef ref) async {
  await ref.read(companyLogoStoreProvider).delete();
  ref.invalidate(companyLogoProvider);
}
