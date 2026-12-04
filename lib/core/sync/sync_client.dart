import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../database/app_database.dart';
import 'sync_catalog.dart';
import 'sync_change.dart';
import 'sync_crypto.dart';
import 'sync_ingest.dart';
import 'sync_outbox.dart';
import 'sync_pairing.dart';
import 'sync_server.dart' show SyncHeaders;

/// Pairing failed; [message] is for the user.
class SyncPairException implements Exception {
  const SyncPairException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Phone sync state, for the Sync tab and the status chip.
class SyncClientStatus {
  const SyncClientStatus({
    this.pairing,
    this.syncing = false,
    this.connected,
    this.pending = 0,
    this.failed = 0,
    this.message,
  });

  final PhonePairing? pairing;
  final bool syncing;

  /// null = not tried yet.
  final bool? connected;
  final int pending;
  final int failed;

  /// Last problem, in plain words.
  final String? message;

  bool get isPaired => pairing != null;

  SyncClientStatus copyWith({
    PhonePairing? pairing,
    bool clearPairing = false,
    bool? syncing,
    bool? connected,
    int? pending,
    int? failed,
    String? message,
    bool clearMessage = false,
  }) => SyncClientStatus(
    pairing: clearPairing ? null : pairing ?? this.pairing,
    syncing: syncing ?? this.syncing,
    connected: connected ?? this.connected,
    pending: pending ?? this.pending,
    failed: failed ?? this.failed,
    message: clearMessage ? null : message ?? this.message,
  );
}

/// Keeps this phone's pairing in SharedPreferences.
class PairingStore {
  PairingStore({Future<SharedPreferences> Function()? preferences})
    : _preferences = preferences ?? SharedPreferences.getInstance;

  final Future<SharedPreferences> Function() _preferences;
  static const key = 'sync_pairing_v1';

