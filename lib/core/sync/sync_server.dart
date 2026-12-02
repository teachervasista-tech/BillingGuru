import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../database/app_database.dart';
import 'sync_catalog.dart';
import 'sync_change.dart';
import 'sync_crypto.dart';
import 'sync_ingest.dart';
import 'sync_meta.dart';
import 'sync_pairing.dart' as pairing_lib;
import 'sync_pairing.dart' show PairingService;

/// Server state, for Settings → Phone pairing.
class SyncServerStatus {
  const SyncServerStatus({
    this.running = false,
    this.port,
    this.addresses = const [],
    this.error,
  });

  final bool running;
  final int? port;

  /// This PC's addresses on the local network (first = the one in the QR).
  final List<String> addresses;
  final String? error;
}

/// Headers of the sync protocol.
abstract final class SyncHeaders {
  static const shop = 'x-kp-shop';
  static const device = 'x-kp-device';
}

/// PC side: the API paired phones talk to, on the shop's network.
///
/// * `GET  /v1/ping`  — who is here (no secrets).
/// * `POST /v1/pair`  — pair with the one-time code from the QR.
/// * `POST /v1/sync`  — push the phone's changes, receive the catalog.
///
/// Bodies of `pair` and `sync` are AES-GCM encrypted (see [SyncCipher]).
class SyncServer {
  SyncServer({
    required this.database,
    required this.pairing,
    required this.ingest,
    this.port = pairing_lib.syncPort,
    this.discoveryPort = pairing_lib.discoveryPort,
    this.bindAddress,
    Future<String> Function()? shopName,
  }) : _shopName = shopName ?? (() async => 'Katha Pustakam');

  final AppDatabase database;
  final PairingService pairing;
  final SyncIngestService ingest;
  final int port;

  /// UDP port answered for discovery; 0 turns discovery off (tests).
  final int discoveryPort;

  /// Defaults to every IPv4 interface.
  final InternetAddress? bindAddress;
  final Future<String> Function() _shopName;

  static const maxBodyBytes = 16 * 1024 * 1024;

  HttpServer? _http;
  RawDatagramSocket? _udp;
  final _changes = StreamController<void>.broadcast();

  final status = ValueNotifier(const SyncServerStatus());

  /// Fires after a phone's changes were written, so the PC screens reload.
  Stream<void> get changes => _changes.stream;

  Future<void> start() async {
    if (_http != null) return;
    try {
      final http = await HttpServer.bind(
        bindAddress ?? InternetAddress.anyIPv4,
        port,
      );
      _http = http;
      http.listen(_handle, onError: (_) {});
      if (discoveryPort > 0) {
        try {
          final udp = await RawDatagramSocket.bind(
            InternetAddress.anyIPv4,
            discoveryPort,
          );
          _udp = udp;
          udp.listen((event) => _answerDiscovery(udp, event));
        } catch (_) {
          // Discovery is a convenience; pairing works without it.
        }
      }
      status.value = SyncServerStatus(
        running: true,
        port: http.port,
        addresses: await localAddresses(),
      );
    } on SocketException catch (error) {
      status.value = SyncServerStatus(
        error:
            'Could not open port $port for phones (${error.osError?.message ?? error.message}). '
            'Is Katha Pustakam already running?',
      );
    }
  }

  Future<void> stop() async {
    await _http?.close(force: true);
    _udp?.close();
    _http = null;
    _udp = null;
    status.value = const SyncServerStatus();
  }

  /// Refreshes the shown addresses (e.g. after the Wi-Fi changed).
  Future<void> refreshAddresses() async {
    final current = status.value;
    if (!current.running) return;
    status.value = SyncServerStatus(
      running: true,
      port: current.port,
      addresses: await localAddresses(),
    );
  }

