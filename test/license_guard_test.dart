import 'dart:convert';
import 'dart:io';

import 'package:billing_guru/licensing/clock_guard.dart';
import 'package:billing_guru/licensing/keygen_client.dart';
import 'package:billing_guru/licensing/license_guard.dart';
import 'package:billing_guru/licensing/license_service.dart';
import 'package:billing_guru/licensing/license_state.dart';
import 'package:billing_guru/licensing/machine_file.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart';
import 'package:http/testing.dart';

class _MemoryStore implements ClockStore {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String token) async => value = token;
}

const _fp = 'aa11bb22cc33dd44ee55ff6600778899aa11bb22cc33dd44ee55ff6600778899';
const _otherFp =
    'ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff';
const _key = 'TEST-KEY-1234-5678';
const _account = 'acc-1';

/// Builds a Keygen-style machine file signed with [keyPair].
Future<String> makeMachineFile(
  SimpleKeyPair keyPair, {
  String fingerprint = _fp,
  String licenseKey = _key,
  DateTime? issued,
  DateTime? fileExpiry,
  DateTime? licenseExpiry,
  bool suspended = false,
  bool encrypt = true,
  String account = _account,
}) async {
  final payload = jsonEncode({
    'data': {
      'id': 'machine-1',
      'type': 'machines',
      'attributes': {'fingerprint': fingerprint},
      'relationships': {
        'account': {
          'data': {'type': 'accounts', 'id': account},
        },
        'license': {
          'data': {'type': 'licenses', 'id': 'license-1'},
        },
      },
    },
    'included': [
      {
        'id': 'license-1',
        'type': 'licenses',
        'attributes': {
          'name': 'Test Shop',
          'expiry': licenseExpiry?.toUtc().toIso8601String(),
          'status': suspended ? 'SUSPENDED' : 'ACTIVE',
          'suspended': suspended,
        },
        'relationships': {
          'product': {
            'data': {'type': 'products', 'id': 'product-1'},
          },
        },
      },
    ],
    'meta': {
      'issued': (issued ?? DateTime.now().toUtc()).toIso8601String(),
      'expiry': fileExpiry?.toUtc().toIso8601String(),
      'ttl': 2629746,
    },
  });

  final String enc;
  final String alg;
  if (encrypt) {
    final secret = crypto.sha256.convert(utf8.encode(licenseKey + fingerprint));
    final box = await AesGcm.with256bits().encrypt(
      utf8.encode(payload),
      secretKey: SecretKey(secret.bytes),
    );
    enc =
        '${base64.encode(box.cipherText)}.${base64.encode(box.nonce)}.'
        '${base64.encode(box.mac.bytes)}';
    alg = 'aes-256-gcm+ed25519';
  } else {
    enc = base64.encode(utf8.encode(payload));
    alg = 'base64+ed25519';
  }
  final sig = await Ed25519().sign(
    utf8.encode('machine/$enc'),
    keyPair: keyPair,
  );
  final body = base64.encode(
    utf8.encode(
      jsonEncode({'enc': enc, 'sig': base64.encode(sig.bytes), 'alg': alg}),
    ),
  );
  return '-----BEGIN MACHINE FILE-----\n$body\n-----END MACHINE FILE-----\n';
}

String _hex(List<int> b) =>
    b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

