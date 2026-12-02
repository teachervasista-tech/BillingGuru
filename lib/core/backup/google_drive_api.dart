import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// A file in the backup folder on Google Drive.
class DriveFile {
  const DriveFile({
    required this.id,
    required this.name,
    this.size,
    this.modifiedTime,
    this.appProperties = const {},
  });

  final String id;
  final String name;
  final int? size;
  final DateTime? modifiedTime;
  final Map<String, String> appProperties;

  factory DriveFile.fromJson(Map<String, dynamic> json) => DriveFile(
    id: json['id'] as String,
    name: json['name'] as String? ?? '',
    size: int.tryParse('${json['size'] ?? ''}'),
    modifiedTime: DateTime.tryParse(json['modifiedTime'] as String? ?? ''),
    appProperties: {
      for (final e in (json['appProperties'] as Map? ?? const {}).entries)
        '${e.key}': '${e.value}',
    },
  );
}

class DriveApiException implements Exception {
  const DriveApiException(this.statusCode, this.message);

  final int statusCode;
  final String message;

  bool get isUnauthorized => statusCode == 401;
  bool get isNotFound => statusCode == 404;

  @override
  String toString() => 'Google Drive error $statusCode: $message';
}

/// Minimal Google Drive v3 REST client: one folder, upload, list, download,
/// delete. Works with the `drive.file` scope, so it only ever sees files
/// this app created.
class GoogleDriveApi {
  GoogleDriveApi({
    required this._client,
    required this._accessToken,
    required this._invalidateToken,
  });

  final http.Client _client;
  final Future<String> Function() _accessToken;
  final Future<void> Function(String token) _invalidateToken;

  static const _api = 'https://www.googleapis.com/drive/v3';
  static const _upload = 'https://www.googleapis.com/upload/drive/v3';
  static const _folderMime = 'application/vnd.google-apps.folder';
  static const _fileFields = 'id,name,size,modifiedTime,appProperties';

  /// Returns the id of the folder named [name] that this app created,
  /// creating it if there is none.
  Future<String> findOrCreateFolder(String name) async {
    final found = await _json(
      'GET',
      Uri.parse('$_api/files').replace(
        queryParameters: {
          'q':
              "mimeType = '$_folderMime' and name = '${_quote(name)}' "
              'and trashed = false',
          'fields': 'files(id)',
          'spaces': 'drive',
        },
      ),
    );
    final files = found['files'] as List? ?? const [];
    if (files.isNotEmpty) return (files.first as Map)['id'] as String;

    final created = await _json(
      'POST',
      Uri.parse('$_api/files?fields=id'),
      body: {'name': name, 'mimeType': _folderMime},
    );
    return created['id'] as String;
  }

  /// Backup files in [folderId], newest name first.
  Future<List<DriveFile>> list(String folderId) async {
    final result = <DriveFile>[];
    String? pageToken;
    do {
      final page = await _json(
        'GET',
        Uri.parse('$_api/files').replace(
          queryParameters: {
            'q': "'${_quote(folderId)}' in parents and trashed = false",
            'fields': 'nextPageToken,files($_fileFields)',
            'orderBy': 'name desc',
            'pageSize': '200',
            'pageToken': ?pageToken,
          },
        ),
      );
      for (final file in page['files'] as List? ?? const []) {
        result.add(DriveFile.fromJson(file as Map<String, dynamic>));
      }
      pageToken = page['nextPageToken'] as String?;
    } while (pageToken != null);
    return result;
  }

  /// Uploads [bytes] as a new file, or as new content of [replaceId].
  /// Resumable upload, so backups with many images (over 5 MB) work.
  Future<DriveFile> upload({
    required String folderId,
    required String name,
    required Uint8List bytes,
    String? replaceId,
    Map<String, String> appProperties = const {},
  }) async {
    final start = replaceId == null
        ? Uri.parse(
            '$_upload/files?uploadType=resumable&fields=$_fileFields',
          )
        : Uri.parse(
            '$_upload/files/${Uri.encodeComponent(replaceId)}'
            '?uploadType=resumable&fields=$_fileFields',
          );
    final metadata = <String, Object>{
      'name': name,
      'mimeType': 'application/zip',
      'appProperties': appProperties,
      if (replaceId == null) 'parents': [folderId],
    };
    final session = await _send(
      () => http.Request(replaceId == null ? 'POST' : 'PATCH', start)
        ..headers.addAll({
          'Content-Type': 'application/json; charset=UTF-8',
          'X-Upload-Content-Type': 'application/zip',
          'X-Upload-Content-Length': '${bytes.length}',
        })
        ..body = jsonEncode(metadata),
    );
    final location = session.headers['location'];
    if (location == null) {
      throw const DriveApiException(0, 'No upload session was returned.');
    }

    final response = await _send(
      () => http.Request('PUT', Uri.parse(location))
        ..headers['Content-Type'] = 'application/zip'
        ..bodyBytes = bytes,
    );
    return DriveFile.fromJson(
      jsonDecode(response.body) as Map<String, dynamic>,
    );
  }

  Future<Uint8List> download(String id) async {
    final response = await _send(
      () => http.Request(
        'GET',
        Uri.parse('$_api/files/${Uri.encodeComponent(id)}?alt=media'),
      ),
    );
    return response.bodyBytes;
  }

  Future<void> delete(String id) async {
    await _send(
      () => http.Request(
        'DELETE',
        Uri.parse('$_api/files/${Uri.encodeComponent(id)}'),
      ),
    );
  }

  Future<Map<String, dynamic>> _json(
    String method,
    Uri uri, {
    Map<String, Object>? body,
  }) async {
    final response = await _send(() {
      final request = http.Request(method, uri);
      if (body != null) {
        request.headers['Content-Type'] = 'application/json; charset=UTF-8';
        request.body = jsonEncode(body);
      }
      return request;
    });
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  /// Sends with a bearer token; on 401 drops the cached token and retries
  /// once with a fresh one (tokens expire after an hour).
  Future<http.Response> _send(http.Request Function() build) async {
    for (var attempt = 0; ; attempt++) {
      final token = await _accessToken();
      final request = build()..headers['Authorization'] = 'Bearer $token';
      final response = await http.Response.fromStream(
        await _client.send(request),
      );
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return response;
      }
      if (response.statusCode == 401 && attempt == 0) {
        await _invalidateToken(token);
        continue;
      }
      throw DriveApiException(response.statusCode, _errorMessage(response));
    }
  }

  static String _errorMessage(http.Response response) {
    try {
      final error = (jsonDecode(response.body) as Map)['error'];
      if (error is Map && error['message'] is String) {
        return error['message'] as String;
      }
    } catch (_) {
      // Not JSON: fall through.
    }
    return response.reasonPhrase ?? 'Request failed';
  }

  static String _quote(String value) =>
      value.replaceAll(r'\', r'\\').replaceAll("'", r"\'");
}
