import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:billing_guru/core/backup/auto_backup_service.dart';
import 'package:billing_guru/core/backup/backup_service.dart';
import 'package:billing_guru/core/backup/drive_backup_service.dart';
import 'package:billing_guru/core/backup/google_drive_auth.dart';
import 'package:billing_guru/core/database/app_database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class FakeAuth implements GoogleDriveAuth {
  String email = 'shop@example.com';
  bool available = true;
  bool revoked = false;
  int tokenNumber = 1;
  final invalidated = <String>[];
  bool signedOut = false;

  @override
  bool get isAvailable => available;

  @override
  Future<String> signIn() async => email;

  @override
  Future<String?> accessToken(String email) async =>
      revoked ? null : 'token-$tokenNumber';

  @override
  Future<void> invalidate(String token) async {
    invalidated.add(token);
    tokenNumber++;
  }

  @override
  Future<void> signOut() async => signedOut = true;
}

/// In-memory stand-in for the Drive v3 REST API.
class FakeDrive {
  final files = <String, Map<String, dynamic>>{};
  final contents = <String, Uint8List>{};
  final _sessions = <String, Map<String, dynamic>>{};
  var _next = 0;
  bool offline = false;

  /// Rejects requests carrying this token with 401.
  String? expiredToken;
  final tokensSeen = <String>[];

  late final client = MockClient(_handle);

  List<Map<String, dynamic>> get backups =>
      files.values.where((f) => f['mimeType'] == 'application/zip').toList()
        ..sort((a, b) => (a['name'] as String).compareTo(b['name'] as String));

