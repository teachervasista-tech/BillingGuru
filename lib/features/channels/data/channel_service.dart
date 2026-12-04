import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/row_reader.dart';
import '../../../core/export/csv_export.dart';
import '../../../core/tax/gst.dart';
import '../domain/sales_channel.dart';

/// A dish's price and availability on one app.
class ChannelPrice {
  const ChannelPrice({this.priceCents, this.available = true});

  /// Null = the shop price.
  final int? priceCents;
  final bool available;
}

/// Online ordering apps, the prices dishes have on them, and the menu file
/// to upload to each.
class ChannelService {
  ChannelService({required this.database});

  final AppDatabase database;
  static const _uuid = Uuid();

  Future<List<SalesChannel>> channels({bool activeOnly = false}) async {
    final db = await database.database;
    final rows = await db.query(
      'sales_channels',
      where: activeOnly ? 'is_active = 1' : null,
      orderBy: 'sort_order, name COLLATE NOCASE',
    );
    return rows.map(SalesChannel.fromRow).toList();
  }

  Future<SalesChannel?> channel(String id) async {
    final db = await database.database;
    final rows = await db.query(
      'sales_channels',
      where: 'id = ?',
      whereArgs: [id],
    );
    return rows.isEmpty ? null : SalesChannel.fromRow(rows.first);
  }

  Future<SalesChannel> addChannel(String name) async {
    final db = await database.database;
    final now = DateTime.now().toIso8601String();
    final count = (await db.rawQuery(
      'SELECT COUNT(*) AS n FROM sales_channels',
    )).first.intOf('n');
    final channel = SalesChannel(
      id: _uuid.v4(),
      name: name.trim(),
      sortOrder: count,
    );
    await db.insert('sales_channels', {
      ...channel.toRow(),
      'created_at': now,
      'updated_at': now,
    });
    return channel;
  }

  /// The channel with [id], made (named after it) when a connector brings
  /// an order from an app the shop has not set up.
  Future<SalesChannel> ensureChannel(String id) async {
    final existing = await channel(id);
    if (existing != null) return existing;
    final db = await database.database;
    final now = DateTime.now().toIso8601String();
    final name = id.isEmpty
        ? 'Online'
        : '${id[0].toUpperCase()}${id.substring(1)}';
    final made = SalesChannel(id: id, name: name, sortOrder: 99);
    await db.insert('sales_channels', {
      ...made.toRow(),
      'created_at': now,
      'updated_at': now,
    });
    return made;
  }

  Future<void> saveChannel(SalesChannel channel) async {
    final db = await database.database;
    await db.update(
      'sales_channels',
      {...channel.toRow(), 'updated_at': DateTime.now().toIso8601String()},
      where: 'id = ?',
      whereArgs: [channel.id],
    );
  }

  /// Product id → price and availability on [channelId] (only dishes set
  /// differently from the shop).
  Future<Map<String, ChannelPrice>> prices(String channelId) async {
    final db = await database.database;
    final rows = await db.query(
      'channel_prices',
      where: 'channel_id = ?',
      whereArgs: [channelId],
    );
    return {
      for (final row in rows)
        row.stringOf('product_id'): ChannelPrice(
          priceCents: row.intOrNull('price_cents'),
          available: row.intOf('is_available', 1) == 1,
        ),
    };
  }

  static String _priceId(String channelId, String productId) =>
      '$channelId|$productId';

  /// Sets a dish's price on [channelId] (null = the shop price) and whether
  /// it can be ordered there.
  Future<void> setPrice(
    String channelId,
    String productId, {
    int? priceCents,
    bool available = true,
  }) async {
    final db = await database.database;
    final id = _priceId(channelId, productId);
    if (priceCents == null && available) {
      await db.delete('channel_prices', where: 'id = ?', whereArgs: [id]);
      return;
    }
    final now = DateTime.now().toIso8601String();
    final updated = await db.update(
      'channel_prices',
      {
        'price_cents': priceCents,
        'is_available': available ? 1 : 0,
        'updated_at': now,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
    if (updated == 0) {
      await db.insert('channel_prices', {
        'id': id,
        'channel_id': channelId,
        'product_id': productId,
        'price_cents': priceCents,
        'is_available': available ? 1 : 0,
        'created_at': now,
        'updated_at': now,
      });
    }
  }

  /// What the bill for an order from [channelId] needs.
  Future<BillChannel?> billChannel(
    String channelId, {
    String? externalOrderId,
  }) async {
    final channel = await this.channel(channelId);
    if (channel == null) return null;
    final prices = await this.prices(channelId);
    return BillChannel(
      channel: channel,
      externalOrderId: externalOrderId,
      prices: {
        for (final e in prices.entries)
          if (e.value.priceCents != null) e.key: e.value.priceCents!,
      },
    );
  }

  static const menuHeader = [
    'Item code',
    'Name',
    'Category',
    'Price',
    'GST rate',
    'HSN/SAC',
    'Available',
  ];

  /// The menu for [channelId] as spreadsheet rows (header first): every
  /// active dish sold at the till, at its price on that app.
  Future<List<List<Object?>>> menuRows(String channelId) async {
    final db = await database.database;
    final rows = await db.rawQuery(
      '''
      SELECT p.id, p.short_code, p.name, p.category, p.price_cents,
             p.gst_rate_bp, p.hsn_sac, cp.price_cents AS channel_price,
             cp.is_available
      FROM products p
      LEFT JOIN channel_prices cp
        ON cp.product_id = p.id AND cp.channel_id = ?
      WHERE p.is_active = 1 AND COALESCE(p.kind, 'item') = 'item'
      ORDER BY p.category COLLATE NOCASE, p.name COLLATE NOCASE
      ''',
      [channelId],
    );
    return [
      menuHeader,
      for (final row in rows)
        [
          row.stringOf('short_code').isEmpty
              ? row.stringOf('id')
              : row.stringOf('short_code'),
          row.stringOf('name'),
          row.stringOf('category'),
          CsvExport.amount(
            row.intOrNull('channel_price') ?? row.intOf('price_cents'),
          ),
          formatRateBp(row.intOf('gst_rate_bp')),
          row.stringOf('hsn_sac'),
          row.intOf('is_available', 1) == 1 ? 'Yes' : 'No',
        ],
    ];
  }
}
