import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'auto_backup_service.dart';
import 'google_drive_api.dart';
import 'google_drive_auth.dart';

/// Google Drive backup state, kept on this device only.
class DriveBackupStatus {
  const DriveBackupStatus({
    this.available = false,
    this.account,
    this.lastUploadAt,
    this.lastUploadName,
    this.lastError,
  });

  /// This build and device support Google Drive backup.
  final bool available;

  /// Connected Google account, or null when not connected.
  final String? account;
  final DateTime? lastUploadAt;
  final String? lastUploadName;
  final String? lastError;

  bool get connected => account != null;
}

class DriveBackupException implements Exception {
  const DriveBackupException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// A backup on Google Drive, for the restore list.
class DriveBackup {
  const DriveBackup({
    required this.id,
    required this.name,
    required this.fromThisDevice,
    this.size,
    this.modifiedTime,
  });

  final String id;
  final String name;
  final bool fromThisDevice;
  final int? size;
  final DateTime? modifiedTime;
}

/// Copies the daily automatic backup to the user's own Google Drive, into a
/// "Katha Pustakam backups" folder, and keeps the newest [keep] per device.
///
/// Uploads run after the local backup (app start, leaving the app, "Back up
/// now"); one that fails is retried next time. Never throws from
/// [uploadIfDue]: the outcome is recorded in [status].
class DriveBackupService {
  DriveBackupService({
    required this.auth,
    required this.autoBackup,
    http.Client? client,
    Future<SharedPreferences> Function()? preferences,
    this.keep = 30,
  }) : _client = client ?? http.Client(),
       _preferences = preferences ?? SharedPreferences.getInstance;

  final GoogleDriveAuth auth;
  final AutoBackupService autoBackup;
  final int keep;
  final http.Client _client;
  final Future<SharedPreferences> Function() _preferences;

  static const folderName = 'Katha Pustakam backups';
  static const filePrefix = 'katha-pustakam-';

  static const accountKey = 'gdrive_account';
  static const deviceIdKey = 'gdrive_device_id';
  static const folderIdKey = 'gdrive_folder_id';
  static const lastUploadAtKey = 'gdrive_last_upload_at';
  static const lastUploadNameKey = 'gdrive_last_upload_name';

  /// `lastAt` of the local backup that was last uploaded.
  static const uploadedBackupAtKey = 'gdrive_uploaded_backup_at';
  static const lastErrorKey = 'gdrive_last_error';

  static const _deviceProperty = 'kpDevice';

  Future<DriveBackupStatus> status() async {
    final prefs = await _preferences();
    return DriveBackupStatus(
      available: auth.isAvailable,
      account: prefs.getString(accountKey),
      lastUploadAt: DateTime.tryParse(prefs.getString(lastUploadAtKey) ?? ''),
      lastUploadName: prefs.getString(lastUploadNameKey),
      lastError: prefs.getString(lastErrorKey),
    );
  }

  /// Interactive: signs in, then uploads the latest backup straight away.
  /// Throws if sign-in fails or is cancelled.
  Future<DriveBackupStatus> connect() async {
    final email = await auth.signIn();
    final prefs = await _preferences();
    final previous = prefs.getString(accountKey);
    await prefs.setString(accountKey, email);
    if (previous != email) {
      // Another account: its folder id and upload marker don't apply.
      await prefs.remove(folderIdKey);
      await prefs.remove(uploadedBackupAtKey);
    }
    await prefs.remove(lastErrorKey);
    return uploadIfDue();
  }

  /// Stops uploading and revokes access. Backups already on Drive stay.
  Future<void> disconnect() async {
    try {
      await auth.signOut();
    } finally {
      final prefs = await _preferences();
      for (final key in [
        accountKey,
        folderIdKey,
        uploadedBackupAtKey,
        lastErrorKey,
      ]) {
        await prefs.remove(key);
      }
    }
  }

  /// Uploads the latest local automatic backup unless it is already on
  /// Drive. Runs one at a time.
  Future<DriveBackupStatus> uploadIfDue() {
    final next = _queue
        .catchError((_) => const DriveBackupStatus())
        .then((_) => _upload());
    _queue = next;
    return next;
  }

  Future<DriveBackupStatus> _queue = Future.value(const DriveBackupStatus());

