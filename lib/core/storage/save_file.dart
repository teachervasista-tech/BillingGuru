import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../config/app_platform.dart';

/// Saves a generated file the way the platform expects.
///
/// - Desktop: a "Save as" dialog, then the file is written there.
/// - Android/iOS: there is no "Save as" dialog, so the file is written to the
///   app's temporary folder and offered through the share sheet (Drive,
///   Files, e-mail, WhatsApp…).
///
/// Returns a message for a snackbar, or null when the user cancelled.
Future<String?> saveOrShareFile({
  required String suggestedName,
  required XTypeGroup typeGroup,
  required Future<List<int>> Function() bytes,
  String? mimeType,
}) async {
  if (AppPlatform.isMobile) {
    final directory = Directory(
      p.join((await getTemporaryDirectory()).path, 'share'),
    );
    await directory.create(recursive: true);
    final file = File(p.join(directory.path, suggestedName));
    await file.writeAsBytes(await bytes(), flush: true);
    final result = await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path, mimeType: mimeType)],
        fileNameOverrides: [suggestedName],
        subject: suggestedName,
      ),
    );
    if (result.status == ShareResultStatus.dismissed) return null;
    return 'Shared $suggestedName';
  }

  final location = await getSaveLocation(
    suggestedName: suggestedName,
    acceptedTypeGroups: [typeGroup],
  );
  if (location == null) return null;
  await File(location.path).writeAsBytes(await bytes(), flush: true);
  return 'Saved to ${location.path}';
}

/// Opens a stored file (attachment) with another app on mobile, through the
/// share sheet, which lists viewers such as Gallery or a PDF reader.
Future<bool> shareFileForViewing(String path) async {
  if (!await File(path).exists()) return false;
  await SharePlus.instance.share(ShareParams(files: [XFile(path)]));
  return true;
}
