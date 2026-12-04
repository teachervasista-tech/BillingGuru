import 'package:sqflite/sqflite.dart';

import '../../../core/database/app_database.dart';

/// One dish of an order that came in from an app.
class ExternalOrderLine {
  const ExternalOrderLine({
    required this.merchantRef,
    required this.name,
    required this.quantity,
    required this.unitPriceCents,
    this.notes,
  });

  /// The item code the shop gave the dish on the app (its short code).
  final String merchantRef;
  final String name;
  final int quantity;
  final int unitPriceCents;
  final String? notes;
}

/// An order received from Zomato, Swiggy and others through a connector.
class ExternalOrder {
  const ExternalOrder({
    required this.channelId,
    required this.externalOrderId,
    required this.upstreamId,
    required this.placedAt,
    required this.lines,
    this.customerName,
    this.instructions,
    this.totalCents = 0,
  });

  /// `zomato`, `swiggy`, or another channel's id.
  final String channelId;

  /// The order number the app shows (on its payout report too).
  final String externalOrderId;

  /// The connector's own id for the order (for accept / ready calls).
  final String upstreamId;
  final DateTime placedAt;
  final List<ExternalOrderLine> lines;
  final String? customerName;
  final String? instructions;
  final int totalCents;
}

/// Talks to an order aggregator that relays Zomato, Swiggy and other apps.
abstract class ChannelConnector {
  String get name;

  /// Orders placed since the last call.
  Future<List<ExternalOrder>> fetchNewOrders();

  Future<void> acceptOrder(ExternalOrder order, {int prepMinutes = 20});

  Future<void> rejectOrder(String upstreamId, String reason);

  Future<void> markReady(String upstreamId);

  /// Item code → whether it can be ordered now.
  Future<void> setItemAvailability(Map<String, bool> byMerchantRef);
}

/// Connector settings, kept in `app_settings` on the PC (never synced to
/// phones: they hold the API key).
class ConnectorSettings {
  const ConnectorSettings({
    this.provider = '',
    this.feedUrl = '',
    this.apiUser = '',
    this.apiKey = '',
    this.locationRef = '',
    this.prepMinutes = 20,
  });

  /// '' = off; `urbanpiper`.
  final String provider;

  /// Where new orders are read from (see docs/22-online-orders.md).
  final String feedUrl;
  final String apiUser;
  final String apiKey;

  /// The shop's location (store) id on the aggregator.
  final String locationRef;
  final int prepMinutes;

  bool get enabled =>
      provider.isNotEmpty &&
      feedUrl.isNotEmpty &&
      apiUser.isNotEmpty &&
      apiKey.isNotEmpty;

  static const _prefix = 'channels.connector.';

  static Future<ConnectorSettings> load(AppDatabase database) async {
    final db = await database.database;
    final rows = await db.query(
      'app_settings',
      where: 'key LIKE ?',
      whereArgs: ['$_prefix%'],
    );
    final values = {
      for (final row in rows)
        (row['key'] as String).substring(_prefix.length):
            row['value'] as String,
    };
    return ConnectorSettings(
      provider: values['provider'] ?? '',
      feedUrl: values['feed_url'] ?? '',
      apiUser: values['api_user'] ?? '',
      apiKey: values['api_key'] ?? '',
      locationRef: values['location_ref'] ?? '',
      prepMinutes: int.tryParse(values['prep_minutes'] ?? '') ?? 20,
    );
  }

  Future<void> save(AppDatabase database) async {
    final db = await database.database;
    await db.transaction((txn) async {
      for (final entry in {
        'provider': provider,
        'feed_url': feedUrl.trim(),
        'api_user': apiUser.trim(),
        'api_key': apiKey.trim(),
        'location_ref': locationRef.trim(),
        'prep_minutes': '$prepMinutes',
      }.entries) {
        await txn.insert('app_settings', {
          'key': '$_prefix${entry.key}',
          'value': entry.value,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
  }
}