  Future<PhonePairing?> load() async {
    final text = (await _preferences()).getString(key);
    if (text == null) return null;
    try {
      return PhonePairing.fromJson(
        Map<String, Object?>.from(jsonDecode(text) as Map),
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> save(PhonePairing pairing) async =>
      (await _preferences()).setString(key, jsonEncode(pairing.toJson()));

  Future<void> clear() async => (await _preferences()).remove(key);
}

/// Phone side: pairs with the PC, sends the outbox and applies the catalog.
class SyncClient {
  SyncClient({
    required this.database,
    PairingStore? store,
    http.Client? httpClient,
    this.discoverPort = discoveryPort,
    this.interval = const Duration(seconds: 10),
  }) : store = store ?? PairingStore(),
       _http = httpClient ?? http.Client();

  final AppDatabase database;
  final PairingStore store;
  final http.Client _http;

  /// UDP port to look for the PC on; 0 turns discovery off (tests).
  final int discoverPort;
  final Duration interval;

  static const batchSize = 100;
  static const _timeout = Duration(seconds: 15);

  final status = ValueNotifier(const SyncClientStatus());
  final _pulled = StreamController<void>.broadcast();
  Timer? _timer;
  Future<void>? _inFlight;
  bool _again = false;
  bool _disposed = false;

  void _setStatus(SyncClientStatus value) {
    if (!_disposed) status.value = value;
  }

  /// Fires after the catalog (users, products) changed, so screens reload.
  Stream<void> get pulled => _pulled.stream;

  final _settingsChanged = StreamController<void>.broadcast();

  /// Fires after the PC's shared settings (GST) changed on this phone.
  Stream<void> get settingsChanged => _settingsChanged.stream;

  /// Loads the saved pairing and switches the outbox on. Call at startup.
  Future<void> init() async {
    final pairing = await store.load();
    _applyToOutbox(pairing);
    _setStatus(status.value.copyWith(pairing: pairing));
    await _refreshCounts();
  }

  /// Syncs now and then every [interval] (while the app is in front).
  void start({bool syncFirst = true}) {
    _timer?.cancel();
    if (status.value.pairing == null || _disposed) return;
    _timer = Timer.periodic(_currentInterval, (_) => unawaited(syncNow()));
    if (syncFirst) unawaited(syncNow());
  }

  /// How often to sync while an order or kitchen screen is open.
  static const fastInterval = Duration(seconds: 3);
  int _fastHolds = 0;

  Duration get _currentInterval => _fastHolds > 0 ? fastInterval : interval;

  /// Syncs every [fastInterval] until the returned function is called (an
  /// order or kitchen screen is open, so tickets show up quickly).
  void Function() holdFast() {
    _fastHolds++;
    _restartTimer();
    var released = false;
    return () {
      if (released) return;
      released = true;
      _fastHolds--;
      _restartTimer();
    };
  }

  void _restartTimer() {
    if (_timer == null || _disposed) return;
    _timer!.cancel();
    _timer = Timer.periodic(_currentInterval, (_) => unawaited(syncNow()));
    if (_fastHolds > 0) unawaited(syncNow());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  void _applyToOutbox(PhonePairing? pairing) {
    final active = pairing != null && !pairing.revoked;
    SyncOutbox.enabled = active;
    SyncOutbox.invoicePrefix = active ? pairing.invoicePrefix : '';
    SyncOutbox.onRecorded = active ? () => unawaited(syncNow()) : null;
  }

  Uri _url(String host, int port, String path) =>
      Uri(scheme: 'http', host: host, port: port, path: path);

  /// Pairs with the PC in [qr], sends what this phone already has, and
  /// loads the PC's users and products.
  Future<PhonePairing> pair(PairingQr qr, {required String deviceName}) async {
    final cipher = await SyncCipher.forPairing(qr.code, qr.shopId);
    final http.Response response;
    try {
      response = await _http
          .post(
            _url(qr.host, qr.port, '/v1/pair'),
            headers: {SyncHeaders.shop: qr.shopId},
            body: await cipher.sealJson({'name': deviceName}, aad: 'pair'),
          )
          .timeout(_timeout);
    } on Object {
      throw SyncPairException(
        'Could not reach the PC at ${qr.host}. Check that this phone is on '
        'the same Wi-Fi as the PC and that Katha Pustakam is open there.',
      );
    }
    if (response.statusCode != 200) {
      throw SyncPairException(_errorText(response));
    }
    final Map<String, Object?> grant;
    try {
      grant = await cipher.openJson(response.bodyBytes, aad: 'pair-ok');
    } on SyncCryptoException {
      throw const SyncPairException('The PC sent an unexpected reply.');
    }

    final pairing = PhonePairing(
      host: qr.host,
      port: qr.port,
      shopId: grant['shopId'] as String,
      shopName: grant['shopName'] as String? ?? '',
      deviceId: grant['deviceId'] as String,
      key: base64.decode(grant['key'] as String),
      invoicePrefix: grant['invoicePrefix'] as String,
      generation: grant['generation'] as String?,
    );
    await store.save(pairing);

    final db = await database.database;
    await db.transaction(
      (txn) => SyncBootstrap.enqueueExisting(txn, pairing.invoicePrefix),
    );
    _applyToOutbox(pairing);
    _setStatus(status.value.copyWith(pairing: pairing, clearMessage: true));
    await syncNow();
    start(syncFirst: false);
    return pairing;
  }

  /// Forgets the PC. Data on this phone stays; unsent changes stay queued.
  Future<void> unpair() async {
    stop();
    await store.clear();
    _applyToOutbox(null);
    _setStatus(
      SyncClientStatus(
        pending: status.value.pending,
        failed: status.value.failed,
      ),
    );
  }

  /// Sends failed changes again (e.g. after fixing a short code on the PC).
  Future<void> retryFailed() async {
    final db = await database.database;
    await db.update('sync_outbox', {
      'status': 'pending',
      'error': null,
    }, where: "status = 'failed'");
    await syncNow();
  }

  /// Drops failed changes the user gave up on.
  Future<void> discardFailed() async {
    final db = await database.database;
    await db.update('sync_outbox', {
      'status': 'discarded',
    }, where: "status = 'failed'");
    await _refreshCounts();
  }

  Future<List<Map<String, Object?>>> failedChanges() async {
    final db = await database.database;
    return db.query(
      'sync_outbox',
      columns: ['kind', 'created_at', 'error'],
      where: "status = 'failed'",
      orderBy: 'seq',
    );
  }

  /// Sends and receives until nothing is left. If a sync is already
  /// running, it runs once more and this completes when that is done.
  Future<void> syncNow() {
    if (_disposed) return Future.value();
    final running = _inFlight;
    if (running != null) {
      _again = true;
      return running;
    }
    return _inFlight = _run().whenComplete(() => _inFlight = null);
  }

  Future<void> _run() async {
    _setStatus(status.value.copyWith(syncing: true));
    try {
      var rounds = 0;
      do {
        _again = false;
        final more = await _syncOnce();
        if (more) _again = true;
      } while (_again && !_disposed && ++rounds < 50);
    } catch (error) {
      _setStatus(status.value.copyWith(message: 'Sync failed: $error'));
    } finally {
      if (!_disposed) {
        await _refreshCounts();
        _setStatus(status.value.copyWith(syncing: false));
      }
    }
  }

  /// One push + pull. True if more changes are waiting to be sent.
  Future<bool> _syncOnce() async {
    var pairing = await store.load();
    if (pairing == null || pairing.revoked) return false;
    final db = await database.database;

    final pending = await db.query(
      'sync_outbox',
      where: "status = 'pending'",
      orderBy: 'seq',
      limit: batchSize,
    );
    final cipher = SyncCipher(pairing.key);
    final body = await cipher.sealJson({
      'push': [
        for (final row in pending) jsonDecode(row['payload_json'] as String),
      ],
      'since': pairing.rev,
      'generation': pairing.generation,
    }, aad: 'sync:${pairing.deviceId}');

    http.Response? response = await _post(pairing, body);
    if (response == null) {
      final found = await _discover(pairing);
      if (found != null) {
        pairing = pairing.copyWith(host: found.$1, port: found.$2);
        await store.save(pairing);
        response = await _post(pairing, body);
      }
    }
    if (response == null) {
      _setStatus(
        status.value.copyWith(
          connected: false,
          message:
              'Cannot reach the PC. Sales are kept on this phone and sent when '
              'it is back on the shop Wi-Fi with Katha Pustakam open on the PC.',
        ),
      );
      return false;
    }
    if (response.statusCode == 401) {
      pairing = pairing.copyWith(revoked: true);
      await store.save(pairing);
      _applyToOutbox(pairing);
      stop();
      _setStatus(
        status.value.copyWith(
          pairing: pairing,
          connected: true,
          message:
              'The PC no longer accepts this phone. Pair it again from '
              'Settings → Sync.',
        ),
      );
      return false;
    }
    if (response.statusCode != 200) {
      _setStatus(
        status.value.copyWith(connected: true, message: _errorText(response)),
      );
      return false;
    }

    final reply = await cipher.openJson(
      response.bodyBytes,
      aad: 'sync-ok:${pairing.deviceId}',
    );
    final results = [
      for (final r in reply['results'] as List? ?? const [])
        IngestResult.fromJson(Map<String, Object?>.from(r as Map)),
    ];
    final pull = CatalogPull.fromJson(
      Map<String, Object?>.from(reply['pull'] as Map),
    );
    final restoredOnPc =
        pairing.generation != null && pull.generation != pairing.generation;

    String? problem;
    var settingsChanged = false;
    await db.transaction((txn) async {
      final now = DateTime.now().toIso8601String();
      for (final result in results) {
        switch (result.status) {
          case IngestStatus.applied || IngestStatus.duplicate:
            await txn.update(
              'sync_outbox',
              {'status': 'sent', 'sent_at': now, 'error': null},
              where: 'id = ?',
              whereArgs: [result.id],
            );
          case IngestStatus.failed:
            await txn.update(
              'sync_outbox',
              {'status': 'failed', 'error': result.error},
              where: 'id = ?',
              whereArgs: [result.id],
            );
          case IngestStatus.retry:
            problem = result.error;
        }
      }
      if (restoredOnPc) {
        // The PC's data was replaced (backup restore): send the last 30 days
        // again. Anything the PC still has is skipped there.
        final since = DateTime.now()
            .subtract(const Duration(days: 30))
            .toIso8601String();
        await txn.update(
          'sync_outbox',
          {'status': 'pending'},
          where: "status = 'sent' AND created_at >= ?",
          whereArgs: [since],
        );
      }
      await SyncCatalog.apply(txn, pull);
      settingsChanged = await SyncCatalog.applySettings(txn, pull);
      await reapplyPendingStock(txn, pull);
    });

    await store.save(
      pairing.copyWith(
        rev: pull.rev,
        generation: pull.generation,
        lastSyncAt: DateTime.now(),
      ),
    );
    _setStatus(
      status.value.copyWith(
        pairing: await store.load(),
        connected: true,
        message: problem,
        clearMessage: problem == null,
      ),
    );
    if (settingsChanged) _settingsChanged.add(null);
    if (!pull.isEmpty || settingsChanged) _pulled.add(null);

    final sentSomething = results.any((r) => r.status != IngestStatus.retry);
    return restoredOnPc || (pending.length == batchSize && sentSomething);
  }

  /// Stock received from the PC does not yet include this phone's unsent
  /// sales; take them off again so the phone shows what is really left.
  static Future<void> reapplyPendingStock(
    Transaction txn,
    CatalogPull pull,
  ) async {
    final pulled = {
      for (final row
          in pull.tables['products'] ?? const <Map<String, Object?>>[])
        row['id'] as String,
    };
    if (pulled.isEmpty) return;
    final rows = await txn.query(
      'sync_outbox',
      columns: ['payload_json'],
      where: "status IN ('pending', 'failed')",
    );
    for (final row in rows) {
      final change = SyncChange.decode(row['payload_json'] as String);
      for (final delta in change.deltas) {
        if (delta.table == 'products' &&
            delta.column == 'stock_quantity' &&
            pulled.contains(delta.id)) {
          await txn.rawUpdate(
            'UPDATE products SET stock_quantity = stock_quantity + ? '
            'WHERE id = ?',
            [delta.by, delta.id],
          );
        }
      }
    }
  }

  Future<http.Response?> _post(PhonePairing pairing, List<int> body) async {
    try {
      return await _http
          .post(
            _url(pairing.host, pairing.port, '/v1/sync'),
            headers: {SyncHeaders.device: pairing.deviceId},
            body: body,
          )
          .timeout(_timeout);
    } on Object {
      return null;
    }
  }

  /// Asks the shop network where the PC is now (its address can change).
  Future<(String, int)?> _discover(PhonePairing pairing) async {
    if (discoverPort == 0) return null;
    RawDatagramSocket? socket;
    try {
      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      socket.broadcastEnabled = true;
      final answer = Completer<(String, int)?>();
      socket.listen((event) {
        if (event != RawSocketEvent.read) return;
        final datagram = socket?.receive();
        if (datagram == null) return;
        final text = utf8.decode(datagram.data, allowMalformed: true);
        final prefix = 'KP!${pairing.shopId}:';
        if (!text.startsWith(prefix)) return;
        final port = int.tryParse(text.substring(prefix.length));
        if (port != null && !answer.isCompleted) {
          answer.complete((datagram.address.address, port));
        }
      });
      socket.send(
        utf8.encode('KP?${pairing.shopId}'),
        InternetAddress('255.255.255.255'),
        discoverPort,
      );
      return await answer.future.timeout(
        const Duration(seconds: 2),
        onTimeout: () => null,
      );
    } catch (_) {
      return null;
    } finally {
      socket?.close();
    }
  }

  Future<void> _refreshCounts() async {
    final db = await database.database;
    final rows = await db.rawQuery(
      "SELECT status, COUNT(*) AS n FROM sync_outbox "
      "WHERE status IN ('pending', 'failed') GROUP BY status",
    );
    final counts = {for (final r in rows) r['status'] as String: r['n'] as int};
    _setStatus(
      status.value.copyWith(
        pending: counts['pending'] ?? 0,
        failed: counts['failed'] ?? 0,
      ),
    );
  }

  static String _errorText(http.Response response) {
    try {
      final json = jsonDecode(response.body);
      if (json is Map && json['error'] is String) {
        return json['error'] as String;
      }
    } catch (_) {}
    return 'The PC answered with an error (${response.statusCode}).';
  }

  Future<void> dispose() async {
    _disposed = true;
    stop();
    _http.close();
    await _pulled.close();
    await _settingsChanged.close();
    status.dispose();
  }
}

/// Phone data made before pairing goes to the PC once, as history: rows the
/// PC already has are left alone, and stock is not moved (the PC's count
/// stays; products new to the PC arrive with this phone's count).
abstract final class SyncBootstrap {
  static Future<void> enqueueExisting(
    Transaction txn,
    String invoicePrefix,
  ) async {
    var counter = 0;
    String id() => 'boot-${DateTime.now().microsecondsSinceEpoch}-${counter++}';
    final now = DateTime.now();
    Map<String, Object?> clean(Map<String, Object?> row) =>
        Map<String, Object?>.from(row)
          ..removeWhere((k, _) => SyncWhitelist.ignoredColumns.contains(k));

    for (final row in await txn.query('customers')) {
      await SyncOutbox.enqueue(
        txn,
        SyncChange(
          id: id(),
          kind: 'customer',
          createdAt: now,
          rows: [SyncRow('customers', SyncRowMode.insertIgnore, clean(row))],
        ),
      );
    }
    for (final row in await txn.query('products')) {
      await SyncOutbox.enqueue(
        txn,
        SyncChange(
          id: id(),
          kind: 'product',
          createdAt: now,
          rows: [SyncRow('products', SyncRowMode.insertIgnore, clean(row))],
        ),
      );
    }
    for (final sale in await txn.query('sales', orderBy: 'created_at')) {
      final saleId = sale['id'] as String;
      final values = clean(sale);
      final invoice = values['invoice_number'] as String;
      if (invoicePrefix.isNotEmpty && !invoice.startsWith(invoicePrefix)) {
        values['invoice_number'] = '$invoicePrefix$invoice';
      }
      final returns = await txn.query(
        'sale_returns',
        where: 'sale_id = ?',
        whereArgs: [saleId],
      );
      final returnIds = [for (final r in returns) r['id'] as String];
      final rows = <SyncRow>[
        SyncRow('sales', SyncRowMode.insertIgnore, values),
        for (final item in await txn.query(
          'sale_items',
          where: 'sale_id = ?',
          whereArgs: [saleId],
        ))
          SyncRow('sale_items', SyncRowMode.insertIgnore, clean(item)),
        for (final payment in await txn.query(
          'sale_payments',
          where: 'sale_id = ?',
          whereArgs: [saleId],
        ))
          SyncRow('sale_payments', SyncRowMode.insertIgnore, clean(payment)),
        for (final r in returns)
          SyncRow('sale_returns', SyncRowMode.insertIgnore, clean(r)),
        if (returnIds.isNotEmpty)
          for (final item in await txn.query(
            'sale_return_items',
            where:
                'return_id IN (${List.filled(returnIds.length, '?').join(',')})',
            whereArgs: returnIds,
          ))
            SyncRow('sale_return_items', SyncRowMode.insertIgnore, clean(item)),
        for (final m in await txn.query(
          'stock_movements',
          where:
              'reference_id IN (${List.filled(returnIds.length + 1, '?').join(',')})',
          whereArgs: [saleId, ...returnIds],
        ))
          SyncRow('stock_movements', SyncRowMode.insertIgnore, clean(m)),
      ];
      await SyncOutbox.enqueue(
        txn,
        SyncChange(id: id(), kind: 'sale', createdAt: now, rows: rows),
      );
    }
  }
}