  Future<http.Response> _handle(http.Request request) async {
    if (offline) throw http.ClientException('No network', request.url);
    final auth = request.headers['Authorization'] ?? '';
    final token = auth.replaceFirst('Bearer ', '');
    tokensSeen.add(token);
    if (token == expiredToken) {
      return http.Response('{"error":{"message":"expired"}}', 401);
    }
    final url = request.url;
    final path = url.path;

    if (url.host == 'upload.test') {
      final meta = _sessions.remove(path)!;
      final id = meta['id'] as String? ?? 'f${_next++}';
      final file = {...?files[id], ...meta, 'id': id};
      file['size'] = '${request.bodyBytes.length}';
      file['modifiedTime'] = '2026-12-02T10:00:00Z';
      files[id] = file;
      contents[id] = request.bodyBytes;
      return http.Response(jsonEncode(file), 200);
    }

    if (path.startsWith('/upload/drive/v3/files')) {
      final meta = jsonDecode(request.body) as Map<String, dynamic>;
      final parts = path.split('/');
      if (request.method == 'PATCH') {
        meta['id'] = parts.last;
        meta.remove('parents');
      }
      final session = '/session/${_next++}';
      _sessions[session] = meta;
      return http.Response(
        '',
        200,
        headers: {'location': 'https://upload.test$session'},
      );
    }

    if (path == '/drive/v3/files' && request.method == 'POST') {
      final id = 'folder${_next++}';
      files[id] = {
        ...jsonDecode(request.body) as Map<String, dynamic>,
        'id': id,
      };
      return http.Response(jsonEncode({'id': id}), 200);
    }

    if (path == '/drive/v3/files' && request.method == 'GET') {
      final q = url.queryParameters['q']!;
      final List<Map<String, dynamic>> found;
      if (q.contains('vnd.google-apps.folder')) {
        found = files.values
            .where(
              (f) =>
                  f['mimeType'] == 'application/vnd.google-apps.folder' &&
                  q.contains("name = '${f['name']}'"),
            )
            .toList();
      } else {
        final parent = RegExp(r"'([^']+)' in parents").firstMatch(q)![1];
        if (!files.containsKey(parent)) {
          return http.Response('{"error":{"message":"not found"}}', 404);
        }
        found =
            files.values
                .where(
                  (f) => (f['parents'] as List?)?.contains(parent) ?? false,
                )
                .toList()
              ..sort(
                (a, b) => (b['name'] as String).compareTo(a['name'] as String),
              );
      }
      return http.Response(jsonEncode({'files': found}), 200);
    }

    final id = path.split('/').last;
    if (request.method == 'DELETE') {
      files.remove(id);
      contents.remove(id);
      return http.Response('', 204);
    }
    if (request.method == 'GET' && url.queryParameters['alt'] == 'media') {
      return http.Response.bytes(contents[id]!, 200);
    }
    return http.Response('unexpected ${request.method} $url', 500);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  late Directory temp;
  late AppDatabase database;
  late AutoBackupService local;
  late FakeAuth auth;
  late FakeDrive drive;
  late DriveBackupService service;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    temp = await Directory.systemTemp.createTemp('bg_drive_backup_test_');
    final folder = Directory(p.join(temp.path, 'local'))..createSync();
    final support = Directory(p.join(temp.path, 'support'))..createSync();
    database = AppDatabase.forTesting(
      databaseFactoryFfiNoIsolate,
      p.join(temp.path, 'pos_billing.db'),
    );
    local = AutoBackupService(
      backup: BackupService(database: database, filesRoot: () async => support),
      defaultFolder: () async => folder,
    );
    auth = FakeAuth();
    drive = FakeDrive();
    service = DriveBackupService(
      auth: auth,
      autoBackup: local,
      client: drive.client,
      keep: 3,
    );
  });

  tearDown(() async {
    await database.close();
    await temp.delete(recursive: true);
  });

  test('does nothing until connected', () async {
    await local.run(now: DateTime(2026, 12, 1));
    final status = await service.uploadIfDue();
    expect(status.connected, isFalse);
    expect(drive.files, isEmpty);
  });

  test('connect uploads the latest backup into the app folder', () async {
    await local.run(now: DateTime(2026, 12, 1, 9));
    final status = await service.connect();

    expect(status.account, 'shop@example.com');
    expect(status.lastError, isNull);
    expect(status.lastUploadAt, isNotNull);
    final folders = drive.files.values.where(
      (f) => f['name'] == DriveBackupService.folderName,
    );
    expect(folders, hasLength(1));
    expect(drive.backups, hasLength(1));
    final uploaded = drive.backups.single;
    expect(uploaded['name'], startsWith('katha-pustakam-2026-12-01-'));
    expect(uploaded['parents'], [folders.single['id']]);

    // What went up is the local backup, byte for byte, and restorable.
    final bytes = drive.contents[uploaded['id']]!;
    final localBytes = await File((await local.status()).lastPath!)
        .readAsBytes();
    expect(bytes, localBytes);
    expect(local.backup.inspect(bytes).schemaVersion, greaterThan(0));
  });

  test('skips an already uploaded backup and replaces the same day', () async {
    await local.run(now: DateTime(2026, 12, 1, 9));
    await service.connect();
    final requests = drive.tokensSeen.length;

    await service.uploadIfDue();
    expect(drive.tokensSeen.length, requests, reason: 'nothing new to send');

    await local.run(now: DateTime(2026, 12, 1, 20));
    await service.uploadIfDue();
    expect(drive.backups, hasLength(1), reason: 'same day file replaced');
  });

  test('keeps only the newest backups of this device', () async {
    await service.connect();
    for (var day = 1; day <= 5; day++) {
      await local.run(now: DateTime(2026, 12, day));
      await service.uploadIfDue();
    }
    expect(drive.backups.map((f) => (f['name'] as String).substring(15, 25)), [
      '2026-12-03',
      '2026-12-04',
      '2026-12-05',
    ]);
  });

  test('another phone on the same account keeps its own files', () async {
    await local.run(now: DateTime(2026, 12, 1));
    await service.connect();

    SharedPreferences.setMockInitialValues({});
    final other = DriveBackupService(
      auth: auth,
      autoBackup: local,
      client: drive.client,
      keep: 1,
    );
    await local.run(now: DateTime(2026, 12, 2));
    await other.connect();
    await local.run(now: DateTime(2026, 12, 3));
    await other.uploadIfDue();

    // keep: 1 pruned the other phone's 2nd Dec file, not ours from the 1st.
    final names = drive.backups.map((f) => f['name'] as String).toList();
    expect(names, hasLength(2));
    expect(names.where((n) => n.contains('2026-12-01')), hasLength(1));
    expect(names.where((n) => n.contains('2026-12-03')), hasLength(1));
    expect(
      drive.files.values.where(
        (f) => f['name'] == DriveBackupService.folderName,
      ),
      hasLength(1),
      reason: 'both phones use one folder',
    );
  });

  test('records offline and signed-out errors, then retries', () async {
    await local.run(now: DateTime(2026, 12, 1));
    drive.offline = true;
    var status = await service.connect();
    expect(status.connected, isTrue);
    expect(status.lastError, contains('internet'));
    expect(drive.backups, isEmpty);

    drive.offline = false;
    auth.revoked = true;
    status = await service.uploadIfDue();
    expect(status.lastError, contains('sign in again'));

    auth.revoked = false;
    status = await service.uploadIfDue();
    expect(status.lastError, isNull);
    expect(drive.backups, hasLength(1));
  });

  test('refreshes an expired token once', () async {
    await local.run(now: DateTime(2026, 12, 1));
    drive.expiredToken = 'token-1';
    final status = await service.connect();
    expect(status.lastError, isNull);
    expect(auth.invalidated, ['token-1']);
    expect(drive.backups, hasLength(1));
  });

  test('recreates the folder if it was deleted on Drive', () async {
    await local.run(now: DateTime(2026, 12, 1));
    await service.connect();
    drive.files.clear();
    drive.contents.clear();

    await local.run(now: DateTime(2026, 12, 2));
    final status = await service.uploadIfDue();
    expect(status.lastError, isNull);
    expect(drive.backups, hasLength(1));
  });

  test('lists backups for restore and downloads them', () async {
    await local.run(now: DateTime(2026, 12, 1));
    await service.connect();
    await local.run(now: DateTime(2026, 12, 2));
    await service.uploadIfDue();

    final list = await service.backups();
    expect(list.map((b) => b.name.substring(15, 25)), [
      '2026-12-02',
      '2026-12-01',
    ]);
    expect(list.every((b) => b.fromThisDevice), isTrue);

    final bytes = await service.download(list.first);
    expect(local.backup.inspect(bytes).createdAt, DateTime(2026, 12, 2));
  });

  test('disconnect signs out and stops uploads', () async {
    await local.run(now: DateTime(2026, 12, 1));
    await service.connect();
    await service.disconnect();
    expect(auth.signedOut, isTrue);
    expect((await service.status()).connected, isFalse);

    await local.run(now: DateTime(2026, 12, 2));
    await service.uploadIfDue();
    expect(drive.backups, hasLength(1), reason: 'only the earlier upload');
  });

  test('unavailable build never uploads', () async {
    auth.available = false;
    SharedPreferences.setMockInitialValues({
      DriveBackupService.accountKey: 'shop@example.com',
    });
    await local.run(now: DateTime(2026, 12, 1));
    await service.uploadIfDue();
    expect(drive.files, isEmpty);
  });
}
