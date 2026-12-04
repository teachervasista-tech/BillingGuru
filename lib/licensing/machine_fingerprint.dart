import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// Builds this computer's Machine ID: SHA-256 of the salt and the operating
/// system's own machine identifier, as 64 hex characters. The same value is
/// registered as the machine "fingerprint" in Keygen.
///
/// [fallbackDir] holds a generated ID on platforms without a readable
/// machine identifier (Android, iOS). That ID is weaker: it lives in the
/// app's private data.
Future<String> readMachineFingerprint({
  required String salt,
  required Directory fallbackDir,
}) async {
  final raw = await _osMachineId() ?? await _fallbackId(fallbackDir);
  return sha256
      .convert(utf8.encode('$salt|${raw.trim().toLowerCase()}'))
      .toString();
}

/// Groups a fingerprint for reading aloud: `ABCD-EF01-...`.
String displayFingerprint(String fp) {
  final up = fp.toUpperCase();
  final parts = <String>[
    for (var i = 0; i < up.length; i += 4)
      up.substring(i, min(i + 4, up.length)),
  ];
  return parts.join('-');
}

Future<String?> _osMachineId() async {
  try {
    if (Platform.isWindows) {
      final r = await Process.run('reg', [
        'query',
        r'HKLM\SOFTWARE\Microsoft\Cryptography',
        '/v',
        'MachineGuid',
        '/reg:64',
      ]);
      final m = RegExp(r'MachineGuid\s+REG_SZ\s+(\S+)')
          .firstMatch('${r.stdout}');
      return m?.group(1);
    }
    if (Platform.isMacOS) {
      final r = await Process.run('ioreg', [
        '-rd1',
        '-c',
        'IOPlatformExpertDevice',
      ]);
      final m = RegExp(r'"IOPlatformUUID"\s*=\s*"([^"]+)"')
          .firstMatch('${r.stdout}');
      return m?.group(1);
    }
    if (Platform.isLinux) {
      for (final p in ['/etc/machine-id', '/var/lib/dbus/machine-id']) {
        final f = File(p);
        if (await f.exists()) {
          final v = (await f.readAsString()).trim();
          if (v.isNotEmpty) return v;
        }
      }
    }
  } catch (_) {
    // Fall through to the generated ID.
  }
  return null;
}

Future<String> _fallbackId(Directory dir) async {
  final f = File('${dir.path}${Platform.pathSeparator}.bg_device_id');
  if (await f.exists()) {
    final v = (await f.readAsString()).trim();
    if (v.isNotEmpty) return v;
  }
  final rnd = Random.secure();
  final id = List.generate(
    16,
    (_) => rnd.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
  await dir.create(recursive: true);
  await f.writeAsString(id, flush: true);
  return id;
}
