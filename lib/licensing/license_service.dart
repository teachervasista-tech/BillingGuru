import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:intl/intl.dart';

import 'clock_guard.dart';
import 'keygen_client.dart';
import 'license_state.dart';
import 'machine_file.dart';

/// Keygen validation codes that mean "this machine may no longer use the
/// license": the license was deleted, suspended or banned, or this computer
/// was deactivated in the Keygen dashboard.
const _revokingCodes = {
  'NOT_FOUND',
  'SUSPENDED',
  'BANNED',
  'NO_MACHINE',
  'NO_MACHINES',
  'FINGERPRINT_SCOPE_MISMATCH',
};

/// Owns the license for this computer.
///
/// - Offline: verifies the saved Keygen machine file on every check. No
///   internet is needed day to day.
/// - Online (when a license key is saved and Keygen is reachable): checks
///   the key against Keygen and checks out a fresh machine file, so
///   renewals, suspensions and deactivations made in the Keygen dashboard
///   reach the app.
class LicenseService {
  LicenseService({
    required this.dataDir,
    required this.clock,
    required this._fingerprintReader,
    required this.publicKeyHex,
    required this.signingSecret,
    this.keygen,
    this.productId,
    this.warnDays = 30,
    this.graceDays = 15,
    this.machineFileTtl = const Duration(days: 30),
    this.onlineCheckEvery = const Duration(hours: 6),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final Directory dataDir;
  final ClockGuard clock;
  final String publicKeyHex;

  /// Signs the local record of a revoked license.
  final String signingSecret;
  final KeygenClient? keygen;
  final String? productId;
  final int warnDays;
  final int graceDays;
  final Duration machineFileTtl;
  final Duration onlineCheckEvery;
  final Future<String> Function() _fingerprintReader;
  final DateTime Function() _now;

  final _changes = StreamController<LicenseState>.broadcast();
  LicenseState? _state;
  Future<String>? _fp;
  Timer? _timer;
  DateTime? _lastOnline;
  bool _syncing = false;

  LicenseState? get state => _state;
  Stream<LicenseState> get changes => _changes.stream;

  Future<String> fingerprint() => _fp ??= _fingerprintReader();

  bool get canActivateOnline => keygen?.isConfigured ?? false;

  String? get _accountId => canActivateOnline ? keygen!.accountId : null;

  // ---------------------------------------------------------------- storage

  File get _certFile =>
      File('${dataDir.path}${Platform.pathSeparator}machine.lic');
  File get _infoFile =>
      File('${dataDir.path}${Platform.pathSeparator}license.json');

  Future<Map<String, dynamic>> _readInfo() async {
    try {
      if (await _infoFile.exists()) {
        return (jsonDecode(await _infoFile.readAsString()) as Map)
            .cast<String, dynamic>();
      }
    } catch (_) {}
    return {};
  }

  Future<void> _writeInfo(Map<String, dynamic> info) async {
    await dataDir.create(recursive: true);
    await _infoFile.writeAsString(jsonEncode(info), flush: true);
  }

  /// The license key saved on this computer, if any.
  Future<String?> storedLicenseKey() async =>
      (await _readInfo())['key'] as String?;

  String _revokeSig(String licenseId, int ms) => Hmac(
    sha256,
    utf8.encode(signingSecret),
  ).convert(utf8.encode('revoked|$licenseId|$ms')).toString();

  /// Time a license was revoked on this computer, if it was.
  DateTime? _revokedAt(Map<String, dynamic> info, String licenseId) {
    final r = info['revoked'];
    if (r is! Map || r['license'] != licenseId) return null;
    final ms = r['at'];
    if (ms is! int || r['sig'] != _revokeSig(licenseId, ms)) return null;
    return DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
  }

  // ------------------------------------------------------------- evaluation

  void _emit(LicenseState s) {
    if (s == _state) return;
    _state = s;
    if (!_changes.isClosed) _changes.add(s);
  }

  /// Re-reads the saved machine file and updates [state]. Offline.
  Future<LicenseState> refresh() async {
    final s = await _evaluate();
    _emit(s);
    return s;
  }

  Future<LicenseState> _evaluate() async {
    final now = _now().toUtc();
    final info = await _readInfo();
    final key = info['key'] as String?;
    final hasKey = key != null && key.isNotEmpty;

    if (!await _certFile.exists()) {
      final clockOk = await clock.check(now);
      if (!clockOk) return _clockState(hasKey);
      return LicenseState(
        status: LicenseStatus.notActivated,
        message: 'Katha Pustakam is not activated on this computer yet.',
        hasStoredKey: hasKey,
      );
    }

    final VerifiedMachineFile file;
    try {
      file = await _verify(await _certFile.readAsString(), key);
    } on MachineFileException catch (e) {
      return LicenseState(
        status: LicenseStatus.invalid,
        message: e.message,
        errorCode: e.code,
        hasStoredKey: hasKey,
      );
    }

    if (!await clock.check(now, notBefore: file.issued)) {
      return _clockState(hasKey, name: file.licenseName);
    }

    final revokedAt = _revokedAt(info, file.licenseId);
    if (revokedAt != null && !file.issued.isAfter(revokedAt)) {
      return LicenseState(
        status: LicenseStatus.invalid,
        message:
            'This license was withdrawn for this computer. Contact '
            'support.',
        errorCode: 'REVOKED',
        licenseName: file.licenseName,
        hasStoredKey: hasKey,
      );
    }

    return evaluateFile(file, now, hasStoredKey: hasKey);
  }

  LicenseState _clockState(bool hasKey, {String? name}) => LicenseState(
    status: LicenseStatus.clockTampered,
    message:
        "This computer's date is earlier than the last time Katha Pustakam "
        'was used. Set the correct date and time, then restart.',
    errorCode: 'CLOCK_BACK',
    licenseName: name,
    hasStoredKey: hasKey,
  );

  /// Turns a verified machine file into a state for the moment [now].
  LicenseState evaluateFile(
    VerifiedMachineFile file,
    DateTime now, {
    bool hasStoredKey = false,
  }) {
    final status = file.licenseStatus?.toUpperCase();
    if (file.suspended || status == 'SUSPENDED' || status == 'BANNED') {
      return LicenseState(
        status: LicenseStatus.invalid,
        message: 'This license is suspended. Contact support.',
        errorCode: status ?? 'SUSPENDED',
        licenseName: file.licenseName,
        hasStoredKey: hasStoredKey,
      );
    }

    final end = file.endsAt;
    final name = file.licenseName;
    if (end == null) {
      return LicenseState(
        status: LicenseStatus.active,
        message: 'Licensed. No end date.',
        licenseName: name,
        hasStoredKey: hasStoredKey,
      );
    }

    // When the file runs out before the license does, the fix is a fresh
    // machine file, not a renewal.
    final fileBound =
        file.fileExpiry != null &&
        (file.licenseExpiry == null ||
            file.fileExpiry!.isBefore(file.licenseExpiry!));
    final renewHow = fileBound
        ? 'Connect to the internet so Katha Pustakam can refresh its license, '
              'or import a new machine file.'
        : 'Renew the license to keep using Katha Pustakam.';

    final date = DateFormat('d MMM y').format(end.toLocal());
    final graceEnd = end.add(Duration(days: graceDays));

    LicenseState make(LicenseStatus s, String msg) => LicenseState(
      status: s,
      message: msg,
      licenseName: name,
      hasStoredKey: hasStoredKey,
    );

    if (now.isBefore(end.subtract(Duration(days: warnDays)))) {
      return make(LicenseStatus.active, 'Licensed until $date.');
    }
    if (now.isBefore(end)) {
      final days = _daysBetween(now, end);
      return make(
        LicenseStatus.expiringSoon,
        'Your license ends in $days ${days == 1 ? 'day' : 'days'} '
        '($date). $renewHow',
      );
    }
    if (now.isBefore(graceEnd)) {
      final days = _daysBetween(now, graceEnd);
      return make(
        LicenseStatus.grace,
        'Your license ended on $date. Katha Pustakam becomes read-only in '
        '$days ${days == 1 ? 'day' : 'days'}. $renewHow',
      );
    }
    return make(
      LicenseStatus.expired,
      'Your license ended on $date. Katha Pustakam is read-only. $renewHow',
    );
  }

  static int _daysBetween(DateTime a, DateTime b) {
    final h = b.difference(a).inHours;
    return (h / 24).ceil().clamp(1, 1 << 30);
  }

  Future<VerifiedMachineFile> _verify(String cert, String? key) async =>
      verifyMachineFile(
        cert,
        publicKeyHex: publicKeyHex,
        fingerprint: await fingerprint(),
        licenseKey: key,
        accountId: _accountId,
        productId: productId,
      );

  // ------------------------------------------------------------- activation

  /// Offline activation: imports a machine file checked out in the Keygen
  /// dashboard for this computer's Machine ID.
  Future<LicenseState> importMachineFile(
    String path, {
    String? licenseKey,
  }) async {
    final String cert;
    try {
      cert = await File(path).readAsString();
    } catch (_) {
      throw const MachineFileException(
        'NOT_A_MACHINE_FILE',
        'That file could not be read.',
      );
    }
    return importCertificate(cert, licenseKey: licenseKey);
  }

  /// Verifies and saves a machine file. Throws [MachineFileException] and
  /// keeps the current license when the file is not acceptable.
  Future<LicenseState> importCertificate(
    String cert, {
    String? licenseKey,
    String? machineId,
  }) async {
    final info = await _readInfo();
    final key = (licenseKey?.trim().isNotEmpty ?? false)
        ? licenseKey!.trim()
        : info['key'] as String?;

    final file = await _verify(cert, key);

    final revokedAt = _revokedAt(info, file.licenseId);
    if (revokedAt != null && !file.issued.isAfter(revokedAt)) {
      throw const MachineFileException(
        'REVOKED',
        'This machine file was withdrawn. Ask support for a new one.',
      );
    }
    if (!await clock.check(_now(), notBefore: file.issued)) {
      throw const MachineFileException(
        'CLOCK_BACK',
        "This computer's date is wrong. Set the correct date and time, "
            'then import again.',
      );
    }

    await dataDir.create(recursive: true);
    await _certFile.writeAsString(cert, flush: true);
    await _writeInfo({
      ...info,
      'key': ?key,
      'machine': machineId ?? file.machineId,
      'license': file.licenseId,
    });
    return refresh();
  }

  /// Online activation with a license key generated in Keygen.
  Future<LicenseState> activateOnline(String licenseKey) async {
    final client = keygen;
    if (client == null || !client.isConfigured) {
      throw const KeygenApiException(
        'NOT_CONFIGURED',
        'Online activation is not set up in this build. Activate offline '
            'with a machine file.',
      );
    }
    final key = licenseKey.trim();
    if (key.isEmpty) {
      throw const KeygenApiException('NO_KEY', 'Enter the license key.');
    }
    final fp = await fingerprint();
    final v = await client.validateKey(key, fp);

    switch (v.code) {
      case 'NOT_FOUND':
        throw const KeygenApiException(
          'NOT_FOUND',
          'That license key was not found. Check it and try again.',
        );
      case 'SUSPENDED' || 'BANNED':
        throw const KeygenApiException(
          'SUSPENDED',
          'This license is suspended. Contact support.',
        );
      case 'TOO_MANY_MACHINES':
        throw const KeygenApiException(
          'TOO_MANY_MACHINES',
          'This license is already in use on another computer. Ask support '
              'to move it to this one.',
        );
    }

    var machineId = await client.findMachineId(key, fp);
    if (machineId == null) {
      final licenseId = v.licenseId;
      if (licenseId == null) {
        throw KeygenApiException(
          v.code,
          v.detail == null
              ? 'This license key cannot be used (${v.code}).'
              : 'This license key cannot be used: ${v.detail}.',
        );
      }
      machineId = await client.activateMachine(
        licenseKey: key,
        licenseId: licenseId,
        fingerprint: fp,
        name: Platform.localHostname,
      );
    }

    final cert = await client.checkOutMachineFile(
      licenseKey: key,
      machineId: machineId,
      ttl: machineFileTtl,
    );
    final info = await _readInfo()
      ..remove('revoked');
    await _writeInfo(info);
    final s = await importCertificate(
      cert,
      licenseKey: key,
      machineId: machineId,
    );
    _lastOnline = _now();
    return s;
  }

  /// Asks Keygen for the latest state of the saved license and pulls a
  /// fresh machine file. With [interactive] false (the background timer),
  /// network and server errors are ignored; with true they are thrown.
  Future<LicenseState?> syncOnline({bool interactive = false}) async {
    final client = keygen;
    if (_syncing || client == null || !client.isConfigured) return _state;
    final info = await _readInfo();
    final key = info['key'] as String?;
    if (key == null || key.isEmpty) return _state;

    _syncing = true;
    try {
      final fp = await fingerprint();
      final v = await client.validateKey(key, fp);
      _lastOnline = _now();

      if (_revokingCodes.contains(v.code)) {
        final licenseId = v.licenseId ?? info['license'] as String?;
        if (licenseId != null) {
          final ms = _now().toUtc().millisecondsSinceEpoch;
          await _writeInfo({
            ...info,
            'revoked': {
              'license': licenseId,
              'at': ms,
              'sig': _revokeSig(licenseId, ms),
            },
          });
        }
        return await refresh();
      }

      var machineId = info['machine'] as String?;
      machineId ??= await client.findMachineId(key, fp);
      if (machineId == null) return await refresh();

      final cert = await client.checkOutMachineFile(
        licenseKey: key,
        machineId: machineId,
        ttl: machineFileTtl,
      );
      await _writeInfo((await _readInfo())..remove('revoked'));
      return await importCertificate(
        cert,
        licenseKey: key,
        machineId: machineId,
      );
    } on KeygenOfflineException {
      if (interactive) rethrow;
      return _state;
    } on KeygenApiException {
      if (interactive) rethrow;
      return _state;
    } on MachineFileException {
      if (interactive) rethrow;
      return _state;
    } finally {
      _syncing = false;
    }
  }

  // ---------------------------------------------------------------- running

  /// Re-checks every 10 minutes while the app is open, and contacts Keygen
  /// every [onlineCheckEvery] when a license key is saved.
  void start() {
    _timer?.cancel();
    unawaited(syncOnline());
    _timer = Timer.periodic(const Duration(minutes: 10), (_) async {
      await refresh();
      final last = _lastOnline;
      if (last == null || _now().difference(last) >= onlineCheckEvery) {
        await syncOnline();
      }
    });
  }

  void dispose() {
    _timer?.cancel();
    _changes.close();
  }
}