  /// Private IPv4 addresses, the likeliest shop-network one first.
  static Future<List<String>> localAddresses() async {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
    );
    int rank(String a) => a.startsWith('192.168.')
        ? 0
        : a.startsWith('10.')
        ? 1
        : RegExp(r'^172\.(1[6-9]|2\d|3[01])\.').hasMatch(a)
        ? 2
        : 3;
    final addresses = [
      for (final i in interfaces)
        for (final a in i.addresses)
          if (!a.isLoopback && !a.isLinkLocal) a.address,
    ]..sort((a, b) => rank(a).compareTo(rank(b)));
    return addresses;
  }

  Future<void> _answerDiscovery(
    RawDatagramSocket udp,
    RawSocketEvent event,
  ) async {
    if (event != RawSocketEvent.read) return;
    final datagram = udp.receive();
    if (datagram == null) return;
    final text = utf8.decode(datagram.data, allowMalformed: true);
    if (!text.startsWith('KP?')) return;
    final shopId = await SyncMeta.shopId(await database.database);
    if (text.substring(3) != shopId) return;
    final port = _http?.port ?? this.port;
    udp.send(utf8.encode('KP!$shopId:$port'), datagram.address, datagram.port);
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    try {
      final path = request.uri.path;
      if (request.method == 'GET' && path == '/v1/ping') {
        final db = await database.database;
        await _json(response, 200, {
          'app': 'katha-pustakam',
          'v': 1,
          'shop': await SyncMeta.shopId(db),
        });
      } else if (request.method == 'POST' && path == '/v1/pair') {
        await _pair(request);
      } else if (request.method == 'POST' && path == '/v1/sync') {
        await _sync(request);
      } else {
        await _json(response, 404, {'error': 'Not found'});
      }
    } on _HttpError catch (error) {
      await _json(response, error.status, {'error': error.message});
    } catch (error) {
      // E.g. the database is being restored: the phone simply tries again.
      await _json(response, 503, {'error': 'Busy, try again.'});
    }
  }

  Future<void> _pair(HttpRequest request) async {
    final db = await database.database;
    final shopId = await SyncMeta.shopId(db);
    if (request.headers.value(SyncHeaders.shop) != shopId) {
      throw const _HttpError(404, 'This is a different shop.');
    }
    final code = pairing.activeCode;
    if (code == null) {
      throw const _HttpError(
        410,
        'The pairing code has expired. Show a new code on the PC.',
      );
    }
    final cipher = await SyncCipher.forPairing(code.value, shopId);
    final Map<String, Object?> body;
    try {
      body = await cipher.openJson(await _readBody(request), aad: 'pair');
    } on SyncCryptoException {
      throw const _HttpError(403, 'Wrong pairing code. Scan the QR again.');
    }
    pairing.consumeCode();
    final grant = await pairing.register(body['name'] as String? ?? '');
    final sealed = await cipher.sealJson({
      'deviceId': grant.deviceId,
      'key': base64.encode(grant.key),
      'invoicePrefix': grant.invoicePrefix,
      'shopId': shopId,
      'shopName': await _shopName(),
      'generation': await SyncMeta.generation(db),
    }, aad: 'pair-ok');
    await _bytes(request.response, sealed);
  }

  Future<void> _sync(HttpRequest request) async {
    final deviceId = request.headers.value(SyncHeaders.device) ?? '';
    final key = await pairing.keyFor(deviceId);
    if (key == null) {
      throw const _HttpError(401, 'This phone is not paired with the PC.');
    }
    final cipher = SyncCipher(key);
    final Map<String, Object?> body;
    try {
      body = await cipher.openJson(
        await _readBody(request),
        aad: 'sync:$deviceId',
      );
    } on SyncCryptoException {
      throw const _HttpError(401, 'This phone is not paired with the PC.');
    }

    final changes = [
      for (final c in body['push'] as List? ?? const [])
        SyncChange.fromJson(Map<String, Object?>.from(c as Map)),
    ];
    final results = await ingest.applyAll(changes, deviceId: deviceId);
    if (results.any((r) => r.status == IngestStatus.applied)) {
      _changes.add(null);
    }

    final db = await database.database;
    final generation = await SyncMeta.generation(db);
    final since = body['generation'] == generation
        ? body['since'] as int? ?? 0
        : 0;
    final pull = await SyncCatalog.changesSince(db, since);
    await pairing.touch(deviceId);

    final sealed = await cipher.sealJson({
      'results': [for (final r in results) r.toJson()],
      'pull': pull.toJson(),
    }, aad: 'sync-ok:$deviceId');
    await _bytes(request.response, sealed);
  }

  static Future<List<int>> _readBody(HttpRequest request) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in request) {
      builder.add(chunk);
      if (builder.length > maxBodyBytes) {
        throw const _HttpError(413, 'Too much data in one request.');
      }
    }
    return builder.takeBytes();
  }

  static Future<void> _json(
    HttpResponse response,
    int status,
    Object body,
  ) async {
    response
      ..statusCode = status
      ..headers.contentType = ContentType.json
      ..write(jsonEncode(body));
    await response.close();
  }

  static Future<void> _bytes(HttpResponse response, List<int> body) async {
    response
      ..statusCode = 200
      ..headers.contentType = ContentType.binary
      ..add(body);
    await response.close();
  }

  Future<void> dispose() async {
    await stop();
    await _changes.close();
    status.dispose();
  }
}

class _HttpError implements Exception {
  const _HttpError(this.status, this.message);

  final int status;
  final String message;
}
