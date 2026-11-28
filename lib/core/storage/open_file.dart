import 'dart:io';

import '../config/app_platform.dart';
import 'save_file.dart';

/// Opens [path] with the operating system's default application. On
/// Android/iOS the share sheet is shown, which lists viewer apps.
Future<bool> openWithSystem(String path) async {
  if (!await File(path).exists()) return false;
  try {
    if (AppPlatform.isMobile) {
      return await shareFileForViewing(path);
    } else if (Platform.isWindows) {
      await Process.start('explorer', [path]);
    } else if (Platform.isMacOS) {
      await Process.start('open', [path]);
    } else if (Platform.isLinux) {
      await Process.start('xdg-open', [path]);
    } else {
      return false;
    }
    return true;
  } catch (_) {
    return false;
  }
}