  Future<DriveBackupStatus> _upload() async {
    final prefs = await _preferences();
    final account = prefs.getString(accountKey);
    if (!auth.isAvailable || account == null) return status();

    final local = await autoBackup.status();
    final localAt = local.lastAt;
    final path = local.lastPath;
    if (localAt == null || path == null) return status();
    if (prefs.getString(uploadedBackupAtKey) == localAt.toIso8601String()) {
      return status();
    }

    try {
      final file = File(path);
      if (!await file.exists()) return await status();
      final bytes = await file.readAsBytes();
      final device = await _deviceId(prefs);
      final name =
          '$filePrefix${DateFormat('yyyy-MM-dd').format(localAt)}-$device.zip';

      final api = _api(account);
      await _withFolder(prefs, api, (folderId) async {
        final existing = await api.list(folderId);
        final same = existing.where((f) => f.name == name).firstOrNull;
        await api.upload(
          folderId: folderId,
          name: name,
          bytes: bytes,
          replaceId: same?.id,
          appProperties: {_deviceProperty: device},
        );
        await _prune(api, existing, device, uploaded: name);
      });

      await prefs.setString(uploadedBackupAtKey, localAt.toIso8601String());
      await prefs.setString(lastUploadAtKey, DateTime.now().toIso8601String());
      await prefs.setString(lastUploadNameKey, name);
      await prefs.remove(lastErrorKey);
    } catch (error) {
      await prefs.setString(lastErrorKey, _describe(error));
    }
    return status();
  }

  /// Backups in the Drive folder (from any device), newest first.
  Future<List<DriveBackup>> backups() async {
    final prefs = await _preferences();
    final account = prefs.getString(accountKey);
    if (account == null) return const [];
    final device = await _deviceId(prefs);
    final api = _api(account);
    try {
      return await _withFolder(prefs, api, (folderId) async {
        final files = await api.list(folderId);
        return [
          for (final f in files)
            if (f.name.endsWith('.zip'))
              DriveBackup(
                id: f.id,
                name: f.name,
                size: f.size,
                modifiedTime: f.modifiedTime,
                fromThisDevice: f.appProperties[_deviceProperty] == device,
              ),
        ];
      });
    } catch (error) {
      throw DriveBackupException(_describe(error));
    }
  }

  Future<Uint8List> download(DriveBackup backup) async {
    final prefs = await _preferences();
    final account = prefs.getString(accountKey);
    if (account == null) throw const DriveSignInRequired();
    try {
      return await _api(account).download(backup.id);
    } catch (error) {
      throw DriveBackupException(_describe(error));
    }
  }

  void dispose() => _client.close();

  GoogleDriveApi _api(String account) => GoogleDriveApi(
    client: _client,
    accessToken: () async =>
        await auth.accessToken(account) ?? (throw const DriveSignInRequired()),
    invalidateToken: auth.invalidate,
  );

  /// Runs [action] with the backup folder's id; if the folder was deleted
  /// on Drive since it was cached, finds or creates it again once.
  Future<T> _withFolder<T>(
    SharedPreferences prefs,
    GoogleDriveApi api,
    Future<T> Function(String folderId) action,
  ) async {
    final cached = prefs.getString(folderIdKey);
    if (cached != null) {
      try {
        return await action(cached);
      } on DriveApiException catch (e) {
        if (!e.isNotFound) rethrow;
        await prefs.remove(folderIdKey);
      }
    }
    final folderId = await api.findOrCreateFolder(folderName);
    await prefs.setString(folderIdKey, folderId);
    return action(folderId);
  }

  /// Keeps this device's newest [keep] backups; other devices' are theirs.
  Future<void> _prune(
    GoogleDriveApi api,
    List<DriveFile> before,
    String device, {
    required String uploaded,
  }) async {
    final names = <String>{uploaded};
    final mine = [
      for (final f in before)
        if (f.appProperties[_deviceProperty] == device &&
            f.name.startsWith(filePrefix) &&
            names.add(f.name))
          f,
    ];
    final total = mine.length + 1; // + the one just uploaded
    if (total <= keep) return;
    // Names embed the date, so name order is age order.
    mine.sort((a, b) => a.name.compareTo(b.name));
    for (final old in mine.take(total - keep)) {
      try {
        await api.delete(old.id);
      } catch (_) {
        // Pruning again next time is fine.
      }
    }
  }

  /// Short random id that tells this install's backups apart from another
  /// phone backing up to the same Google account.
  static Future<String> _deviceId(SharedPreferences prefs) async {
    final saved = prefs.getString(deviceIdKey);
    if (saved != null) return saved;
    final random = Random.secure();
    final id = List.generate(
      4,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    await prefs.setString(deviceIdKey, id);
    return id;
  }

  static String _describe(Object error) => switch (error) {
    DriveSignInRequired() => '$error',
    DriveApiException(statusCode: 403, :final message) =>
      'Google Drive refused the backup: $message',
    DriveApiException(:final message) => 'Google Drive backup failed: $message',
    SocketException() || http.ClientException() =>
      'Google Drive backup is waiting for an internet connection.',
    _ => 'Google Drive backup failed: $error',
  };
}
