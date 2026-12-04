import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// Keygen could not be reached (no internet, DNS, timeout). The app keeps
/// running on its saved machine file.
class KeygenOfflineException implements Exception {
  const KeygenOfflineException();
  @override
  String toString() =>
      'Cannot reach the licensing server. Check the '
      'internet connection, or activate offline with a machine file.';
}

/// Keygen answered with an error. [message] is user-facing.
class KeygenApiException implements Exception {
  const KeygenApiException(this.code, this.message);
  final String code;
  final String message;
  @override
  String toString() => message;
}

/// Result of `validate-key` scoped to this machine's fingerprint.
class KeyValidation {
  const KeyValidation({required this.code, this.detail, this.licenseId});

  /// Keygen validation code: VALID, EXPIRED, SUSPENDED, NO_MACHINE, ...
  final String code;
  final String? detail;
  final String? licenseId;
}

/// The few Keygen API calls the app makes, all authenticated with the
/// customer's license key (`Authorization: License <key>`). No admin or
/// product token is ever shipped in the app.
class KeygenClient {
  KeygenClient({
    required this.accountId,
    this.baseUrl = 'https://api.keygen.sh/v1',
    http.Client? httpClient,
  }) : _http = httpClient ?? http.Client();

  final String accountId;
  final String baseUrl;
  final http.Client _http;

  bool get isConfigured =>
      accountId.isNotEmpty && !accountId.startsWith('YOUR-');

  Uri _u(String path, [Map<String, String>? query]) =>
      Uri.parse('$baseUrl/accounts/$accountId$path')
          .replace(queryParameters: query);

  Map<String, String> _headers(String? licenseKey) => {
    'Accept': 'application/vnd.api+json',
    'Content-Type': 'application/vnd.api+json',
    if (licenseKey != null) 'Authorization': 'License $licenseKey',
  };

  Future<Map<String, dynamic>> _send(
    String method,
    Uri uri, {
    String? licenseKey,
    Object? body,
  }) async {
    if (!isConfigured) {
      throw const KeygenApiException(
        'NOT_CONFIGURED',
        'Online activation is not set up in this build. Activate offline '
            'with a machine file.',
      );
    }
    final http.Response res;
    try {
      final req = http.Request(method, uri)
        ..headers.addAll(_headers(licenseKey));
      if (body != null) req.body = jsonEncode(body);
      res = await http.Response.fromStream(
        await _http.send(req).timeout(const Duration(seconds: 20)),
      );
    } on Exception {
      // No connection, TLS failure, timeout and similar transport problems.
      throw const KeygenOfflineException();
    }

    Map<String, dynamic> json = const {};
    if (res.body.isNotEmpty) {
      try {
        json = (jsonDecode(res.body) as Map).cast<String, dynamic>();
      } catch (_) {}
    }
    if (res.statusCode >= 400) {
      final errors = json['errors'];
      final first = errors is List && errors.isNotEmpty && errors.first is Map
          ? (errors.first as Map).cast<String, dynamic>()
          : const <String, dynamic>{};
      final code = '${first['code'] ?? 'HTTP_${res.statusCode}'}';
      final detail = first['detail'] ?? first['title'] ?? 'Request failed';
      throw KeygenApiException(code, _friendly(code, '$detail'));
    }
    return json;
  }

  /// Checks [licenseKey] for this machine. Needs no authentication.
  Future<KeyValidation> validateKey(
    String licenseKey,
    String fingerprint,
  ) async {
    final json = await _send(
      'POST',
      _u('/licenses/actions/validate-key'),
      body: {
        'meta': {
          'key': licenseKey,
          'scope': {'fingerprint': fingerprint},
        },
      },
    );
    final meta = (json['meta'] as Map?)?.cast<String, dynamic>() ?? const {};
    final data = (json['data'] as Map?)?.cast<String, dynamic>();
    return KeyValidation(
      code: '${meta['code'] ?? 'UNKNOWN'}',
      detail: meta['detail'] as String?,
      licenseId: data?['id'] as String?,
    );
  }

  /// Registers this computer under the license. Returns the machine ID.
  Future<String> activateMachine({
    required String licenseKey,
    required String licenseId,
    required String fingerprint,
    String? name,
  }) async {
    final json = await _send(
      'POST',
      _u('/machines'),
      licenseKey: licenseKey,
      body: {
        'data': {
          'type': 'machines',
          'attributes': {
            'fingerprint': fingerprint,
            'platform': Platform.operatingSystem,
            'name': ?name,
          },
          'relationships': {
            'license': {
              'data': {'type': 'licenses', 'id': licenseId},
            },
          },
        },
      },
    );
    return '${(json['data'] as Map)['id']}';
  }

  /// Finds this computer among the license's machines.
  Future<String?> findMachineId(String licenseKey, String fingerprint) async {
    final json = await _send(
      'GET',
      _u('/machines', {'limit': '100'}),
      licenseKey: licenseKey,
    );
    final list = json['data'];
    if (list is! List) return null;
    for (final m in list) {
      if (m is Map &&
          (m['attributes'] as Map?)?['fingerprint'] == fingerprint) {
        return '${m['id']}';
      }
    }
    return null;
  }

  /// Checks out a fresh, encrypted machine file that includes the license.
  /// Returns the `-----BEGIN MACHINE FILE-----` certificate.
  Future<String> checkOutMachineFile({
    required String licenseKey,
    required String machineId,
    required Duration ttl,
  }) async {
    final json = await _send(
      'POST',
      _u('/machines/$machineId/actions/check-out', {
        'encrypt': 'true',
        'include': 'license',
        'ttl': '${ttl.inSeconds}',
      }),
      licenseKey: licenseKey,
    );
    final cert =
        ((json['data'] as Map?)?['attributes'] as Map?)?['certificate'];
    if (cert is! String || cert.isEmpty) {
      throw const KeygenApiException(
        'NO_CERTIFICATE',
        'The licensing server did not return a machine file.',
      );
    }
    return cert;
  }
}

String _friendly(String code, String detail) => switch (code) {
  'LICENSE_INVALID' || 'TOKEN_INVALID' => 'That license key is not valid.',
  'LICENSE_SUSPENDED' => 'This license is suspended. Contact support.',
  'LICENSE_EXPIRED' => 'This license has expired. Renew it with support.',
  'MACHINE_LIMIT_EXCEEDED' || 'MACHINE_LIMIT_EXCEEDED_ERROR' =>
    'This license is already in use on another computer.',
  'FINGERPRINT_TAKEN' =>
    'This computer is already registered under another license.',
  _ => detail,
};
