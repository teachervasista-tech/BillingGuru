import 'dart:convert';

import 'package:http/http.dart' as http;

import 'channel_connector.dart';

/// UrbanPiper, which relays Zomato, Swiggy and other apps to one API.
///
/// UrbanPiper pushes new orders to a webhook; the shop PC sits behind the
/// shop router and cannot receive one, so new orders are read from a feed
/// ([ConnectorSettings.feedUrl]) that returns the webhook payloads it has
/// received as a JSON list. Status changes go to UrbanPiper's order status
/// API.
///
/// Built from UrbanPiper's published payload shapes; check the field names
/// against the documentation of your UrbanPiper account before going live
/// (see docs/22-online-orders.md).
class UrbanPiperConnector implements ChannelConnector {
  UrbanPiperConnector(
    this.settings, {
    http.Client? client,
    this.apiBase = 'https://api.urbanpiper.com',
  }) : _client = client ?? http.Client();

  final ConnectorSettings settings;
  final String apiBase;
  final http.Client _client;

  @override
  String get name => 'UrbanPiper';

  Map<String, String> get _headers => {
    'Authorization': 'apikey ${settings.apiUser}:${settings.apiKey}',
    'Content-Type': 'application/json',
  };

  void _check(http.Response response, String what) {
    if (response.statusCode >= 200 && response.statusCode < 300) return;
    throw Exception(
      '$name: $what failed (${response.statusCode}). '
      '${response.body.length > 200 ? response.body.substring(0, 200) : response.body}',
    );
  }

  @override
  Future<List<ExternalOrder>> fetchNewOrders() async {
    final response = await _client.get(
      Uri.parse(settings.feedUrl),
      headers: _headers,
    );
    _check(response, 'reading new orders');
    final body = jsonDecode(utf8.decode(response.bodyBytes));
    final list = body is List
        ? body
        : (body is Map && body['orders'] is List ? body['orders'] as List : []);
    return [
      for (final item in list)
        if (item is Map) ?parseOrder(Map<String, Object?>.from(item)),
    ];
  }

  static int _cents(Object? value) => value is num
      ? (value * 100).round()
      : ((double.tryParse('$value') ?? 0) * 100).round();

  static String? _text(Object? value) {
    final text = value?.toString().trim() ?? '';
    return text.isEmpty ? null : text;
  }

  /// One UrbanPiper order webhook payload; null when it is not an order.
  static ExternalOrder? parseOrder(Map<String, Object?> payload) {
    final order = payload['order'];
    if (order is! Map) return null;
    final details = order['details'];
    if (details is! Map) return null;
    final upstreamId = _text(details['id']);
    if (upstreamId == null) return null;

    final platforms = details['ext_platforms'];
    final platform = platforms is List && platforms.isNotEmpty
        ? platforms.first as Map
        : const {};
    final channel = (_text(platform['name']) ?? _text(details['channel']) ?? '')
        .toLowerCase();
    final created = details['created'];
    final placedAt = created is num
        ? DateTime.fromMillisecondsSinceEpoch(created.toInt())
        : DateTime.tryParse('$created') ?? DateTime.now();
    final customer = payload['customer'];

    return ExternalOrder(
      channelId: channel.contains('swiggy')
          ? 'swiggy'
          : channel.contains('zomato')
          ? 'zomato'
          : channel,
      externalOrderId: _text(platform['id']) ?? upstreamId,
      upstreamId: upstreamId,
      placedAt: placedAt,
      totalCents: _cents(details['order_total'] ?? details['order_subtotal']),
      instructions: _text(details['instructions']),
      customerName: customer is Map ? _text(customer['name']) : null,
      lines: [
        for (final raw in (order['items'] as List? ?? const []))
          if (raw is Map)
            ExternalOrderLine(
              merchantRef: _text(raw['merchant_id']) ?? _text(raw['id']) ?? '',
              name: _text(raw['title']) ?? '',
              quantity: (raw['quantity'] as num?)?.toInt() ?? 1,
              unitPriceCents: _cents(raw['price']),
              notes: _text(raw['instructions']),
            ),
      ],
    );
  }

  Future<void> _status(String upstreamId, String status, String message) async {
    final response = await _client.put(
      Uri.parse('$apiBase/external/api/v1/orders/$upstreamId/status/'),
      headers: _headers,
      body: jsonEncode({'new_status': status, 'message': message}),
    );
    _check(response, 'setting the order status');
  }

  @override
  Future<void> acceptOrder(ExternalOrder order, {int prepMinutes = 20}) =>
      _status(
        order.upstreamId,
        'Acknowledged',
        'Accepted, ready in about $prepMinutes minutes',
      );

  @override
  Future<void> rejectOrder(String upstreamId, String reason) =>
      _status(upstreamId, 'Cancelled', reason);

  @override
  Future<void> markReady(String upstreamId) =>
      _status(upstreamId, 'Food Ready', 'Food is ready');

  @override
  Future<void> setItemAvailability(Map<String, bool> byMerchantRef) async {
    if (byMerchantRef.isEmpty) return;
    final response = await _client.post(
      Uri.parse('$apiBase/hub/api/v1/items/'),
      headers: _headers,
      body: jsonEncode({
        'location_ref_id': settings.locationRef,
        'items': [
          for (final e in byMerchantRef.entries)
            {'ref_id': e.key, 'available': e.value},
        ],
      }),
    );
    _check(response, 'updating item availability');
  }
}