void main() {
  late SimpleKeyPair keyPair;
  late String pubHex;

  setUpAll(() async {
    keyPair = await Ed25519().newKeyPair();
    pubHex = _hex((await keyPair.extractPublicKey()).bytes);
  });

  tearDown(() => LicenseGuard.service = null);

  Future<LicenseService> newService({DateTime Function()? now}) async {
    final dir = await Directory.systemTemp.createTemp('bg_license_test');
    addTearDown(() => dir.delete(recursive: true));
    final service = LicenseService(
      dataDir: dir,
      clock: ClockGuard(secret: 'test', stores: [_MemoryStore()]),
      fingerprintReader: () async => _fp,
      publicKeyHex: pubHex,
      signingSecret: 'test',
      now: now,
    );
    addTearDown(service.dispose);
    return service;
  }

  group('LicenseGuard', () {
    test('allows edits when no license service is configured', () {
      LicenseGuard.service = null;
      expect(LicenseGuard.canEdit, isTrue);
      expect(LicenseGuard.ensureCanEdit, returnsNormally);
    });

    test('blocks edits when the app is not activated', () async {
      final service = await newService();
      await service.refresh();
      LicenseGuard.service = service;
      expect(service.state?.status, LicenseStatus.notActivated);
      expect(LicenseGuard.canEdit, isFalse);
      expect(
        LicenseGuard.ensureCanEdit,
        throwsA(isA<LicenseReadOnlyException>()),
      );
    });

    test('allows edits after a valid machine file is imported', () async {
      final service = await newService();
      final cert = await makeMachineFile(
        keyPair,
        licenseExpiry: DateTime.now().add(const Duration(days: 365)),
      );
      final s = await service.importCertificate(cert, licenseKey: _key);
      LicenseGuard.service = service;
      expect(s.status, LicenseStatus.active);
      expect(s.licenseName, 'Test Shop');
      expect(LicenseGuard.canEdit, isTrue);
    });
  });

  group('verifyMachineFile', () {
    test('accepts an encrypted file for this machine and key', () async {
      final cert = await makeMachineFile(keyPair);
      final f = await verifyMachineFile(
        cert,
        publicKeyHex: pubHex,
        fingerprint: _fp,
        licenseKey: _key,
        accountId: _account,
      );
      expect(f.licenseId, 'license-1');
      expect(f.machineId, 'machine-1');
    });

    test('accepts an unencrypted signed file', () async {
      final cert = await makeMachineFile(keyPair, encrypt: false);
      final f = await verifyMachineFile(
        cert,
        publicKeyHex: pubHex,
        fingerprint: _fp,
      );
      expect(f.licenseName, 'Test Shop');
    });

    Future<String> code(Future<void> f) async {
      try {
        await f;
      } on MachineFileException catch (e) {
        return e.code;
      }
      return 'NO_ERROR';
    }

    test('refuses a file copied to another computer', () async {
      final enc = await makeMachineFile(keyPair);
      expect(
        await code(
          verifyMachineFile(
            enc,
            publicKeyHex: pubHex,
            fingerprint: _otherFp,
            licenseKey: _key,
          ),
        ),
        'DECRYPT_FAILED',
      );
      final plain = await makeMachineFile(keyPair, encrypt: false);
      expect(
        await code(
          verifyMachineFile(plain, publicKeyHex: pubHex, fingerprint: _otherFp),
        ),
        'FINGERPRINT_MISMATCH',
      );
    });

    test('refuses a wrong license key', () async {
      final cert = await makeMachineFile(keyPair);
      expect(
        await code(
          verifyMachineFile(
            cert,
            publicKeyHex: pubHex,
            fingerprint: _fp,
            licenseKey: 'WRONG',
          ),
        ),
        'DECRYPT_FAILED',
      );
    });

    test('refuses a file signed by another key (forged)', () async {
      final other = await Ed25519().newKeyPair();
      final cert = await makeMachineFile(other);
      expect(
        await code(
          verifyMachineFile(
            cert,
            publicKeyHex: pubHex,
            fingerprint: _fp,
            licenseKey: _key,
          ),
        ),
        'BAD_SIGNATURE',
      );
    });

    test('refuses an edited file', () async {
      final cert = await makeMachineFile(keyPair, encrypt: false);
      final body = cert.split('\n')[1];
      final env = jsonDecode(utf8.decode(base64.decode(body))) as Map;
      final payload = utf8.decode(base64.decode(env['enc'] as String));
      env['enc'] = base64.encode(
        utf8.encode(payload.replaceAll('Test Shop', 'Pirate Shop')),
      );
      final edited =
          '-----BEGIN MACHINE FILE-----\n'
          '${base64.encode(utf8.encode(jsonEncode(env)))}\n'
          '-----END MACHINE FILE-----\n';
      expect(
        await code(
          verifyMachineFile(edited, publicKeyHex: pubHex, fingerprint: _fp),
        ),
        'BAD_SIGNATURE',
      );
    });

    test('refuses a file from another Keygen account', () async {
      final cert = await makeMachineFile(keyPair, account: 'someone-else');
      expect(
        await code(
          verifyMachineFile(
            cert,
            publicKeyHex: pubHex,
            fingerprint: _fp,
            licenseKey: _key,
            accountId: _account,
          ),
        ),
        'WRONG_ACCOUNT',
      );
    });
  });

  group('validity', () {
    final now = DateTime.utc(2027, 6, 1);

    Future<LicenseStatus> statusFor({
      DateTime? licenseExpiry,
      DateTime? fileExpiry,
      bool suspended = false,
    }) async {
      final service = await newService(now: () => now);
      final cert = await makeMachineFile(
        keyPair,
        issued: now.subtract(const Duration(days: 1)),
        licenseExpiry: licenseExpiry,
        fileExpiry: fileExpiry,
        suspended: suspended,
      );
      return (await service.importCertificate(cert, licenseKey: _key)).status;
    }

    test('active well before the end date', () async {
      expect(
        await statusFor(licenseExpiry: now.add(const Duration(days: 90))),
        LicenseStatus.active,
      );
    });

    test('perpetual license without expiry is active', () async {
      expect(await statusFor(), LicenseStatus.active);
    });

    test('expiring soon within 30 days', () async {
      expect(
        await statusFor(licenseExpiry: now.add(const Duration(days: 10))),
        LicenseStatus.expiringSoon,
      );
    });

    test('grace for 15 days after the end date, still editable', () async {
      expect(
        await statusFor(licenseExpiry: now.subtract(const Duration(days: 5))),
        LicenseStatus.grace,
      );
    });

    test('read-only after grace', () async {
      expect(
        await statusFor(licenseExpiry: now.subtract(const Duration(days: 20))),
        LicenseStatus.expired,
      );
    });

    test('an expired machine file limits a longer license', () async {
      expect(
        await statusFor(
          licenseExpiry: now.add(const Duration(days: 365)),
          fileExpiry: now.subtract(const Duration(days: 30)),
        ),
        LicenseStatus.expired,
      );
    });

    test('suspended license is invalid', () async {
      expect(await statusFor(suspended: true), LicenseStatus.invalid);
    });
  });

  group('online (mocked Keygen API)', () {
    test('activates with a license key, then picks up a suspension', () async {
      var validateCode = 'NO_MACHINE';
      final machines = <Map<String, dynamic>>[];
      final calls = <String>[];
      final cert = await makeMachineFile(
        keyPair,
        licenseExpiry: DateTime.now().add(const Duration(days: 365)),
      );

      final mock = MockClient((req) async {
        calls.add('${req.method} ${req.url.path}');
        final path = req.url.path;
        Response json(Object body, [int status = 200]) => Response(
          jsonEncode(body),
          status,
          headers: {'content-type': 'application/vnd.api+json'},
        );
        if (path.endsWith('/licenses/actions/validate-key')) {
          final body = jsonDecode(req.body) as Map;
          expect(body['meta']['key'], _key);
          expect(body['meta']['scope']['fingerprint'], _fp);
          return json({
            'meta': {'valid': validateCode == 'VALID', 'code': validateCode},
            'data': {'id': 'license-1', 'type': 'licenses'},
          });
        }
        expect(req.headers['Authorization'], 'License $_key');
        if (req.method == 'GET' && path.endsWith('/machines')) {
          return json({'data': machines});
        }
        if (req.method == 'POST' && path.endsWith('/machines')) {
          machines.add({
            'id': 'machine-1',
            'type': 'machines',
            'attributes': {'fingerprint': _fp},
          });
          validateCode = 'VALID';
          return json({'data': machines.last}, 201);
        }
        if (path.endsWith('/machines/machine-1/actions/check-out')) {
          expect(req.url.queryParameters['encrypt'], 'true');
          expect(req.url.queryParameters['include'], 'license');
          return json({
            'data': {
              'type': 'machine-files',
              'attributes': {'certificate': cert},
            },
          });
        }
        return json({'errors': []}, 404);
      });

      final dir = await Directory.systemTemp.createTemp('bg_license_online');
      addTearDown(() => dir.delete(recursive: true));
      final service = LicenseService(
        dataDir: dir,
        clock: ClockGuard(secret: 'test', stores: [_MemoryStore()]),
        fingerprintReader: () async => _fp,
        publicKeyHex: pubHex,
        signingSecret: 'test',
        keygen: KeygenClient(accountId: _account, httpClient: mock),
      );
      addTearDown(service.dispose);

      final s = await service.activateOnline(_key);
      expect(s.status, LicenseStatus.active);
      expect(s.hasStoredKey, isTrue);
      expect(calls, contains('POST /v1/accounts/$_account/machines'));

      // Admin suspends the license in the Keygen dashboard.
      validateCode = 'SUSPENDED';
      final after = await service.syncOnline();
      expect(after?.status, LicenseStatus.invalid);
      expect(after?.errorCode, 'REVOKED');

      // Re-importing the old machine file does not bring it back.
      await expectLater(
        service.importCertificate(cert, licenseKey: _key),
        throwsA(
          isA<MachineFileException>().having((e) => e.code, 'code', 'REVOKED'),
        ),
      );
    });
  });

  test('clock set back before the file issue date is detected', () async {
    var now = DateTime.utc(2027, 6, 1);
    final service = await newService(now: () => now);
    final cert = await makeMachineFile(
      keyPair,
      issued: now,
      licenseExpiry: now.add(const Duration(days: 365)),
    );
    await service.importCertificate(cert, licenseKey: _key);
    expect(service.state?.status, LicenseStatus.active);

    now = now.subtract(const Duration(days: 40));
    expect((await service.refresh()).status, LicenseStatus.clockTampered);
  });
}
