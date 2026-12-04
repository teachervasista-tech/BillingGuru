import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

/// Somewhere a signed "last seen" timestamp can be kept.
abstract interface class ClockStore {
  Future<String?> read();
  Future<void> write(String token);
}

/// A clock store in a plain file.
class FileClockStore implements ClockStore {
  FileClockStore(this.path);
  final String path;

  @override
  Future<String?> read() async {
    try {
      final f = File(path);
      return await f.exists() ? (await f.readAsString()).trim() : null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(String token) async {
    try {
      final f = File(path);
      await f.parent.create(recursive: true);
      await f.writeAsString(token, flush: true);
    } catch (_) {
      /* best effort */
    }
  }
}

/// A file name derived from [secret], so the store is not obviously named.
String hiddenStoreName(String secret) =>
    '.${sha256.convert(utf8.encode('store|$secret')).toString().substring(0, 12)}';

/// Detects the computer's clock being set back, to stretch a license.
///
/// The latest time the app has seen is HMAC-signed with [secret] and kept in
/// several [stores]. If "now" is earlier than that (beyond [tolerance]),
/// or earlier than a trusted date such as a machine file's issue date, the
/// clock was moved back.
class ClockGuard {
  ClockGuard({
    required this.secret,
    required this.stores,
    this.evidenceFiles = const [],
    this.tolerance = const Duration(hours: 6),
  });

  final String secret;
  final List<ClockStore> stores;

  /// Files whose last-modified date must not lie in the future (for
  /// example the app's database).
  final List<String> evidenceFiles;
  final Duration tolerance;

  String _sign(int ms) =>
      Hmac(sha256, utf8.encode(secret)).convert(utf8.encode('$ms')).toString();

  int? _parse(String? token) {
    if (token == null) return null;
    final dot = token.indexOf('.');
    if (dot <= 0) return null;
    final ms = int.tryParse(token.substring(0, dot));
    if (ms == null || token.substring(dot + 1) != _sign(ms)) return null;
    return ms;
  }

  /// Latest trusted time on record, or null on first run.
  Future<DateTime?> lastSeen() async {
    int? best;
    for (final s in stores) {
      final ms = _parse(await s.read());
      if (ms != null && (best == null || ms > best)) best = ms;
    }
    for (final p in evidenceFiles) {
      try {
        final f = File(p);
        if (await f.exists()) {
          final ms = (await f.lastModified()).toUtc().millisecondsSinceEpoch;
          if (best == null || ms > best) best = ms;
        }
      } catch (_) {}
    }
    return best == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(best, isUtc: true);
  }

  /// True when [now] is believable given everything on record and the
  /// optional [notBefore] (a trusted date from a signed file).
  /// Records [now] when it moves forward.
  Future<bool> check(DateTime now, {DateTime? notBefore}) async {
    final utc = now.toUtc();
    final seen = await lastSeen();
    final floor = [
      ?seen,
      ?notBefore,
    ].fold<DateTime?>(null, (a, b) => a == null || b.isAfter(a) ? b : a);
    if (floor != null && utc.isBefore(floor.subtract(tolerance))) {
      return false;
    }
    if (seen == null || utc.isAfter(seen)) {
      final ms = utc.millisecondsSinceEpoch;
      final token = '$ms.${_sign(ms)}';
      for (final s in stores) {
        await s.write(token);
      }
    }
    return true;
  }
}
